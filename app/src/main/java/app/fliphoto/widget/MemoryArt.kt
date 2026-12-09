package app.fliphoto.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import kotlin.math.max
import kotlin.math.min

/**
 * Where the parts of an "On This Day" picture fall in a [w]×[h] px widget, [dp] px per dp: the
 * memory's photo fills it, except for a narrow strip on the right where the next [cards] memories
 * show their edges, stacked behind it (none when there is only one memory). [wide] for the 4×2
 * widget, else the square one.
 */
internal class MemoryGeometry(val w: Int, val h: Int, val dp: Float, val cards: Int, val wide: Boolean) {
    private val W = w.toFloat()
    private val H = h.toFloat()
    /** Size unit for the text: the height, or half the width of a very tall widget. */
    val unit = if (wide) min(H, W * 0.5f) else min(W, H)
    /** How much of each card behind shows. */
    val step = if (cards == 0) 0f else (if (wide) W * 0.022f else W * 0.028f).coerceAtLeast(5f * dp)
    val radius = if (cards == 0) 0f else (if (wide) 14f else 11f) * dp
    val main = RectF(0f, 0f, if (cards == 0) W else W - cards * step - 1.5f * dp, H)
    private val border = max(1.5f, 1.8f * dp)

    /** Card [k] (1 = right behind the photo): a print a little shorter at each step, its edge showing. */
    fun card(k: Int): RectF {
        val inset = H * (if (wide) 0.05f else 0.055f) * k
        return RectF(main.right - radius - 2f * step, inset, main.right + k * step, H - inset)
    }

    /** The photo on card [k], inside its white border. */
    fun cardPhoto(k: Int): RectF = RectF(card(k)).apply { inset(border, border) }

    /** Pixel box to decode memory [k] at (0: the main photo). */
    fun box(k: Int): Pair<Int, Int> {
        val r = if (k == 0) main else cardPhoto(k.coerceAtMost(cards.coerceAtLeast(1)))
        return kotlin.math.ceil(r.width()).toInt().coerceAtLeast(1) to kotlin.math.ceil(r.height()).toInt().coerceAtLeast(1)
    }
}

/** What an "On This Day" picture says. */
internal class MemoryText(val year: String, val line: String)

internal object MemoryArt {
    private const val CardPaper = 0xFFF8F6F1.toInt()
    private val Bounds = Rect()

    /** The memory filling the widget, the next ones stacked behind its right edge, and its year. */
    fun draw(kit: WidgetKit, g: MemoryGeometry, main: Bitmap, behind: List<Bitmap>, text: MemoryText): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        if (g.cards > 0) {
            // Behind the stack: the photo itself, soft and dark (only its corners show).
            val back = blurredBackdrop(main, g.w, g.h, 0.45f)
            c.drawBitmap(back, 0f, 0f, null)
            back.recycle()
            for (k in g.cards downTo 1) {
                val card = g.card(k)
                c.drawSoftShadow(card, g.radius, 5f * dp, 0.45f, dx = 1.2f * dp)
                c.drawRoundRect(card, g.radius, g.radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blend(CardPaper, 0xFF000000.toInt(), 0.05f * (k - 1)) })
                val photo = behind.getOrNull(k - 1)
                val r = g.cardPhoto(k)
                if (photo != null) c.drawPhoto(photo, r, g.radius * 0.8f)
                // Further cards are further in the shade.
                c.drawRoundRect(r, g.radius * 0.8f, g.radius * 0.8f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = withAlpha(0xFF000000.toInt(), 0.10f + 0.08f * k) })
            }
            val path = Path().apply {
                addRoundRect(g.main, floatArrayOf(0f, 0f, g.radius, g.radius, g.radius, g.radius, 0f, 0f), Path.Direction.CW)
            }
            c.drawSoftShadow(path, 7f * dp, 0.55f, dx = 2f * dp)
            c.save()
            c.clipPath(path)
            c.drawPhoto(main, g.main)
            c.restore()
        } else {
            c.drawPhoto(main, g.main)
        }
        drawTitle(c, kit, g, text, shade = true)
        return roundCorners(bmp, bakedCorner(dp))
    }

    /**
     * No photo to show (no access, or no photos yet): a quiet cloth cover filling the widget with
     * the year, the widget's name and [guidance].
     */
    fun quiet(kit: WidgetKit, g: MemoryGeometry, text: MemoryText, guidance: String): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        val cloth = Cloth.Quiet
        c.drawRect(0f, 0f, g.w.toFloat(), g.h.toFloat(), Paint().apply { shader = kit.clothShader(cloth.color, dp / 2.2f) })
        // Light falling across the cloth from the top left.
        c.drawCornerShade(g.w * 1.0f, g.h * 1.0f, g.w * 1.1f, g.h * 1.3f, 0.35f)
        drawTitle(c, kit, g, text, shade = false)
        val p = kit.sansPaint(min(11.5f * dp, g.unit * 0.075f), 700, 0xFF1F2428.toInt())
        val maxW = g.w - 2 * g.unit * 0.085f - 24f * dp
        p.fitText(guidance, maxW, 8f * dp)
        val label = p.ellipsize(guidance, maxW)
        val fm = p.fontMetrics
        val ph = (fm.descent - fm.ascent) + 13f * dp
        val pill = RectF(g.unit * 0.085f, g.h - g.unit * 0.085f - ph, g.unit * 0.085f + p.measureText(label) + 26f * dp, g.h - g.unit * 0.085f)
        c.drawSoftShadow(pill, ph / 2f, 5f * dp, 0.35f, dy = 1.5f * dp)
        c.drawRoundRect(pill, ph / 2f, ph / 2f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xF2F8F6F1.toInt() })
        c.drawText(label, pill.left + 13f * dp, pill.centerY() - (fm.ascent + fm.descent) / 2f, p)
        return roundCorners(bmp, bakedCorner(dp))
    }

    /** The year in heavy white serif figures, a fine rule, and the line under it, at the top left. */
    private fun drawTitle(c: Canvas, kit: WidgetKit, g: MemoryGeometry, text: MemoryText, shade: Boolean) {
        val dp = g.dp
        val u = g.unit
        val x = u * (if (g.wide) 0.085f else 0.08f)
        val top = u * (if (g.wide) 0.085f else 0.08f)
        val year = kit.numeralPaint(100f, 0xFFFFFFFF.toInt())
        year.textSize = numeralSize(year, text.year, u * (if (g.wide) 0.20f else 0.165f), g.main.width() * (if (g.wide) 0.5f else 0.62f))
        year.getTextBounds(text.year, 0, text.year.length, Bounds)
        val yearW = Bounds.width().toFloat()
        val yearH = Bounds.height().toFloat()
        val ruleY = top + yearH + u * 0.045f
        val line = kit.sansPaint(u * (if (g.wide) 0.078f else 0.072f), 800, 0xFFFFFFFF.toInt())
        line.fitText(text.line, g.main.width() - x * 2f, 8.5f * dp)
        val lineText = line.ellipsize(text.line, g.main.width() - x * 2f)
        val lfm = line.fontMetrics
        val lineBase = ruleY + u * 0.035f - lfm.ascent
        val blockW = max(yearW, line.measureText(lineText))
        val blockBottom = lineBase + lfm.descent
        if (shade) c.drawCornerShade(0f, 0f, max(blockW + x * 2.2f, g.main.width() * 0.42f) * 1.4f, blockBottom * 1.85f, 0.62f)
        year.onPhoto(dp)
        c.drawText(text.year, x - Bounds.left, top - Bounds.top, year)
        val rule = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xEBFFFFFF.toInt()
            setShadowLayer(2f * dp, 0f, 0.5f * dp, 0x40000000)
        }
        c.drawRect(x, ruleY, x + max(yearW, line.measureText(lineText)), ruleY + max(1f, 1.1f * dp), rule)
        line.onPhoto(dp)
        c.drawText(lineText, x, lineBase, line)
    }
}
