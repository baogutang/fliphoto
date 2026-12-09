package app.fliphoto.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.net.Uri
import app.fliphoto.data.Photo
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Photos for the widgets: decoded from the original at the size they are drawn at (EXIF
 * orientation applied by the decoder), cropped the way [coverCrop] says, never a small system
 * thumbnail blown up.
 */

/** Where a portrait picture's crop sits when it has to lose height: near the top, where faces are. */
internal const val PortraitFocusY = 0.3f

/**
 * The part of a [srcW]×[srcH] picture that fills a [dstW]×[dstH] box (in source pixels). A
 * picture wider than the box loses its sides evenly; one taller than the box loses height, evenly
 * for landscape and square pictures, mostly from the bottom for portrait ones ([PortraitFocusY]).
 */
internal fun coverCrop(srcW: Int, srcH: Int, dstW: Float, dstH: Float): RectF =
    coverCropOf(srcW, srcH, dstW, dstH).let { RectF(it.left, it.top, it.right, it.bottom) }

/** A crop of a picture, in its pixels. */
internal data class Crop(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    val width: Float get() = right - left
    val height: Float get() = bottom - top
}

/** [coverCrop] as plain numbers. */
internal fun coverCropOf(srcW: Int, srcH: Int, dstW: Float, dstH: Float): Crop {
    val sw = srcW.coerceAtLeast(1).toFloat()
    val sh = srcH.coerceAtLeast(1).toFloat()
    if (dstW <= 0f || dstH <= 0f) return Crop(0f, 0f, sw, sh)
    val scale = max(dstW / sw, dstH / sh)
    val cw = min(sw, dstW / scale)
    val ch = min(sh, dstH / scale)
    val x = (sw - cw) / 2f
    val focus = if (srcH > srcW) PortraitFocusY else 0.5f
    val y = (sh - ch) * focus
    return Crop(x, y, x + cw, y + ch)
}

/** A picture that fills a 2:1 box without losing most of it: landscape or square. */
internal fun suitsWide(width: Int, height: Int): Boolean = width > 0 && height > 0 && width >= height

/**
 * [items] with the ones that suit a wide box first, each group in its original order (so the
 * memories still take turns by year inside it).
 */
internal fun <T> wideFirst(items: List<T>, suitsWide: (T) -> Boolean): List<T> {
    val (wide, rest) = items.partition(suitsWide)
    return wide + rest
}

/**
 * Decodes [uri] to fill a [w]×[h] box: scaled while decoding to the crop [coverCrop] picks and cut
 * to it, so the result is [w]×[h] (or the whole crop at its own size when the picture is smaller
 * than the box). A software bitmap; null if the picture cannot be read.
 */
internal fun decodeCover(context: Context, uri: Uri, w: Int, h: Int): Bitmap? = runCatching {
    ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
        val sw = info.size.width
        val sh = info.size.height
        val crop = coverCrop(sw, sh, w.toFloat(), h.toFloat())
        val s = min(1f, w / crop.width().coerceAtLeast(1f))
        val tw = (sw * s).roundToInt().coerceAtLeast(1)
        val th = (sh * s).roundToInt().coerceAtLeast(1)
        if (tw != sw || th != sh) decoder.setTargetSize(tw, th)
        decoder.crop = Rect(
            (crop.left * s).roundToInt().coerceIn(0, tw - 1),
            (crop.top * s).roundToInt().coerceIn(0, th - 1),
            (crop.right * s).roundToInt().coerceIn(1, tw),
            (crop.bottom * s).roundToInt().coerceIn(1, th),
        )
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    }
}.getOrNull()

/**
 * A soft, darkened backdrop of [src] filling [w]×[h]: shrunk to a few dozen pixels, blurred and
 * drawn back up with filtering (cheap at any widget size).
 */
internal fun blurredBackdrop(src: Bitmap, w: Int, h: Int, darken: Float): Bitmap {
    val sw = max(6, w / 28)
    val sh = max(4, h / 28)
    val small = widgetBitmap(sw, sh)
    Canvas(small).drawPhoto(src, RectF(0f, 0f, sw.toFloat(), sh.toFloat()))
    boxBlur(small, 2)
    boxBlur(small, 2)
    val out = widgetBitmap(w, h)
    val c = Canvas(out)
    c.drawBitmap(small, Rect(0, 0, sw, sh), RectF(-w * 0.04f, -h * 0.04f, w * 1.04f, h * 1.04f), Paint(Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG))
    small.recycle()
    if (darken > 0f) c.drawColor(withAlpha(0xFF000000.toInt(), darken))
    return out
}

/** In-place box blur of a small bitmap (a few dozen pixels a side). */
private fun boxBlur(bmp: Bitmap, r: Int) {
    val w = bmp.width
    val h = bmp.height
    val px = IntArray(w * h)
    bmp.getPixels(px, 0, w, 0, 0, w, h)
    val tmp = IntArray(w * h)
    fun pass(src: IntArray, dst: IntArray, horizontal: Boolean) {
        val n = if (horizontal) w else h
        val lines = if (horizontal) h else w
        for (line in 0 until lines) {
            for (i in 0 until n) {
                var a = 0; var rr = 0; var g = 0; var b = 0; var cnt = 0
                for (k in -r..r) {
                    val j = (i + k).coerceIn(0, n - 1)
                    val p = if (horizontal) src[line * w + j] else src[j * w + line]
                    a += p ushr 24; rr += (p shr 16) and 0xFF; g += (p shr 8) and 0xFF; b += p and 0xFF; cnt++
                }
                val v = ((a / cnt) shl 24) or ((rr / cnt) shl 16) or ((g / cnt) shl 8) or (b / cnt)
                if (horizontal) dst[line * w + i] = v else dst[i * w + line] = v
            }
        }
    }
    pass(px, tmp, true)
    pass(tmp, px, false)
    bmp.setPixels(px, 0, w, 0, 0, w, h)
}

/**
 * [src] cropped to fill [w]×[h] px (as [coverCrop] picks) and scaled down to it in halving steps,
 * so a large picture shrinks without the shimmer of one big bilinear step. For pictures already in
 * memory (sample photos); library photos are decoded at their size by [decodeCover].
 */
internal fun scaleCover(src: Bitmap, w: Int, h: Int): Bitmap {
    val crop = coverCrop(src.width, src.height, w.toFloat(), h.toFloat())
    var cur = Bitmap.createBitmap(src, crop.left.roundToInt().coerceIn(0, src.width - 1), crop.top.roundToInt().coerceIn(0, src.height - 1),
        crop.width().roundToInt().coerceIn(1, src.width - crop.left.roundToInt().coerceIn(0, src.width - 1)),
        crop.height().roundToInt().coerceIn(1, src.height - crop.top.roundToInt().coerceIn(0, src.height - 1)))
    while (cur.width > w * 2 && cur.height > h * 2) {
        val next = Bitmap.createScaledBitmap(cur, cur.width / 2, cur.height / 2, true)
        if (cur !== src) cur.recycle()
        cur = next
    }
    if (cur.width == w && cur.height == h) return if (cur === src) cur.copy(Bitmap.Config.ARGB_8888, false) else cur
    val out = Bitmap.createScaledBitmap(cur, w.coerceAtLeast(1), h.coerceAtLeast(1), true)
    if (cur !== src && cur !== out) cur.recycle()
    return out
}

/** A photo of the library and the box it is drawn into. */
internal class PhotoRequest(val photo: Photo, val w: Int, val h: Int)
