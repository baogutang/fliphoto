package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.widget.RemoteViews
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.stage.LocalizedFormats
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

/**
 * The photo calendar (4×2, up to 4×4): one full page of warm paper, the month in a column on the
 * left (its number, name and, where there is room, the month's cover photo) and the days on the
 * right, a photo filling every day that has one and only the date on the others. The turned-up
 * corner turns to the next month, the arrow under the name to the previous one, the month's
 * number or the "this month" link back to this month; the rest of the page opens the month in its
 * year book.
 */
class CalendarBookWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(CalendarRenderer.ActionPrev, CalendarRenderer.ActionNext, CalendarRenderer.ActionToday)
}

/** Month shown after [action] on a widget showing [shown] (this month is [now]). */
internal fun calendarTarget(shown: YearMonth, now: YearMonth, action: String?): YearMonth {
    val next = when (action) {
        CalendarRenderer.ActionPrev -> shown.minusMonths(1)
        CalendarRenderer.ActionNext -> shown.plusMonths(1)
        CalendarRenderer.ActionToday -> now
        else -> shown
    }
    return if (next.year in 1900..9999) next else shown
}

/** One photo per day by the app's rule: the day cover the user chose, else the first that is not a screenshot, else the first. */
internal fun dayCovers(photos: List<Photo>, year: Int, month: Int, zone: ZoneId, chosen: (Int) -> Long?): Map<Int, Photo> {
    val byDay = LinkedHashMap<Int, MutableList<Photo>>()
    for (p in photos) {
        val d = Instant.ofEpochMilli(p.dateMillis).atZone(zone).toLocalDate()
        if (d.year != year || d.monthValue != month) continue
        byDay.getOrPut(d.dayOfMonth) { ArrayList() } += p
    }
    val out = HashMap<Int, Photo>()
    for ((day, list) in byDay) {
        val pick = chosen(day)
        out[day] = list.firstOrNull { it.id == pick } ?: list.firstOrNull { !it.isScreenshot } ?: list.first()
    }
    return out
}

/** A day's photo as a candidate for the month's cover: its day, size, whether it is a screenshot, and whether the user picked it (day cover or favourite). */
internal class CoverChoice(val day: Int, val width: Int, val height: Int, val screenshot: Boolean, val picked: Boolean) {
    /** Landscape or near square (at least 0.9 as wide as high); unknown sizes count as not. */
    val wide: Boolean get() = width > 0 && height > 0 && width >= height * 0.9f
}

/**
 * The day whose photo stands for the month in the calendar's column: screenshots last; then
 * landscape and near-square photos before portrait ones (the column's photo is wide or square in
 * most sizes); then photos the user picked (a chosen day cover or a favourite); then the earliest
 * day. Null when there are none.
 */
internal fun monthCoverDay(choices: Collection<CoverChoice>): Int? =
    choices.minWithOrNull(
        compareBy<CoverChoice> { it.screenshot }
            .thenBy { !it.wide }
            .thenBy { !it.picked }
            .thenBy { it.day },
    )?.day

internal object CalendarRenderer : WidgetRenderer {
    const val ActionPrev = "app.fliphoto.widget.CAL_PREV"
    const val ActionNext = "app.fliphoto.widget.CAL_NEXT"
    const val ActionToday = "app.fliphoto.widget.CAL_TODAY"

    /**
     * The page turns as a whole about its left edge. A month forward: the old page folds away to
     * the left over the new one (deck 0). A month back: the new page unfolds from the left edge
     * over the old one (deck 1).
     */
    private val decks = arrayOf(
        Deck(R.id.cal_flip_next, arrayOf(Slot(R.id.cal_n0_day, R.id.cal_n0_night), Slot(R.id.cal_n1_day, R.id.cal_n1_night)), leavingMoves = true),
        Deck(R.id.cal_flip_prev, arrayOf(Slot(R.id.cal_p0_day, R.id.cal_p0_night), Slot(R.id.cal_p1_day, R.id.cal_p1_night)), leavingMoves = false),
    )

    private val TapToday = TapZone(R.id.cal_zone_today, R.id.cal_cols_today, R.id.cal_col_today, R.id.cal_rows_today, R.id.cal_click_today)
    private val TapBack = TapZone(R.id.cal_zone_back, R.id.cal_cols_back, R.id.cal_col_back, R.id.cal_rows_back, R.id.cal_click_back)
    private val TapPrev = TapZone(R.id.cal_zone_prev, R.id.cal_cols_prev, R.id.cal_col_prev, R.id.cal_rows_prev, R.id.cal_click_prev)
    private val TapNext = TapZone(R.id.cal_zone_next, R.id.cal_cols_next, R.id.cal_col_next, R.id.cal_rows_next, R.id.cal_click_next)

    /** The page sent last to each widget (key: month, size, data). */
    private val lastPage = HashMap<Int, Pair<String, Page>>()

    private fun page(kit: WidgetKit, g: CalendarGeometry, m: CalendarModel) =
        Page(CalendarArt.page(kit, WidgetInk(false), g, m), CalendarArt.page(kit, WidgetInk(true), g, m))

    override fun forget(context: Context, id: Int) {
        lastPage.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("cal_month_$id").remove("cal_day_$id").apply()
    }

    override fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?) {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        val now = YearMonth.from(today)
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        // A month turned to yesterday goes back to this month today.
        val stored = if (prefs.getLong("cal_day_$id", Long.MIN_VALUE) == today.toEpochDay()) {
            prefs.getInt("cal_month_$id", -1).takeIf { it >= 0 }?.let { YearMonth.of(it / 12, it % 12 + 1) }
        } else null
        val shown = stored ?: now
        val target = calendarTarget(shown, now, action)
        val direction = target.compareTo(shown).coerceIn(-1, 1)
        prefs.edit().putLong("cal_day_$id", today.toEpochDay()).putInt("cal_month_$id", target.year * 12 + target.monthValue - 1).apply()

        val key = WidgetLibrary.key(context)
        val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
        val size = WidgetSizes.of(manager.getAppWidgetOptions(id), WidgetDp(340f, 170f))
        val kit = WidgetKit.get(context)
        val formats = LocalizedFormats(context)
        val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, today, zone)

        pushWidget(manager, id) { scale ->
            // Still: one page (light + dark). Turning: the old page as well.
            val plan = pxPlan(context, size, bitmaps = if (direction != 0) 4f else 2f, scale)
            val g = CalendarArt.geometry(kit, plan.w, plan.h, plan.dp, context.getString(R.string.widget_back_short))
            val model = model(context, formats, settings, key, g, target, today, zone)
            val views = RemoteViews(context.packageName, R.layout.widget_calendar)
            val pageKey = "$target|${plan.w}x${plan.h}|${key.encode()}|${model.photos.keys.sorted()}|${context.resources.configuration.locales}"
            val fresh = page(kit, g, model)
            if (direction != 0) {
                val old = lastPage[id]?.takeIf { it.first.startsWith("$shown|") }?.second?.let { fitPage(it, plan.w, plan.h) }
                    ?: page(kit, g, model(context, formats, settings, key, g, shown, today, zone))
                Flips.turn(views, decks, if (direction > 0) 0 else 1, old, fresh)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, CalendarBookWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, fresh)
            }
            lastPage[id] = pageKey to fresh

            val monthName = formats.monthYear(target.year, target.monthValue)
            // Tap areas over the parts of the page that turn it; the rest opens the month.
            val spots = CalendarArt.spots(kit, g, model)
            val away = target != now
            views.placeTap(TapPrev, spots.prev, plan.w, plan.h)
            views.placeTap(TapNext, spots.next, plan.w, plan.h)
            views.placeTap(TapToday, spots.today.takeIf { away }, plan.w, plan.h)
            views.placeTap(TapBack, spots.back.takeIf { away }, plan.w, plan.h)
            views.setOnClickPendingIntent(R.id.cal_click_prev, selfIntent(context, CalendarBookWidget::class.java, ActionPrev, id, 1))
            views.setOnClickPendingIntent(R.id.cal_click_next, selfIntent(context, CalendarBookWidget::class.java, ActionNext, id, 2))
            views.setOnClickPendingIntent(R.id.cal_click_today, selfIntent(context, CalendarBookWidget::class.java, ActionToday, id, 3))
            views.setOnClickPendingIntent(R.id.cal_click_back, selfIntent(context, CalendarBookWidget::class.java, ActionToday, id, 5))
            views.setContentDescription(R.id.cal_click_prev, context.getString(R.string.widget_prev_month))
            views.setContentDescription(R.id.cal_click_next, context.getString(R.string.widget_next_month))
            views.setContentDescription(R.id.cal_click_today, context.getString(R.string.widget_this_month))
            views.setContentDescription(R.id.cal_click_back, context.getString(R.string.widget_this_month))
            val body = if (key.access == MediaAccess.None || facts == null || facts.years.none { it.first == target.year }) {
                openAppIntent(context, id * 16 + 4)
            } else {
                openBookIntent(context, id, 4, "year:${target.year}", target.monthValue)
            }
            views.setOnClickPendingIntent(R.id.cal_click_body, body)
            views.setContentDescription(R.id.cal_click_body, if (key.access == MediaAccess.None) {
                context.getString(R.string.widget_memories_permission)
            } else context.getString(R.string.widget_open_month, monthName))
            views
        }
    }

    internal fun model(
        context: Context,
        formats: LocalizedFormats,
        settings: WidgetSettings,
        key: LibraryKey,
        g: CalendarGeometry,
        ym: YearMonth,
        today: LocalDate,
        zone: ZoneId,
    ): CalendarModel {
        val noAccess = key.access == MediaAccess.None
        val covers: Map<Int, Photo> = if (noAccess) emptyMap() else {
            val all = WidgetLibrary.month(context, ym, key)
            dayCovers(all, ym.year, ym.monthValue, zone) { d -> settings.dayCover(ym.year, ym.monthValue, d) }
        }
        val photos: Map<Int, Bitmap?> = if (covers.isEmpty()) emptyMap() else {
            val rows = CalendarGrid(ym.year, ym.monthValue).rows
            val w = kotlin.math.ceil(g.colW).toInt()
            val h = kotlin.math.ceil(g.rowH(rows)).toInt()
            val pics = WidgetLibrary.photos(context, covers.values.associate { it.id to PhotoRequest(it, w, h) })
            covers.mapValues { (_, p) -> pics[p.id] }
        }
        val model = CalendarModel(
            year = ym.year,
            month = ym.monthValue,
            today = today,
            photos = photos,
            monthName = formats.month(ym.monthValue),
            yearText = formats.digits(ym.year),
            numeral = formats.digits(ym.monthValue),
            weekdays = formats.weekdays,
            digits = { formats.digits(it) },
            note = if (noAccess) "" else settings.monthNote(ym.year, ym.monthValue),
            guidance = if (noAccess) context.getString(R.string.widget_memories_permission) else null,
            backLabel = if (ym != YearMonth.from(today)) context.getString(R.string.widget_back_short) else null,
            daysLabel = context.resources.getQuantityString(R.plurals.widget_photo_days, photos.size),
            emptyLabel = context.getString(R.string.widget_no_photos_month),
            monthNames = (1..12).map { formats.month(it) },
        )
        // The month's cover photo, if the column has room for one.
        val spot = CalendarArt.spots(WidgetKit.get(context), g, model, withCover = true).cover ?: return model
        val day = monthCoverDay(covers.map { (d, p) ->
            CoverChoice(d, p.width, p.height, p.isScreenshot, settings.dayCover(ym.year, ym.monthValue, d) == p.id || p.id in settings.favorites)
        }) ?: return model
        val photo = covers[day] ?: return model
        val bmp = WidgetLibrary.photo(context, photo, kotlin.math.ceil(spot.width()).toInt(), kotlin.math.ceil(spot.height()).toInt())
        return model.withCover(bmp)
    }
}
