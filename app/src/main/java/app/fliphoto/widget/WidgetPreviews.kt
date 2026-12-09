package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.util.Log
import android.widget.RemoteViews
import androidx.annotation.RequiresApi
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Whole-widget pictures drawn by the widgets' own code: for the widget picker (the user's own
 * photos on Android 15+, sample photos in the packaged previews) and for the debug lab.
 */
internal object WidgetComposer {
    /** Picture size for [size] dp: at [density] px a dp, or fitted into [pixels] pixels. */
    fun plan(context: Context, size: WidgetDp, pixels: Int = 0, density: Float = context.resources.displayMetrics.density): PxPlan {
        var w = size.width * density
        var h = size.height * density
        val area = w * h
        if (pixels > 0 && area > pixels) {
            val s = sqrt(pixels / area)
            w *= s
            h *= s
        }
        return PxPlan(w.roundToInt(), h.roundToInt(), w / size.width)
    }

    private val NoAccessKey = LibraryKey("", -1L, MediaAccess.None)

    private fun fakePhoto(id: Long, date: LocalDate): Photo = Photo(
        id = id,
        uri = Uri.EMPTY,
        dateMillis = date.atTime(10, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
        sizeBytes = 1L,
        width = 1536,
        height = 1024,
        name = "",
        bucket = "",
    )

    /** Sample pictures by name (see the debug assets), falling back to any. */
    class Samples(private val byName: Map<String, Bitmap>) {
        private val all = byName.toSortedMap().values.toList()
        fun get(name: String, fallback: Int = 0): Bitmap = byName[name] ?: all[fallback.mod(all.size)]
        fun at(i: Int): Bitmap = all[i.mod(all.size)]
        val size: Int get() = all.size
    }

    // ---------------------------------------------------------------------------- calendar

    /**
     * The calendar page. [samples]: sample photos for [month] instead of the library, on most days
     * up to [today], or on [days] days spread over the month.
     */
    fun calendar(context: Context, plan: PxPlan, dark: Boolean, samples: Samples? = null, month: YearMonth? = null, today: LocalDate? = null, noAccess: Boolean = false, days: Int? = null): Bitmap {
        val zone = ZoneId.systemDefault()
        val day = today ?: LocalDate.now(zone)
        val ym = month ?: YearMonth.from(day)
        val kit = WidgetKit.get(context)
        val g = CalendarArt.geometry(kit, plan.w, plan.h, plan.dp, context.getString(R.string.widget_back_short))
        val formats = LocalizedFormats(context)
        val model = if (samples != null) {
            val grid = CalendarGrid(ym.year, ym.monthValue)
            // Photos on most days up to "today", a few days without, like a real month.
            val skip = setOf(3, 9, 16, 23, 29)
            val last = when {
                ym < YearMonth.from(day) -> grid.days
                ym == YearMonth.from(day) -> day.dayOfMonth
                else -> 0
            }
            val cellW = kotlin.math.ceil(g.colW).toInt().coerceAtLeast(1)
            val cellH = kotlin.math.ceil(g.rowH(grid.rows)).toInt().coerceAtLeast(1)
            val photoDays = if (days != null) {
                (0 until days).map { 3 + it * (grid.days - 6) / days.coerceAtLeast(1) }.distinct()
            } else (1..last).filter { it !in skip }
            val photos = photoDays.withIndex().associate { (i, d) -> d to scaleCover(samples.at(i), cellW, cellH) as Bitmap? }
            val sample = CalendarModel(
                year = ym.year, month = ym.monthValue, today = day, photos = photos,
                monthName = formats.month(ym.monthValue), yearText = formats.digits(ym.year),
                numeral = formats.digits(ym.monthValue), weekdays = formats.weekdays,
                digits = { formats.digits(it) }, note = "", guidance = null,
                backLabel = if (ym != YearMonth.from(day)) context.getString(R.string.widget_back_short) else null,
                daysLabel = context.resources.getQuantityString(R.plurals.widget_photo_days, photos.size),
                emptyLabel = context.getString(R.string.widget_no_photos_month),
                monthNames = (1..12).map { formats.month(it) },
            )
            // The cover: the first landscape sample among the month's.
            val spot = CalendarArt.spots(kit, g, sample, withCover = true).cover
            if (spot != null && photos.isNotEmpty()) {
                val pick = (0 until photos.size).firstOrNull { samples.at(it).width >= samples.at(it).height } ?: 0
                sample.withCover(scaleCover(samples.at(pick), kotlin.math.ceil(spot.width()).toInt(), kotlin.math.ceil(spot.height()).toInt()))
            } else sample
        } else {
            val key = if (noAccess) NoAccessKey else WidgetLibrary.key(context)
            val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
            CalendarRenderer.model(context, formats, settings, key, g, ym, day, zone)
        }
        return CalendarArt.page(kit, WidgetInk(dark), g, model)
    }

    // ---------------------------------------------------------------------------- memories

    private fun sampleMemories(samples: Samples, names: List<String>, today: LocalDate, box: (Int) -> Pair<Int, Int>): List<Memory> =
        names.mapIndexed { i, name ->
            val ago = listOf(5, 3, 7, 2)[i % 4]
            val date = today.minusYears(ago.toLong())
            val (w, h) = box(i)
            Memory(fakePhoto(i + 1L, date), scaleCover(samples.get(name, i), w, h), MemoryTier.SameDay, ago, date.year)
        }

    private fun realMemories(context: Context, renderer: MemoryRenderer, plan: PxPlan, wide: Boolean, today: LocalDate): List<Memory> {
        val zone = ZoneId.systemDefault()
        val key = WidgetLibrary.key(context)
        val list = MemoryCandidates.of(context, key, today, zone)
        val ids = if (wide) list.wideIds else list.ids
        val start = chooseMemoryIndex(ids.size, today.toEpochDay(), 0, -1, sameDay = false, advance = false)
        val count = minOf(ids.size, if (wide) 4 else 3)
        return loadMemories(context, ids, list.tier, start, count, today, zone, renderer.boxes(plan, count))
    }

    /** "On This Day", square. */
    fun smallMemory(context: Context, plan: PxPlan, samples: Samples? = null, today: LocalDate? = null, noAccess: Boolean = false, count: Int = 3): Bitmap {
        val day = today ?: LocalDate.now()
        val memories = when {
            samples != null -> sampleMemories(samples, listOf("photo_02", "photo_06", "photo_14").take(count), day, SmallMemoryRenderer.boxes(plan, count))
            noAccess -> emptyList()
            else -> realMemories(context, SmallMemoryRenderer, plan, false, day)
        }
        val access = if (samples != null) MediaAccess.Full else if (noAccess) MediaAccess.None else mediaAccess(context)
        return SmallMemoryRenderer.compose(context, WidgetKit.get(context), plan, memories, access, day)
    }

    /** "On This Day", wide. */
    fun wideMemory(context: Context, plan: PxPlan, samples: Samples? = null, today: LocalDate? = null, noAccess: Boolean = false, count: Int = 4): Bitmap {
        val day = today ?: LocalDate.now()
        val memories = when {
            samples != null -> sampleMemories(samples, listOf("photo_11", "photo_03", "photo_10", "photo_13").take(count), day, SpreadRenderer.boxes(plan, count))
            noAccess -> emptyList()
            else -> realMemories(context, SpreadRenderer, plan, true, day)
        }
        val access = if (samples != null) MediaAccess.Full else if (noAccess) MediaAccess.None else mediaAccess(context)
        return SpreadRenderer.compose(context, WidgetKit.get(context), plan, memories, access, day)
    }

    // ---------------------------------------------------------------------------- shelf

    /** The bookshelf, its first page (transparent around the books). [samples]: [count] sample books instead of the library. */
    fun shelf(context: Context, plan: PxPlan, samples: Samples? = null, today: LocalDate? = null, noAccess: Boolean = false, count: Int = 6): Bitmap {
        val day = today ?: LocalDate.now()
        val zone = ZoneId.systemDefault()
        val kit = WidgetKit.get(context)
        val w = plan.w / plan.dp
        val h = plan.h / plan.dp
        if (samples != null) {
            val pics = listOf("photo_03", "photo_02", "photo_04", "photo_05", "photo_07", "photo_08").map { samples.get(it) }
            val slots = shelfSlots(w, h, count)
            val withNext = shelfPages(count, slots) > 1
            val range = shelfPage(count, slots, 0)
            val row = ShelfRow(w, h, range.count(), slots, withNext)
            val cw = kotlin.math.ceil(row.bookW * plan.dp).toInt().coerceAtLeast(1)
            val ch = kotlin.math.ceil(row.bookH * plan.dp).toInt().coerceAtLeast(1)
            val all = ShelfRenderer.sampleBooks(context, day.year, count) { k -> scaleCover(pics[k % pics.size], cw, ch) }
            val next = if (withNext) all[(range.last + 1).mod(all.size)] else null
            return ShelfRenderer.draw(context, kit, plan, row, range.map { all[it] }, next, MediaAccess.Full)
        }
        val key = if (noAccess) NoAccessKey else WidgetLibrary.key(context)
        val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
        val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, day, zone)
        val entries = facts?.let { f -> orderShelf(f.custom.map { it.record.id to it.ids.size }, f.favorites.size, f.years) }.orEmpty()
        val slots = shelfSlots(w, h, entries.size)
        val withNext = shelfPages(entries.size, slots) > 1
        val range = shelfPage(entries.size, slots, 0)
        val row = ShelfRow(w, h, range.count(), slots, withNext)
        val books = if (facts == null) emptyList() else ShelfRenderer.resolve(context, key, settings, facts, entries, range.toList(), plan, row, zone)
        val next = if (facts == null || !withNext) null else ShelfRenderer.resolve(context, key, settings, facts, entries, listOf((range.last + 1).mod(entries.size)), plan, row, zone).firstOrNull()
        return ShelfRenderer.draw(context, kit, plan, row, books, next, key.access)
    }
}

/**
 * Android 15+ widget picker previews with the user's own books and photos: sent when what they
 * show changes (a new day, new book settings, photo access granted), at most every two hours
 * (the system limits how often an app may send them), and taken back when photo access is gone.
 */
internal object WidgetPreviews {
    private const val Tag = "FpWidget"
    private const val Sig = "preview_sig"
    private const val At = "preview_at"
    private const val Day = "preview_day"
    private const val MinGapMs = 2L * 60 * 60 * 1000

    /** A widget kind's preview, as views to send. */
    private class Kind(val provider: Class<*>, val views: (Context) -> RemoteViews)

    /** A preview on the photo widgets' backdrop: a light picture and a dark one (null when it looks the same). */
    private fun framed(context: Context, day: Bitmap, night: Bitmap?) =
        RemoteViews(context.packageName, R.layout.widget_generated_preview).apply {
            setImageViewBitmap(R.id.gp_day, day)
            setImageViewBitmap(R.id.gp_night, night ?: day)
        }

    private val Wide = WidgetDp(340f, 170f)
    private val Square = WidgetDp(170f, 170f)

    private val kinds = listOf(
        Kind(CalendarBookWidget::class.java) { c ->
            val p = WidgetComposer.plan(c, Wide, 420_000)
            framed(c, WidgetComposer.calendar(c, p, false), WidgetComposer.calendar(c, p, true))
        },
        Kind(MemoriesSpreadWidget::class.java) { c -> framed(c, WidgetComposer.wideMemory(c, WidgetComposer.plan(c, Wide, 420_000)), null) },
        Kind(MemoriesWidget::class.java) { c -> framed(c, WidgetComposer.smallMemory(c, WidgetComposer.plan(c, Square, 220_000)), null) },
        // The shelf has no backdrop: its own transparent preview layout, one picture for both themes.
        Kind(BookshelfWidget::class.java) { c ->
            RemoteViews(c.packageName, R.layout.widget_shelf_preview).apply {
                setImageViewBitmap(R.id.sp_picture, WidgetComposer.shelf(c, WidgetComposer.plan(c, Wide, 420_000)))
            }
        },
    )

    fun refreshIfChanged(context: Context) {
        if (Build.VERSION.SDK_INT < 35) return
        runCatching { refresh35(context) }.onFailure { Log.w(Tag, "widget previews not sent", it) }
    }

    @RequiresApi(35)
    private fun refresh35(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val last = prefs.getString(Sig, null)
        val access = mediaAccess(context)
        if (access == MediaAccess.None) {
            if (last != null && last != "none") {
                for (k in kinds) manager.removeWidgetPreview(ComponentName(context, k.provider), AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN)
                prefs.edit().putString(Sig, "none").apply()
            }
            return
        }
        val settings = WidgetSettings.read(context)
        val sig = listOf(
            LocalDate.now(), access, context.resources.configuration.locales,
            settings.covers, settings.customBooks, settings.favorites.size, settings.dayCovers.size,
        ).joinToString("|") { it.hashCode().toString() }
        if (sig == last) return
        val now = System.currentTimeMillis()
        // Within the gap only a new day (the calendar's today, the memories) is worth a new preview.
        val day = LocalDate.now().toString()
        val newDay = prefs.getString(Day, null) != day
        if (!newDay && last != null && last != "none" && now - prefs.getLong(At, 0L) in 0 until MinGapMs) return
        var sent = 0
        for (k in kinds) {
            val ok = manager.setWidgetPreview(ComponentName(context, k.provider), AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN, k.views(context))
            if (ok) sent++ else Log.i(Tag, "preview of ${k.provider.simpleName} not taken (rate limit)")
        }
        Log.i(Tag, "sent $sent widget previews")
        if (sent == kinds.size) prefs.edit().putString(Sig, sig).putLong(At, now).putString(Day, day).apply()
    }
}
