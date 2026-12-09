package app.fliphoto.detail

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import app.fliphoto.app.PerfTrace
import app.fliphoto.data.Photo
import app.fliphoto.data.decodeOrientedBitmap
import app.fliphoto.picker.gridThumbKeyPrefix
import coil.imageLoader
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

/** Longest edge, in pixels, of the full-size image decode. Fits a 4096 GL texture. */
internal const val FullDecodeMaxEdge = 4096

/**
 * The sharp picture of a photo in the detail view, decoded off the main thread in two steps:
 *
 *  1. at about the size it is shown at rest ([detailRestLongEdge]): a 50 MP photo is sampled down
 *     to roughly 2000 px, which decodes in a fraction of the full-size time and is already as
 *     sharp as the screen can show at 1x;
 *  2. at full size (capped to [FullDecodeMaxEdge]), for zooming in. Skipped when step 1 already
 *     was full size.
 *
 * The photo wheel starts it as soon as a card is tapped, so step 1 runs while the card flies up;
 * the detail view then picks up the same decode instead of starting its own. Decodes are shared
 * per photo and dropped when the last user lets go ([release]).
 */
internal object DetailPicture {
    /** The decodes of one photo. [bitmap] is the best so far: null, then step 1, then step 2. */
    class Load internal constructor(val photoId: Long) {
        var bitmap: ImageBitmap? by mutableStateOf(null)
            internal set
        internal var users = 0
        internal var job: Job? = null
    }

    private val loads = HashMap<Long, Load>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Starts (or joins) the decodes of [photo]. Main thread; pair every call with [release]. */
    fun acquire(context: Context, photo: Photo, restLongEdge: Int): Load {
        loads[photo.id]?.let {
            it.users++
            return it
        }
        val load = Load(photo.id)
        load.users = 1
        loads[photo.id] = load
        val app = context.applicationContext
        load.job = scope.launch {
            val t0 = System.nanoTime()
            val first = withContext(Dispatchers.IO) { decodeForDetail(app, photo.uri, restLongEdge) }
            if (first != null) load.bitmap = first.bitmap.asImageBitmap()
            if (PerfTrace.ENABLED) {
                PerfTrace.note("detail picture ${photo.id}: ${first?.bitmap?.width}x${first?.bitmap?.height} (1/${first?.sample}) in ${PerfTrace.since(t0)} ms")
            }
            if (first != null && first.sample <= fullSample(first.sourceLongEdge)) return@launch
            val t1 = System.nanoTime()
            val full = withContext(Dispatchers.IO) { decodeFull(app, photo.uri, FullDecodeMaxEdge) }
            if (full != null) load.bitmap = full.asImageBitmap()
            if (PerfTrace.ENABLED) {
                PerfTrace.note("detail picture ${photo.id}: full ${full?.width}x${full?.height} in ${PerfTrace.since(t1)} ms")
            }
        }
        return load
    }

    /** One user of [load] is done; the last one drops it (a decode still running is abandoned). */
    fun release(load: Load) {
        load.users--
        if (load.users > 0) return
        load.job?.cancel()
        if (loads[load.photoId] === load) loads.remove(load.photoId)
    }
}

/**
 * Long edge, in pixels, of the frame a picture of [aspectRatio] is shown in at rest in a
 * [container]-sized detail view (see [detailMediaFrame]): the size the first decode aims for.
 */
internal fun detailRestLongEdge(container: Size, aspectRatio: Float, quarterTurn: Boolean): Int {
    if (container.width <= 0f || container.height <= 0f) return 0
    val frame = detailMediaFrame(container, aspectRatio, quarterTurn)
    return max(frame.width, frame.height).roundToInt()
}

/**
 * Sample size for a decode of a [sourceLongEdge] px picture that is shown [targetLongEdge] px
 * long: the coarsest that still gives at least the target (never finer than the full-size
 * decode allows, never coarser than needed for [maxEdge]). 0 or less for the target means
 * "full size".
 */
internal fun detailSampleSize(sourceLongEdge: Int, targetLongEdge: Int, maxEdge: Int = FullDecodeMaxEdge): Int {
    if (sourceLongEdge <= 0) return 1
    val full = fullSample(sourceLongEdge, maxEdge)
    if (targetLongEdge <= 0) return full
    return max(full, sourceLongEdge / targetLongEdge)
}

private fun fullSample(sourceLongEdge: Int, maxEdge: Int = FullDecodeMaxEdge): Int =
    if (sourceLongEdge > maxEdge) ceil(sourceLongEdge.toFloat() / maxEdge).toInt() else 1

private class Decoded(val bitmap: Bitmap, val sample: Int, val sourceLongEdge: Int)

/** Decode with EXIF orientation applied, at about [targetLongEdge] px on the long edge. */
private fun decodeForDetail(context: Context, uri: Uri, targetLongEdge: Int): Decoded? {
    var sample = 1
    var source = 0
    val r = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            source = max(info.size.width, info.size.height)
            sample = detailSampleSize(source, targetLongEdge)
            if (sample > 1) decoder.setTargetSampleSize(sample)
        }
    }.getOrNull()
    if (r != null) return Decoded(r, sample, source)
    val fallback = decodeOrientedBitmap(context, uri, if (targetLongEdge > 0) targetLongEdge else FullDecodeMaxEdge) ?: return null
    // Unknown sample: treat it as final only if it already is full size.
    return Decoded(fallback, if (targetLongEdge > 0) Int.MAX_VALUE else 1, max(fallback.width, fallback.height))
}

/** Full-size decode with EXIF orientation applied; longest edge is at most [maxEdge]. */
internal fun decodeFull(context: Context, uri: Uri, maxEdge: Int): Bitmap? {
    val r = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            val longest = max(info.size.width, info.size.height)
            if (longest > maxEdge) decoder.setTargetSampleSize(ceil(longest.toFloat() / maxEdge).toInt())
        }
    }
    r.getOrNull()?.let { return it }
    return decodeOrientedBitmap(context, uri, maxEdge)
}

/**
 * The biggest picture of [photo] that is already in memory, to show on the detail's first frame:
 * [known] (the photo wheel's card thumbnail) or what the image loader holds for it (a grid cell,
 * an earlier detail thumbnail). Null when there is none.
 */
internal fun cachedPreview(context: Context, photo: Photo, known: ImageBitmap?): ImageBitmap? {
    val aspect = if (photo.width > 0 && photo.height > 0) photo.aspectRatio else 0f
    var best: ImageBitmap? = known?.takeIf { previewFits(it.width, it.height, aspect) }
    var bestArea = best?.let { it.width.toLong() * it.height } ?: 0L
    val cache = context.imageLoader.memoryCache ?: return best
    val uriKey = photo.uri.toString()
    val gridPrefix = gridThumbKeyPrefix(photo)
    for (k in cache.keys) {
        if (k.key != uriKey && !k.key.startsWith(gridPrefix)) continue
        val b = cache[k]?.bitmap ?: continue
        val area = b.width.toLong() * b.height
        if (area > bestArea && previewFits(b.width, b.height, aspect)) {
            best = b.asImageBitmap()
            bestArea = area
        }
    }
    return best
}

/**
 * Whether a [w] x [h] picture can stand in for a photo of [aspect] (0: unknown): it is stretched
 * to the photo's frame, so it has to be the whole photo, the right way round.
 */
internal fun previewFits(w: Int, h: Int, aspect: Float): Boolean {
    if (w <= 0 || h <= 0) return false
    if (aspect <= 0f) return true
    val a = w.toFloat() / h
    return kotlin.math.abs(a / aspect - 1f) <= 0.05f
}
