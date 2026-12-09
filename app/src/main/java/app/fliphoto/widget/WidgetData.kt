package app.fliphoto.widget

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.provider.MediaStore
import android.util.LruCache
import app.fliphoto.app.hasMediaAccess
import app.fliphoto.app.hasPartialMediaAccess
import app.fliphoto.data.AtelierPrefs
import app.fliphoto.data.BookCoverConfig
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.CustomBookRecord
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.data.defaultSpineColor
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min

/** How much of the library the app may read. */
internal enum class MediaAccess { None, Partial, Full }

internal fun mediaAccess(context: Context): MediaAccess = when {
    !hasMediaAccess(context) -> MediaAccess.None
    hasPartialMediaAccess(context) -> MediaAccess.Partial
    else -> MediaAccess.Full
}

/**
 * Read-only view of the app's book settings (cover photos, spine colours, titles, day covers,
 * month notes, custom books, favourites), parsed straight from the store's preferences without
 * building the Compose-state [app.fliphoto.data.AtelierStore].
 */
internal class WidgetSettings(
    val covers: Map<String, BookCoverConfig>,
    val dayCovers: Map<String, Long>,
    val monthNotes: Map<String, String>,
    val customBooks: List<CustomBookRecord>,
    val favorites: Set<Long>,
) {
    fun cover(bookId: String): BookCoverConfig? = covers[bookId]
    fun dayCover(year: Int, month: Int, day: Int): Long? = dayCovers["$year-$month-$day"]
    fun monthNote(year: Int, month: Int): String = monthNotes["$year-$month"].orEmpty()

    /** Spine colour the app gives [bookId] at shelf position [shelfIndex]. */
    fun spine(bookId: String, shelfIndex: Int): BookSpineColor =
        covers[bookId]?.spineColor ?: defaultSpineColor(bookId, shelfIndex) { id -> customBooks.firstOrNull { it.id == id }?.spineColor }

    companion object {
        val Empty = WidgetSettings(emptyMap(), emptyMap(), emptyMap(), emptyList(), emptySet())

        fun read(context: Context): WidgetSettings {
            val prefs = context.getSharedPreferences(AtelierPrefs.NAME, Context.MODE_PRIVATE)
            return WidgetSettings(
                covers = AtelierPrefs.coverConfigs(prefs.getString("covers_json", null)),
                dayCovers = AtelierPrefs.longMap(prefs.getString("day_covers_json", null)),
                monthNotes = AtelierPrefs.stringMap(prefs.getString("month_notes_json", null)),
                customBooks = AtelierPrefs.customBooks(prefs.getString("custom_books_json", null)),
                favorites = AtelierPrefs.longSet(prefs.getString("favorites_json", null)),
            )
        }
    }
}

/** Identity of the library's state: MediaStore's version and change counter, and the access granted. */
internal data class LibraryKey(val version: String, val generation: Long, val access: MediaAccess) {
    /** With "selected photos only" access the visible set can change without the counter moving. */
    val cacheable: Boolean get() = access == MediaAccess.Full && generation >= 0
    fun encode(): String = "$version~$generation~${access.name}"
}

/**
 * A cached value is reused only for the same library state and the same day; partial access
 * never reuses (see [LibraryKey.cacheable]).
 */
internal fun cacheValid(stored: String?, key: LibraryKey, day: Long): Boolean =
    key.cacheable && stored != null && stored == "${key.encode()}|$day"

internal fun cacheStamp(key: LibraryKey, day: Long): String = "${key.encode()}|$day"

/**
 * Light queries for the widgets: the library's date index (ids and dates only), month windows and
 * photos decoded at their drawn size, cached while MediaStore's generation stays the same.
 */
internal object WidgetLibrary {
    private var indexKey: LibraryKey? = null
    private var index: PhotoRepository.DateIndex? = null
    private val months = LruCache<String, List<Photo>>(6)
    /** Decoded photos by id, version and box; about four wide widget photos' worth. */
    private val photos = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.allocationByteCount
    }
    private val loader = Executors.newFixedThreadPool(3) { r -> Thread(r, "fp-widget-photos").apply { priority = Thread.NORM_PRIORITY - 1 } }

    fun key(context: Context): LibraryKey {
        val access = mediaAccess(context)
        val version = runCatching { MediaStore.getVersion(context, MediaStore.VOLUME_EXTERNAL) }.getOrDefault("")
        val generation = runCatching { MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL) }.getOrDefault(-1L)
        return LibraryKey(version, generation, access)
    }

    @Synchronized
    fun dateIndex(context: Context, key: LibraryKey = key(context)): PhotoRepository.DateIndex {
        if (key.access == MediaAccess.None) return PhotoRepository.DateIndex(LongArray(0), LongArray(0), BooleanArray(0))
        val cached = index
        if (cached != null && key.cacheable && key == indexKey) return cached
        val fresh = PhotoRepository.loadDateIndex(context)
        index = fresh
        indexKey = key
        months.evictAll()
        return fresh
    }

    /** Every photo and video of [month] (local time), oldest first. */
    fun month(context: Context, month: YearMonth, key: LibraryKey = key(context)): List<Photo> {
        if (key.access == MediaAccess.None) return emptyList()
        val k = "${key.encode()}|$month"
        if (key.cacheable) months.get(k)?.let { return it }
        val zone = ZoneId.systemDefault()
        val from = month.atDay(1).atStartOfDay(zone).toInstant().toEpochMilli()
        val until = month.plusMonths(1).atDay(1).atStartOfDay(zone).toInstant().toEpochMilli()
        val list = PhotoRepository.loadRange(context, from, until)
        if (key.cacheable) months.put(k, list)
        return list
    }

    fun uriOf(id: Long, video: Boolean): Uri =
        ContentUris.withAppendedId(if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)

    /**
     * [photo] to fill a [w]×[h] px box, as a software bitmap; null if it cannot be read. Stills
     * are decoded from the original at that size (see [decodeCover]); for small boxes the
     * system's thumbnail is taken when it is already big enough. Videos use their thumbnail.
     */
    fun photo(context: Context, photo: Photo, w: Int, h: Int): Bitmap? {
        val k = "${photo.id}|${photo.modifiedMillis}|${w}x$h"
        photos.get(k)?.let { return it }
        val bmp = if (photo.isVideo) {
            softwareBitmap(runCatching { context.contentResolver.loadThumbnail(photo.uri, android.util.Size(w, h), null) }.getOrNull())
        } else {
            val small = if (max(w, h) <= 320) {
                softwareBitmap(runCatching { context.contentResolver.loadThumbnail(photo.uri, android.util.Size(w, h), null) }.getOrNull())
                    ?.takeIf { thumbFills(it.width, it.height, photo, w, h) }
            } else null
            small ?: decodeCover(context, photo.uri, w, h)
        } ?: return null
        photos.put(k, bmp)
        return bmp
    }

    /** Loads many photos three at a time; missing ones are left out. Waits at most [timeoutMs]. */
    fun photos(context: Context, requests: Map<Long, PhotoRequest>, timeoutMs: Long = 6000L): Map<Long, Bitmap> {
        if (requests.isEmpty()) return emptyMap()
        val futures = requests.map { (id, r) -> id to loader.submit(Callable { photo(context, r.photo, r.w, r.h) }) }
        val out = HashMap<Long, Bitmap>()
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        for ((id, f) in futures) {
            val left = deadline - System.nanoTime()
            val bmp = runCatching { f.get(left.coerceAtLeast(1L), TimeUnit.NANOSECONDS) }.getOrNull()
            if (bmp != null) out[id] = bmp else f.cancel(false)
        }
        return out
    }

    /** A thumbnail is used only if, cropped like the drawing crops it, it still covers the box. */
    private fun thumbFills(tw: Int, th: Int, photo: Photo, w: Int, h: Int): Boolean {
        if (photo.width > 0 && photo.height > 0 && (tw > th) != (photo.width > photo.height) && tw != th) return false
        val crop = coverCrop(tw, th, w.toFloat(), h.toFloat())
        return crop.width() >= w * 0.92f && crop.height() >= h * 0.92f
    }

    /** Forgets everything (permission revoked: nothing read earlier may show again). */
    @Synchronized
    fun clear() {
        index = null
        indexKey = null
        months.evictAll()
        photos.evictAll()
    }
}

// ------------------------------------------------------------------------------------------ memories

/** Steps of the "on this day" ladder, best first. */
internal enum class MemoryTier { SameDay, SameWeek, SameMonth, ThisMonth, Recent }

internal data class MemoryLadder<T>(val tier: MemoryTier, val items: List<T>)

/**
 * Picks the memories for [today]: past years' stills from the same day; else from within three
 * days of it; else from the same month; else this month's stills so far; else the most recent
 * stills. Within a step the items take turns by year (newest year first, then by id), so the
 * next one usually comes from another year.
 */
internal fun <T> memoryLadder(
    items: List<T>,
    today: LocalDate,
    zone: ZoneId = ZoneId.systemDefault(),
    idOf: (T) -> Long,
    dateMillisOf: (T) -> Long,
    isVideoOf: (T) -> Boolean,
    recentLimit: Int = 24,
): MemoryLadder<T> {
    val buckets = Array(4) { ArrayList<Pair<T, LocalDate>>() }
    val stills = ArrayList<Pair<T, LocalDate>>()
    for (item in items) {
        if (isVideoOf(item)) continue
        val date = Instant.ofEpochMilli(dateMillisOf(item)).atZone(zone).toLocalDate()
        if (date.isAfter(today)) continue
        stills += item to date
        when {
            date.year < today.year && date.monthValue == today.monthValue && date.dayOfMonth == today.dayOfMonth ->
                buckets[0] += item to date
            date.year < today.year && anniversaryDistance(date, today) <= 3 -> buckets[1] += item to date
            date.year < today.year && date.monthValue == today.monthValue -> buckets[2] += item to date
            date.year == today.year && date.monthValue == today.monthValue -> buckets[3] += item to date
        }
    }
    val tiers = MemoryTier.entries
    for (i in 0 until 4) {
        if (buckets[i].isNotEmpty()) return MemoryLadder(tiers[i], alternateYears(buckets[i], idOf))
    }
    if (stills.isEmpty()) return MemoryLadder(MemoryTier.Recent, emptyList())
    val recent = stills.sortedByDescending { dateMillisOf(it.first) }.take(recentLimit).sortedBy { idOf(it.first) }
    return MemoryLadder(MemoryTier.Recent, recent.map { it.first })
}

/** Days between [date] and the nearest earlier-year anniversary of [today]. */
internal fun anniversaryDistance(date: LocalDate, today: LocalDate): Long {
    var best = Long.MAX_VALUE
    for (y in date.year - 1..date.year + 1) {
        if (y >= today.year) continue
        val anniversary = runCatching { today.withYear(y) }.getOrNull() ?: continue
        val d = kotlin.math.abs(date.toEpochDay() - anniversary.toEpochDay())
        if (d < best) best = d
    }
    return best
}

/** Round-robin over years (newest first); inside a year by id, so the order is stable. */
private fun <T> alternateYears(list: List<Pair<T, LocalDate>>, idOf: (T) -> Long): List<T> {
    val byYear = list.groupBy { it.second.year }.toSortedMap(compareByDescending { it })
        .values.map { group -> group.sortedBy { idOf(it.first) }.map { it.first } }
    val out = ArrayList<T>(list.size)
    var i = 0
    while (out.size < list.size) {
        for (g in byYear) if (i < g.size) out += g[i]
        i++
    }
    return out
}

// ------------------------------------------------------------------------------------------ shelf

/** What kind of book a shelf slot holds. */
internal enum class ShelfKind { Custom, Favorites, Year }

/** One book on the widget shelf, before its cover is resolved. */
internal data class ShelfEntry(val id: String, val kind: ShelfKind, val count: Int, val year: Int = 0)

/**
 * The widget's books in a stable order: the user's own books (in the app's order), then
 * favourites, then the year books, newest first. Books without a readable photo are left out.
 */
internal fun orderShelf(custom: List<Pair<String, Int>>, favorites: Int, years: List<Pair<Int, Int>>): List<ShelfEntry> {
    val out = ArrayList<ShelfEntry>()
    for ((id, count) in custom) if (count > 0) out += ShelfEntry(id, ShelfKind.Custom, count)
    if (favorites > 0) out += ShelfEntry("special:favorites", ShelfKind.Favorites, favorites)
    for ((year, count) in years.sortedByDescending { it.first }) if (count > 0) out += ShelfEntry("year:$year", ShelfKind.Year, count, year)
    return out
}

/** Number of pages of [slots] books for [total] books (at least 1). */
internal fun shelfPages(total: Int, slots: Int): Int = if (total <= 0 || slots <= 0) 1 else (total + slots - 1) / slots

/** Indexes of the books on [page] (wrapped into range). */
internal fun shelfPage(total: Int, slots: Int, page: Int): IntRange {
    if (total <= 0 || slots <= 0) return IntRange.EMPTY
    val p = page.mod(shelfPages(total, slots))
    return (p * slots) until minOf(total, p * slots + slots)
}

/** Covers stand this wide for their height at best (close to 3 : 4)… */
internal const val ShelfAspect = 0.75f

/** …and no narrower than this where the books need the width to stand tall. */
internal const val ShelfAspectMin = 0.70f

/** Room between books at best (dp)… */
internal const val ShelfGap = 12f

/** …at least (dp)… */
internal const val ShelfGapMin = 8f

/** …and at most, when there is room to spare (dp). */
internal const val ShelfGapMax = 14f

/** The narrowest tap column of the next book peeking in (dp). */
internal const val ShelfNextTap = 40f

/** Share of the next book's width that peeks in at the right edge at best: about a third, a fifth beside a single book. */
internal fun shelfPeek(slots: Int): Float = if (slots <= 1) 0.20f else 0.35f

/** The least of the next book that peeks in. */
internal const val ShelfPeekMin = 0.18f

/**
 * Height the books aim at, as a share of the widget's. They stand straight on the wallpaper (no
 * card around them), so all the room they leave is the room their shadow needs.
 */
internal const val ShelfHeight = 0.91f

/** Room the books' shadow needs above them (dp; the light falls from above, so little)… */
internal const val ShelfAbove = 4.5f

/** …below them (dp; the shadow falls down)… */
internal const val ShelfBelow = 10f

/** …and at the ends of the row (dp). */
internal const val ShelfSide = 8.5f

/** The tallest the books stand in an [h] dp high widget: [ShelfHeight] of it, leaving at least the shadow's room. */
internal fun shelfTarget(h: Float): Float = min(h * ShelfHeight, h - ShelfAbove - ShelfBelow).coerceAtLeast(0f)

/** How the books of a row stand: their height (dp), width for height, the room between them (dp), the share of the next book that shows. */
internal class ShelfFit(val bookH: Float, val aspect: Float, val gap: Float, val peek: Float) {
    val bookW: Float get() = bookH * aspect
}

/**
 * How [slots] books stand side by side in a [w]×[h] dp widget, with the next book peeking in at the
 * right edge or not: as tall as [shelfTarget], the covers, the room between them and the next
 * book's part giving way together (to [ShelfAspectMin], [ShelfGapMin], [ShelfPeekMin]) as far as
 * the width needs; if even that is not enough, lower.
 */
internal fun shelfFit(w: Float, h: Float, slots: Int, withNext: Boolean): ShelfFit {
    val k = slots.coerceAtLeast(1)
    val peek = shelfPeek(k)
    fun at(t: Float, bh: Float) = ShelfFit(
        bh,
        ShelfAspect + (ShelfAspectMin - ShelfAspect) * t,
        ShelfGap + (ShelfGapMin - ShelfGap) * t,
        peek + (ShelfPeekMin - peek) * t,
    )
    fun width(f: ShelfFit): Float {
        val bw = f.bookW
        return when {
            !withNext -> k * bw + (k - 1) * f.gap + 2 * ShelfSide
            // A single book stands in the middle, with room for the next one beside it.
            k == 1 -> bw * (1 + 2 * f.peek) + 2 * f.gap
            else -> ShelfSide + k * bw + k * f.gap + f.peek * bw
        }
    }
    val target = shelfTarget(h)
    for (i in 0..50) {
        val f = at(i / 50f, target)
        if (width(f) <= w) return f
    }
    var bh = target
    while (bh > 1f && width(at(1f, bh)) > w) bh -= 0.25f
    return at(1f, bh.coerceAtLeast(0f))
}

/**
 * The most books (one to four) that stand side by side at least [ShelfLeast] of the widget's
 * height and 75 dp wide (room for a title on the cover).
 */
internal fun shelfCapacity(w: Float, h: Float, withNext: Boolean): Int =
    (4 downTo 2).firstOrNull {
        val f = shelfFit(w, h, it, withNext)
        f.bookH >= h * ShelfLeast && f.bookW >= 75f
    } ?: 1

/**
 * Rather fewer, larger books than more books standing lower than this share of the height: with
 * no card around them, small books would only leave a band of bare wallpaper above and below.
 */
internal const val ShelfLeast = 0.75f

/**
 * Books on a page of a [w]×[h] dp shelf of [total] books: all of them if they fit without the next
 * one peeking in, else as many as fit beside it (the rest come on the next pages).
 */
internal fun shelfSlots(w: Float, h: Float, total: Int): Int {
    val all = shelfCapacity(w, h, withNext = false)
    return if (total <= all) all else shelfCapacity(w, h, withNext = true)
}

/**
 * Where the books of one page stand in a [w]×[h] dp widget, in one row: [n] books of a page of
 * [slots], all as large as a full page's (a short last page stands centred where the full page
 * stands); the books with their shadow's room ([ShelfAbove], [ShelfBelow]) in the middle of the
 * height; the row centred, or, with [withNext], ending at the next book, which the right edge cuts off.
 */
internal class ShelfRow(val w: Float, val h: Float, val n: Int, val slots: Int, val withNext: Boolean) {
    private val fit = shelfFit(w, h, slots, withNext)
    val bookH: Float = fit.bookH
    val bookW: Float = fit.bookW
    /** Share of the next book that shows. */
    val peek: Float = fit.peek
    val top: Float = ShelfAbove + ((h - bookH - ShelfAbove - ShelfBelow) / 2f).coerceAtLeast(0f)
    val bottom: Float get() = top + bookH
    /** Room between two books. */
    val gap: Float
    /** Left edge of each book. */
    val lefts: List<Float>
    /** Left edge of the next book (cut off by the right edge), or null. */
    val nextLeft: Float?

    init {
        val k = slots.coerceAtLeast(1)
        val count = n.coerceIn(0, k)
        // The room the full page's books take, and where they start.
        val start: Float
        val end: Float
        if (!withNext) {
            // Room to spare widens the gaps (up to the most), then the margins.
            val spare = (w - (k * bookW + (k - 1) * fit.gap + 2 * ShelfSide)).coerceAtLeast(0f)
            gap = if (k > 1) min(max(fit.gap, ShelfGapMax), fit.gap + spare / (k + 1)) else fit.gap
            nextLeft = null
            start = 0f
            end = w
        } else if (k == 1) {
            nextLeft = w - peek * bookW
            gap = nextLeft - (w + bookW) / 2f
            start = 0f
            end = w
        } else {
            val peekAt = w - peek * bookW
            val spare = (peekAt - (ShelfSide + k * bookW + k * fit.gap)).coerceAtLeast(0f)
            gap = min(max(fit.gap, ShelfGapMax), fit.gap + spare / (k + 2))
            nextLeft = peekAt
            end = peekAt - gap
            start = end - (k * bookW + (k - 1) * gap)
        }
        val group = count * bookW + (count - 1).coerceAtLeast(0) * gap
        val first = start + ((end - start) - group) / 2f
        lefts = List(count) { first + it * (bookW + gap) }
    }

    /**
     * Tap columns from left to right, in dp, the whole height: one per book, then the next
     * book's; each border halfway between two books (the next book's column at least
     * [ShelfNextTap] wide), so together they cover the whole width.
     */
    fun zones(): List<ClosedFloatingPointRange<Float>> {
        val out = ArrayList<ClosedFloatingPointRange<Float>>()
        val nextFrom = nextLeft?.let { min((lefts.lastOrNull()?.plus(bookW) ?: it) / 2f + it / 2f, w - ShelfNextTap) }
        var from = 0f
        for (i in lefts.indices) {
            val right = lefts[i] + bookW
            val to = lefts.getOrNull(i + 1)?.let { (right + it) / 2f } ?: nextFrom ?: w
            out += from..to
            from = to
        }
        if (nextFrom != null) out += from..w
        return out
    }
}
