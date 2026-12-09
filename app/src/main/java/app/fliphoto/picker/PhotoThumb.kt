package app.fliphoto.picker

import android.graphics.drawable.BitmapDrawable
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import app.fliphoto.data.Photo
import coil.imageLoader
import coil.memory.MemoryCache
import coil.request.ImageRequest
import kotlin.math.max as maxOf
import kotlin.math.roundToInt

/** Colour shown while a thumbnail is on its way. */
internal val ThumbPlaceholder = Color(0xFFE4E4E6)

@Stable
private class ThumbHolder(initial: ImageBitmap?) {
    val initial: ImageBitmap? = initial
    var bitmap: ImageBitmap? by mutableStateOf(initial)
}

private fun thumbKey(photo: Photo, sizePx: Int) = gridThumbKeyPrefix(photo) + sizePx

/** Start of the image-loader cache keys of [photo]'s grid thumbnails (any size). */
internal fun gridThumbKeyPrefix(photo: Photo) = "thumb:${photo.id}:"

/**
 * A square-cropped thumbnail asked from the image loader at exactly [sizePx] (the fast system
 * thumbnail path serves anything up to 680 px).
 *
 * Built for long grids: one node, no painter. A thumbnail the memory cache already has is a plain
 * bitmap on the first frame; otherwise it arrives through a state that is read only while drawing,
 * so its arrival re-draws this node and recomposes nothing. A cell that scrolls away cancels its
 * request.
 */
@Composable
fun PhotoThumb(photo: Photo, sizePx: Int, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val holder = remember(photo.id, sizePx) {
        val cached = context.imageLoader.memoryCache?.get(MemoryCache.Key(thumbKey(photo, sizePx)))?.bitmap
        ThumbHolder(cached?.asImageBitmap())
    }
    if (holder.initial == null) {
        LaunchedEffect(holder) {
            val request = ImageRequest.Builder(context)
                .data(photo.uri)
                .size(sizePx)
                .memoryCacheKey(thumbKey(photo, sizePx))
                .build()
            val drawable = runCatching { context.imageLoader.execute(request).drawable }.getOrNull()
            val bmp = (drawable as? BitmapDrawable)?.bitmap
            if (bmp != null) holder.bitmap = bmp.asImageBitmap()
        }
    }
    Spacer(
        modifier.drawBehind {
            drawRect(ThumbPlaceholder)
            val bmp = holder.bitmap ?: return@drawBehind
            // Centre-crop into the box.
            val scale = maxOf(size.width / bmp.width, size.height / bmp.height)
            val cw = (size.width / scale).roundToInt().coerceIn(1, bmp.width)
            val ch = (size.height / scale).roundToInt().coerceIn(1, bmp.height)
            drawImage(
                bmp,
                srcOffset = IntOffset((bmp.width - cw) / 2, (bmp.height - ch) / 2),
                srcSize = IntSize(cw, ch),
                dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()),
            )
        },
    )
}
