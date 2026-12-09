package app.fliphoto.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import androidx.compose.ui.graphics.toArgb
import app.fliphoto.data.BookSpineColor
import kotlin.math.max
import kotlin.math.min

/**
 * The app's closed hardcover book ([app.fliphoto.cover.ClosedBook] and
 * [app.fliphoto.cover.CoverFace]) drawn with android.graphics for the widgets: photo cover with
 * the dark arched band and the spine-colour ribbon, hinge groove, front board edge, page block
 * (thicker for bigger books) and back board, and a soft ground shadow.
 */
/** Book cloth: the board colour and the shade of its edges and band tint. */
internal class Cloth(val color: Int, val deep: Int) {
    companion object {
        fun of(spine: BookSpineColor) = Cloth(spine.color.toArgb(), spine.deepColor.toArgb())

        /** A quiet undyed linen for books with nothing to show (no photo access). */
        fun quiet(dark: Boolean) = if (dark) Cloth(0xFF55524D.toInt(), 0xFF3D3B37.toInt()) else Cloth(0xFFCFC9BE.toInt(), 0xFFADA699.toInt())
    }
}

internal class CoverSpec(
    /** Cover photo; null draws the bare cloth board. */
    val photo: Bitmap?,
    val spine: Cloth,
    /** Year (Playfair numerals) or title (bold sans). */
    val title: String,
    val numeral: Boolean,
    /** Smaller line under the title on the band ("3 years ago today", "128 photos"). */
    val subtitle: String? = null,
    /** Debossed into the cloth below the band when there is no photo, or small on the band otherwise. */
    val stamp: String? = null,
    /** Taller band for two lines. */
    val deepBand: Boolean = subtitle != null,
    /** Smallest text size in px (about 8 dp), so small covers stay legible. */
    val minText: Float = 0f,
    /** Size of a folded-down corner at the bottom right (the "turn" mark); 0 for none. */
    val dogEar: Float = 0f,
    /** Paper colour seen under the folded corner. */
    val paper: Int = 0xFFFEFEFE.toInt(),
)

/** Where the parts of a closed book fall inside its box (box = cover + edges, no shadow). */
internal class ClosedBookGeometry(val box: RectF, thickness: Float) {
    val bw = box.width()
    val bh = box.height()
    val coverW = bw * 0.83f
    private val frontEdge = bw * 0.035f
    private val pages = bw * (0.030f + 0.055f * thickness.coerceIn(0f, 1f))
    private val backEdge = bw * 0.026f
    val start = box.left + bw * 0.05f
    val frontRight = box.left + coverW + frontEdge
    val pagesRight = frontRight + pages
    val backRight = pagesRight + backEdge
    val radius = coverW * 0.09f
    val overhang = bh * 0.022f
    val cover = RectF(box.left, box.top, box.left + coverW, box.bottom)
    /** Everything the book covers, for its shadow. */
    val footprint = RectF(box.left, box.top, backRight, box.bottom)
    val lineCount = (3 + thickness * 5).toInt().coerceAtLeast(3)
}

internal object BookArt {
    private const val BandInk = 0xFF151515.toInt()
    private const val CoverInk = 0xFFF7F5F0.toInt()

    /** Ground shadow under a closed book standing on the stage. */
    fun drawShadow(c: Canvas, g: ClosedBookGeometry, ink: WidgetInk, strength: Float = 1f) {
        val blur = g.bw * 0.075f
        c.drawSoftShadow(g.footprint, g.radius, blur, ink.shadow * strength, dx = g.bw * 0.035f, dy = g.bh * 0.045f)
    }

    /** The book body behind the cover: back board, page block with page lines, front board edge. */
    fun drawBody(c: Canvas, kit: WidgetKit, g: ClosedBookGeometry, ink: WidgetInk, spine: Cloth, grain: Float) {
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        fun slab(right: Float, top: Float, bottom: Float) = Path().apply {
            val r = g.radius
            addRoundRect(RectF(g.start, top, right, bottom), floatArrayOf(0f, 0f, r, r, r, r, 0f, 0f), Path.Direction.CW)
        }
        fill.shader = kit.clothShader(spine.deep, grain)
        c.drawPath(slab(g.backRight, g.box.top, g.box.bottom), fill)
        fill.shader = kit.paperShader(ink.page, grain)
        c.drawPath(slab(g.pagesRight, g.box.top + g.overhang, g.box.bottom - g.overhang), fill)
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0x16000000
            strokeWidth = max(1f, g.bw * 0.006f)
        }
        val pages = g.pagesRight - g.frontRight
        for (k in 0 until g.lineCount) {
            val x = g.frontRight + pages * (k + 1) / (g.lineCount + 1)
            c.drawLine(x, g.box.top + g.overhang + g.radius * 0.5f, x, g.box.bottom - g.overhang - g.radius * 0.5f, line)
        }
        fill.shader = kit.clothShader(spine.color, grain)
        c.drawPath(slab(g.frontRight, g.box.top, g.box.bottom), fill)
        line.color = 0x22000000
        line.strokeWidth = max(1f, g.bw * 0.008f)
        c.drawLine(g.frontRight - line.strokeWidth / 2, g.box.top + g.radius, g.frontRight - line.strokeWidth / 2, g.box.bottom - g.radius, line)
    }

    /** Outline of a cover in [r]: nearly square on the spine side, round on the fore-edge. */
    fun coverPath(r: RectF): Path {
        val w = min(r.width(), r.height())
        val s = w * 0.03f
        val e = w * 0.09f
        return Path().apply { addRoundRect(r, floatArrayOf(s, s, e, e, e, e, s, s), Path.Direction.CW) }
    }

    /**
     * The cover face in [r]: photo (or cloth), arched band with the title, ribbon, hinge groove.
     * Text scales with the width.
     */
    fun drawCover(c: Canvas, kit: WidgetKit, r: RectF, spec: CoverSpec, grain: Float) {
        val w = r.width()
        val h = r.height()
        val outline = coverPath(r)
        c.save()
        c.clipPath(outline)
        c.translate(r.left, r.top)
        val local = RectF(0f, 0f, w, h)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        val photo = spec.photo
        if (photo != null) {
            c.drawColor(0xFFF2F2F2.toInt())
            c.drawPhoto(photo, local)
        } else {
            fill.shader = kit.clothShader(spec.spine.color, grain)
            c.drawRect(local, fill)
            fill.shader = null
        }
        // Band: deeper on the spine side, arching up to the fore-edge.
        val deep = spec.deepBand
        val leftY = h * if (deep) 0.405f else 0.315f
        val rightY = h * if (deep) 0.300f else 0.205f
        val ctrlY = h * if (deep) 0.385f else 0.29f
        val band = Path().apply {
            moveTo(0f, 0f)
            lineTo(w, 0f)
            lineTo(w, rightY)
            quadTo(w * 0.52f, ctrlY, 0f, leftY)
            close()
        }
        fill.color = withAlpha(blend(BandInk, spec.spine.deep, 0.20f), 0.94f)
        c.drawPath(band, fill)
        fill.color = 0xFFFFFFFF.toInt()
        fill.shader = kit.clothShader(0xFF808080.toInt(), grain)
        fill.blendMode = android.graphics.BlendMode.OVERLAY
        fill.alpha = 90
        c.drawPath(band, fill)
        fill.shader = null
        fill.blendMode = null
        fill.alpha = 255
        val ribbon = Path().apply {
            moveTo(w, rightY)
            quadTo(w * 0.52f, ctrlY, 0f, leftY)
        }
        c.drawPath(ribbon, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = w * 0.016f
            color = spec.spine.color
        })
        // Hinge groove down the spine side.
        val hinge = Paint().apply {
            shader = LinearGradient(
                w * 0.030f, 0f, w * 0.085f, 0f,
                intArrayOf(0x00000000, 0x38000000, 0x1AFFFFFF, 0x00000000),
                floatArrayOf(0f, 0.45f, 0.62f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        c.drawRect(local, hinge)

        // Title on the band.
        val inset = w * 0.095f
        if (spec.numeral) {
            // Sized and centred by the figures' real outline (Playfair's figures sit low).
            val p = kit.numeralPaint(100f, CoverInk)
            val b = android.graphics.Rect()
            p.getTextBounds(spec.title, 0, spec.title.length, b)
            val byWidth = 100f * (w * if (deep) 0.66f else 0.80f) / p.measureText(spec.title).coerceAtLeast(1f)
            val byHeight = 100f * (h * if (deep) 0.165f else 0.19f) / b.height().coerceAtLeast(1)
            p.textSize = min(byWidth, byHeight)
            p.getTextBounds(spec.title, 0, spec.title.length, b)
            val centerY = h * if (deep) 0.125f else 0.118f
            c.drawText(spec.title, inset - b.left, centerY - b.exactCenterY(), p)
        } else {
            val p = kit.sansPaint(max(w * 0.125f, spec.minText * 1.1f), 800, CoverInk)
            p.fitText(spec.title, w - inset * 1.8f, max(w * 0.085f, spec.minText))
            val text = p.ellipsize(spec.title, w - inset * 1.8f)
            val fm = p.fontMetrics
            val centerY = h * if (deep) 0.125f else 0.112f
            c.drawText(text, inset, centerY - (fm.ascent + fm.descent) / 2f, p)
        }
        spec.subtitle?.let { sub ->
            val p = kit.sansPaint(max(w * 0.075f, spec.minText), 700, withAlpha(CoverInk, 0.86f))
            p.fitText(sub, w - inset * 1.8f, max(w * 0.055f, spec.minText * 0.86f))
            val text = p.ellipsize(sub, w - inset * 1.8f)
            val fm = p.fontMetrics
            c.drawText(text, inset, h * 0.252f - (fm.ascent + fm.descent) / 2f, p)
        }
        spec.stamp?.let { stamp ->
            if (photo == null) {
                // Blind-stamped into the cloth: dark letters with a light lip under them.
                val p = kit.numeralPaint(w * 0.20f, withAlpha(spec.spine.deep, 0.85f))
                p.fitText(stamp, w * 0.66f, w * 0.1f)
                val tw = p.measureText(stamp)
                val x = (w - tw) / 2f + w * 0.02f
                val y = leftY + (h - leftY) * 0.56f
                val lip = kit.numeralPaint(p.textSize, 0x40FFFFFF)
                c.drawText(stamp, x, y + max(1f, w * 0.006f), lip)
                c.drawText(stamp, x, y, p)
            } else {
                val p = kit.numeralPaint(max(w * 0.085f, spec.minText), withAlpha(CoverInk, 0.92f))
                val tw = p.measureText(stamp)
                c.drawText(stamp, w - inset - tw, h * 0.252f + p.textSize * 0.35f, p)
            }
        }
        if (spec.dogEar > 0f) drawDogEar(c, w, h, spec.dogEar, spec.paper)
        c.restore()
    }

    /** The bottom-right corner folded over toward the reader: the mark to turn to the next one. */
    private fun drawDogEar(c: Canvas, w: Float, h: Float, s: Float, paper: Int) {
        // What the fold uncovers: the paper of the page below, in shade.
        val hole = Path().apply {
            moveTo(w - s, h)
            lineTo(w, h - s)
            lineTo(w, h)
            close()
        }
        c.drawPath(hole, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(paper, 0xFF000000.toInt(), 0.16f) })
        // The flap, its back showing, lying over the cover.
        val flap = Path().apply {
            moveTo(w - s, h)
            lineTo(w, h - s)
            lineTo(w - s * 0.93f, h - s * 0.93f)
            close()
        }
        c.drawSoftShadow(flap, s * 0.16f, 0.45f, dx = -s * 0.05f, dy = -s * 0.03f)
        c.drawPath(flap, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(w - s, h - s, w - s * 0.5f, h - s * 0.5f,
                blend(paper, 0xFF000000.toInt(), 0.12f), paper, Shader.TileMode.CLAMP)
        })
    }

    /** Whole closed book: shadow, body, cover. */
    fun drawClosedBook(
        c: Canvas,
        kit: WidgetKit,
        ink: WidgetInk,
        box: RectF,
        spec: CoverSpec,
        thickness: Float,
        grain: Float,
        shadow: Float = 1f,
    ): ClosedBookGeometry {
        val g = ClosedBookGeometry(box, thickness)
        if (shadow > 0f) drawShadow(c, g, ink, shadow)
        drawBody(c, kit, g, ink, spec.spine, grain)
        drawCover(c, kit, g.cover, spec, grain)
        return g
    }

    /** The first page under the cover (what shows while the cover swings open). */
    fun drawFirstPage(c: Canvas, kit: WidgetKit, ink: WidgetInk, r: RectF, grain: Float) {
        val path = coverPath(RectF(r.left, r.top + r.height() * 0.012f, r.right - r.width() * 0.02f, r.bottom - r.height() * 0.012f))
        c.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.page, grain) })
        c.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(r.left, 0f, r.left + r.width() * 0.25f, 0f, 0x22000000, 0x00000000, Shader.TileMode.CLAMP)
        })
    }
}
