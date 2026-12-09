package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.RectF
import android.net.Uri
import android.os.Build
import android.util.Log
import android.widget.RemoteViews
import androidx.annotation.RequiresApi
import app.fliphoto.R
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.Photo
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Whole-widget pictures (the base with its turning layer laid on top), drawn by the widgets' own
 * code: for the widget picker (the user's own photos on Android 15+, sample photos in the
 * packaged previews) and for the debug lab.
 */
internal object WidgetComposer {
    /** Picture size for [size] dp at [pixels] pixels at most. */
    private fun plan(context: Context, size: WidgetDp, pixels: Int): PxPlan {
        val density = context.resources.displayMetrics.density
        var w = size.width * density
        var h = size.height * density
        val area = w * h
        if (area > pixels) {
            val s = sqrt(pixels / area)
            w *= s
            h *= s
        }
        return PxPlan(w.roundToInt(), h.roundToInt(), w / size.width)
    }

    private val NoAccessKey = LibraryKey("", -1L, MediaAccess.None)

    private fun overlay(base: Bitmap, layer: Bitmap, at: RectF): Bitmap {
        Canvas(base).drawBitmap(layer, null, RectF(at.left * base.width, at.top * base.height, at.right * base.width, at.bottom * base.height), PhotoPaint)
        return base
    }

    private fun fakePhoto(id: Long, date: LocalDate): Photo = Photo(
        id = id,
        uri = Uri.EMPTY,
        dateMillis = date.atTime(10, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(),
        sizeBytes = 1L,
        width = 1600,
        height = 1200,
        name = "",
        bucket = "",
    )

    // ---------------------------------------------------------------------------- calendar

    /** The calendar book. [samples]: sample photos for [month] instead of the library. */
    fun calendar(context: Context, size: WidgetDp, dark: Boolean, pixels: Int, samples: List<Bitmap>? = null, month: YearMonth? = null, today: LocalDate? = null, noAccess: Boolean = false): Bitmap {
        val zone = ZoneId.systemDefault()
        val day = today ?: LocalDate.now(zone)
        val ym = month ?: YearMonth.from(day)
        val p = plan(context, size, pixels)
        val g = CalendarGeometry(p.w, p.h, p.dp)
        val kit = WidgetKit.get(context)
        val ink = WidgetInk(dark)
        val formats = LocalizedFormats(context)
        val model = if (samples != null) {
            val grid = CalendarGrid(ym.year, ym.monthValue)
            // Photos on most days up to "today", fewer on weekdays, like a real month.
            val pattern = intArrayOf(1, 2, 4, 5, 6, 8, 10, 11, 12, 13, 15, 17, 18, 19, 20, 21)
            val photos = pattern.filter { it <= grid.days && it <= day.dayOfMonth }
                .withIndex().associate { (i, d) -> d to samples[i % samples.size] as Bitmap? }
            CalendarModel(
                year = ym.year, month = ym.monthValue, today = day, photos = photos,
                spine = Cloth.of(BookSpineColor.MEADOW),
                monthName = formats.month(ym.monthValue), yearText = formats.digits(ym.year),
                numeral = formats.digits(ym.monthValue), weekdays = formats.weekdays,
                digits = { formats.digits(it) }, note = "", guidance = null,
                feature = if (g.tall) samples[samples.size / 2] else null,
            )
        } else {
            val key = if (noAccess) NoAccessKey else WidgetLibrary.key(context)
            val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
            val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, day, zone)
            CalendarRenderer.model(context, formats, settings, facts, key, g, ym, day, zone)
        }
        val spread = overlay(CalendarArt.base(kit, ink, g, model), CalendarArt.leftSheet(kit, ink, g, model), g.leftFraction)
        return overlay(spread, CalendarArt.sheet(kit, ink, g, model), g.sheetFraction)
    }

    // ---------------------------------------------------------------------------- memories

    private fun sampleMemories(samples: List<Bitmap>, today: LocalDate): List<Memory> =
        listOf(3, 5, 1, 2).mapIndexed { i, ago ->
            val date = today.minusYears(ago.toLong())
            // Sunset, plant, flowers, sea: a picture with a subject on top.
            val sample = listOf(5, 3, 8, 1)[i] % samples.size
            Memory(fakePhoto(i + 1L, date), samples[sample], MemoryTier.SameDay, ago, date.year)
        }

    private fun realMemories(context: Context, count: Int, size: android.util.Size, today: LocalDate): List<Memory> {
        val zone = ZoneId.systemDefault()
        val key = WidgetLibrary.key(context)
        val list = MemoryCandidates.of(context, key, today, zone)
        val start = chooseMemoryIndex(list.ids.size, today.toEpochDay(), 0, -1, sameDay = false, advance = false)
        return loadMemories(context, list, start, count, size, today, zone)
    }

    /** The small On This Day book. */
    fun smallBook(context: Context, size: WidgetDp, dark: Boolean, pixels: Int, samples: List<Bitmap>? = null, today: LocalDate? = null, noAccess: Boolean = false): Bitmap {
        val day = today ?: LocalDate.now()
        val p = plan(context, size, pixels)
        val g = SmallBookGeometry(p.w, p.h, p.dp)
        val kit = WidgetKit.get(context)
        val ink = WidgetInk(dark)
        val memory = when {
            samples != null -> sampleMemories(samples, day).first()
            noAccess -> null
            else -> realMemories(context, 1, thumbRequest(g.cover.width(), g.cover.height()), day).firstOrNull()
        }
        val access = if (samples != null) MediaAccess.Full else if (noAccess) MediaAccess.None else mediaAccess(context)
        return overlay(
            SmallBookRenderer.drawBase(kit, ink, g),
            SmallBookRenderer.drawCover(context, kit, ink, g, memory, access, canTurn = true),
            g.coverFraction,
        )
    }

    /** The On This Day album. */
    fun spread(context: Context, size: WidgetDp, dark: Boolean, pixels: Int, samples: List<Bitmap>? = null, today: LocalDate? = null, noAccess: Boolean = false): Bitmap {
        val day = today ?: LocalDate.now()
        val p = plan(context, size, pixels)
        val g = SpreadGeometry(p.w, p.h, p.dp)
        val kit = WidgetKit.get(context)
        val ink = WidgetInk(dark)
        val req = thumbRequest(g.print.width(), g.print.height())
        val shown = when {
            samples != null -> sampleMemories(samples, day).take(3)
            noAccess -> emptyList()
            else -> realMemories(context, 3, req, day)
        }
        val cover = if (samples != null) samples.getOrNull(9) ?: shown.firstOrNull()?.thumb else shown.firstOrNull()?.thumb
        val access = if (samples != null) MediaAccess.Full else if (noAccess) MediaAccess.None else mediaAccess(context)
        return overlay(
            SpreadRenderer.drawBase(context, kit, ink, g, shown, cover, access),
            SpreadRenderer.drawPrint(context, kit, ink, g, shown.firstOrNull(), canTurn = true),
            g.printFraction,
        )
    }

    // ---------------------------------------------------------------------------- shelf

    /** The bookshelf. */
    fun shelf(context: Context, size: WidgetDp, dark: Boolean, pixels: Int, samples: List<Bitmap>? = null, today: LocalDate? = null, noAccess: Boolean = false): Bitmap {
        val day = today ?: LocalDate.now()
        val zone = ZoneId.systemDefault()
        val p = plan(context, size, pixels)
        var layout = shelfLayout(size.width, size.height)
        val kit = WidgetKit.get(context)
        val ink = WidgetInk(dark)
        val formats = LocalizedFormats(context)
        val books: List<ShelfBook>
        val pages: Int
        val access: MediaAccess
        if (samples != null) {
            val y = day.year
            val sample = listOf(
                ShelfBook(ShelfEntry("special:favorites", ShelfKind.Favorites, 86), context.getString(R.string.favorites), false, Cloth.of(BookSpineColor.ROSE), samples[8 % samples.size], 86),
                ShelfBook(ShelfEntry("year:$y", ShelfKind.Year, 412, y), formats.digits(y), true, Cloth.of(BookSpineColor.MEADOW), samples[1 % samples.size], 412),
                ShelfBook(ShelfEntry("year:${y - 1}", ShelfKind.Year, 1280, y - 1), formats.digits(y - 1), true, Cloth.of(BookSpineColor.VERMILION), samples[2 % samples.size], 1280),
                ShelfBook(ShelfEntry("year:${y - 2}", ShelfKind.Year, 960, y - 2), formats.digits(y - 2), true, Cloth.of(BookSpineColor.SAFFRON), samples[3 % samples.size], 960),
                ShelfBook(ShelfEntry("year:${y - 3}", ShelfKind.Year, 640, y - 3), formats.digits(y - 3), true, Cloth.of(BookSpineColor.COBALT), samples[4 % samples.size], 640),
                ShelfBook(ShelfEntry("year:${y - 4}", ShelfKind.Year, 300, y - 4), formats.digits(y - 4), true, Cloth.of(BookSpineColor.IRIS), samples[5 % samples.size], 300),
            )
            // The single-book picture shows a year book.
            books = if (layout.single) listOf(sample[1]) else sample.take(layout.slots)
            pages = if (layout.single) 1 else 2
            access = MediaAccess.Full
        } else {
            val key = if (noAccess) NoAccessKey else WidgetLibrary.key(context)
            access = key.access
            val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
            val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, day, zone)
            val entries = facts?.let { f -> orderShelf(f.custom.map { it.record.id to it.ids.size }, f.favorites.size, f.years) }.orEmpty()
            if (layout.rows > 1 && entries.size <= layout.perRow) layout = ShelfLayout(1, layout.perRow)
            pages = shelfPages(entries.size, layout.slots)
            val g0 = ShelfGeometry(p.w, p.h, p.dp, layout, withNext = pages > 1)
            books = if (facts == null) emptyList() else ShelfRenderer.resolve(context, key, settings, facts, entries, shelfPage(entries.size, layout.slots, 0), g0, zone)
        }
        val g = ShelfGeometry(p.w, p.h, p.dp, layout, withNext = pages > 1)
        return overlay(ShelfRenderer.drawBase(kit, ink, g, pages), ShelfRenderer.drawBooks(context, kit, ink, g, books, access), RectF(0f, 0f, 1f, 1f))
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

    private class Kind(val provider: Class<*>, val size: WidgetDp, val draw: (Context, WidgetDp, Boolean) -> Bitmap)

    private val kinds = listOf(
        Kind(CalendarBookWidget::class.java, WidgetDp(340f, 170f)) { c, s, d -> WidgetComposer.calendar(c, s, d, 150_000) },
        Kind(MemoriesSpreadWidget::class.java, WidgetDp(340f, 170f)) { c, s, d -> WidgetComposer.spread(c, s, d, 150_000) },
        Kind(MemoriesWidget::class.java, WidgetDp(170f, 170f)) { c, s, d -> WidgetComposer.smallBook(c, s, d, 90_000) },
        Kind(BookshelfWidget::class.java, WidgetDp(340f, 170f)) { c, s, d -> WidgetComposer.shelf(c, s, d, 150_000) },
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
            val views = RemoteViews(context.packageName, R.layout.widget_generated_preview)
            views.setImageViewBitmap(R.id.gp_day, k.draw(context, k.size, false))
            views.setImageViewBitmap(R.id.gp_night, k.draw(context, k.size, true))
            val ok = manager.setWidgetPreview(ComponentName(context, k.provider), AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN, views)
            if (ok) sent++ else Log.i(Tag, "preview of ${k.provider.simpleName} not taken (rate limit)")
        }
        Log.i(Tag, "sent $sent widget previews")
        if (sent == kinds.size) prefs.edit().putString(Sig, sig).putLong(At, now).putString(Day, day).apply()
    }
}
