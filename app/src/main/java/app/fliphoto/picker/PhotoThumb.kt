package app.fliphoto.picker

import android.content.Context
import android.graphics.drawable.BitmapDrawable
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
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
import kotlinx.coroutines.flow.first
import kotlin.math.max as maxOf
import kotlin.math.roundToInt

/** Colour shown while a thumbnail is on its way. */
internal val ThumbPlaceholder = Color(0xFFE4E4E6)

/**
 * While [paused] (a grid being pinched), thumbnails that are not in memory wait instead of being
 * decoded; cells show what they already have.
 */
object ThumbLoads {
    var paused: Boolean by mutableStateOf(false)
}

@Stable
private class ThumbHolder(initial: ImageBitmap?) {
    var bitmap: ImageBitmap? by mutableStateOf(initial)

    /** Request size the shown bitmap was asked at (0: a seed or nothing). */
    var shownSize = 0
}

private fun thumbKey(photo: Photo, sizePx: Int) = gridThumbKeyPrefix(photo) + sizePx

/** Start of the image-loader cache keys of [photo]'s grid thumbnails (any size). */
internal fun gridThumbKeyPrefix(photo: Photo) = "thumb:${photo.id}:"

/** [photo]'s grid thumbnail at [sizePx] if it is in memory; never decodes. */
internal fun peekThumb(context: Context, photo: Photo, sizePx: Int): ImageBitmap? =
    context.imageLoader.memoryCache?.get(MemoryCache.Key(thumbKey(photo, sizePx)))?.bitmap?.asImageBitmap()

/** Asks the loader for [photo]'s grid thumbnail at [sizePx] in the background (a cheap no-op when cached). */
internal fun prefetchThumb(context: Context, photo: Photo, sizePx: Int) {
    val key = thumbKey(photo, sizePx)
    if (context.imageLoader.memoryCache?.get(MemoryCache.Key(key)) != null) return
    context.imageLoader.enqueue(
        ImageRequest.Builder(context).data(photo.uri).size(sizePx).memoryCacheKey(key).build(),
    )
}

/**
 * A square-cropped thumbnail asked from the image loader at exactly [sizePx] (the fast system
 * thumbnail path serves anything up to 680 px).
 *
 * Built for long grids: one node, no painter. A thumbnail the memory cache already has is a plain
 * bitmap on the first frame; otherwise it arrives through a state that is read only while drawing,
 * so its arrival re-draws this node and recomposes nothing. A cell that scrolls away cancels its
 * request.
 *
 * When [sizePx] changes (a zoomed grid) the cell keeps what it shows until the new size is there,
 * and never trades a larger thumbnail for a smaller one. A cell with nothing yet shows any of
 * [otherSizes] memory has, then [seed] (an image of the same photo already in memory, e.g. the one
 * a flying copy shows), while the thumbnail loads.
 */
@Composable
fun PhotoThumb(
    photo: Photo,
    sizePx: Int,
    modifier: Modifier = Modifier,
    seed: ImageBitmap? = null,
    otherSizes: IntArray? = null,
) {
    val context = LocalContext.current
    val holder = remember(photo.id) { ThumbHolder(null) }
    // Synchronous on the first frame (and on every size change): what memory already has.
    remember(photo.id, sizePx) {
        Snapshot.withoutReadObservation {
            if (holder.shownSize < sizePx) {
                val cached = peekThumb(context, photo, sizePx)
                if (cached != null) {
                    holder.bitmap = cached
                    holder.shownSize = sizePx
                } else if (holder.bitmap == null) {
                    var size = 0
                    var other: ImageBitmap? = null
                    otherSizes?.forEach { s ->
                        if (s > size && s != sizePx) peekThumb(context, photo, s)?.let { other = it; size = s }
                    }
                    if (other != null) {
                        holder.bitmap = other
                        holder.shownSize = size
                    } else if (seed != null) {
                        holder.bitmap = seed
                    }
                }
            }
        }
        0
    }
    if (holder.shownSize < sizePx) {
        LaunchedEffect(holder, sizePx) {
            snapshotFlow { ThumbLoads.paused }.first { !it }
            val request = ImageRequest.Builder(context)
                .data(photo.uri)
                .size(sizePx)
                .memoryCacheKey(thumbKey(photo, sizePx))
                .build()
            val drawable = runCatching { context.imageLoader.execute(request).drawable }.getOrNull()
            val bmp = (drawable as? BitmapDrawable)?.bitmap
            if (bmp != null && holder.shownSize < sizePx) {
                holder.bitmap = bmp.asImageBitmap()
                holder.shownSize = sizePx
            }
        }
    }
    Spacer(
        modifier.drawBehind {
            val bmp = holder.bitmap
            if (bmp == null) {
                drawRect(ThumbPlaceholder)
                return@drawBehind
            }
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
