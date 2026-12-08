package app.fliphoto.cover

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * Soft drop shadows rendered once (software blur, quarter resolution) and reused as a plain
 * image. Drawing it costs one textured quad per frame — no per-frame blur, no offscreen pass.
 */
internal object BookShadow {
    /** The bitmap covers the rect plus this many blur radii on every side. */
    const val PadInRadii = 2.2f
    private const val Downscale = 4f

    private val cache = HashMap<Long, ImageBitmap>()

    /**
     * A black rounded rect of [widthPx] × [heightPx] with corner [cornerPx], blurred by
     * [blurPx]. The returned image represents an area of `size + 2 · pad` where
     * `pad = blurPx · PadInRadii`, centred on the rect.
     */
    fun get(widthPx: Int, heightPx: Int, cornerPx: Float, blurPx: Float): ImageBitmap {
        val key = (widthPx.toLong() shl 40) or (heightPx.toLong() shl 20) or blurPx.roundToInt().toLong()
        cache[key]?.let { return it }
        val pad = blurPx * PadInRadii
        val bw = ceil((widthPx + 2 * pad) / Downscale).toInt().coerceAtLeast(1)
        val bh = ceil((heightPx + 2 * pad) / Downscale).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.BLACK
            maskFilter = BlurMaskFilter((blurPx / Downscale).coerceAtLeast(0.5f), BlurMaskFilter.Blur.NORMAL)
        }
        val p = pad / Downscale
        val r = RectF(p, p, p + widthPx / Downscale, p + heightPx / Downscale)
        canvas.drawRoundRect(r, cornerPx / Downscale, cornerPx / Downscale, paint)
        val image = bitmap.asImageBitmap()
        if (cache.size > 24) cache.clear()
        cache[key] = image
        return image
    }
}
