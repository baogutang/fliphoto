package app.fliphoto.book

import androidx.compose.runtime.Immutable
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageShader
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import app.fliphoto.data.MonthSpread
import app.fliphoto.data.Photo
import app.fliphoto.stage.LocalizedFormats
import app.fliphoto.stage.Stage
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** The photo shown in one day cell, and how many photos that day has. */
@Immutable
internal class DayCover(val day: Int, val photo: Photo, val count: Int)

/** What one spread shows. */
@Immutable
internal sealed interface PageModel

@Immutable
internal data class CoverModel(
    val title: String,
    val isYear: Boolean,
    val color: Color,
    val deepColor: Color,
) : PageModel

@Immutable
internal data class MonthModel(val spread: MonthSpread) : PageModel

/** Positions of the header pieces of one month (flat spread coords). */
internal class HeaderLayout(
    val nameX: Float,
    val yearX: Float,
    val indexCenters: FloatArray,
    val indexWidths: FloatArray,
    val numeralX: Float,
    /** 0 = regular sizes; 1 = smaller index; 2–3 = smaller index and progressively smaller month names. */
    val compact: Int,
)

/**
 * Metrics, text cache and the draw routines for spread content. Everything is in flat spread
 * coordinates: x 0..[spreadW], y 0..[pageH], the spine at x = h.
 *
 * Drawing happens only when a spread is (re)recorded into its layers, never per frame.
 */
internal class SpreadStyle(
    val geom: BookGeometry,
    private val density: Density,
    private val measurer: TextMeasurer,
    paperTex: ImageBitmap,
    private val clothTex: ImageBitmap,
    private val formats: LocalizedFormats,
) {
    val w = geom.width
    val s = geom.spreadW
    val p = geom.pageH
    val h = geom.h

    val marginX = 0.057f * s
    val gridLeft = marginX
    val gridRight = s - marginX
    val gridTop = 0.284f * p
    val gridBottom = 0.948f * p
    val colW = (gridRight - gridLeft) / 7f
    val rowH = (gridBottom - gridTop) / 6f
    val chipTop = 0.212f * p
    val chipBottom = 0.266f * p
    val line = max(1.4f, 0.0021f * w)

    private fun sp(px: Float) = with(density) { px.toSp() }

    private val monthStyle = Stage.title(sp(0.066f * w), chinese = formats.chinese)
    private val monthCompactStyle = Stage.title(sp(0.057f * w), chinese = formats.chinese)
    private val monthSmallStyle = Stage.title(sp(0.048f * w), chinese = formats.chinese)
    private val yearStyle = Stage.numeral(sp(0.027f * w))
    private val indexStyle = Stage.body(sp(0.0122f * w))
    private val indexCompactStyle = Stage.body(sp(0.0102f * w))
    private val indexStrongStyle = sans(0.0122f * w, FontWeight.ExtraBold)
    private val indexStrongCompactStyle = sans(0.0102f * w, FontWeight.ExtraBold)
    private val numeralStyle = Stage.numeral(sp(0.064f * w))
    private val weekStyle = sans(0.0165f * w, FontWeight.Medium)
    private val dayStyle = sans(0.0245f * w, FontWeight.Medium)
    private val badgeStyle = sans(0.0135f * w, FontWeight.Bold)
    private val coverYearStyle = Stage.numeral(sp(0.235f * w))
    private val coverTitleStyle = Stage.title(sp(0.085f * w), chinese = formats.chinese).copy(textAlign = TextAlign.Center)

    private fun sans(px: Float, weight: FontWeight) =
        TextStyle(fontFamily = Stage.SansFamily, fontWeight = weight, fontSize = sp(px))

    private val cache = ConcurrentHashMap<String, TextLayoutResult>()

    private fun text(tag: Char, value: String, style: TextStyle): TextLayoutResult =
        cache.getOrPut("$tag$value") {
            measurer.measure(value, style, softWrap = false, maxLines = 1)
        }

    fun dayText(day: Int) = text('d', formats.digits(day), dayStyle)

    /** Paper with grain baked in: one bitmap-shader fill, no per-draw blending. */
    val paperBrush: Brush = ShaderBrush(
        ImageShader(bakeTile(Stage.PageFront, paperTex, 0.35f), TileMode.Repeated, TileMode.Repeated),
    )

    private val clothBrushes = HashMap<Color, Brush>()

    fun clothBrush(color: Color): Brush = clothBrushes.getOrPut(color) {
        ShaderBrush(ImageShader(bakeTile(color, clothTex, 0.45f), TileMode.Repeated, TileMode.Repeated))
    }

    private val creaseBrush = Brush.horizontalGradient(
        0f to Color.Transparent,
        0.62f to Color.Black.copy(alpha = 0.055f),
        0.70f to Color.Black.copy(alpha = 0.075f),
        0.72f to Color.White.copy(alpha = 0.10f),
        0.78f to Color.Black.copy(alpha = 0.035f),
        1f to Color.Transparent,
        startX = h - 0.055f * s,
        endX = h + 0.022f * s,
    )

    /** Dark glow behind a day number on a photo; one shader for every cell (drawn translated). */
    private val scrimR = 0.05f * w
    private val scrimBrush = Brush.radialGradient(
        0f to Color.Black.copy(alpha = 0.40f),
        1f to Color.Transparent,
        center = Offset.Zero,
        radius = scrimR,
    )

    private val headerCache = ConcurrentHashMap<Long, HeaderLayout>()

    /**
     * Lays out every text [months] will need (headers, day numbers, weekdays, badges), nearest
     * first. Meant for a background thread at book open, so recording a spread never waits on
     * text layout (the first layout of CJK text in a new style costs a few ms).
     */
    fun prewarm(months: List<MonthSpread>) {
        for (d in 1..31) dayText(d)
        for (c in 0 until 7) text('w', formats.weekdays[c], weekStyle)
        for (m in months) {
            val hl = header(m.month, m.year)
            monthText(m.month, hl.compact)
            indexText(m.month, hl.compact, strong = true)
        }
        for (b in 2..99) text('b', formats.digits(b), badgeStyle)
    }

    fun header(month: Int, year: Int): HeaderLayout = headerCache.getOrPut(year * 100L + month) {
        val yr = text('y', formats.digits(year), yearStyle)
        val num = text('n', formats.digits(month, 2), numeralStyle)
        val nameX = marginX + 0.003f * s
        val numeralX = s - marginX - num.size.width - 0.002f * s
        val gap = 0.016f * w
        var result: HeaderLayout? = null
        for (compact in 0..3) {
            val name = monthText(month, compact)
            val yearX = nameX + name.size.width + 0.012f * w
            val x0 = yearX + yr.size.width + 0.02f * w
            val x1 = numeralX - 0.02f * w
            val widths = FloatArray(12) { indexText(it + 1, compact, strong = it + 1 == month).size.width.toFloat() }
            val centers = FloatArray(12)
            val minGap = spreadIndex(widths, centers, x0, h - gap, h + gap, x1)
            result = HeaderLayout(nameX, yearX, centers, widths, numeralX, compact)
            if (minGap >= 0.0062f * w) break
        }
        result!!
    }

    private fun monthText(month: Int, compact: Int) =
        when (compact) {
            0, 1 -> text('m', formats.month(month), monthStyle)
            2 -> text('M', formats.month(month), monthCompactStyle)
            else -> text('q', formats.month(month), monthSmallStyle)
        }

    private fun indexText(month: Int, compact: Int, strong: Boolean = false): TextLayoutResult {
        val small = compact >= 1
        val tag = if (small) (if (strong) 'J' else 'j') else (if (strong) 'I' else 'i')
        val style = if (small) (if (strong) indexStrongCompactStyle else indexCompactStyle)
        else (if (strong) indexStrongStyle else indexStyle)
        return text(tag, formats.month(month, short = true), style)
    }

    /**
     * Splits the 12 index labels between the left page ([l0]..[l1]) and the right page
     * ([r0]..[r1]) so the spacing is as even as possible, spacing labels evenly inside each side.
     * Returns the smallest gap between labels.
     */
    private fun spreadIndex(widths: FloatArray, centers: FloatArray, l0: Float, l1: Float, r0: Float, r1: Float): Float {
        val availL = l1 - l0
        val availR = r1 - r0
        var bestN = 0
        var bestGap = -Float.MAX_VALUE
        for (n in 0..12) {
            var sumL = 0f
            var sumR = 0f
            for (i in 0 until 12) if (i < n) sumL += widths[i] else sumR += widths[i]
            val gl = if (n > 0) (availL - sumL) / n else if (availL >= 0f) Float.MAX_VALUE else -Float.MAX_VALUE
            val gr = if (n < 12) (availR - sumR) / (12 - n) else Float.MAX_VALUE
            val g = min(gl, gr)
            if (g > bestGap) {
                bestGap = g
                bestN = n
            }
        }
        fun place(from: Int, to: Int, start: Float, avail: Float) {
            if (to <= from) return
            var sum = 0f
            for (i in from until to) sum += widths[i]
            val g = (avail - sum) / (to - from)
            var x = start + g / 2f
            for (i in from until to) {
                centers[i] = x + widths[i] / 2f
                x += widths[i] + g
            }
        }
        place(0, bestN, l0, availL)
        place(bestN, 12, r0, availR)
        return bestGap
    }

    // ---- month -----------------------------------------------------------------------------------

    fun cellRect(index: Int): Rect {
        val row = index / 7
        val col = index % 7
        val l = gridLeft + col * colW
        val t = gridTop + row * rowH
        return Rect(l, t, l + colW, t + rowH)
    }

    /**
     * Draws month [m]. Only what overlaps x in [[x0], [x1]] is drawn: each half page is recorded
     * on its own, and skipping the other half's ops halves the recording work.
     */
    fun DrawScope.drawMonth(
        m: MonthSpread,
        covers: Map<Int, DayCover>,
        images: Map<Long, ImageBitmap>,
        todayDay: Int,
        x0: Float = 0f,
        x1: Float = s,
    ) {
        fun vis(l: Float, r: Float) = r >= x0 && l <= x1
        val theme = Stage.monthColor(m.month)
        drawPath(geom.spreadShape, paperBrush)

        BookDiagnostics.section(0)
        // Header: month name, year, month index, big month number.
        val hl = header(m.month, m.year)
        val name = monthText(m.month, hl.compact)
        if (vis(hl.nameX, hl.nameX + name.size.width)) {
            drawText(name, theme, topLeft = Offset(hl.nameX, 0.168f * p - name.firstBaseline))
        }
        val yr = text('y', formats.digits(m.year), yearStyle)
        if (vis(hl.yearX, hl.yearX + yr.size.width)) {
            drawText(yr, theme.copy(alpha = 0.62f), topLeft = Offset(hl.yearX, 0.158f * p - yr.firstBaseline))
        }
        for (i in 0 until 12) {
            val current = i == m.month - 1
            val t = indexText(i + 1, hl.compact, current)
            val l = hl.indexCenters[i] - t.size.width / 2f
            if (!vis(l, l + t.size.width)) continue
            drawText(t, if (current) theme else Stage.Paper.inkFaint, topLeft = Offset(l, 0.150f * p - t.firstBaseline))
        }
        val num = text('n', formats.digits(m.month, 2), numeralStyle)
        if (vis(hl.numeralX, hl.numeralX + num.size.width)) {
            drawText(num, theme, topLeft = Offset(hl.numeralX, 0.163f * p - num.firstBaseline))
        }

        BookDiagnostics.section(1)
        // Weekday chips.
        val chipH = chipBottom - chipTop
        val chipGap = 0.0045f * s
        val chipColor = theme.copy(alpha = 0.15f)
        for (c in 0 until 7) {
            val l = gridLeft + c * colW + chipGap
            if (!vis(l, l + colW - 2 * chipGap)) continue
            drawRoundRect(
                color = chipColor,
                topLeft = Offset(l, chipTop),
                size = Size(colW - 2 * chipGap, chipH),
                cornerRadius = CornerRadius(chipH * 0.34f),
            )
            val t = text('w', formats.weekdays[c], weekStyle)
            drawText(
                t,
                theme,
                topLeft = Offset(l + (colW - 2 * chipGap - t.size.width) / 2f, chipTop + (chipH - t.size.height) / 2f),
            )
        }

        BookDiagnostics.section(2)
        // Day cells: photos first, then grid lines over them, then numbers.
        val first = m.firstDayOfWeekMon
        val placeholder = theme.copy(alpha = 0.10f)
        for (day in 1..m.daysInMonth) {
            val cover = covers[day] ?: continue
            val r = cellRect(first + day - 1)
            if (!vis(r.left, r.right)) continue
            val inset = line * 0.5f
            val dst = Rect(r.left + inset, r.top + inset, r.right - inset, r.bottom - inset)
            val img = images[cover.photo.id]
            if (img != null) {
                drawCover(img, dst)
            } else {
                drawRect(placeholder, dst.topLeft, dst.size)
            }
        }
        BookDiagnostics.section(3)
        val lineColor = theme.copy(alpha = 0.24f)
        val lx0 = max(gridLeft, x0 - line)
        val lx1 = min(gridRight, x1 + line)
        for (r in 0..6) {
            val y = gridTop + r * rowH
            drawLine(lineColor, Offset(lx0, y), Offset(lx1, y), line)
        }
        for (c in 0..7) {
            val x = gridLeft + c * colW
            if (!vis(x - line, x + line)) continue
            drawLine(lineColor, Offset(x, gridTop), Offset(x, gridBottom), line)
        }
        BookDiagnostics.section(4)
        for (day in 1..m.daysInMonth) {
            val idx = first + day - 1
            val r = cellRect(idx)
            if (!vis(r.left, r.right)) continue
            val col = idx % 7
            val cover = covers[day]
            val t = dayText(day)
            val right = r.right - 0.0115f * w
            val baseline = r.top + 0.029f * w
            val tl = Offset(right - t.size.width, baseline - t.firstBaseline)
            val cx = right - t.size.width / 2f
            val cy = baseline - t.firstBaseline * 0.36f
            if (cover != null) {
                clipRect(r.left, r.top, r.right, r.bottom) {
                    translate(cx, cy) { drawCircle(scrimBrush, radius = scrimR, center = Offset.Zero) }
                }
            }
            val color = when {
                cover != null -> Color.White
                col >= 5 -> Stage.WeekendRed
                else -> Stage.PageInk
            }
            if (day == todayDay) {
                val rad = max(t.size.width.toFloat(), t.firstBaseline * 0.72f) / 2f + 0.0062f * w
                drawCircle(
                    if (cover != null) Color.White else theme,
                    radius = rad,
                    center = Offset(cx, cy),
                    style = Stroke(width = max(1.6f, 0.0026f * w)),
                )
            }
            drawText(t, color, topLeft = tl)
            if (cover != null) drawCellMarks(cover, r)
        }

        BookDiagnostics.section(5)
        // The gutter: a soft fold shadow and a thin highlight on the spine.
        drawRect(creaseBrush, topLeft = Offset(h - 0.055f * s, 0f), size = Size(0.077f * s, p))
        BookDiagnostics.section(6)
    }

    /** Small extras on a photo cell: how many photos that day, and a play mark for video. */
    private fun DrawScope.drawCellMarks(cover: DayCover, r: Rect) {
        var x = r.left + 0.0075f * w
        val bottom = r.bottom - 0.0065f * w
        if (cover.count > 1) {
            val t = text('b', formats.digits(cover.count), badgeStyle)
            val padX = 0.0055f * w
            val bh = t.size.height * 0.92f
            val bw = max(t.size.width + 2 * padX, bh)
            drawRoundRect(
                Color.Black.copy(alpha = 0.42f),
                topLeft = Offset(x, bottom - bh),
                size = Size(bw, bh),
                cornerRadius = CornerRadius(bh / 2f),
            )
            drawText(
                t,
                Color.White,
                topLeft = Offset(x + (bw - t.size.width) / 2f, bottom - bh + (bh - t.size.height) / 2f),
            )
            x += bw + 0.004f * w
        }
        if (cover.photo.isVideo) {
            val s = 0.0135f * w
            val cy = bottom - s * 0.62f
            val path = Path().apply {
                moveTo(x + s * 0.12f, cy - s * 0.5f)
                lineTo(x + s * 0.98f, cy)
                lineTo(x + s * 0.12f, cy + s * 0.5f)
                close()
            }
            drawPath(path, Color.Black.copy(alpha = 0.35f), style = Stroke(width = s * 0.28f))
            drawPath(path, Color.White)
        }
    }

    private fun DrawScope.drawCover(img: ImageBitmap, dst: Rect) {
        val iw = img.width.toFloat()
        val ih = img.height.toFloat()
        if (iw <= 0f || ih <= 0f) return
        val dstA = dst.width / dst.height
        val srcA = iw / ih
        val sw: Float
        val sh: Float
        if (srcA > dstA) {
            sh = ih
            sw = ih * dstA
        } else {
            sw = iw
            sh = iw / dstA
        }
        val sx = (iw - sw) / 2f
        val sy = (ih - sh) / 2f
        drawImage(
            img,
            srcOffset = IntOffset(sx.roundToInt(), sy.roundToInt()),
            srcSize = IntSize(sw.roundToInt().coerceAtLeast(1), sh.roundToInt().coerceAtLeast(1)),
            dstOffset = IntOffset(dst.left.roundToInt(), dst.top.roundToInt()),
            dstSize = IntSize(dst.width.roundToInt(), dst.height.roundToInt()),
            filterQuality = FilterQuality.Low,
        )
    }

    // ---- cover -----------------------------------------------------------------------------------

    fun DrawScope.drawCoverSpread(c: CoverModel) {
        drawPath(geom.spreadShape, clothBrush(c.color))
        if (c.isYear) {
            val t = text('Y', c.title, coverYearStyle)
            drawText(
                t,
                Color.White.copy(alpha = 0.86f),
                topLeft = Offset((s - t.size.width) / 2f, p / 2f - t.firstBaseline * 0.64f),
            )
        } else {
            val t = measurer.measure(
                c.title,
                coverTitleStyle,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                constraints = Constraints(maxWidth = (s * 0.8f).roundToInt()),
            )
            drawText(t, Color.White.copy(alpha = 0.92f), topLeft = Offset((s - t.size.width) / 2f, (p - t.size.height) / 2f))
        }
        // Spine of the board: a darker groove with a lit edge.
        drawRect(
            Brush.horizontalGradient(
                0f to Color.Transparent,
                0.45f to Color.Black.copy(alpha = 0.12f),
                0.5f to Color.White.copy(alpha = 0.10f),
                0.56f to Color.Black.copy(alpha = 0.06f),
                1f to Color.Transparent,
                startX = h - 0.03f * s,
                endX = h + 0.03f * s,
            ),
            topLeft = Offset(h - 0.03f * s, 0f),
            size = Size(0.06f * s, p),
        )
    }

    // ---- hit testing -------------------------------------------------------------------------------

    /** Day under flat point (x, y) of month [m], or 0. */
    fun dayAt(m: MonthSpread, x: Float, y: Float): Int {
        if (x < gridLeft || x >= gridRight || y < gridTop || y >= gridBottom) return 0
        val col = ((x - gridLeft) / colW).toInt().coerceIn(0, 6)
        val row = ((y - gridTop) / rowH).toInt().coerceIn(0, 5)
        val day = row * 7 + col - m.firstDayOfWeekMon + 1
        return if (day in 1..m.daysInMonth) day else 0
    }

    fun dayRect(m: MonthSpread, day: Int): Rect = cellRect(m.firstDayOfWeekMon + day - 1)

    /** Month (1..12) of the header index under flat point (x, y), or 0. */
    fun indexAt(m: MonthSpread, x: Float, y: Float): Int {
        if (y < 0.08f * p || y > 0.205f * p) return 0
        val hl = header(m.month, m.year)
        var best = 0
        var bestD = Float.MAX_VALUE
        for (i in 0 until 12) {
            val d = kotlin.math.abs(x - hl.indexCenters[i])
            val half = max(hl.indexWidths[i] / 2f + 0.008f * w, 0.018f * w)
            if (d <= half && d < bestD) {
                bestD = d
                best = i + 1
            }
        }
        return best
    }

    companion object {
        /** Bakes a texture over a flat colour (overlay blend) into one tile. */
        fun bakeTile(base: Color, tex: ImageBitmap, alpha: Float): ImageBitmap {
            val out = ImageBitmap(tex.width, tex.height)
            val c = Canvas(out)
            c.drawRect(0f, 0f, tex.width.toFloat(), tex.height.toFloat(), Paint().apply { color = base })
            c.drawImageRect(
                tex,
                dstSize = IntSize(tex.width, tex.height),
                paint = Paint().apply {
                    blendMode = BlendMode.Overlay
                    this.alpha = alpha
                },
            )
            return out
        }

        /** Pixel size to request for [photo] so a centre crop fills a [cw]×[ch] cell. */
        fun requestSize(photo: Photo, cw: Float, ch: Float): IntSize {
            val a = photo.aspectRatio.takeIf { it > 0.05f && it < 20f } ?: 0.75f
            val cellA = cw / ch
            val (rw, rh) = if (a >= cellA) ch * a to ch else cw to cw / a
            val scale = min(1f, 640f / max(rw, rh))
            return IntSize((rw * scale).roundToInt().coerceAtLeast(1), (rh * scale).roundToInt().coerceAtLeast(1))
        }
    }
}
