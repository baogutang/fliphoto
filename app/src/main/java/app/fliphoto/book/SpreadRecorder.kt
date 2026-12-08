package app.fliphoto.book

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.MediaStore
import android.util.LruCache
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.CompositingStrategy
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.MonthSpread
import app.fliphoto.data.Photo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.ceil

/** Debug counters: compositions and draws, to show turning a page does not recompose. */
object BookDiagnostics {
    @JvmField var screenCompositions = 0
    @JvmField var recorderCompositions = 0
    @JvmField var bookDraws = 0
    @JvmField var spreadRecords = 0
    /** Longest single spread recording since the last [summary], in nanoseconds. */
    @JvmField var recordMaxNanos = 0L
    @JvmField var recordTotalNanos = 0L
    @JvmField var composeMaxNanos = 0L

    /** Debug hook: told of every sound / haptic the book fires (set by the lab screen). */
    @JvmField var events: ((String) -> Unit)? = null

    // Frame times (vsync, ns) on which a leaf was flying or a landing settling, so a frame
    // logger can tell motion frames from idle ones.
    private val motion = LongArray(512)
    @Volatile private var motionNext = 0

    fun noteMotion(frameNanos: Long) {
        motion[motionNext % motion.size] = frameNanos
        motionNext++
    }

    /** True if [vsyncNanos] was one of the recent motion frames. */
    fun wasMotion(vsyncNanos: Long): Boolean {
        val n = motionNext
        for (i in 1..minOf(n, motion.size)) if (motion[(n - i) % motion.size] == vsyncNanos) return true
        return false
    }

    // Time spent per part of a month page while recording (paper, header, chips, photos, lines,
    // numbers, crease), to see where recording time goes.
    private val sections = LongArray(7)
    private var lastMark = 0L
    private var lastSection = -1

    fun section(i: Int) {
        val now = System.nanoTime()
        if (lastSection >= 0 && i > lastSection) sections[lastSection] += now - lastMark
        if (i == 0) sections[6] += 0
        lastMark = now
        lastSection = if (i >= 6) -1 else i
    }

    fun summary(): String {
        val s = "screen=$screenCompositions recorder=$recorderCompositions draws=$bookDraws records=$spreadRecords" +
            " recMax=${"%.1f".format(recordMaxNanos / 1e6)}ms recTotal=${"%.1f".format(recordTotalNanos / 1e6)}ms" +
            " composeMax=${"%.1f".format(composeMaxNanos / 1e6)}ms" +
            " parts=" + sections.joinToString("/") { "%.1f".format(it / 1e6) }
        recordMaxNanos = 0L
        recordTotalNanos = 0L
        composeMaxNanos = 0L
        sections.fill(0L)
        return s
    }
}

/** Upper bound of the book's on-screen magnification (landscape), for thumbnail sizing. */
private const val MAX_BOOK_SCALE = 1.45f

/**
 * Records one spread into two offscreen layers (left and right half) that the renderer draws
 * with perspective. Draws nothing itself. Re-records only when its content changes (thumbnails
 * arrive, a day cover changes, the recording quality changes).
 *
 * [eager] spreads (on screen now) record at once and take thumbnails as they come. Other spreads
 * first load all their thumbnails, then record one half per frame, so preparing a spread ahead
 * never costs one frame more than a few milliseconds.
 */
@Composable
internal fun SpreadRecorder(
    page: Int,
    model: PageModel,
    style: SpreadStyle,
    store: AtelierStore,
    quality: State<Float>,
    todayKey: Long,
    registry: SnapshotStateMap<Int, SpreadLayers>,
    eager: Boolean,
    quiet: suspend () -> Unit,
) {
    BookDiagnostics.recorderCompositions++
    val c0 = System.nanoTime()
    val left = rememberGraphicsLayer()
    val right = rememberGraphicsLayer()
    remember(left, right) {
        left.compositingStrategy = CompositingStrategy.Offscreen
        right.compositingStrategy = CompositingStrategy.Offscreen
        0
    }
    // 0 nothing recorded yet, 1 left half recorded, 2 both.
    val phase = remember { mutableIntStateOf(if (eager) 2 else 0) }
    val ready = phase.intValue >= 2
    if (ready) {
        DisposableEffect(page, left, right) {
            val entry = SpreadLayers(left, right)
            registry[page] = entry
            onDispose { if (registry[page] === entry) registry.remove(page) }
        }
    }

    val month = (model as? MonthModel)?.spread
    val coversState = remember(month) { derivedStateOf { month?.let { coversOf(it, store) } ?: emptyMap() } }
    val images = remember(month) { mutableStateMapOf<Long, ImageBitmap>() }
    val context = LocalContext.current
    LaunchedEffect(coversState.value) {
        val covers = coversState.value
        val cw = style.colW * MAX_BOOK_SCALE
        val ch = style.rowH * MAX_BOOK_SCALE
        val todo = covers.values.filter { images[it.photo.id] == null }
        if (todo.isNotEmpty()) {
            val pending = ConcurrentHashMap<Long, ImageBitmap>()
            val job = launch { loadThumbnails(context, todo, style) { id, bmp -> pending[id] = bmp } }
            while (true) {
                // Thumbnails already in the cache arrive at once; others come in batches.
                val done = withTimeoutOrNull(150L) { job.join() } != null
                // Spreads not yet recorded wait for the full set: one recording instead of many.
                if (pending.isNotEmpty() && (phase.intValue > 0 || done)) {
                    val batch = HashMap(pending)
                    for (k in batch.keys) pending.remove(k)
                    images.putAll(batch)
                }
                if (done) break
            }
        }
        if (phase.intValue < 2) {
            // One half per frame, and only while the book is still.
            quiet()
            withFrameNanos { }
            phase.intValue = 1
            quiet()
            withFrameNanos { }
            phase.intValue = 2
        }
    }

    val todayDay = if (month != null) todayDayIn(month, todayKey) else 0
    val todayState = rememberUpdatedState(todayDay)
    val modelState = rememberUpdatedState(model)
    // Remembered so a recomposition of this recorder never forces a re-recording by itself.
    val recordLeft: DrawScope.() -> Unit = remember(left, style, quality, coversState, images) {
        {
            if (phase.intValue >= 1) {
                val t0 = System.nanoTime()
                val q = quality.value
                left.record(IntSize(ceil(style.h * q).toInt(), ceil(style.p * q).toInt())) {
                    scale(q, q, pivot = Offset.Zero) {
                        clipRect(0f, 0f, style.h, style.p) {
                            drawSpread(modelState.value, style, coversState.value, images, todayState.value, 0f, style.h)
                        }
                    }
                }
                // Draw the layer into an empty clip: nothing shows, but the render thread renders
                // its offscreen texture now, not on the frame where the page first comes into view.
                clipRect(0f, 0f, 0f, 0f) { drawLayer(left) }
                noteRecord(t0)
            }
        }
    }
    val recordRight: DrawScope.() -> Unit = remember(right, style, quality, coversState, images) {
        {
            if (phase.intValue >= 2) {
                val t0 = System.nanoTime()
                val q = quality.value
                right.record(IntSize(ceil(style.h * q).toInt(), ceil(style.p * q).toInt())) {
                    scale(q, q, pivot = Offset.Zero) {
                        translate(-style.h, 0f) {
                            clipRect(style.h, 0f, style.s, style.p) {
                                drawSpread(modelState.value, style, coversState.value, images, todayState.value, style.h, style.s)
                            }
                        }
                    }
                }
                clipRect(0f, 0f, 0f, 0f) { drawLayer(right) }
                noteRecord(t0)
            }
        }
    }
    Spacer(Modifier.size(1.dp).graphicsLayer().drawBehind(recordLeft))
    Spacer(Modifier.size(1.dp).graphicsLayer().drawBehind(recordRight))
    val dc = System.nanoTime() - c0
    if (dc > BookDiagnostics.composeMaxNanos) BookDiagnostics.composeMaxNanos = dc
}

private fun noteRecord(t0: Long) {
    val dt = System.nanoTime() - t0
    BookDiagnostics.spreadRecords++
    BookDiagnostics.recordTotalNanos += dt
    if (dt > BookDiagnostics.recordMaxNanos) BookDiagnostics.recordMaxNanos = dt
}

private fun DrawScope.drawSpread(
    model: PageModel,
    style: SpreadStyle,
    covers: Map<Int, DayCover>,
    images: Map<Long, ImageBitmap>,
    todayDay: Int,
    x0: Float,
    x1: Float,
) {
    when (model) {
        is MonthModel -> with(style) { drawMonth(model.spread, covers, images, todayDay, x0, x1) }
        is CoverModel -> with(style) { drawCoverSpread(model) }
    }
}

/** Thumbnail decoding: two at a time, so a month's worth never crowds out the UI threads. */
private val ThumbDispatcher = Dispatchers.IO.limitedParallelism(2)

/** Loads the thumbnails of [covers] at the size the day cells need; [into] gets each one. */
internal suspend fun loadThumbnails(
    context: Context,
    covers: Collection<DayCover>,
    style: SpreadStyle,
    into: (Long, ImageBitmap) -> Unit,
) {
    val cw = style.colW * MAX_BOOK_SCALE
    val ch = style.rowH * MAX_BOOK_SCALE
    withContext(ThumbDispatcher) {
        covers.map { c ->
            async {
                val bmp = Thumbnails.load(context, c.photo, SpreadStyle.requestSize(c.photo, cw, ch))
                if (bmp != null) into(c.photo.id, bmp)
            }
        }.awaitAll()
    }
}

/** Warms the thumbnail cache for [model] (a month), so its recorder finds everything at once. */
internal suspend fun prefetchThumbnails(context: Context, model: PageModel, style: SpreadStyle, store: AtelierStore) {
    val month = (model as? MonthModel)?.spread ?: return
    loadThumbnails(context, coversOf(month, store).values, style) { _, _ -> }
}

/**
 * Day-cell thumbnails, decoded entirely off the main thread (MediaStore's thumbnail cache on
 * Android 10+) and handed over as hardware bitmaps, so the render thread has nothing to upload.
 */
internal object Thumbnails {
    private val cache = object : LruCache<Long, ImageBitmap>(40 * 1024 * 1024) {
        override fun sizeOf(key: Long, value: ImageBitmap): Int = value.width * value.height * 4
    }

    /** Blocking; call from a background thread. */
    fun load(context: Context, photo: Photo, size: IntSize): ImageBitmap? {
        val key = photo.id * 4096L + size.width
        cache.get(key)?.let { return it }
        val bmp = try {
            if (Build.VERSION.SDK_INT >= 29) {
                context.contentResolver.loadThumbnail(photo.uri, android.util.Size(size.width, size.height), null)
            } else {
                legacy(context, photo, size)
            }
        } catch (e: Exception) {
            null
        } ?: return null
        val hw = bmp.copy(Bitmap.Config.HARDWARE, false)
        if (hw != null) bmp.recycle()
        val out = (hw ?: bmp).asImageBitmap()
        cache.put(key, out)
        return out
    }

    private fun legacy(context: Context, photo: Photo, size: IntSize): Bitmap? {
        if (photo.isVideo) {
            @Suppress("DEPRECATION")
            return MediaStore.Video.Thumbnails.getThumbnail(
                context.contentResolver,
                photo.id,
                MediaStore.Video.Thumbnails.MINI_KIND,
                null,
            )
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(photo.uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= size.width && bounds.outHeight / (sample * 2) >= size.height) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return context.contentResolver.openInputStream(photo.uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
    }
}

/** Which photo each day shows: the chosen day cover, else the first non-screenshot, else the first. */
internal fun coversOf(m: MonthSpread, store: AtelierStore): Map<Int, DayCover> {
    val out = HashMap<Int, DayCover>(m.days.size * 2)
    for ((day, list) in m.days) {
        if (list.isEmpty()) continue
        val chosen = store.dayCoverPhotoId(m.year, m.month, day)
        val photo = list.firstOrNull { it.id == chosen }
            ?: list.firstOrNull { !it.isScreenshot }
            ?: list.first()
        out[day] = DayCover(day, photo, list.size)
    }
    return out
}

/** todayKey = year * 10000 + month * 100 + day. */
private fun todayDayIn(m: MonthSpread, todayKey: Long): Int {
    val y = (todayKey / 10000).toInt()
    val mo = ((todayKey / 100) % 100).toInt()
    return if (y == m.year && mo == m.month) (todayKey % 100).toInt() else 0
}
