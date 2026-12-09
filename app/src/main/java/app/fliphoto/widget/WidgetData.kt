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
 * thumbnails, cached while MediaStore's generation stays the same.
 */
internal object WidgetLibrary {
    private var indexKey: LibraryKey? = null
    private var index: PhotoRepository.DateIndex? = null
    private val months = LruCache<String, List<Photo>>(6)
    private val thumbs = object : LruCache<String, Bitmap>(12 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.allocationByteCount
    }
    private val loader = Executors.newFixedThreadPool(3) { r -> Thread(r, "fp-widget-thumbs").apply { priority = Thread.NORM_PRIORITY - 1 } }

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

    /** A MediaStore thumbnail at least [size], as a software bitmap; null if it cannot be read. */
    fun thumbnail(context: Context, uri: Uri, size: android.util.Size): Bitmap? {
        val k = "$uri|${size.width}x${size.height}"
        thumbs.get(k)?.let { return it }
        val bmp = runCatching { context.contentResolver.loadThumbnail(uri, size, null) }.getOrNull()
        val soft = softwareBitmap(bmp) ?: return null
        thumbs.put(k, soft)
        return soft
    }

    /** Loads many thumbnails three at a time; missing ones are left out. Waits at most [timeoutMs]. */
    fun thumbnails(context: Context, requests: Map<Long, Pair<Uri, android.util.Size>>, timeoutMs: Long = 4000L): Map<Long, Bitmap> {
        if (requests.isEmpty()) return emptyMap()
        val tasks = requests.map { (id, req) -> id to Callable { thumbnail(context, req.first, req.second) } }
        val futures = tasks.map { (id, task) -> id to loader.submit(task) }
        val out = HashMap<Long, Bitmap>()
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        for ((id, f) in futures) {
            val left = deadline - System.nanoTime()
            val bmp = runCatching { f.get(left.coerceAtLeast(1L), TimeUnit.NANOSECONDS) }.getOrNull()
            if (bmp != null) out[id] = bmp else f.cancel(false)
        }
        return out
    }

    /** Forgets everything (permission revoked: nothing read earlier may show again). */
    @Synchronized
    fun clear() {
        index = null
        indexKey = null
        months.evictAll()
        thumbs.evictAll()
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

/** Shelves and books per shelf for a widget of [widthDp]×[heightDp]. */
internal data class ShelfLayout(val rows: Int, val perRow: Int) {
    val slots: Int get() = rows * perRow
    /** A single book shown large (the 2×2 widget). */
    val single: Boolean get() = slots == 1
}

/**
 * Small widgets show one book; a second shelf appears from about 230 dp tall; books on a shelf
 * keep at least 80 dp (or half the shelf's height) each, two to four of them.
 */
internal fun shelfLayout(widthDp: Float, heightDp: Float): ShelfLayout {
    if (widthDp < 180f || heightDp < 70f) return ShelfLayout(1, 1)
    val rows = if (heightDp >= 230f) 2 else 1
    val rowH = heightDp / rows
    val perRow = ((widthDp - 54f) / maxOf(80f, rowH * 0.48f)).toInt().coerceIn(2, 4)
    return ShelfLayout(rows, perRow)
}
