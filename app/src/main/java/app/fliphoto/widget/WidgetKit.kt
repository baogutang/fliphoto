package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.BlendMode
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Rect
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
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Shared drawing kit for the home-screen widgets: every widget is drawn by the app into plain
 * software ARGB_8888 bitmaps with [android.graphics.Canvas], at the widget's real pixel size, and
 * handed to [android.widget.RemoteViews]. Fonts, paper and cloth grain, the month colours and the
 * text-over-photo helpers live here.
 */

// ------------------------------------------------------------------------------------------ sizes

/**
 * Bytes of bitmaps the system takes in one widget update: 1.5 screens of ARGB, that is 6 bytes a
 * screen pixel (an update over it is refused with an exception).
 */
internal fun widgetBitmapLimit(screenPixels: Long): Long = screenPixels * 6L

/** Share of [widgetBitmapLimit] one update of ours may fill, leaving the rest as a margin. */
internal const val WidgetLimitShare = 0.6

/**
 * Size of the [bitmaps] same-size bitmaps of one update for a widget [w]×[h] px big: the widget's
 * own size while they all fit in [share] of the system's limit, else evenly smaller until they do.
 * Never larger than asked.
 */
internal fun fitWidgetBitmaps(w: Int, h: Int, bitmaps: Float, screenPixels: Long, share: Double = WidgetLimitShare): Pair<Int, Int> {
    val pw = w.coerceAtLeast(1)
    val ph = h.coerceAtLeast(1)
    if (screenPixels <= 0L || bitmaps <= 0f) return pw to ph
    val allowed = widgetBitmapLimit(screenPixels) * share
    val needed = pw.toDouble() * ph * 4.0 * bitmaps
    if (needed <= allowed) return pw to ph
    val s = sqrt(allowed / needed)
    return (pw * s).toInt().coerceAtLeast(1) to (ph * s).toInt().coerceAtLeast(1)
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

/** Pixel size of a widget's bitmaps and how many pixels make one dp in them. */
internal class PxPlan(val w: Int, val h: Int, val dp: Float)

/**
 * Bitmap size for a widget of [size] dp: its real size on screen (dp × density), times [scale]
 * (0.7 on a retry), shrunk only if the [bitmaps] full-size bitmaps of one update would not fit
 * the system's limit with room to spare.
 */
internal fun pxPlan(context: Context, size: WidgetDp, bitmaps: Float, scale: Float, density: Float = context.resources.displayMetrics.density): PxPlan {
    val d = density.coerceAtLeast(1f)
    val (w, h) = fitWidgetBitmaps(
        (size.width * d * scale).roundToInt(),
        (size.height * d * scale).roundToInt(),
        bitmaps,
        WidgetSizes.screenPixels(context),
    )
    return PxPlan(w, h, w / size.width.coerceAtLeast(1f))
}

/** Corner radius to cut into the pictures themselves: only where the launcher does not clip widgets (before Android 12). */
internal fun bakedCorner(dp: Float): Float = if (Build.VERSION.SDK_INT >= 31) 0f else 18f * dp

// ------------------------------------------------------------------------------------------ colours

/** The widgets' paper in light or dark (the calendar and the shelf). */
internal class WidgetInk(val dark: Boolean) {
    /** Warm paper; in the dark a deep warm grey, never black. */
    val paper = if (dark) PaperDark else PaperLight
    /** A hairline on the paper: the paper a few percent deeper. */
    val hairline = if (dark) 0xFF34312D.toInt() else 0xFFEDE8DE.toInt()
    val ink = if (dark) 0xFFEDE8DF.toInt() else 0xFF1F1C18.toInt()
    val inkSoft = if (dark) 0xFFB5AEA3.toInt() else 0xFF6E665B.toInt()
    /** The sheet under the page (seen in the turned-up corner). */
    val under = if (dark) 0xFF1E1C19.toInt() else 0xFFE2DBCE.toInt()
    /** Back of the page on the curled corner. */
    val paperBack = if (dark) 0xFF3A3632.toInt() else 0xFFFFFDF8.toInt()

    /** The month's colour (the app's month palette), as dark or light as this paper needs for large type; see [monthInk]. */
    fun month(month: Int): Int = monthInk(Stage.MonthColors[(month - 1).coerceIn(0, 11)].toArgb(), dark)

    /** The month's colour for small type (the weekend dates, the link, today's dot): 4.5 : 1 on this paper. */
    fun monthType(month: Int): Int = monthInk(Stage.MonthColors[(month - 1).coerceIn(0, 11)].toArgb(), dark, 4.5)

    companion object {
        const val PaperLight = 0xFFF8F4EC.toInt()
        const val PaperDark = 0xFF2A2724.toInt()
    }
}

/**
 * A month colour made to read on the widgets' paper: on light paper it is darkened (mixed with
 * black) until it stands out at least [target] : 1 (3 : 1 for large type, 4.5 : 1 for small), on
 * dark paper lightened (mixed with white) until at least 4.5 : 1, in steps of 2 % and at most
 * 60 %. Contrast is the WCAG ratio of relative luminances; the mix is per sRGB channel, rounded.
 * Colours that already reach the contrast are kept as they are.
 */
internal fun monthInk(base: Int, dark: Boolean, target: Double = if (dark) 4.5 else 3.0): Int {
    val paper = if (dark) WidgetInk.PaperDark else WidgetInk.PaperLight
    val toward = if (dark) 0xFFFFFFFF.toInt() else 0xFF000000.toInt()
    var step = 0
    var c = base
    while (contrastRatio(c, paper) < target && step < 30) {
        step++
        c = mixRgb(base, toward, step * 0.02f)
    }
    return c
}

/** [a] mixed with [b] by [t] per sRGB channel (rounded), opaque. */
internal fun mixRgb(a: Int, b: Int, t: Float): Int {
    fun ch(shift: Int): Int {
        val x = (a ushr shift) and 0xFF
        val y = (b ushr shift) and 0xFF
        return (x + (y - x) * t).roundToInt().coerceIn(0, 255)
    }
    return (0xFF shl 24) or (ch(16) shl 16) or (ch(8) shl 8) or ch(0)
}

/** WCAG relative luminance of an sRGB colour. */
internal fun luminance(c: Int): Double {
    fun lin(v: Int): Double {
        val x = v / 255.0
        return if (x <= 0.04045) x / 12.92 else Math.pow((x + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin((c ushr 16) and 0xFF) + 0.7152 * lin((c ushr 8) and 0xFF) + 0.0722 * lin(c and 0xFF)
}

/** WCAG contrast ratio of two colours (1 … 21). */
internal fun contrastRatio(a: Int, b: Int): Double {
    val la = luminance(a)
    val lb = luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

/** Book cloth: the board colour and the shade of its edges. */
internal class Cloth(val color: Int, val deep: Int) {
    companion object {
        fun of(spine: app.fliphoto.data.BookSpineColor) = Cloth(spine.color.toArgb(), spine.deepColor.toArgb())

        /** A quiet slate linen for books and covers with nothing to show (no photo access). */
        val Quiet = Cloth(0xFF3E4A52.toInt(), 0xFF2B343A.toInt())
    }
}

// ------------------------------------------------------------------------------------------ kit

/**
 * Fonts and baked material tiles. One per process; images are decoded once.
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

    /** [numeralPaint] with lining figures (all on the baseline, as tall as capitals), for dates in a grid and titles. */
    fun liningPaint(size: Float, color: Int, weight: Int = 900): Paint = numeralPaint(size, color).apply {
        fontFeatureSettings = "'lnum' 1"
        if (weight != 900) fontVariationSettings = "'wght' $weight"
    }

    fun sansPaint(size: Float, weight: Int, color: Int): Paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        typeface = sans(weight)
        textSize = size
        this.color = color
        if (weight >= 600) fontVariationSettings = "'wght' $weight"
    }

    /** Paper fill with the paper grain baked in; [scale] sizes the grain to the bitmap. */
    fun paperShader(color: Int, scale: Float): Shader = tileShader(paperTex, color, 0.30f, scale, 1)

    /** Book cloth in [color] with its weave baked in. */
    fun clothShader(color: Int, scale: Float): Shader = tileShader(clothTex, color, 0.55f, scale, 2)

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

// ------------------------------------------------------------------------------------------ drawing

/** A fresh transparent software bitmap for one widget picture. */
internal fun widgetBitmap(width: Int, height: Int): Bitmap =
    Bitmap.createBitmap(width.coerceAtLeast(1), height.coerceAtLeast(1), Bitmap.Config.ARGB_8888)

/** Soft shadow of a rounded rect, blurred in software. */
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

/** Draws [bitmap] filling [dst]: the part [coverCrop] picks (a portrait picture keeps its upper part). */
internal fun Canvas.drawPhoto(bitmap: Bitmap, dst: RectF, paint: Paint = PhotoPaint) {
    if (bitmap.width <= 0 || bitmap.height <= 0 || dst.width() <= 0f || dst.height() <= 0f) return
    val src = coverCrop(bitmap.width, bitmap.height, dst.width(), dst.height())
    drawBitmap(bitmap, Rect(src.left.roundToInt(), src.top.roundToInt(), src.right.roundToInt(), src.bottom.roundToInt()), dst, paint)
}

/** Draws [bitmap] filling a rounded rect. */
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

/** Cuts the corners of a finished picture (only where the launcher does not, see [bakedCorner]). */
internal fun roundCorners(bmp: Bitmap, radius: Float): Bitmap {
    if (radius <= 0.5f) return bmp
    val c = Canvas(bmp)
    val clear = Paint(Paint.ANTI_ALIAS_FLAG).apply { blendMode = BlendMode.DST_IN }
    val mask = widgetBitmap(bmp.width, bmp.height)
    Canvas(mask).drawRoundRect(RectF(0f, 0f, bmp.width.toFloat(), bmp.height.toFloat()), radius, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK })
    c.drawBitmap(mask, 0f, 0f, clear)
    mask.recycle()
    return bmp
}

/**
 * The darkening under text on a photo: a soft elliptical shade from the corner at ([cx], [cy])
 * reaching [rx]×[ry], strongest ([alpha]) at its centre. No solid band.
 */
internal fun Canvas.drawCornerShade(cx: Float, cy: Float, rx: Float, ry: Float, alpha: Float) {
    if (rx <= 0f || ry <= 0f) return
    val a = (alpha * 255).roundToInt().coerceIn(0, 255)
    val shader = RadialGradient(0f, 0f, 1f,
        intArrayOf(Color.argb(a, 0, 0, 0), Color.argb((a * 0.62f).roundToInt(), 0, 0, 0), Color.argb((a * 0.22f).roundToInt(), 0, 0, 0), 0),
        floatArrayOf(0f, 0.42f, 0.72f, 1f), Shader.TileMode.CLAMP)
    shader.setLocalMatrix(Matrix().apply { setScale(rx, ry); postTranslate(cx, cy) })
    drawRect(cx - rx, cy - ry, cx + rx, cy + ry, Paint().apply { this.shader = shader; isDither = true })
}

/** A vertical shade from [top] (at [alpha]) fading out at [bottom] (or the reverse when bottom < top). */
internal fun Canvas.drawEdgeShade(left: Float, right: Float, top: Float, bottom: Float, alpha: Float) {
    val a = (alpha * 255).roundToInt().coerceIn(0, 255)
    val shader = LinearGradient(0f, top, 0f, bottom,
        intArrayOf(Color.argb(a, 0, 0, 0), Color.argb((a * 0.45f).roundToInt(), 0, 0, 0), 0),
        floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP)
    drawRect(left, min(top, bottom), right, max(top, bottom), Paint().apply { this.shader = shader; isDither = true })
}

/** White text with a soft shadow, for photos. */
internal fun Paint.onPhoto(dp: Float, strength: Float = 1f): Paint = apply {
    setShadowLayer(3.5f * dp, 0f, 1f * dp, Color.argb((90 * strength).roundToInt().coerceIn(0, 255), 0, 0, 0))
}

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

/**
 * Text size at which [text] in Playfair numerals is [height] px tall by its real outline (the
 * figures sit low in the font's box) and at most [maxWidth] wide.
 */
internal fun numeralSize(paint: Paint, text: String, height: Float, maxWidth: Float): Float {
    val probe = Paint(paint).apply { textSize = 100f }
    val b = Rect()
    probe.getTextBounds(text, 0, text.length, b)
    val byHeight = 100f * height / b.height().coerceAtLeast(1)
    val byWidth = 100f * maxWidth / probe.measureText(text).coerceAtLeast(1f)
    return min(byHeight, byWidth)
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

/** A software ARGB_8888 copy if [bitmap] is a hardware (or other) bitmap a software canvas cannot draw. */
internal fun softwareBitmap(bitmap: Bitmap?): Bitmap? {
    if (bitmap == null) return null
    if (bitmap.config == Bitmap.Config.ARGB_8888 || bitmap.config == Bitmap.Config.RGB_565) return bitmap
    return runCatching { bitmap.copy(Bitmap.Config.ARGB_8888, false) }.getOrNull()
}
