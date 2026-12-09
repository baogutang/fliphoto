package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.R
import app.fliphoto.data.BookSpineColor
import app.fliphoto.stage.LocalizedFormats
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.max
import kotlin.math.min

/**
 * "On This Day" as an album (4×2 to 4×3): a FliPhoto hardcover with the year on its band and,
 * beside it, prints pulled out of it, the current one on top and two from other years under it.
 */
class MemoriesSpreadWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(SpreadRenderer.ActionNext)
}

/** Layout of the album widget in a [w]×[h] px bitmap. */
internal class SpreadGeometry(val w: Int, val h: Int, val dp: Float) {
    /** The closed book, before its tilt. */
    val bookBox: RectF
    /** The top print (unrotated rectangle) and its tilt. */
    val print: RectF
    val printTilt = 2.5f
    val bookTilt = -4f
    /** Where the top print's bitmap goes (the print with room for its tilt and shadow). */
    val printBox: RectF

    init {
        var bh = h * 0.78f
        var bw = bh * 0.80f
        if (bw > w * 0.36f) {
            bw = w * 0.36f
            bh = bw / 0.80f
        }
        val bl = w * 0.055f
        val bt = (h - bh) / 2f - h * 0.02f
        bookBox = RectF(bl, bt, bl + bw, bt + bh)
        val areaL = bookBox.right + w * 0.05f
        val areaR = w - w * 0.045f
        var ph = h * 0.64f
        var pw = ph * 1.22f
        if (pw > (areaR - areaL) * 0.78f) {
            pw = (areaR - areaL) * 0.78f
            ph = pw / 1.22f
        }
        val pl = areaL + (areaR - areaL - pw) * 0.30f
        val pt = (h - ph) / 2f - h * 0.06f
        print = RectF(pl, pt, pl + pw, pt + ph)
        val m = max(pw, ph) * 0.09f
        printBox = RectF(print.left - m, print.top - m, print.right + m, print.bottom + m * 1.4f)
    }

    val printFraction get() = RectF(printBox.left / w, printBox.top / h, printBox.right / w, printBox.bottom / h)

    /** The two prints under the top one: offset and tilt. */
    val under = listOf(
        Triple(print.width() * 0.13f, print.height() * 0.20f, 8.5f),
        Triple(-print.width() * 0.06f, print.height() * 0.27f, -5.5f),
    )
}

internal object SpreadRenderer : WidgetRenderer {
    const val ActionNext = "app.fliphoto.widget.SPREAD_NEXT"
    private val base = Slot(R.id.sp_base_day, R.id.sp_base_night)
    private val decks = arrayOf(Deck(R.id.sp_flip, arrayOf(Slot(R.id.sp_0_day, R.id.sp_0_night), Slot(R.id.sp_1_day, R.id.sp_1_night)), leavingMoves = true))
    private val box = Box(R.id.sp_bx, R.id.sp_by, R.id.sp_bw, R.id.sp_bh)
    private val lastPrint = HashMap<Int, Pair<String, Page>>()

    override fun forget(context: Context, id: Int) {
        lastPrint.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("sp_day_$id").remove("sp_photo_$id").apply()
    }

    override fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?) {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        val key = WidgetLibrary.key(context)
        val size = WidgetSizes.of(manager.getAppWidgetOptions(id), WidgetDp(340f, 170f))
        val list = MemoryCandidates.of(context, key, today, zone)
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val day = today.toEpochDay()
        val lastIndex = list.ids.indexOf(prefs.getLong("sp_photo_$id", -1L))
        val sameDay = prefs.getLong("sp_day_$id", Long.MIN_VALUE) == day
        val advance = action == ActionNext
        val start = chooseMemoryIndex(list.ids.size, day, id + 7, lastIndex, sameDay, advance)
        val turn = advance && list.ids.size > 1
        pushWidget(manager, id) { scale ->
            val plan = pxPlan(context, size, bitmaps = 2f + 4f * 0.35f, scale)
            val g = SpreadGeometry(plan.w, plan.h, plan.dp)
            val thumbSize = thumbRequest(g.print.width(), g.print.height())
            val shown = loadMemories(context, list, start, 3, thumbSize, today, zone)
            val top = shown.firstOrNull()
            // The book's cover: another photo of the same year if there is one.
            val coverPhoto = sameYearCover(context, list, top, thumbSize, today, zone)
            val kit = WidgetKit.get(context)
            val views = RemoteViews(context.packageName, R.layout.widget_memories_spread)
            views.setPage(base, Page(
                drawBase(context, kit, WidgetInk(false), g, shown, coverPhoto, key.access),
                drawBase(context, kit, WidgetInk(true), g, shown, coverPhoto, key.access),
            ))
            val printKey = "${top?.photo?.id}|${plan.w}x${plan.h}|${context.resources.configuration.locales}"
            val print = Page(
                drawPrint(context, kit, WidgetInk(false), g, top, list.ids.size > 1),
                drawPrint(context, kit, WidgetInk(true), g, top, list.ids.size > 1),
            )
            views.placeBox(box, g.printFraction)
            val old = lastPrint[id]?.takeIf { sameSize(it.second, print) }?.second ?: if (turn && lastIndex >= 0) {
                loadMemories(context, list, lastIndex, 1, thumbSize, today, zone).firstOrNull()?.let { m ->
                    Page(drawPrint(context, kit, WidgetInk(false), g, m, true), drawPrint(context, kit, WidgetInk(true), g, m, true))
                }
            } else null
            if (turn && top != null && old != null && lastPrint[id]?.first != printKey) {
                Flips.turn(views, decks, 0, old, print)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, MemoriesSpreadWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, print)
            }
            lastPrint[id] = printKey to print
            val open = if (top != null) memoryIntent(context, id, 1, top, today, zone) else openAppIntent(context, id * 16 + 1)
            views.setOnClickPendingIntent(R.id.sp_click_open, open)
            val formats = LocalizedFormats(context)
            views.setContentDescription(R.id.sp_click_open, top?.let { memoryLine(context, it, short = false) + ", " + formats.date(it.photo.dateMillis) }
                ?: context.getString(if (key.access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library))
            if (top != null && list.ids.size > 1) {
                views.setViewVisibility(R.id.sp_click_next, View.VISIBLE)
                views.setOnClickPendingIntent(R.id.sp_click_next, selfIntent(context, MemoriesSpreadWidget::class.java, ActionNext, id, 2))
                views.setContentDescription(R.id.sp_click_next, context.getString(R.string.widget_memories_refresh))
            } else {
                views.setViewVisibility(R.id.sp_click_next, View.GONE)
            }
            if (top != null) prefs.edit().putLong("sp_day_$id", day).putLong("sp_photo_$id", top.photo.id).apply()
            views
        }
    }

    /** A thumbnail of another memory from the top print's year, for the book's cover (else the print's own). */
    internal fun sameYearCover(context: Context, list: MemoryList, top: Memory?, size: android.util.Size, today: LocalDate, zone: ZoneId): Bitmap? {
        if (top == null) return null
        val index = list.ids.indexOf(top.photo.id)
        if (index < 0 || list.ids.size < 2) return top.thumb
        val others = loadMemories(context, list, (index + 1) % list.ids.size, min(list.ids.size - 1, 8), size, today, zone)
        return others.firstOrNull { it.year == top.year && it.photo.id != top.photo.id }?.thumb ?: top.thumb
    }

    internal fun drawBase(
        context: Context,
        kit: WidgetKit,
        ink: WidgetInk,
        g: SpreadGeometry,
        shown: List<Memory>,
        coverPhoto: Bitmap?,
        access: MediaAccess,
    ): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val grain = g.dp / 2.6f
        val formats = LocalizedFormats(context)
        val top = shown.firstOrNull()

        // The book, tilted a little, as if just set down.
        c.save()
        c.rotate(g.bookTilt, g.bookBox.centerX(), g.bookBox.bottom)
        val spec = if (top != null) {
            CoverSpec(
                photo = coverPhoto,
                spine = Cloth.of(BookSpineColor.SAFFRON),
                title = formats.digits(top.year),
                numeral = true,
                subtitle = memoryLine(context, top, short = false),
                minText = 8f * g.dp,
            )
        } else {
            CoverSpec(
                photo = null,
                spine = if (access == MediaAccess.None) Cloth.quiet(ink.dark) else Cloth.of(BookSpineColor.SAFFRON),
                title = formats.digits(LocalDate.now().year),
                numeral = true,
                minText = 8f * g.dp,
            )
        }
        BookArt.drawClosedBook(c, kit, ink, g.bookBox, spec, 0.55f, grain)
        c.restore()

        if (top == null) {
            val line = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            val area = RectF(g.bookBox.right + g.w * 0.03f, 0f, g.w.toFloat(), g.h.toFloat())
            CalendarArt.drawGuidance(c, kit, ink, area, line, g.dp)
            return bmp
        }

        // The prints under the top one, back to front; each shows its year on its border.
        for (k in shown.size - 1 downTo 1) {
            val m = shown[k]
            val (dx, dy, tilt) = g.under[(k - 1).coerceAtMost(g.under.size - 1)]
            val r = RectF(g.print).apply { offset(dx, dy) }
            drawPrintAt(c, kit, ink, r, tilt, m.thumb, formats.digits(m.year), g.dp, dogEar = 0f)
        }
        return bmp
    }

    internal fun drawPrint(context: Context, kit: WidgetKit, ink: WidgetInk, g: SpreadGeometry, m: Memory?, canTurn: Boolean): Bitmap {
        val bmp = widgetBitmap(g.printBox.width().toInt(), g.printBox.height().toInt())
        if (m == null) return bmp
        val c = Canvas(bmp)
        c.translate(-g.printBox.left, -g.printBox.top)
        val formats = LocalizedFormats(context)
        val date = Instant.ofEpochMilli(m.photo.dateMillis).atZone(ZoneId.systemDefault()).toLocalDate()
        val ear = if (canTurn) min(g.print.width() * 0.13f, 18f * g.dp) else 0f
        drawPrintAt(c, kit, ink, g.print, g.printTilt, m.thumb, formats.exportDate(date), g.dp, ear)
        return bmp
    }

    /**
     * A photo print with a white border (wider at the bottom, where [caption] is written), tilted
     * by [tilt] degrees, with its shadow; [dogEar] folds the bottom-right corner over.
     */
    private fun drawPrintAt(c: Canvas, kit: WidgetKit, ink: WidgetInk, r: RectF, tilt: Float, photo: Bitmap, caption: String, dp: Float, dogEar: Float) {
        c.save()
        c.rotate(tilt, r.centerX(), r.centerY())
        val corner = 1.6f * dp
        c.drawSoftShadow(r, corner, 5f * dp, ink.shadow * 0.85f, dy = 2.2f * dp)
        val border = blend(ink.page, 0xFFFFFFFF.toInt(), 0.5f)
        val paper = android.graphics.Path().apply {
            if (dogEar > 0f) {
                moveTo(r.left, r.top)
                lineTo(r.right, r.top)
                lineTo(r.right, r.bottom - dogEar)
                lineTo(r.right - dogEar, r.bottom)
                lineTo(r.left, r.bottom)
                close()
            } else addRoundRect(r, corner, corner, android.graphics.Path.Direction.CW)
        }
        c.drawPath(paper, Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(border, dp / 2.6f) })
        val side = r.width() * 0.045f
        val bottom = r.height() * 0.17f
        val window = RectF(r.left + side, r.top + side, r.right - side, r.bottom - bottom)
        c.drawPhoto(photo, window)
        // A faint inner line where the emulsion meets the border.
        c.drawRect(window, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.5f * dp)
            color = 0x14000000
        })
        val p = kit.numeralPaint(min(bottom * 0.52f, 11f * dp), withAlpha(ink.ink, 0.70f))
        p.fitText(caption, window.width() - dogEar * 1.2f, 7f * dp)
        val fm = p.fontMetrics
        c.drawText(p.ellipsize(caption, window.width() - dogEar * 1.2f), window.left, window.bottom + bottom / 2f - (fm.ascent + fm.descent) / 2f, p)
        if (dogEar > 0f) {
            val flap = android.graphics.Path().apply {
                moveTo(r.right - dogEar, r.bottom)
                lineTo(r.right, r.bottom - dogEar)
                lineTo(r.right - dogEar * 0.94f, r.bottom - dogEar * 0.94f)
                close()
            }
            c.drawSoftShadow(flap, dogEar * 0.18f, 0.35f, dx = -dogEar * 0.05f, dy = -dogEar * 0.02f)
            c.drawPath(flap, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(border, 0xFF000000.toInt(), 0.10f) })
        }
        c.restore()
    }
}
