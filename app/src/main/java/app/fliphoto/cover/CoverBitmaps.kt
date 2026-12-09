package app.fliphoto.cover

import android.content.Context
import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import android.util.LruCache
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import coil.imageLoader
import coil.request.ImageRequest

/** Longest side asked for cover photos: small enough for the MediaStore thumbnail path. */
const val CoverDecodePx = 640

/**
 * Cover photos, decoded once per process and handed out synchronously.
 *
 * Covers come and go on the wheel many times a second. Going through an image composable each
 * time costs a request, a painter and a cache lookup on the main thread at exactly the frame a
 * cover enters; here a cover that has been seen once is just a bitmap. Loading goes through the
 * app's image loader (so the fast thumbnail path is used); nothing leaves the device.
 */
internal object CoverBitmaps {
    private data class Key(val uri: Uri, val px: Int)

    private val cache = object : LruCache<Key, ImageBitmap>(32 * 1024 * 1024) {
        override fun sizeOf(key: Key, value: ImageBitmap): Int = value.width * value.height * 4
    }

    fun peek(uri: Uri, px: Int): ImageBitmap? = cache.get(Key(uri, px))

    suspend fun load(context: Context, uri: Uri, px: Int): ImageBitmap? {
        peek(uri, px)?.let { return it }
        val request = ImageRequest.Builder(context).data(uri).size(px).build()
        val drawable = runCatching { context.imageLoader.execute(request).drawable }.getOrNull()
        val bitmap = (drawable as? BitmapDrawable)?.bitmap ?: return null
        return bitmap.asImageBitmap().also { cache.put(Key(uri, px), it) }
    }
}

@Stable
internal class CoverBitmapHolder(val initial: ImageBitmap?) {
    var bitmap: ImageBitmap? by mutableStateOf(initial)
}

/**
 * The decoded cover photo for [uri]. A photo already seen is returned at once (no frame without
 * it); otherwise it arrives later through the returned holder's state. Read
 * [CoverBitmapHolder.bitmap] in draw, not in composition.
 */
@Composable
internal fun rememberCoverBitmap(uri: Uri?, px: Int): CoverBitmapHolder {
    val context = LocalContext.current
    val holder = remember(uri, px) { CoverBitmapHolder(uri?.let { CoverBitmaps.peek(it, px) }) }
    if (uri != null && holder.initial == null) {
        LaunchedEffect(holder) {
            holder.bitmap = CoverBitmaps.load(context.applicationContext, uri, px)
        }
    }
    return holder
}

/**
 * Decodes the covers of [books] ahead of time, nearest to [around] first, so a fast turn never
 * shows a cover without its photo.
 */
internal suspend fun prefetchBookCovers(
    context: Context,
    books: List<BookCollection>,
    store: AtelierStore,
    around: Int,
    px: Int = CoverDecodePx,
) {
    if (books.isEmpty()) return
    val order = books.indices.sortedBy { kotlin.math.abs(it - around) }
    val seen = HashSet<Uri>()
    for (i in order) {
        val book = books[i]
        val uri = book.coverPhoto(store.coverConfigFor(book.id, i)).uri
        if (seen.add(uri)) CoverBitmaps.load(context.applicationContext, uri, px)
    }
}
