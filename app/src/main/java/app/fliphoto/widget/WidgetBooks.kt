package app.fliphoto.widget

import android.content.Context
import android.graphics.Bitmap
import app.fliphoto.R
import app.fliphoto.data.CustomBookRecord
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlin.math.ceil
import kotlin.math.roundToInt

/** Pixel size of a widget's bitmaps and how many pixels make one dp in them. */
internal class PxPlan(val w: Int, val h: Int, val dp: Float)

/**
 * Bitmap size for a widget of [size] dp: the screen's density, times [scale] (0.7 on a retry),
 * fitted into the per-bitmap budget for [bitmaps] full-size bitmaps in one update.
 */
internal fun pxPlan(context: Context, size: WidgetDp, bitmaps: Float, scale: Float): PxPlan {
    val density = context.resources.displayMetrics.density.coerceAtLeast(1f)
    val budget = budgetPerBitmap(WidgetSizes.screenPixels(context), ceil(bitmaps).toInt())
    val (w, h) = fitPixelBudget((size.width * density * scale).roundToInt(), (size.height * density * scale).roundToInt(), budget)
    return PxPlan(w, h, w / size.width.coerceAtLeast(1f))
}

/** A custom book with the photos of it that are still in the library, in the book's order. */
internal class ResolvedCustom(val record: CustomBookRecord, val ids: List<Long>)

/**
 * What the shelf of the app holds, worked out from the date index alone: year books with their
 * counts (newest first), the user's books that still have photos, the favourites still there and
 * whether an "On This Day" book exists today. Gives the shelf positions the app uses for its
 * default spine colours.
 */
internal class LibraryFacts(
    val years: List<Pair<Int, Int>>,
    val custom: List<ResolvedCustom>,
    val favorites: List<Long>,
    val hasOnThisDay: Boolean,
    /** Photo id → date, for the books' cover rules. */
    val dateOf: Map<Long, Long>,
) {
    private val otd = if (hasOnThisDay) 1 else 0

    fun shelfIndexOfYear(year: Int): Int {
        val rank = years.indexOfFirst { it.first == year }
        return custom.size + otd + (if (rank >= 0) rank else 0)
    }

    fun shelfIndexOfCustom(id: String): Int = custom.indexOfFirst { it.record.id == id }.coerceAtLeast(0)

    val shelfIndexOfFavorites: Int get() = custom.size + otd + years.size

    fun yearOfPhoto(id: Long, zone: ZoneId): Int? = dateOf[id]?.let { Instant.ofEpochMilli(it).atZone(zone).year }

    companion object {
        private var memo: Triple<Any, String, LibraryFacts>? = null

        @Synchronized
        fun of(index: PhotoRepository.DateIndex, settings: WidgetSettings, today: LocalDate, zone: ZoneId): LibraryFacts {
            val stamp = "${today.toEpochDay()}|${settings.customBooks.hashCode()}|${settings.favorites.hashCode()}"
            memo?.let { (i, s, f) -> if (i === index && s == stamp) return f }
            val byYear = HashMap<Int, Int>()
            val dates = HashMap<Long, Long>(index.size * 2)
            var otd = false
            for (k in 0 until index.size) {
                val date = Instant.ofEpochMilli(index.dates[k]).atZone(zone).toLocalDate()
                byYear[date.year] = (byYear[date.year] ?: 0) + 1
                dates[index.ids[k]] = index.dates[k]
                if (!otd && date.year < today.year && date.monthValue == today.monthValue && date.dayOfMonth == today.dayOfMonth) otd = true
            }
            val custom = settings.customBooks.mapNotNull { rec ->
                val ids = rec.photoIds.filter { it in dates }
                if (ids.isEmpty()) null else ResolvedCustom(rec, ids)
            }
            val favorites = settings.favorites.filter { it in dates }
            val facts = LibraryFacts(
                years = byYear.entries.sortedByDescending { it.key }.map { it.key to it.value },
                custom = custom,
                favorites = favorites,
                hasOnThisDay = otd,
                dateOf = dates,
            )
            memo = Triple(index, stamp, facts)
            return facts
        }
    }
}

/** The cover photo the app shows for a book: the user's pick if it is in the book, else its best photo. */
internal fun coverOf(photos: List<Photo>, customPhotoId: Long?): Photo? {
    if (photos.isEmpty()) return null
    return customPhotoId?.let { id -> photos.firstOrNull { it.id == id } } ?: PhotoRepository.pickBestCover(photos)
}

/**
 * Cover photo of the year book [year] by the app's rule (its newest photo of at least 1000 px that
 * is not a screenshot, …), reading the year a month at a time from December back.
 */
internal fun yearCover(context: Context, key: LibraryKey, year: Int, customPhotoId: Long?, zone: ZoneId): Photo? {
    if (customPhotoId != null) {
        PhotoRepository.loadByIds(context, listOf(customPhotoId)).firstOrNull()?.let { p ->
            if (Instant.ofEpochMilli(p.dateMillis).atZone(zone).year == year) return p
        }
    }
    var firstPlain: Photo? = null
    var first: Photo? = null
    for (m in 12 downTo 1) {
        val list = WidgetLibrary.month(context, YearMonth.of(year, m), key).asReversed()
        for (p in list) {
            if (first == null) first = p
            if (!p.isScreenshot) {
                if (firstPlain == null) firstPlain = p
                if (p.width >= 1000 && p.height >= 1000) return p
            }
        }
    }
    return firstPlain ?: first
}

/** Thickness of a book's page block by its photo count, as in the app. */
internal fun thicknessOf(count: Int): Float = ((count.coerceIn(6, 300) - 6) / 294f).coerceIn(0.22f, 1f)

// ------------------------------------------------------------------------------------------ memories

/** Today's memories (ids, in turn order) and which step of the ladder they came from. */
internal class MemoryList(val tier: MemoryTier, val ids: List<Long>)

internal object MemoryCandidates {
    private const val Stamp = "mem_stamp"
    private const val Ids = "mem_ids"
    private const val Tier = "mem_tier"

    /**
     * Today's memories. Kept in the widget preferences for the same library state and day (see
     * [cacheValid]), so a tap on the flip mark does not scan the library again.
     */
    fun of(context: Context, key: LibraryKey, today: LocalDate, zone: ZoneId): MemoryList {
        if (key.access == MediaAccess.None) return MemoryList(MemoryTier.Recent, emptyList())
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val day = today.toEpochDay()
        if (cacheValid(prefs.getString(Stamp, null), key, day)) {
            val tier = runCatching { MemoryTier.valueOf(prefs.getString(Tier, null).orEmpty()) }.getOrNull()
            val ids = prefs.getString(Ids, null)?.split(',')?.mapNotNull { it.toLongOrNull() }
            if (tier != null && ids != null) return MemoryList(tier, ids)
        }
        val index = WidgetLibrary.dateIndex(context, key)
        val ladder = memoryLadder(
            items = (0 until index.size).toList(),
            today = today,
            zone = zone,
            idOf = { index.ids[it] },
            dateMillisOf = { index.dates[it] },
            isVideoOf = { index.videos[it] },
        )
        var ids = ladder.items.map { index.ids[it] }.take(240)
        // Screenshots make poor memories: leave them out unless there is nothing else.
        val rows = PhotoRepository.loadByIds(context, ids).associateBy { it.id }
        val clean = ids.filter { rows[it]?.isScreenshot == false }
        if (clean.isNotEmpty()) ids = clean
        val list = MemoryList(ladder.tier, ids)
        prefs.edit()
            .putString(Stamp, cacheStamp(key, day))
            .putString(Tier, ladder.tier.name)
            .putString(Ids, ids.joinToString(","))
            .apply()
        return list
    }

    fun forget(context: Context) {
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove(Stamp).remove(Ids).remove(Tier).apply()
    }
}

/** A memory to show: the photo, its thumbnail and the words that go with it. */
internal class Memory(
    val photo: Photo,
    val thumb: Bitmap,
    val tier: MemoryTier,
    val yearsAgo: Int,
    val year: Int,
)

/**
 * Up to [count] memories from [list] starting at [start], skipping rows that are gone or whose
 * thumbnail cannot be read. [size] is the thumbnail to ask for.
 */
internal fun loadMemories(
    context: Context,
    list: MemoryList,
    start: Int,
    count: Int,
    size: android.util.Size,
    today: LocalDate,
    zone: ZoneId,
): List<Memory> {
    if (list.ids.isEmpty() || start < 0) return emptyList()
    val n = list.ids.size
    val wanted = ArrayList<Long>()
    for (k in 0 until minOf(n, count + 6)) wanted += list.ids[(start + k) % n]
    val rows = PhotoRepository.loadByIds(context, wanted).associateBy { it.id }
    val out = ArrayList<Memory>()
    for (id in wanted) {
        if (out.size >= count) break
        val photo = rows[id] ?: continue
        if (out.any { it.photo.id == id }) continue
        val thumb = WidgetLibrary.thumbnail(context, photo.uri, size) ?: continue
        val year = Instant.ofEpochMilli(photo.dateMillis).atZone(zone).year
        out += Memory(photo, thumb, list.tier, (today.year - year).coerceAtLeast(0), year)
    }
    return out
}

/** "3 years ago today", "3 years ago this week", "This month so far", … */
internal fun memoryLine(context: Context, m: Memory, short: Boolean): String {
    val res = context.resources
    val years = m.yearsAgo.coerceAtLeast(1)
    return when (m.tier) {
        MemoryTier.SameDay -> if (short) res.getQuantityString(R.plurals.widget_memories_years_short, years, years)
        else res.getQuantityString(R.plurals.widget_memories_years, years, years)
        MemoryTier.SameWeek -> if (short) res.getQuantityString(R.plurals.widget_memories_years_short, years, years)
        else res.getQuantityString(R.plurals.widget_memories_years_week, years, years)
        MemoryTier.SameMonth -> if (short) res.getQuantityString(R.plurals.widget_memories_years_short, years, years)
        else res.getQuantityString(R.plurals.widget_memories_years_month, years, years)
        MemoryTier.ThisMonth -> context.getString(R.string.widget_tier_this_month)
        MemoryTier.Recent -> context.getString(R.string.widget_tier_recent)
    }
}

/** Where a tap on a memory goes: the On This Day book at its month, or its year book at its month. */
internal fun memoryIntent(context: Context, widgetId: Int, slot: Int, m: Memory, today: LocalDate, zone: ZoneId): android.app.PendingIntent {
    return when (m.tier) {
        MemoryTier.SameDay, MemoryTier.ThisMonth -> openMemoryIntent(context, widgetId, slot, today, m.tier == MemoryTier.ThisMonth, m.photo.id)
        else -> {
            val month = Instant.ofEpochMilli(m.photo.dateMillis).atZone(zone).monthValue
            openBookIntent(context, widgetId, slot, "year:${m.year}", month)
        }
    }
}
