package app.fliphoto.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.ui.graphics.toArgb
import app.fliphoto.stage.Stage
import java.time.LocalDate
import java.time.YearMonth
import kotlin.math.max
import kotlin.math.min

/** Monday-first month grid (the app's calendar pages use the same). */
internal class CalendarGrid(val year: Int, val month: Int) {
    private val ym = YearMonth.of(year, month)
    val days: Int = ym.lengthOfMonth()
    /** 0 = Monday … 6 = Sunday. */
    val firstColumn: Int = ym.atDay(1).dayOfWeek.value - 1
    val rows: Int = (firstColumn + days + 6) / 7

    fun row(day: Int): Int = (firstColumn + day - 1) / 7
    fun column(day: Int): Int = (firstColumn + day - 1) % 7

    /** Day in the cell, or 0 for an empty cell. */
    fun dayAt(row: Int, column: Int): Int {
        val d = row * 7 + column - firstColumn + 1
        return if (d in 1..days) d else 0
    }
}

/** What one calendar page shows. */
internal class CalendarModel(
    val year: Int,
    val month: Int,
    val today: LocalDate,
    /** Days that have photos → thumbnail (null if it could not be read; the day is then left plain). */
    val photos: Map<Int, Bitmap?>,
    /** Cloth of the year book; null for the quiet undyed linen (no photo access). */
    val spine: Cloth?,
    val monthName: String,
    val yearText: String,
    val numeral: String,
    val weekdays: List<String>,
    val digits: (Int) -> String,
    val note: String,
    /** Shown over the page when the app may not read photos. */
    val guidance: String?,
    /** The month's best photo, tipped in on the left page of a tall book. */
    val feature: Bitmap? = null,
)

/**
 * Where the open calendar book sits in a widget of [w]×[h] px, [dp] px per dp. The spine is at a
 * fixed share of the width so the tap areas of the layout (weights 315 : 685) line up with it.
 */
internal class CalendarGeometry(val w: Int, val h: Int, val dp: Float) {
    val board = RectF(7 * dp, 6 * dp, w - 7 * dp, h - 11 * dp)
    val spineX = 0.315f * w
    val step = 1.8f * dp
    val layers = 3
    private val top = board.top + 3 * dp
    private val bottom = board.bottom - 3 * dp - layers * step
    val leftPage = RectF(board.left + 6 * dp + layers * step, top, spineX, bottom)
    val sheet = RectF(spineX, top, board.right - 3 * dp - layers * step, bottom)
    val tall = h > w * 0.72f

    /** [sheet] and [leftPage] in fractions of the widget, for the flippers' boxes. */
    val sheetFraction = RectF(sheet.left / w, sheet.top / h, sheet.right / w, sheet.bottom / h)
    val leftFraction = RectF(leftPage.left / w, leftPage.top / h, leftPage.right / w, leftPage.bottom / h)
}

internal object CalendarArt {
    private fun monthColor(month: Int) = Stage.monthColor(month).toArgb()

    /** Everything but the two top pages: shadow, cloth board, page edges, the pages underneath. */
    fun base(kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        val grain = dp / 2.6f
        val r = 4.5f * dp
        c.drawSoftShadow(g.board, r, 9 * dp, ink.shadow, dy = 4 * dp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        // Board: book cloth in the year book's spine colour, its edge a shade deeper.
        val cloth = m.spine ?: Cloth.quiet(ink.dark)
        p.shader = kit.clothShader(cloth.deep, grain)
        c.drawRoundRect(RectF(g.board.left, g.board.top + 1.5f * dp, g.board.right, g.board.bottom + 1.5f * dp), r, r, p)
        p.shader = kit.clothShader(cloth.color, grain)
        c.drawRoundRect(g.board, r, r, p)
        p.shader = null
        // Spine hinge: a soft groove down the cloth beside the left pages.
        val hingeX = g.board.left + 3.2f * dp
        p.shader = LinearGradient(hingeX - 2 * dp, 0f, hingeX + 2 * dp, 0f,
            intArrayOf(0x00000000, 0x30000000, 0x14FFFFFF, 0x00000000), floatArrayOf(0f, 0.45f, 0.6f, 1f), Shader.TileMode.CLAMP)
        c.drawRect(hingeX - 2 * dp, g.board.top, hingeX + 2 * dp, g.board.bottom, p)
        p.shader = null

        // Page edges under both top pages, stepping out toward the outer edges and the bottom.
        val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.pageEdge, grain) }
        val edgeLine = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.5f * dp)
            color = ink.pageEdgeLine
        }
        for (k in g.layers downTo 1) {
            val o = k * g.step
            val lr = RectF(g.leftPage.left - o, g.leftPage.top, g.leftPage.right, g.leftPage.bottom + o)
            val rr = RectF(g.sheet.left, g.sheet.top, g.sheet.right + o, g.sheet.bottom + o)
            c.drawRoundRect(lr, 1.2f * dp, 1.2f * dp, edge)
            c.drawRoundRect(lr, 1.2f * dp, 1.2f * dp, edgeLine)
            c.drawRoundRect(rr, 1.2f * dp, 1.2f * dp, edge)
            c.drawRoundRect(rr, 1.2f * dp, 1.2f * dp, edgeLine)
        }
        // The page under the right page (seen while it turns).
        val paper = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.page, grain) }
        c.drawRect(g.sheet, paper)
        c.drawRect(g.sheet, Paint().apply {
            shader = LinearGradient(g.sheet.left, 0f, g.sheet.left + 14 * dp, 0f, 0x1C000000, 0x00000000, Shader.TileMode.CLAMP)
        })

        // The page under the left page (seen while it turns).
        c.drawRect(g.leftPage, paper)
        return bmp
    }

    /** The left page: the month's big number, its name and year, the note, the back ear. */
    fun leftSheet(kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel): Bitmap {
        val lp = g.leftPage
        val bmp = widgetBitmap(lp.width().toInt(), lp.height().toInt())
        val c = Canvas(bmp)
        val dp = g.dp
        c.translate(-lp.left, -lp.top)
        c.drawRect(lp, Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.page, dp / 2.6f) })
        c.drawRect(lp, Paint().apply {
            shader = LinearGradient(lp.right - 16 * dp, 0f, lp.right, 0f,
                intArrayOf(0x00000000, 0x0F000000, 0x22000000), floatArrayOf(0f, 0.6f, 1f), Shader.TileMode.CLAMP)
        })
        drawLeftPage(c, kit, ink, g, m)
        return bmp
    }

    /** Size of the folded page corners (the "ears" that turn the months). */
    fun earSize(g: CalendarGeometry): Float = (min(g.sheet.width(), g.sheet.height()) * 0.12f).coerceIn(12f * g.dp, 18f * g.dp)

    private fun drawLeftPage(c: Canvas, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel) {
        val dp = g.dp
        val lp = g.leftPage
        val theme = monthColor(m.month)
        val pad = 8.5f * dp
        val innerW = lp.width() - pad - 7 * dp
        // The ear at the bottom-left corner turns back a month.
        val ear = earSize(g)
        drawEar(c, lp.left, lp.bottom, ear, left = true, ink = ink, theme = theme, dp = dp)
        val earTop = lp.bottom - ear * 1.15f

        // Big month number, measured by its real outline (Playfair's figures dip below the line).
        val room = earTop - lp.top - 6 * dp
        val num = kit.numeralPaint(100f, theme)
        val bounds = android.graphics.Rect()
        num.getTextBounds(m.numeral, 0, m.numeral.length, bounds)
        val wRatio = (num.measureText(m.numeral) / 100f).coerceAtLeast(0.01f)
        val hRatio = (bounds.height() / 100f).coerceAtLeast(0.01f)
        num.textSize = min(innerW / wRatio, room * (if (g.tall) 0.42f else 0.56f) / hRatio)
        num.getTextBounds(m.numeral, 0, m.numeral.length, bounds)
        val numTop = lp.top + 6.5f * dp
        c.drawText(m.numeral, lp.left + pad - bounds.left, numTop - bounds.top, num)

        // Month name and year.
        var y = numTop + bounds.height() + 6f * dp
        val name = kit.sansPaint(13f * dp, 800, theme)
        name.fitText(m.monthName, innerW, 8.5f * dp)
        val nfm = name.fontMetrics
        y += -nfm.ascent
        c.drawText(name.ellipsize(m.monthName, innerW), lp.left + pad, y, name)
        val yearPaint = kit.numeralPaint(10.5f * dp, withAlpha(theme, 0.62f))
        val nameW = name.measureText(m.monthName)
        val yearW = yearPaint.measureText(m.yearText)
        if (nameW + 4 * dp + yearW <= innerW) {
            c.drawText(m.yearText, lp.left + pad + nameW + 4 * dp, y, yearPaint)
            y += nfm.descent
        } else {
            y += nfm.descent + yearPaint.textSize
            c.drawText(m.yearText, lp.left + pad, y, yearPaint)
        }

        // Month note, if there is one and room for it.
        var noteTop = y + 6 * dp
        val noteBottom = earTop - 4 * dp
        if (m.note.isNotBlank() && noteBottom - noteTop > 12 * dp && m.guidance == null) {
            val tp = TextPaint(kit.sansPaint(9.5f * dp, 500, ink.inkSoft))
            val lines = ((noteBottom - noteTop) / (tp.textSize * 1.3f)).toInt().coerceIn(1, if (m.feature != null && g.tall) 3 else 12)
            val layout = StaticLayout.Builder.obtain(m.note, 0, m.note.length, tp, innerW.toInt().coerceAtLeast(1))
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(0f, 1.12f)
                .setEllipsize(android.text.TextUtils.TruncateAt.END)
                .setMaxLines(lines)
                .build()
            c.save()
            c.translate(lp.left + pad, noteTop)
            layout.draw(c)
            c.restore()
            noteTop += layout.height + 4 * dp
        }

        // A tall book has room for the month's best photo, tipped in at a slight angle.
        val feature = m.feature
        val room2 = noteBottom - noteTop - 6 * dp
        if (g.tall && feature != null && m.guidance == null && room2 > 48 * dp) {
            // As tall as the page allows (up to a portrait print), never narrower than a landscape one.
            var pw = innerW * 0.96f
            val ph = min(room2 * 0.86f, pw * 1.3f)
            if (ph < pw * 0.8f) pw = ph / 0.8f
            val r = RectF(lp.left + pad + (innerW - pw) / 2f, noteTop + (room2 - ph) * 0.3f + 3 * dp, 0f, 0f)
            r.right = r.left + pw
            r.bottom = r.top + ph
            c.save()
            c.rotate(-2.5f, r.centerX(), r.centerY())
            c.drawSoftShadow(r, 1.5f * dp, 4f * dp, ink.shadow * 0.7f, dy = 1.5f * dp)
            c.drawRect(r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(ink.page, 0xFFFFFFFF.toInt(), 0.6f) })
            val b = pw * 0.05f
            c.drawPhoto(feature, RectF(r.left + b, r.top + b, r.right - b, r.bottom - b))
            c.restore()
        }
    }

    /**
     * A page corner folded over toward the reader at ([x], [y]), the page's bottom-left ([left])
     * or bottom-right corner, with a small arrow on the flap: back on the left, forward on the right.
     */
    fun drawEar(c: Canvas, x: Float, y: Float, s: Float, left: Boolean, ink: WidgetInk, theme: Int, dp: Float) {
        val d = if (left) 1f else -1f
        // Where the corner was: the page below shows, in shade.
        val hole = Path().apply {
            moveTo(x, y - s)
            lineTo(x, y)
            lineTo(x + d * s, y)
            close()
        }
        c.drawPath(hole, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(ink.pageEdge, 0xFF000000.toInt(), 0.10f) })
        // The flap lies over the page; its tip points into the page.
        val flap = Path().apply {
            moveTo(x, y - s)
            lineTo(x + d * s, y)
            lineTo(x + d * s * 0.97f, y - s * 0.97f)
            close()
        }
        c.drawSoftShadow(flap, s * 0.14f, 0.30f, dx = d * s * 0.05f, dy = -s * 0.02f)
        c.drawPath(flap, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(x, y, x + d * s * 0.7f, y - s * 0.7f,
                blend(ink.page, 0xFF000000.toInt(), 0.09f), ink.page, Shader.TileMode.CLAMP)
        })
        // The arrow on the flap.
        val cx = x + d * s * 0.64f
        val cy = y - s * 0.64f
        val a = s * 0.16f
        val arrow = Path().apply {
            moveTo(cx + d * a * 0.55f, cy - a)
            lineTo(cx - d * a * 0.55f, cy)
            lineTo(cx + d * a * 0.55f, cy + a)
        }
        c.drawPath(arrow, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1.2f, 1.6f * dp)
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            color = theme
        })
    }

    /** The right page: weekday chips, the month grid with a photo per day, the folded corner. */
    fun sheet(kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel): Bitmap {
        val sw = g.sheet.width()
        val sh = g.sheet.height()
        val bmp = widgetBitmap(sw.toInt(), sh.toInt())
        val c = Canvas(bmp)
        val dp = g.dp
        val grain = dp / 2.6f
        val theme = monthColor(m.month)
        val W = bmp.width.toFloat()
        val H = bmp.height.toFloat()
        val outline = Path().apply {
            moveTo(0f, 0f)
            lineTo(W - 1.5f * dp, 0f)
            quadTo(W, 0f, W, 1.5f * dp)
            lineTo(W, H)
            lineTo(0f, H)
            close()
        }
        c.drawPath(outline, Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.page, grain) })
        // Gutter: the page dips into the spine.
        c.drawRect(0f, 0f, 16 * dp, H, Paint().apply {
            shader = LinearGradient(0f, 0f, 16 * dp, 0f,
                intArrayOf(0x26000000, 0x0C000000, 0x00000000), floatArrayOf(0f, 0.35f, 1f), Shader.TileMode.CLAMP)
        })

        val padL = 10 * dp
        val padR = 7 * dp
        val padT = 7 * dp
        val padB = 7.5f * dp
        val contentW = W - padL - padR
        val grid = CalendarGrid(m.year, m.month)
        val gap = 1.4f * dp
        val headH = (H * 0.085f).coerceIn(10 * dp, 14 * dp)
        val colW = (contentW - 6 * gap) / 7f

        // Weekday chips.
        val chip = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(theme, 0.13f) }
        val wk = kit.sansPaint(min(headH * 0.62f, 8.5f * dp), 700, theme)
        for (col in 0 until 7) {
            val x = padL + col * (colW + gap)
            c.drawRoundRect(RectF(x, padT, x + colW, padT + headH), 3 * dp, 3 * dp, chip)
            val label = m.weekdays.getOrElse(col) { "" }
            val lw = wk.measureText(label)
            val fm = wk.fontMetrics
            c.drawText(label, x + (colW - lw) / 2f, padT + headH / 2f - (fm.ascent + fm.descent) / 2f, wk)
        }

        // Grid.
        val gridTop = padT + headH + 2.5f * dp
        val gridH = H - gridTop - padB
        val rowH = (gridH - (grid.rows - 1) * gap) / grid.rows
        val cellR = 2.2f * dp
        val numSize = min(rowH * 0.40f, min(colW * 0.42f, 9.5f * dp))
        val num = kit.sansPaint(numSize, 650, ink.ink)
        val numOnPhoto = kit.sansPaint(numSize, 750, 0xFFFFFFFF.toInt())
        val empty = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(theme, 0.05f) }
        val isThisMonth = m.today.year == m.year && m.today.monthValue == m.month
        val photoAlpha = if (m.guidance != null) 0.0f else 1f
        for (day in 1..grid.days) {
            val col = grid.column(day)
            val row = grid.row(day)
            val x = padL + col * (colW + gap)
            val y = gridTop + row * (rowH + gap)
            val cell = RectF(x, y, x + colW, y + rowH)
            val photo = if (photoAlpha > 0f) m.photos[day] else null
            if (photo != null) {
                c.drawPhoto(photo, cell, cellR)
                // A soft dark glow behind the number.
                val gx = cell.right - numSize * 0.9f
                val gy = cell.top + numSize * 0.85f
                c.drawCircle(gx, gy, numSize * 1.6f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = RadialGradient(gx, gy, numSize * 1.6f, 0x66000000, 0x00000000, Shader.TileMode.CLAMP)
                })
            } else {
                c.drawRoundRect(cell, cellR, cellR, empty)
            }
            val label = m.digits(day)
            val paint = when {
                photo != null -> numOnPhoto
                col >= 5 -> num.apply { color = ink.weekend }
                else -> num.apply { color = ink.ink }
            }
            val lw = paint.measureText(label)
            val fm = paint.fontMetrics
            val tx = cell.right - 2.6f * dp - lw
            val baseline = cell.top + 2.2f * dp - fm.ascent * 0.86f
            if (photo != null) paint.setShadowLayer(1.2f * dp, 0f, 0.3f * dp, 0x55000000) else paint.clearShadowLayer()
            c.drawText(label, tx, baseline, paint)
            if (isThisMonth && day == m.today.dayOfMonth) {
                val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = max(1.3f, 1.6f * dp)
                    color = theme
                }
                val inset = ring.strokeWidth / 2f
                c.drawRoundRect(RectF(cell.left + inset, cell.top + inset, cell.right - inset, cell.bottom - inset), cellR, cellR, ring)
                if (photo != null) {
                    ring.color = 0xCCFFFFFF.toInt()
                    ring.strokeWidth = max(1f, 0.8f * dp)
                    val i2 = inset * 2.2f
                    c.drawRoundRect(RectF(cell.left + i2, cell.top + i2, cell.right - i2, cell.bottom - i2), cellR * 0.7f, cellR * 0.7f, ring)
                }
            }
        }

        m.guidance?.let { drawGuidance(c, kit, ink, RectF(padL, gridTop, W - padR, H - padB), it, dp) }

        // The ear at the bottom-right corner turns forward a month.
        drawEar(c, W, H, earSize(g), left = false, ink = ink, theme = theme, dp = dp)
        return bmp
    }

    /** A quiet label in the middle of the page (no photo access). */
    fun drawGuidance(c: Canvas, kit: WidgetKit, ink: WidgetInk, area: RectF, text: String, dp: Float) {
        val p = kit.sansPaint(10.5f * dp, 700, ink.ink)
        p.fitText(text, area.width() - 28 * dp, 8 * dp)
        val label = p.ellipsize(text, area.width() - 28 * dp)
        val tw = p.measureText(label)
        val fm = p.fontMetrics
        val ph = (fm.descent - fm.ascent) + 12 * dp
        val pw = tw + 24 * dp
        val cx = area.centerX()
        val cy = area.centerY()
        val pill = RectF(cx - pw / 2, cy - ph / 2, cx + pw / 2, cy + ph / 2)
        c.drawSoftShadow(pill, ph / 2, 4 * dp, 0.16f, dy = 1.5f * dp)
        c.drawRoundRect(pill, ph / 2, ph / 2, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(ink.page, 0xFFFFFFFF.toInt(), 0.6f) })
        c.drawText(label, cx - tw / 2, cy - (fm.ascent + fm.descent) / 2, p)
    }
}
