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
import android.text.TextUtils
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
    /** "This month", a link shown when the page is another month. */
    val backLabel: String?,
    /** Words after the number of days with photos ("days with photos"). */
    val daysLabel: String = "",
    /** The line for a month without photos ("No photos this month"). */
    val emptyLabel: String = "",
    /** The month's cover photo for the column (see [monthCover]), decoded at [CalendarSpots.cover]'s size. */
    val cover: Bitmap? = null,
) {
    fun withCover(bitmap: Bitmap?): CalendarModel = CalendarModel(
        year, month, today, photos, monthName, yearText, numeral, weekdays, digits, note, guidance, backLabel, daysLabel, emptyLabel, bitmap,
    )
}

/** Share of the width taken by the left column (month, name, cover photo). */
internal const val CalendarColumnShare = 0.24f

/** Where the parts of the page fall in a [w]×[h] px widget, [dp] px per dp. */
internal class CalendarGeometry(val w: Int, val h: Int, val dp: Float) {
    private val W = w.toFloat()
    private val H = h.toFloat()
    val tall = H > W * 0.62f
    val columnRight = W * CalendarColumnShare
    val padLeft = 13f * dp
    val gridLeft = columnRight + 2f * dp
    val gridRight = W - 10f * dp
    val top = 9f * dp
    val bottom = H - 10f * dp
    val headerH = (H * 0.085f).coerceIn(13f * dp, 22f * dp)
    val gap = 2f * dp
    val cellRadius = 4.5f * dp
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

    /** The tap area of the turned-up corner: the corner and a margin around it, at least 46 dp a side. */
    val nextSpot: RectF get() {
        val s = max(curl * 1.7f, 46f * dp)
        return RectF(W - s, 0f, W, s)
    }
}

/**
 * Where the column's parts landed on a page, in its px: the month cover photo (null when there is
 * none or no room for one), and the tap areas: [today] over the month's number and name, [back]
 * over the "this month" link (both shown only on another month), [prev] over the "previous month"
 * arrow (at least 40 dp high), [next] over the turned-up corner.
 */
internal class CalendarSpots(val cover: RectF?, val today: RectF, val back: RectF?, val prev: RectF, val next: RectF)

internal object CalendarArt {
    private val Bounds = Rect()

    /** The whole page: paper, month column, the days with their photos, the turned-up corner. */
    fun page(kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        c.drawRect(0f, 0f, g.w.toFloat(), g.h.toFloat(), Paint().apply { shader = kit.paperShader(ink.paper, dp / 2.4f) })
        val theme = ink.month(m.month)
        column(c, kit, ink, g, m, theme, withCover = m.cover != null, numeralShare(kit, g, m, m.cover != null))
        drawGrid(c, kit, ink, g, m, theme)
        m.guidance?.let { drawGuidance(c, kit, ink, g.grid, it, dp) }
        drawCurl(c, ink, g.w.toFloat(), g.curl, dp)
        return roundCorners(bmp, bakedCorner(dp))
    }

    /**
     * Where the page's column puts its parts (the same in light and dark); [withCover]: as if the
     * month's cover photo were there (to learn the size to read it at).
     */
    fun spots(kit: WidgetKit, g: CalendarGeometry, m: CalendarModel, withCover: Boolean = m.cover != null): CalendarSpots =
        column(null, kit, WidgetInk(false), g, m, 0xFF000000.toInt(), withCover, numeralShare(kit, g, m, withCover))

    /**
     * Height of the month's number as a share of the page's: as large as the column allows, a
     * little smaller where that leaves room for the month's cover photo (a long month name on two
     * lines can take its place).
     */
    private fun numeralShare(kit: WidgetKit, g: CalendarGeometry, m: CalendarModel, withCover: Boolean): Float {
        val base = if (g.tall) 0.22f else 0.30f
        if (!withCover || m.photos.isEmpty() || m.guidance != null) return base
        return listOf(base, base * 0.9f, base * 0.8f).firstOrNull { share ->
            column(null, kit, WidgetInk(false), g, m, 0xFF000000.toInt(), true, share).cover != null
        } ?: base
    }

    // ------------------------------------------------------------------------------ left column

    /**
     * The month column, drawn on [c] (or only measured, without one): the month's number as big as
     * the column allows, its name and year over a fine rule; under the rule the "previous month"
     * arrow and the "this month" link, then the month's cover photo standing at the column's foot.
     * Without room for the photo, or without photos, a line of small type says how many days have
     * photos (or that none have), and the arrow stands at the foot.
     */
    private fun column(c: Canvas?, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel, theme: Int, withCover: Boolean, numeralShare: Float): CalendarSpots {
        val dp = g.dp
        val x = g.padLeft
        val innerW = g.columnRight - x - 5f * dp
        val h = g.h.toFloat()
        val foot = h - 10f * dp

        // The month's number, as big as the column allows.
        val num = kit.liningPaint(100f, theme)
        num.textSize = numeralSize(num, m.numeral, h * numeralShare, innerW)
        num.getTextBounds(m.numeral, 0, m.numeral.length, Bounds)
        var y = g.top + 1f * dp
        c?.drawText(m.numeral, x - Bounds.left, y - Bounds.top, num)
        y += Bounds.height() + 7f * dp

        // Month name and year on one line, or two if it would get too small.
        val nameSize = min(h * 0.062f, 13.5f * dp)
        val name = kit.sansPaint(nameSize, 800, ink.ink)
        val year = kit.liningPaint(nameSize * 1.04f, ink.ink)
        val gapW = nameSize * 0.35f
        val oneLine = name.measureText(m.monthName) + gapW + year.measureText(m.yearText)
        val textW: Float
        val s = min(1f, innerW / oneLine)
        if (nameSize * s >= 9f * dp) {
            name.textSize *= s
            year.textSize *= s
            val fm = name.fontMetrics
            y += -fm.ascent
            c?.drawText(m.monthName, x, y, name)
            c?.drawText(m.yearText, x + name.measureText(m.monthName) + gapW * s, y, year)
            textW = name.measureText(m.monthName) + gapW * s + year.measureText(m.yearText)
            y += fm.descent
        } else {
            name.fitText(m.monthName, innerW, 8f * dp)
            val fm = name.fontMetrics
            y += -fm.ascent
            c?.drawText(name.ellipsize(m.monthName, innerW), x, y, name)
            y += fm.descent + year.textSize * 0.95f
            c?.drawText(m.yearText, x, y, year)
            textW = max(min(innerW, name.measureText(m.monthName)), year.measureText(m.yearText))
            y += year.fontMetrics.descent * 0.5f
        }
        // A fine rule under the name.
        y += 4f * dp
        val ruleY = y
        c?.drawRect(x, y, x + textW, y + max(1f, 0.8f * dp), Paint().apply { color = withAlpha(ink.ink, 0.45f) })
        y += 8f * dp
        val ruleEnd = x + textW

        // Small type under the rule: the link back to this month, the line about the photos.
        val typeSize = min(9.5f * dp, nameSize * 0.8f)
        val small = TextPaint(kit.sansPaint(typeSize, 500, ink.inkSoft))
        val link = kit.sansPaint(typeSize, 600, theme)
        val lfm = link.fontMetrics
        val rowH = lfm.descent - lfm.ascent
        val arrowColor = ink.inkSoft
        val hasPhotos = m.guidance == null && m.photos.isNotEmpty()

        // The cover photo, if the month has photos and the column room for one at least 0.6 as
        // high as it is wide (up to 3 : 4), standing on the column's foot.
        val cover: RectF? = if (hasPhotos && withCover) {
            val coverW = g.columnRight - x - 6f * dp
            val room = foot - (y + rowH + 8f * dp)
            val ch = min(room, coverW * 4f / 3f)
            if (ch >= coverW * 0.6f) RectF(x, foot - ch, x + coverW, foot) else null
        } else null

        val back: RectF?
        val prev: RectF
        val noteTop: Float
        val noteBottom: Float
        if (cover != null) {
            // Under the rule: the arrow at the left, the link at the right (each with a tap area
            // at least 40 dp a side, side by side); the photo below.
            val cy = y + rowH / 2f
            drawChevron(c, x + 2.5f * dp, cy, 4.2f * dp, right = false, color = arrowColor, stroke = 1.5f * dp)
            val split = 40f * dp
            val bottom = min(cy + 21f * dp, cover.top - 1f * dp)
            prev = RectF(0f, bottom - 42f * dp, split, bottom)
            back = m.backLabel?.let { label ->
                val room = g.columnRight - 4f * dp - (split + 2f * dp)
                link.fitText(label, room, 7.5f * dp)
                val text = link.ellipsize(label, room)
                val tw = link.measureText(text)
                // Its end under the end of the rule where that leaves it room, else at the column's edge.
                val end = min(g.columnRight - 4f * dp, max(ruleEnd, split + 2f * dp + tw))
                val f = link.fontMetrics
                c?.drawText(text, end - tw, cy - (f.ascent + f.descent) / 2f, link)
                RectF(split, prev.top, g.columnRight + 2f * dp, prev.bottom)
            }
            m.cover?.let { c?.drawPhoto(it, cover, 6f * dp) }
            noteTop = y + rowH + 8f * dp
            noteBottom = cover.top - 8f * dp
        } else {
            // The line about the photos, the link under it, the arrow at the foot.
            val line = when {
                m.guidance != null -> null
                hasPhotos -> "${m.digits(m.photos.size)} ${m.daysLabel}"
                else -> m.emptyLabel
            }
            if (!line.isNullOrBlank()) {
                val layout = StaticLayout.Builder.obtain(line, 0, line.length, small, innerW.toInt().coerceAtLeast(1))
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setLineSpacing(0f, 1.1f)
                    .setEllipsize(TextUtils.TruncateAt.END)
                    .setMaxLines(3)
                    .build()
                if (c != null) {
                    c.save()
                    c.translate(x, y)
                    layout.draw(c)
                    c.restore()
                }
                y += layout.height + 5f * dp
            }
            back = m.backLabel?.let { label ->
                val text = link.ellipsize(label, innerW)
                c?.drawText(text, x, y - lfm.ascent, link)
                val r = RectF(0f, y - 14f * dp, g.columnRight, y + rowH + 14f * dp)
                y += rowH + 5f * dp
                r
            }
            val cy = foot - 4.5f * dp
            drawChevron(c, x + 2.5f * dp, cy, 4.2f * dp, right = false, color = arrowColor, stroke = 1.5f * dp)
            prev = RectF(0f, min(cy - 22f * dp, h - 44f * dp), x + 34f * dp, h)
            noteTop = y + 2f * dp
            noteBottom = prev.top
        }

        // The month's note, where there is room for it.
        if (c != null && m.note.isNotBlank() && m.guidance == null && noteBottom - noteTop > typeSize * 2.6f) {
            val lines = ((noteBottom - noteTop) / (typeSize * 1.3f)).toInt().coerceIn(1, 10)
            val layout = StaticLayout.Builder.obtain(m.note, 0, m.note.length, small, innerW.toInt().coerceAtLeast(1))
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(0f, 1.15f)
                .setEllipsize(TextUtils.TruncateAt.END)
                .setMaxLines(lines)
                .build()
            c.save()
            c.translate(x, noteTop)
            layout.draw(c)
            c.restore()
        }
        // The month's number and name, down to the rule or the arrow's tap area.
        val today = RectF(0f, 0f, g.columnRight, min(ruleY + 3f * dp, prev.top))
        return CalendarSpots(cover, today, back, prev, g.nextSpot)
    }

    private fun drawChevron(c: Canvas?, cx: Float, cy: Float, a: Float, right: Boolean, color: Int, stroke: Float) {
        if (c == null) return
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

    /**
     * The days: a photo for each day that has one, a rounded block with the date in white over a
     * soft shade; the other days only their date on the paper, in the same place in the same 7
     * columns. Weekend dates in the month's colour; today on a dot of it (or, on a photo, inside a
     * ring of it). A hairline of deeper paper between the weeks.
     */
    private fun drawGrid(c: Canvas, kit: WidgetKit, ink: WidgetInk, g: CalendarGeometry, m: CalendarModel, theme: Int) {
        val dp = g.dp
        val grid = CalendarGrid(m.year, m.month)
        val rowH = g.rowH(grid.rows)

        // Weekday heads: small, quiet.
        val head = kit.sansPaint(min(min(g.headerH * 0.46f, g.colW * 0.28f), 10.5f * dp), 500, ink.inkSoft)
        // The last head stands between its column's left edge and the turned-up corner (and the
        // shadow it casts); all heads get smaller if it does not fit there.
        val lastRoom = (g.w - g.curl * 1.25f) - g.header(6).left - 1f * dp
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

        // Hairlines between the weeks.
        val hair = Paint().apply { color = ink.hairline }
        for (row in 1 until grid.rows) {
            val yLine = g.cell(grid.rows, row, 0).top - g.gap / 2f
            c.drawRect(g.gridLeft, yLine - 0.5f, g.gridRight, yLine + max(0.5f, 0.35f * dp), hair)
        }

        val numSize = min(min(rowH * 0.43f, g.colW * 0.32f), 16f * dp)
        val num = kit.liningPaint(numSize, ink.ink, weight = 700)
        val onPhoto = kit.liningPaint(numSize, 0xFFFFFFFF.toInt()).onPhoto(dp, 1.2f)
        val isThisMonth = m.today.year == m.year && m.today.monthValue == m.month
        val r = g.cellRadius
        for (row in 0 until grid.rows) for (col in 0 until 7) {
            val day = grid.dayAt(row, col)
            if (day == 0) continue
            val cell = g.cell(grid.rows, row, col)
            val photo = if (m.guidance == null) m.photos[day] else null
            val isToday = isThisMonth && day == m.today.dayOfMonth
            if (photo != null) {
                c.drawPhoto(photo, cell, r)
                // A soft shade under the number.
                val rad = numSize * 2.1f
                c.save()
                c.clipRect(cell)
                c.drawCircle(cell.left, cell.top, rad, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = RadialGradient(cell.left, cell.top, rad, intArrayOf(0x70000000, 0x30000000, 0x00000000), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP)
                })
                c.restore()
                if (isToday) {
                    val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        style = Paint.Style.STROKE
                        strokeWidth = 2.2f * dp
                        color = theme
                    }
                    val i = -ring.strokeWidth / 2f + 0.6f * dp
                    c.drawRoundRect(RectF(cell.left + i, cell.top + i, cell.right - i, cell.bottom - i), r + 1f * dp, r + 1f * dp, ring)
                }
            }
            val label = m.digits(day)
            val paint = when {
                photo != null -> onPhoto
                isToday -> num.apply { color = 0xFFFFFFFF.toInt() }
                col >= 5 -> num.apply { color = theme }
                else -> num.apply { color = ink.ink }
            }
            paint.getTextBounds(label, 0, label.length, Bounds)
            val pad = min(cell.width(), cell.height()) * 0.11f + 1f * dp
            val tx = cell.left + pad - Bounds.left
            val ty = cell.top + pad - Bounds.top
            if (isToday && photo == null) {
                val cx = tx + Bounds.left + Bounds.width() / 2f
                val cy = ty + Bounds.top + Bounds.height() / 2f
                val rad = max(Bounds.width(), Bounds.height()) / 2f + 3.6f * dp
                c.drawCircle(cx, cy, rad, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = theme })
            }
            c.drawText(label, tx, ty, paint)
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

    /** A quiet label in the middle of [area] (no photo access): the type on a patch of plain paper with a hairline. */
    fun drawGuidance(c: Canvas, kit: WidgetKit, ink: WidgetInk, area: RectF, text: String, dp: Float) {
        val p = kit.sansPaint(11f * dp, 600, ink.ink)
        p.fitText(text, area.width() - 28 * dp, 8 * dp)
        val label = p.ellipsize(text, area.width() - 28 * dp)
        val tw = p.measureText(label)
        val fm = p.fontMetrics
        val ph = (fm.descent - fm.ascent) + 14 * dp
        val pw = tw + 28 * dp
        val cx = area.centerX()
        val cy = area.centerY()
        val pill = RectF(cx - pw / 2, cy - ph / 2, cx + pw / 2, cy + ph / 2)
        c.drawRoundRect(pill, ph / 2, ph / 2, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink.paper })
        c.drawRoundRect(pill, ph / 2, ph / 2, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.7f * dp)
            color = withAlpha(ink.inkSoft, 0.45f)
        })
        c.drawText(label, cx - tw / 2, cy - (fm.ascent + fm.descent) / 2, p)
    }
}
