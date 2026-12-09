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

    if (maxEdge <= 0) return null
    val pixelBudget = (maxEdge.toLong() * maxEdge).coerceAtMost(8_000_000L)
    val longest = max(bounds.outWidth, bounds.outHeight)
    var sample = 1
    while (sample < (1 shl 30) && (
        longest.toLong() / (sample * 2L) >= maxEdge ||
        ((bounds.outWidth.toLong() + sample - 1L) / sample) * ((bounds.outHeight.toLong() + sample - 1L) / sample) > pixelBudget
    )) {
        sample *= 2
    }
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

    var bitmap = raw
    try {
        val degrees = readOrientationDegrees(context, uri)
        if (degrees != 0f) {
            val matrix = Matrix().apply { postRotate(degrees) }
            val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (rotated !== bitmap) bitmap.recycle()
            bitmap = rotated
        }

        val edge = max(bitmap.width, bitmap.height)
        if (edge > maxEdge) {
            val scale = maxEdge.toFloat() / edge
            val width = (bitmap.width * scale).toInt().coerceAtLeast(1)
            val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
            val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
            if (scaled !== bitmap) bitmap.recycle()
            bitmap = scaled
        }
        return bitmap
    } catch (_: OutOfMemoryError) {
        bitmap.recycle()
        return null
    }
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
