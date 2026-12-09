package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.BlendMode
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.WindowManager
import androidx.compose.ui.graphics.toArgb
import app.fliphoto.R
import app.fliphoto.stage.Stage
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Shared drawing kit for the home-screen widgets: every widget is drawn by the app into plain
 * software ARGB_8888 bitmaps with [android.graphics.Canvas] and handed to [android.widget.RemoteViews].
 * Fonts, paper and cloth grain, the ground shadow and photo cropping live here, so the widgets
 * look like the books inside the app.
 */

/** Most pixels one widget bitmap may have (≈ 1.9 MB at 4 bytes a pixel). */
internal const val WidgetPixelBudget = 480_000

/** Size of a bitmap fitted into [budget] pixels, keeping the aspect ratio; never upscaled. */
internal fun fitPixelBudget(widthPx: Int, heightPx: Int, budget: Int = WidgetPixelBudget): Pair<Int, Int> {
    val w = widthPx.coerceAtLeast(1)
    val h = heightPx.coerceAtLeast(1)
    val area = w.toLong() * h
    if (area <= budget) return w to h
    val scale = sqrt(budget.toDouble() / area)
    return (w * scale).toInt().coerceAtLeast(1) to (h * scale).toInt().coerceAtLeast(1)
}

/**
 * Pixel budget for each of [bitmaps] bitmaps of one update, so that together they stay well
 * under the system's limit for widget bitmaps (1.5 × the screen in ARGB bytes) and never above
 * [WidgetPixelBudget].
 */
internal fun budgetPerBitmap(screenPixels: Long, bitmaps: Int, budget: Int = WidgetPixelBudget): Int {
    if (screenPixels <= 0L || bitmaps <= 0) return budget
    val limitBytes = screenPixels * 6L
    val perBitmap = (limitBytes * 0.8 / bitmaps / 4).toLong()
    return min(budget.toLong(), perBitmap).toInt().coerceAtLeast(40_000)
}

/** A widget's size on the home screen in dp. */
internal data class WidgetDp(val width: Float, val height: Float) {
    val aspect: Float get() = width / height.coerceAtLeast(1f)
}

internal object WidgetSizes {
    /**
     * The size the widget is shown at in portrait. API 31+ launchers list exact sizes
     * ([AppWidgetManager.OPTION_APPWIDGET_SIZES]); older ones give min/max ranges, of which the
     * portrait size is min width × max height.
     */
    fun of(options: Bundle?, fallback: WidgetDp): WidgetDp {
        if (options == null) return fallback
        val minW = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        val maxH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        if (Build.VERSION.SDK_INT >= 31) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) {
                val target = if (minW > 0 && maxH > 0) SizeF(minW.toFloat(), maxH.toFloat()) else sizes.first()
                val best = sizes.minByOrNull { kotlin.math.abs(it.width - target.width) + kotlin.math.abs(it.height - target.height) }
                if (best != null && best.width > 0f && best.height > 0f) return WidgetDp(best.width, best.height)
            }
        }
        if (minW > 0 && maxH > 0) return WidgetDp(minW.toFloat(), maxH.toFloat())
        return fallback
    }

    /** Real display size in pixels (the system sizes its widget bitmap limit from it). */
    fun screenPixels(context: Context): Long = runCatching {
        val wm = context.getSystemService(WindowManager::class.java)
        val b = wm.maximumWindowMetrics.bounds
        b.width().toLong() * b.height().toLong()
    }.getOrDefault(1080L * 2400L)
}

/** Light or dark rendering of the same widget. */
internal class WidgetInk(val dark: Boolean) {
    /** Front of a page. A touch dimmer in the dark so it does not glare on a night home screen. */
    val page = if (dark) 0xFFE8E6E1.toInt() else Stage.PageFront.toArgb()
    /** Edges of the pages below the top one. */
    val pageEdge = if (dark) 0xFFCFCCC5.toInt() else 0xFFEAE8E3.toInt()
    val pageEdgeLine = if (dark) 0x40000000 else 0x2E000000
    val ink = Stage.PageInk.toArgb()
    val inkSoft = Stage.Paper.inkSoft.toArgb()
    val inkFaint = Stage.Paper.inkFaint.toArgb()
    /** Ink on the widget's own backdrop (outside the book). */
    val stageInk = if (dark) 0xFFECEBE8.toInt() else Stage.Paper.ink.toArgb()
    val stageInkSoft = if (dark) 0xFF9A9A9F.toInt() else Stage.Paper.inkSoft.toArgb()
    val weekend = Stage.WeekendRed.toArgb()
    /** Ground shadow strength; the dark backdrop needs more to show any. */
    val shadow = if (dark) 0.62f else 0.30f
    /** Shelf plank. */
    val shelf = if (dark) 0xFF3A3936.toInt() else 0xFFE2DED6.toInt()
    val shelfEdge = if (dark) 0xFF55534E.toInt() else 0xFFFFFFFF.toInt()
}

internal fun isNight(context: Context): Boolean =
    (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

/**
 * Fonts and baked material tiles. One per process; the textures are decoded once.
 * Thread-safe enough for the single widget executor and the debug lab.
 */
internal class WidgetKit private constructor(context: Context) {
    private val res = context.applicationContext.resources
    val playfair: Typeface = runCatching { res.getFont(R.font.playfair_display) }.getOrDefault(Typeface.SERIF)
    private val sans = HashMap<Int, Typeface>()
    private val paperTex: Bitmap? = decode(R.drawable.tex_paper)
    private val clothTex: Bitmap? = decode(R.drawable.tex_cloth)
    private val tiles = HashMap<Long, Bitmap>()

    private fun decode(id: Int): Bitmap? = runCatching {
        BitmapFactory.decodeResource(res, id, BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inScaled = false
        })
    }.getOrNull()

    /** System sans at an explicit weight (immune to the global "font weight" setting of some phones). */
    @Synchronized
    fun sans(weight: Int): Typeface = sans.getOrPut(weight) { Typeface.create(Typeface.SANS_SERIF, weight, false) }

    /** Heavy serif numerals (Playfair Display Black). */
    fun numeralPaint(size: Float, color: Int): Paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        typeface = playfair
        fontVariationSettings = "'wght' 900"
        textSize = size
        this.color = color
        letterSpacing = -0.01f
    }

    fun sansPaint(size: Float, weight: Int, color: Int): Paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        typeface = sans(weight)
        textSize = size
        this.color = color
    }

    /** Paper fill with the paper grain baked in; [scale] sizes the grain to the bitmap. */
    fun paperShader(color: Int, scale: Float): Shader = tileShader(paperTex, color, 0.35f, scale, 1)

    /** Book cloth in [color] with its weave baked in. */
    fun clothShader(color: Int, scale: Float): Shader = tileShader(clothTex, color, 0.45f, scale, 2)

    @Synchronized
    private fun tileShader(tex: Bitmap?, color: Int, alpha: Float, scale: Float, kind: Int): Shader {
        val key = (kind.toLong() shl 32) or (color.toLong() and 0xFFFFFFFFL)
        val tile = tiles.getOrPut(key) {
            val src = tex ?: return@getOrPut Bitmap.createBitmap(4, 4, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
            val out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            c.drawColor(color)
            c.drawBitmap(src, 0f, 0f, Paint().apply {
                blendMode = BlendMode.OVERLAY
                this.alpha = (alpha * 255).roundToInt()
            })
            out
        }
        return BitmapShader(tile, Shader.TileMode.REPEAT, Shader.TileMode.REPEAT).apply {
            setLocalMatrix(Matrix().apply { setScale(scale, scale) })
        }
    }

    companion object {
        @Volatile private var instance: WidgetKit? = null
        fun get(context: Context): WidgetKit = instance ?: synchronized(this) {
            instance ?: WidgetKit(context).also { instance = it }
        }
    }
}

/** A fresh transparent software bitmap for one widget layer. */
internal fun widgetBitmap(width: Int, height: Int): Bitmap =
    Bitmap.createBitmap(width.coerceAtLeast(1), height.coerceAtLeast(1), Bitmap.Config.ARGB_8888)

/** Soft shadow of a rounded rect, blurred in software (fine for a one-off widget frame). */
internal fun Canvas.drawSoftShadow(rect: RectF, radius: Float, blur: Float, alpha: Float, dx: Float = 0f, dy: Float = 0f) {
    if (blur <= 0.5f || alpha <= 0f) return
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb((alpha * 255).roundToInt().coerceIn(0, 255), 0, 0, 0)
        maskFilter = BlurMaskFilter(blur, BlurMaskFilter.Blur.NORMAL)
    }
    drawRoundRect(RectF(rect.left + dx, rect.top + dy, rect.right + dx, rect.bottom + dy), radius, radius, paint)
}

/** Soft shadow of any path. */
internal fun Canvas.drawSoftShadow(path: Path, blur: Float, alpha: Float, dx: Float = 0f, dy: Float = 0f) {
    if (blur <= 0.5f || alpha <= 0f) return
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb((alpha * 255).roundToInt().coerceIn(0, 255), 0, 0, 0)
        maskFilter = BlurMaskFilter(blur, BlurMaskFilter.Blur.NORMAL)
    }
    save()
    translate(dx, dy)
    drawPath(path, paint)
    restore()
}

/** Draws [bitmap] filling [dst] (centre crop). */
internal fun Canvas.drawPhoto(bitmap: Bitmap, dst: RectF, paint: Paint = PhotoPaint) {
    val bw = bitmap.width.toFloat()
    val bh = bitmap.height.toFloat()
    if (bw <= 0f || bh <= 0f || dst.width() <= 0f || dst.height() <= 0f) return
    val scale = max(dst.width() / bw, dst.height() / bh)
    val cw = dst.width() / scale
    val ch = dst.height() / scale
    val sx = (bw - cw) / 2f
    val sy = (bh - ch) / 2f
    drawBitmap(bitmap, android.graphics.Rect(sx.roundToInt(), sy.roundToInt(), (sx + cw).roundToInt(), (sy + ch).roundToInt()), dst, paint)
}

/** Draws [bitmap] centre-cropped into a rounded rect. */
internal fun Canvas.drawPhoto(bitmap: Bitmap, dst: RectF, radius: Float) {
    if (radius <= 0.5f) {
        drawPhoto(bitmap, dst)
        return
    }
    save()
    clipPath(Path().apply { addRoundRect(dst, radius, radius, Path.Direction.CW) })
    drawPhoto(bitmap, dst)
    restore()
}

internal val PhotoPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG)

/** Text width with the paint's typeface. */
internal fun Paint.width(text: String): Float = measureText(text)

/** Shrinks [paint]'s text size until [text] fits [maxWidth] (never below [minSize]). */
internal fun Paint.fitText(text: String, maxWidth: Float, minSize: Float) {
    var w = measureText(text)
    while (w > maxWidth && textSize > minSize) {
        textSize = max(minSize, textSize * max(0.6f, maxWidth / w * 0.98f))
        w = measureText(text)
    }
}

/** Cuts [text] to fit [maxWidth] with an ellipsis. */
internal fun Paint.ellipsize(text: String, maxWidth: Float): String {
    if (measureText(text) <= maxWidth) return text
    var end = text.length
    while (end > 1 && measureText(text, 0, end) + measureText("…") > maxWidth) end--
    return text.substring(0, end).trimEnd() + "…"
}

/** Linear blend of two ARGB colours. */
internal fun blend(a: Int, b: Int, t: Float): Int {
    val u = t.coerceIn(0f, 1f)
    fun ch(x: Int, y: Int) = (x + (y - x) * u).roundToInt().coerceIn(0, 255)
    return Color.argb(
        ch(Color.alpha(a), Color.alpha(b)),
        ch(Color.red(a), Color.red(b)),
        ch(Color.green(a), Color.green(b)),
        ch(Color.blue(a), Color.blue(b)),
    )
}

internal fun withAlpha(color: Int, alpha: Float): Int =
    (color and 0x00FFFFFF) or ((alpha.coerceIn(0f, 1f) * 255).roundToInt() shl 24)

/** Thumbnail size to ask MediaStore for so a centre crop fills [w]×[h] px (at most 512 px). */
internal fun thumbRequest(w: Float, h: Float): android.util.Size {
    val edge = max(w, h).coerceAtLeast(16f)
    val scale = min(1f, 512f / edge)
    return android.util.Size(ceil(w * scale).toInt().coerceAtLeast(16), ceil(h * scale).toInt().coerceAtLeast(16))
}

/** A software ARGB_8888 copy if [bitmap] is a hardware (or other) bitmap a software canvas cannot draw. */
internal fun softwareBitmap(bitmap: Bitmap?): Bitmap? {
    if (bitmap == null) return null
    if (bitmap.config == Bitmap.Config.ARGB_8888 || bitmap.config == Bitmap.Config.RGB_565) return bitmap
    return runCatching { bitmap.copy(Bitmap.Config.ARGB_8888, false) }.getOrNull()
}
