package app.fliphoto.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import kotlin.math.max

/**
 * Decodes [uri] upright (EXIF orientation applied) with its longest edge at most [maxEdge], so a
 * 48 MP photo never lands in memory at full size. Null if the image cannot be read.
 */
fun decodeOrientedBitmap(context: Context, uri: Uri, maxEdge: Int): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    runCatching {
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
    }
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

    var sample = 1
    while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxEdge) sample *= 2
    val raw = runCatching {
        context.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(
                it,
                null,
                BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                },
            )
        }
    }.getOrNull() ?: return null

    val rot = readOrientationDegrees(context, uri)
    val oriented = if (rot != 0f) {
        val m = Matrix().apply { postRotate(rot) }
        val rotated = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true)
        if (rotated !== raw) raw.recycle()
        rotated
    } else {
        raw
    }

    val longest = max(oriented.width, oriented.height)
    if (longest <= maxEdge) return oriented
    val scale = maxEdge.toFloat() / longest
    val nw = (oriented.width * scale).toInt().coerceAtLeast(1)
    val nh = (oriented.height * scale).toInt().coerceAtLeast(1)
    val scaled = Bitmap.createScaledBitmap(oriented, nw, nh, true)
    if (scaled !== oriented) oriented.recycle()
    return scaled
}

private fun readOrientationDegrees(context: Context, uri: Uri): Float = runCatching {
    context.contentResolver.openInputStream(uri)?.use { stream ->
        when (ExifInterface(stream).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
    } ?: 0f
}.getOrDefault(0f)
