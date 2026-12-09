package app.fliphoto.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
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
    /** Days that have photos → their picture (null if it could not be read; the day is then left plain). */
    val photos: Map<Int, Bitmap?>,
    val monthName: String,
    val yearText: String,
    val numeral: String,
    val weekdays: List<String>,
    val digits: (Int) -> String,
    val note: String,
    /** Shown over the grid when the app may not read photos. */
    val guidance: String?,
    /** "Back to this month", shown when the page is another month. */
    val backLabel: String?,
    /** Words after the number of days with photos ("days with photos"), for a tall page's column. */
    val daysLabel: String = "",
)

/** Share of the width taken by the left column (month, name, art); the layout's tap areas use the same. */
internal const val CalendarColumnShare = 0.25f

/** Where the parts of the page fall in a [w]×[h] px widget, [dp] px per dp. */
internal class CalendarGeometry(val w: Int, val h: Int, val dp: Float) {
    private val W = w.toFloat()
    private val H = h.toFloat()
    val tall = H > W * 0.62f
    val columnRight = W * CalendarColumnShare
    val padLeft = 13f * dp
    val gridLeft = columnRight + 1f * dp
    val gridRight = W - 10f * dp
    val top = 9f * dp
    val bottom = H - 10f * dp
    val headerH = (H * 0.085f).coerceIn(13f * dp, 19f * dp)
    val gap = 2f * dp
    val cellRadius = 3.5f * dp
    /** The turned-up corner at the top right (the "next month" mark). */
    val curl = (min(W, H) * 0.11f).coerceIn(22f * dp, 28f * dp)
    private val gridTop = top + headerH + 2f * dp
    val colW = (gridRight - gridLeft - 6 * gap) / 7f

    fun rowH(rows: Int): Float = (bottom - gridTop - (rows - 1) * gap) / rows

    fun header(col: Int): RectF {
        val x = gridLeft + col * (colW + gap)
        return RectF(x, top, x + colW, top + headerH)
    }

    fun cell(rows: Int, row: Int, col: Int): RectF {
        val rh = rowH(rows)
        val x = gridLeft + col * (colW + gap)
        val y = gridTop + row * (rh + gap)
        return RectF(x, y, x + colW, y + rh)
    }

    /** The whole grid (for the guidance over it). */
    val grid: RectF get() = RectF(gridLeft, gridTop, gridRight, bottom)
}

internal object CalendarArt {
    private val Bounds = Rect()

    /** The whole page: paper, month column, the days with their photos, the turned-up corner. */
    fun page(kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        c.drawRect(0f, 0f, g.w.toFloat(), g.h.toFloat(), Paint().apply { shader = kit.paperShader(ink.paper, dp / 2.4f) })
        val theme = ink.month(m.month)
        drawColumn(c, kit, ink, g, m, theme)
        drawGrid(c, kit, ink, g, m, theme)
        m.guidance?.let { drawGuidance(c, kit, ink, g.grid, it, dp) }
        drawCurl(c, ink, g.w.toFloat(), g.curl, dp)
        return roundCorners(bmp, bakedCorner(dp))
    }

    // ------------------------------------------------------------------------------ left column

    private fun drawColumn(c: Canvas, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel, theme: Int) {
        val dp = g.dp
        val x = g.padLeft
        val innerW = g.columnRight - x - 6f * dp
        val h = g.h.toFloat()

        // The month's number, as big as the column allows.
        val num = kit.numeralPaint(100f, theme)
        num.textSize = numeralSize(num, m.numeral, h * (if (g.tall) 0.24f else 0.31f), innerW)
        num.getTextBounds(m.numeral, 0, m.numeral.length, Bounds)
        var y = g.top + 1f * dp
        c.drawText(m.numeral, x - Bounds.left, y - Bounds.top, num)
        y += Bounds.height() + 7f * dp

        // Month name and year on one line, or two if it would get too small.
        val nameSize = min(h * 0.062f, 13.5f * dp)
        val name = kit.sansPaint(nameSize, 800, ink.ink)
        val year = kit.numeralPaint(nameSize * 1.04f, ink.ink)
        val gapW = nameSize * 0.35f
        val oneLine = name.measureText(m.monthName) + gapW + year.measureText(m.yearText)
        val textW: Float
        val s = min(1f, innerW / oneLine)
        if (nameSize * s >= 9f * dp) {
            name.textSize *= s
            year.textSize *= s
            val fm = name.fontMetrics
            y += -fm.ascent
            c.drawText(m.monthName, x, y, name)
            c.drawText(m.yearText, x + name.measureText(m.monthName) + gapW * s, y, year)
            textW = name.measureText(m.monthName) + gapW * s + year.measureText(m.yearText)
            y += fm.descent
        } else {
            name.fitText(m.monthName, innerW, 8f * dp)
            val fm = name.fontMetrics
            y += -fm.ascent
            c.drawText(name.ellipsize(m.monthName, innerW), x, y, name)
            y += fm.descent + year.textSize * 0.95f
            c.drawText(m.yearText, x, y, year)
            textW = max(min(innerW, name.measureText(m.monthName)), year.measureText(m.yearText))
            y += year.fontMetrics.descent * 0.5f
        }
        // A fine rule under the name.
        y += 4f * dp
        c.drawRect(x, y, x + textW, y + max(1f, 0.9f * dp), Paint().apply { color = withAlpha(ink.ink, 0.55f) })
        y += 6f * dp

        // "Back to this month" when the page shows another month.
        m.backLabel?.let { label ->
            val p = kit.sansPaint(min(9.5f * dp, nameSize * 0.8f), 700, theme)
            p.fitText(label, innerW - 16f * dp, 7f * dp)
            val text = p.ellipsize(label, innerW - 16f * dp)
            val fm = p.fontMetrics
            val chipH = (fm.descent - fm.ascent) + 6f * dp
            val chip = RectF(x, y, x + p.measureText(text) + 18f * dp, y + chipH)
            c.drawRoundRect(chip, chipH / 2f, chipH / 2f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(theme, if (ink.dark) 0.22f else 0.12f) })
            c.drawText(text, chip.left + 7f * dp, chip.centerY() - (fm.ascent + fm.descent) / 2f, p)
            drawChevron(c, chip.right - 7.5f * dp, chip.centerY(), 2.4f * dp, right = true, color = theme, stroke = 1.4f * dp)
            y = chip.bottom + 6f * dp
        }

        // The art: a plant growing from the bottom-left corner, as large as the room left allows.
        val art = kit.monthArt(m.month)
        val artSize = min(g.columnRight * 1.02f, h - y + 6f * dp)
        val artTop = h - artSize
        val artRight = min(artSize * 0.98f, g.gridLeft - 4f * dp)

        // A tall page has room between the name and the plant: how many days of the month have photos.
        if (g.tall && m.note.isBlank() && m.guidance == null && m.daysLabel.isNotEmpty() && m.photos.isNotEmpty()) {
            drawDays(c, kit, ink, g, m, theme, x, innerW, y, artTop + artSize * 0.2f)
        }

        // The month's note, between the name and the art (tall pages have room for it).
        val noteBottom = if (art != null) artTop + artSize * 0.18f else h - 14f * dp
        if (m.note.isNotBlank() && m.guidance == null && noteBottom - y > 14f * dp) {
            val tp = TextPaint(kit.sansPaint(min(10f * dp, nameSize * 0.82f), 500, ink.inkSoft))
            val lines = ((noteBottom - y) / (tp.textSize * 1.35f)).toInt().coerceIn(1, 10)
            val layout = StaticLayout.Builder.obtain(m.note, 0, m.note.length, tp, innerW.toInt().coerceAtLeast(1))
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(0f, 1.15f)
                .setEllipsize(android.text.TextUtils.TruncateAt.END)
                .setMaxLines(lines)
                .build()
            c.save()
            c.translate(x, y)
            layout.draw(c)
            c.restore()
        }
        if (art != null && artSize > 24f * dp) {
            val paint = android.graphics.Paint(PhotoPaint).apply { if (ink.dark) alpha = 235 }
            c.drawBitmap(art, null, RectF(artRight - artSize, artTop, artRight, h), paint)
        }

        // The "previous month" mark: a small chevron on a paper disc at the column's foot.
        val r = 9.5f * dp
        val cx = g.columnRight - r - 3f * dp
        val cy = h - r - 5f * dp
        c.drawCircle(cx, cy + 0.6f * dp, r, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(0xFF000000.toInt(), if (ink.dark) 0.35f else 0.10f)
            maskFilter = android.graphics.BlurMaskFilter(1.6f * dp, android.graphics.BlurMaskFilter.Blur.NORMAL)
        })
        c.drawCircle(cx, cy, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(ink.paper, 0.94f) })
        c.drawCircle(cx, cy, r, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.8f * dp)
            color = ink.cellLine
        })
        drawChevron(c, cx - 0.6f * dp, cy, 3.2f * dp, right = false, color = ink.inkSoft, stroke = 1.7f * dp)
    }

    /** The number of days with photos, large, with its words under it, in the middle of [top]..[bottom]. */
    private fun drawDays(c: Canvas, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel, theme: Int, x: Float, innerW: Float, top: Float, bottom: Float) {
        val dp = g.dp
        val count = m.digits(m.photos.size)
        val num = kit.numeralPaint(100f, theme)
        num.textSize = numeralSize(num, count, min(g.h * 0.095f, 44f * dp), innerW)
        num.getTextBounds(count, 0, count.length, Bounds)
        val label = TextPaint(kit.sansPaint(min(10.5f * dp, g.h * 0.03f), 600, ink.inkSoft))
        val layout = StaticLayout.Builder.obtain(m.daysLabel, 0, m.daysLabel.length, label, innerW.toInt().coerceAtLeast(1))
            .setMaxLines(2).setEllipsize(android.text.TextUtils.TruncateAt.END).build()
        val blockH = Bounds.height() + 6f * dp + layout.height
        if (bottom - top < blockH + 12f * dp) return
        val y = top + (bottom - top - blockH) * 0.42f
        c.drawText(count, x - Bounds.left, y - Bounds.top, num)
        c.save()
        c.translate(x, y + Bounds.height() + 6f * dp)
        layout.draw(c)
        c.restore()
    }

    private fun drawChevron(c: Canvas, cx: Float, cy: Float, a: Float, right: Boolean, color: Int, stroke: Float) {
        val d = if (right) 1f else -1f
        val path = Path().apply {
            moveTo(cx - d * a * 0.5f, cy - a)
            lineTo(cx + d * a * 0.5f, cy)
            lineTo(cx - d * a * 0.5f, cy + a)
        }
        c.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = stroke
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            this.color = color
        })
    }

    // ------------------------------------------------------------------------------ grid

    private fun drawGrid(c: Canvas, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel, theme: Int) {
        val dp = g.dp
        val grid = CalendarGrid(m.year, m.month)
        val rowH = g.rowH(grid.rows)

        // Weekday heads.
        val head = kit.sansPaint(min(g.headerH * 0.58f, g.colW * 0.34f), 700, ink.ink)
        // The last head stands between its column's left edge and the turned-up corner; all heads
        // get smaller if it does not fit there.
        val lastRoom = (g.w - g.curl * 0.85f) - g.header(6).left - 2f * dp
        val lastLabel = m.weekdays.getOrElse(6) { "" }
        val lastW = head.measureText(lastLabel)
        if (lastW > lastRoom && lastRoom > 0f) head.textSize *= lastRoom / lastW
        for (col in 0 until 7) {
            val r = g.header(col)
            val label = m.weekdays.getOrElse(col) { "" }
            val fm = head.fontMetrics
            val tw = head.measureText(label)
            val left = if (col == 6) min(r.centerX() - tw / 2f, r.left + 1f * dp + (lastRoom - tw) / 2f).coerceAtLeast(r.left) else r.centerX() - tw / 2f
            c.drawText(label, left, r.centerY() - (fm.ascent + fm.descent) / 2f, head)
        }

        val numSize = min(min(rowH * 0.40f, g.colW * 0.34f), 17f * dp)
        val num = kit.numeralPaint(numSize, ink.ink)
        val onPhoto = kit.numeralPaint(numSize, 0xFFFFFFFF.toInt()).onPhoto(dp, 1.2f)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink.cell }
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.7f * dp)
            color = ink.cellLine
        }
        val isThisMonth = m.today.year == m.year && m.today.monthValue == m.month
        val r = g.cellRadius
        val inset = line.strokeWidth / 2f
        for (row in 0 until grid.rows) for (col in 0 until 7) {
            val cell = g.cell(grid.rows, row, col)
            val day = grid.dayAt(row, col)
            val outline = RectF(cell.left + inset, cell.top + inset, cell.right - inset, cell.bottom - inset)
            if (day == 0) {
                c.drawRoundRect(outline, r, r, line)
                continue
            }
            val photo = if (m.guidance == null) m.photos[day] else null
            if (photo != null) {
                c.drawPhoto(photo, cell, r)
                // A soft shade under the number.
                val sx = cell.left
                val sy = cell.top
                val rad = numSize * 2.1f
                c.save()
                c.clipRect(cell)
                c.drawCircle(sx, sy, rad, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = RadialGradient(sx, sy, rad, intArrayOf(0x70000000, 0x30000000, 0x00000000), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP)
                })
                c.restore()
            } else {
                c.drawRoundRect(cell, r, r, fill)
                c.drawRoundRect(outline, r, r, line)
            }
            val label = m.digits(day)
            val paint = when {
                photo != null -> onPhoto
                col >= 5 -> num.apply { color = theme }
                else -> num.apply { color = ink.ink }
            }
            paint.getTextBounds(label, 0, label.length, Bounds)
            val pad = min(cell.width(), cell.height()) * 0.11f + 1f * dp
            c.drawText(label, cell.left + pad - Bounds.left, cell.top + pad - Bounds.top, paint)
            if (isThisMonth && day == m.today.dayOfMonth) {
                val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = 2.2f * dp
                    color = theme
                }
                val i = ring.strokeWidth / 2f
                c.drawRoundRect(RectF(cell.left + i, cell.top + i, cell.right - i, cell.bottom - i), r, r, ring)
                if (photo != null) {
                    ring.strokeWidth = max(1f, 0.9f * dp)
                    ring.color = 0xE6FFFFFF.toInt()
                    val j = 2.2f * dp + ring.strokeWidth / 2f
                    c.drawRoundRect(RectF(cell.left + j, cell.top + j, cell.right - j, cell.bottom - j), r * 0.6f, r * 0.6f, ring)
                }
            }
        }
    }

    // ------------------------------------------------------------------------------ curl

    /**
     * The page's top-right corner turned up toward the reader: the sheet underneath in the corner,
     * the curled flap (the back of the page, lit along the fold) and its shadow on the page.
     */
    fun drawCurl(c: Canvas, ink: WidgetInk, w: Float, s: Float, dp: Float) {
        val ax = w - s
        // The sheet under the corner, darker toward the fold where the curl shades it.
        val corner = Path().apply {
            moveTo(ax, 0f)
            lineTo(w, 0f)
            lineTo(w, s)
            close()
        }
        c.drawPath(corner, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(w - s * 0.5f, s * 0.5f, w - s * 0.1f, s * 0.1f,
                blend(ink.under, 0xFF000000.toInt(), if (ink.dark) 0.25f else 0.18f), ink.under, Shader.TileMode.CLAMP)
        })
        // The flap: the corner folded over the page, its tip rounded off like a curl.
        val tip = s * 0.84f
        val flap = Path().apply {
            moveTo(ax, 0f)
            quadTo(w - s * 1.04f, s * 0.46f, w - tip, tip)
            quadTo(w - s * 0.46f, s * 1.04f, w, s)
            close()
        }
        c.drawSoftShadow(flap, s * 0.10f, if (ink.dark) 0.55f else 0.30f, dx = -s * 0.05f, dy = s * 0.07f)
        c.drawPath(flap, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(w - s * 0.5f, s * 0.5f, w - tip, tip,
                intArrayOf(blend(ink.paperBack, 0xFFFFFFFF.toInt(), 0.5f), ink.paperBack, blend(ink.paperBack, 0xFF000000.toInt(), if (ink.dark) 0.22f else 0.10f)),
                floatArrayOf(0f, 0.35f, 1f), Shader.TileMode.CLAMP)
        })
        // A lit edge along the fold.
        c.drawLine(ax + s * 0.04f, s * 0.04f, w - s * 0.04f, s - s * 0.04f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            strokeWidth = max(1f, 0.9f * dp)
            color = if (ink.dark) 0x30FFFFFF else 0xB0FFFFFF.toInt()
        })
        c.drawPath(flap, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.6f * dp)
            color = if (ink.dark) 0x30000000 else 0x1A000000
        })
    }

    // ------------------------------------------------------------------------------ guidance

    /** A quiet label in the middle of [area] (no photo access). */
    fun drawGuidance(c: Canvas, kit: WidgetKit, ink: WidgetInk, area: RectF, text: String, dp: Float) {
        val p = kit.sansPaint(11f * dp, 700, ink.ink)
        p.fitText(text, area.width() - 28 * dp, 8 * dp)
        val label = p.ellipsize(text, area.width() - 28 * dp)
        val tw = p.measureText(label)
        val fm = p.fontMetrics
        val ph = (fm.descent - fm.ascent) + 14 * dp
        val pw = tw + 28 * dp
        val cx = area.centerX()
        val cy = area.centerY()
        val pill = RectF(cx - pw / 2, cy - ph / 2, cx + pw / 2, cy + ph / 2)
        c.drawSoftShadow(pill, ph / 2, 5 * dp, if (ink.dark) 0.5f else 0.16f, dy = 1.5f * dp)
        c.drawRoundRect(pill, ph / 2, ph / 2, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(ink.paper, if (ink.dark) 0xFF000000.toInt() else 0xFFFFFFFF.toInt(), 0.5f) })
        c.drawText(label, cx - tw / 2, cy - (fm.ascent + fm.descent) / 2, p)
    }
}
