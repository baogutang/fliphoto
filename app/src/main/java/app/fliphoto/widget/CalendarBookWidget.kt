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
 * The calendar book (4×2, up to 4×4): an open hardcover with the month on the left page and the
 * month's days on the right, a photo on every day that has one. The ears on the left page turn
 * the month in place; the month number goes back to this month; the right page opens the book.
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

internal object CalendarRenderer : WidgetRenderer {
    const val ActionPrev = "app.fliphoto.widget.CAL_PREV"
    const val ActionNext = "app.fliphoto.widget.CAL_NEXT"
    const val ActionToday = "app.fliphoto.widget.CAL_TODAY"

    private val base = Slot(R.id.cal_base_day, R.id.cal_base_night)
    /**
     * A month forward: the right page folds up to the spine (deck 0 on the right), then the new left
     * page comes down from it (deck 1 on the left). A month back: the left page folds up (deck 0 on
     * the left), then the new right page comes down (deck 1 on the right).
     */
    private val rightDecks = arrayOf(
        Deck(R.id.cal_flip_next, arrayOf(Slot(R.id.cal_n0_day, R.id.cal_n0_night), Slot(R.id.cal_n1_day, R.id.cal_n1_night)), leavingMoves = true),
        Deck(R.id.cal_flip_prev, arrayOf(Slot(R.id.cal_p0_day, R.id.cal_p0_night), Slot(R.id.cal_p1_day, R.id.cal_p1_night)), leavingMoves = false),
    )
    private val leftDecks = arrayOf(
        Deck(R.id.cl_flip_back, arrayOf(Slot(R.id.cl_b0_day, R.id.cl_b0_night), Slot(R.id.cl_b1_day, R.id.cl_b1_night)), leavingMoves = true),
        Deck(R.id.cl_flip_fwd, arrayOf(Slot(R.id.cl_f0_day, R.id.cl_f0_night), Slot(R.id.cl_f1_day, R.id.cl_f1_night)), leavingMoves = false),
    )
    private val rightBox = Box(R.id.cal_bx, R.id.cal_by, R.id.cal_bw, R.id.cal_bh)
    private val leftBox = Box(R.id.cl_bx, R.id.cl_by, R.id.cl_bw, R.id.cl_bh)

    /** Both top pages of one month. */
    private class Spread(val left: Page, val right: Page)

    /** The pages sent last to each widget (key: month, size, data). */
    private val lastSpread = HashMap<Int, Pair<String, Spread>>()

    private fun spread(kit: WidgetKit, g: CalendarGeometry, m: CalendarModel) = Spread(
        Page(CalendarArt.leftSheet(kit, WidgetInk(false), g, m), CalendarArt.leftSheet(kit, WidgetInk(true), g, m)),
        Page(CalendarArt.sheet(kit, WidgetInk(false), g, m), CalendarArt.sheet(kit, WidgetInk(true), g, m)),
    )

    override fun forget(context: Context, id: Int) {
        lastSpread.remove(id)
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
            // Base (day + night), and old + new of both pages while turning.
            val plan = pxPlan(context, size, bitmaps = 2f + 4f * 0.62f + 4f * 0.28f, scale)
            val g = CalendarGeometry(plan.w, plan.h, plan.dp)
            val model = model(context, formats, settings, facts, key, g, target, today, zone)
            val views = RemoteViews(context.packageName, R.layout.widget_calendar)
            views.setPage(base, Page(CalendarArt.base(kit, WidgetInk(false), g, model), CalendarArt.base(kit, WidgetInk(true), g, model)))
            val spreadKey = "$target|${plan.w}x${plan.h}|${key.encode()}|${model.photos.keys.sorted()}|${context.resources.configuration.locales}"
            val now2 = spread(kit, g, model)
            views.placeBox(rightBox, g.sheetFraction)
            views.placeBox(leftBox, g.leftFraction)
            if (direction != 0) {
                val old = lastSpread[id]?.takeIf { it.first.startsWith("$shown|") && sameSize(it.second.right, now2.right) }?.second
                    ?: spread(kit, g, model(context, formats, settings, facts, key, g, shown, today, zone))
                val forward = direction > 0
                Flips.turn(views, rightDecks, if (forward) 0 else 1, old.right, now2.right)
                Flips.turn(views, leftDecks, if (forward) 1 else 0, old.left, now2.left)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, CalendarBookWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, rightDecks, now2.right)
                Flips.still(views, leftDecks, now2.left)
            }
            lastSpread[id] = spreadKey to now2

            val monthName = formats.monthYear(target.year, target.monthValue)
            views.setOnClickPendingIntent(R.id.cal_click_prev, selfIntent(context, CalendarBookWidget::class.java, ActionPrev, id, 1))
            views.setOnClickPendingIntent(R.id.cal_click_next, selfIntent(context, CalendarBookWidget::class.java, ActionNext, id, 2))
            views.setOnClickPendingIntent(R.id.cal_click_today, selfIntent(context, CalendarBookWidget::class.java, ActionToday, id, 3))
            views.setContentDescription(R.id.cal_click_prev, context.getString(R.string.widget_prev_month))
            views.setContentDescription(R.id.cal_click_next, context.getString(R.string.widget_next_month))
            views.setContentDescription(R.id.cal_click_today, context.getString(R.string.widget_this_month))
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
        facts: LibraryFacts?,
        key: LibraryKey,
        g: CalendarGeometry,
        ym: YearMonth,
        today: LocalDate,
        zone: ZoneId,
    ): CalendarModel {
        val noAccess = key.access == MediaAccess.None
        var feature: Bitmap? = null
        val photos: Map<Int, Bitmap?> = if (noAccess) emptyMap() else {
            val all = WidgetLibrary.month(context, ym, key)
            val covers = dayCovers(all, ym.year, ym.monthValue, zone) { d -> settings.dayCover(ym.year, ym.monthValue, d) }
            val cell = cellSize(g, CalendarGrid(ym.year, ym.monthValue).rows)
            val req = thumbRequest(cell.first, cell.second)
            val thumbs = WidgetLibrary.thumbnails(context, covers.values.associate { it.id to (it.uri to req) })
            if (g.tall) {
                // The month's best still, newest first, by the books' cover rule.
                val stills = all.filter { !it.isVideo }.asReversed()
                if (stills.isNotEmpty()) {
                    val best = app.fliphoto.data.PhotoRepository.pickBestCover(stills)
                    val w = g.leftPage.width()
                    feature = WidgetLibrary.thumbnail(context, best.uri, thumbRequest(w, w * 1.3f))
                }
            }
            covers.mapValues { (_, p) -> thumbs[p.id] }
        }
        val bookId = "year:${ym.year}"
        val spine = when {
            noAccess -> null
            else -> Cloth.of(settings.spine(bookId, facts?.shelfIndexOfYear(ym.year) ?: 0))
        }
        return CalendarModel(
            year = ym.year,
            month = ym.monthValue,
            today = today,
            photos = photos,
            spine = spine,
            monthName = formats.month(ym.monthValue),
            yearText = formats.digits(ym.year),
            numeral = formats.digits(ym.monthValue),
            weekdays = formats.weekdays,
            digits = { formats.digits(it) },
            note = if (noAccess) "" else settings.monthNote(ym.year, ym.monthValue),
            guidance = if (noAccess) context.getString(R.string.widget_memories_permission) else null,
            feature = feature,
        )
    }

    /** Size of one day cell on the right page, for the thumbnails (mirrors [CalendarArt.sheet]). */
    private fun cellSize(g: CalendarGeometry, rows: Int): Pair<Float, Float> {
        val dp = g.dp
        val w = g.sheet.width() - 17 * dp
        val headH = (g.sheet.height() * 0.085f).coerceIn(10 * dp, 14 * dp)
        val gridH = g.sheet.height() - 7 * dp - headH - 2.5f * dp - 7.5f * dp
        val colW = (w - 6 * 1.4f * dp) / 7f
        val rowH = (gridH - (rows - 1) * 1.4f * dp) / rows
        return colW to rowH
    }
}
