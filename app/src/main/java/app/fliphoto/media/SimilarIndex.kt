package app.fliphoto.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AColor
import android.os.Build
import android.util.Size
import androidx.compose.runtime.Immutable
import app.fliphoto.data.Photo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** A set of near-identical shots; [bestId] is the sharpest one (the one to keep). */
@Immutable
data class SimilarGroup(val ids: List<Long>, val bestId: Long)

/**
 * Groups visually similar photos, close in time.
 *
 * Built on the same MobileNetV3 embedder and Laplacian sharpness measure as
 * `SmartEngines.analyzeCleanup`, but re-implemented here (those functions are private there) with two
 * differences: only photos taken within [WindowMs] of each other are compared (near-linear instead of
 * quadratic), and the vectors are cached on disk keyed by photo id + modified time. Videos are ignored.
 */
class SimilarIndex(context: Context) {

    private val app = context.applicationContext
    private val computeMutex = Mutex()
    private val groupById = ConcurrentHashMap<Long, SimilarGroup>()
    private val cache = HashMap<Long, Entry>()
    private var cacheLoaded = false
    private var interpreter: Interpreter? = null
    private var interpreterTried = false

    /** Diagnostics of the last [groupsFor] call. */
    data class Stats(val photos: Int, val computed: Int, val fromCache: Int, val groups: Int, val millis: Long)

    @Volatile
    var lastStats: Stats = Stats(0, 0, 0, 0, 0)
        private set

    private class Entry(val modified: Long, val sharp: Float, val q: ByteArray)

    /** Groups among [photos] (computed off the main thread). Results are remembered for [groupOf]. */
    suspend fun groupsFor(
        photos: List<Photo>,
        onProgress: (Float) -> Unit = {},
    ): List<SimilarGroup> = withContext(Dispatchers.Default) {
        computeMutex.withLock {
            val t0 = System.nanoTime()
            val stills = photos.filter { !it.isVideo }.sortedBy { it.dateMillis }
            ensureCacheLoaded()

            val vecs = arrayOfNulls<FloatArray>(stills.size)
            val sharp = FloatArray(stills.size)
            var computed = 0
            var cached = 0

            // Cache hits first.
            val missing = ArrayList<Int>()
            for ((i, p) in stills.withIndex()) {
                val e = cache[p.id]
                if (e != null && e.modified == p.modifiedMillis) {
                    vecs[i] = dequantize(e.q)
                    sharp[i] = e.sharp
                    cached++
                } else {
                    missing += i
                }
            }

            // Decode small thumbnails in parallel, run the model one at a time.
            val embedder = getInterpreter()
            var done = 0
            for (chunk in missing.chunked(DecodeBatch)) {
                val bitmaps = coroutineScope {
                    chunk.map { idx -> async(Dispatchers.IO) { decodeSmall(stills[idx]) } }.awaitAll()
                }
                for ((k, idx) in chunk.withIndex()) {
                    val bmp = bitmaps[k]
                    val p = stills[idx]
                    if (bmp != null) {
                        val s = sharpness(bmp)
                        val v = (embedder?.let { embed(it, bmp) }) ?: histogram(bmp)
                        bmp.recycle()
                        // Same 8-bit round trip as the disk cache, so cold and warm runs agree exactly.
                        val q = quantize(v)
                        vecs[idx] = dequantize(q)
                        sharp[idx] = s
                        cache[p.id] = Entry(p.modifiedMillis, s, q)
                        computed++
                    }
                    done++
                }
                onProgress(done.toFloat() / missing.size.coerceAtLeast(1))
            }
            if (computed > 0) saveCache()

            val groups = cluster(stills, vecs, sharp)

            // Publish: forget old answers for these photos, then add the new groups.
            for (p in stills) groupById.remove(p.id)
            for (g in groups) for (id in g.ids) groupById[id] = g

            lastStats = Stats(
                photos = stills.size,
                computed = computed,
                fromCache = cached,
                groups = groups.size,
                millis = (System.nanoTime() - t0) / 1_000_000L,
            )
            groups
        }
    }

    /** Forgets all cached vectors (memory and disk). For tests and the debug lab. */
    suspend fun clearCache() = computeMutex.withLock {
        cache.clear()
        cacheLoaded = true
        groupById.clear()
        runCatching { cacheFile().delete() }
        Unit
    }

    /** The group that [photoId] belongs to, from results already computed; null if none. */
    fun groupOf(photoId: Long): SimilarGroup? = groupById[photoId]

    // ---------------------------------------------------------------- clustering

    private fun cluster(stills: List<Photo>, vecs: Array<FloatArray?>, sharp: FloatArray): List<SimilarGroup> {
        val used = BooleanArray(stills.size)
        val out = ArrayList<SimilarGroup>()
        for (i in stills.indices) {
            if (used[i]) continue
            val a = vecs[i] ?: continue
            val members = ArrayList<Int>(4)
            members += i
            used[i] = true
            var j = i + 1
            while (j < stills.size && stills[j].dateMillis - stills[i].dateMillis <= WindowMs) {
                val b = vecs[j]
                if (!used[j] && b != null && cosine(a, b) >= Threshold) {
                    members += j
                    used[j] = true
                }
                j++
            }
            if (members.size >= 2) {
                var best = members[0]
                var bestScore = -1f
                for (m in members) {
                    val p = stills[m]
                    val score = sharp[m] + (p.megapixels.coerceAtMost(24f) / 24f) * 18f
                    if (score > bestScore) { bestScore = score; best = m }
                }
                out += SimilarGroup(members.map { stills[it].id }, stills[best].id)
            }
        }
        return out.sortedByDescending { it.ids.size }
    }

    private fun cosine(a: FloatArray, b: FloatArray): Float {
        if (a.size != b.size) return 0f
        var dot = 0f
        for (i in a.indices) dot += a[i] * b[i]
        return dot
    }

    // ---------------------------------------------------------------- features

    private fun decodeSmall(p: Photo): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val t = runCatching { app.contentResolver.loadThumbnail(p.uri, Size(256, 256), null) }.getOrNull()
            if (t != null) {
                return if (t.config == Bitmap.Config.HARDWARE) t.copy(Bitmap.Config.ARGB_8888, false).also { t.recycle() } else t
            }
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        runCatching { app.contentResolver.openInputStream(p.uri)?.use { BitmapFactory.decodeStream(it, null, bounds) } }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (min(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 224) sample *= 2
        return runCatching {
            app.contentResolver.openInputStream(p.uri)?.use {
                BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
            }
        }.getOrNull()
    }

    private fun getInterpreter(): Interpreter? {
        if (interpreterTried) return interpreter
        interpreterTried = true
        interpreter = runCatching {
            val afd = app.assets.openFd("models/mobilenet_v3_embedder.tflite")
            val buf = FileInputStream(afd.fileDescriptor).use {
                it.channel.map(FileChannel.MapMode.READ_ONLY, afd.startOffset, afd.declaredLength)
            }
            Interpreter(buf, Interpreter.Options().apply { setNumThreads(4) })
        }.getOrNull()
        return interpreter
    }

    private fun embed(interp: Interpreter, bmp: Bitmap): FloatArray? = runCatching {
        val inT = interp.getInputTensor(0)
        val shape = inT.shape()
        val h = shape[1]
        val w = shape[2]
        val resized = if (bmp.width == w && bmp.height == h) bmp else Bitmap.createScaledBitmap(bmp, w, h, true)
        val pixels = IntArray(w * h)
        resized.getPixels(pixels, 0, w, 0, 0, w, h)
        if (resized !== bmp) resized.recycle()
        val input: ByteBuffer = if (inT.dataType() == DataType.UINT8) {
            ByteBuffer.allocateDirect(w * h * 3).order(ByteOrder.nativeOrder()).also { b ->
                for (px in pixels) {
                    b.put(((px shr 16) and 0xFF).toByte()); b.put(((px shr 8) and 0xFF).toByte()); b.put((px and 0xFF).toByte())
                }
                b.rewind()
            }
        } else {
            ByteBuffer.allocateDirect(4 * w * h * 3).order(ByteOrder.nativeOrder()).also { b ->
                for (px in pixels) {
                    b.putFloat(((px shr 16) and 0xFF) / 255f)
                    b.putFloat(((px shr 8) and 0xFF) / 255f)
                    b.putFloat((px and 0xFF) / 255f)
                }
                b.rewind()
            }
        }
        val n = interp.getOutputTensor(0).numElements()
        val out = ByteBuffer.allocateDirect(4 * n).order(ByteOrder.nativeOrder())
        interp.run(input, out)
        out.rewind()
        val v = FloatArray(n)
        out.asFloatBuffer().get(v)
        l2(v)
    }.getOrNull()

    private fun histogram(bmp: Bitmap): FloatArray {
        val small = Bitmap.createScaledBitmap(bmp, 16, 16, true)
        val px = IntArray(256)
        small.getPixels(px, 0, 16, 0, 0, 16, 16)
        small.recycle()
        val v = FloatArray(64)
        for (c in px) v[((AColor.red(c) ushr 6) shl 4) or ((AColor.green(c) ushr 6) shl 2) or (AColor.blue(c) ushr 6)] += 1f
        return l2(v)
    }

    private fun l2(v: FloatArray): FloatArray {
        var sum = 0.0
        for (x in v) sum += x * x
        val norm = sqrt(sum).toFloat().coerceAtLeast(1e-6f)
        for (i in v.indices) v[i] /= norm
        return v
    }

    /** Laplacian standard deviation on a 64x64 luma patch. Higher is sharper. */
    private fun sharpness(bmp: Bitmap): Float {
        val s = 64
        val small = Bitmap.createScaledBitmap(bmp, s, s, true)
        val px = IntArray(s * s)
        small.getPixels(px, 0, s, 0, 0, s, s)
        small.recycle()
        val lum = FloatArray(s * s)
        for (i in px.indices) {
            val c = px[i]
            lum[i] = 0.299f * AColor.red(c) + 0.587f * AColor.green(c) + 0.114f * AColor.blue(c)
        }
        var sum = 0.0
        var sumSq = 0.0
        var n = 0
        for (y in 1 until s - 1) for (x in 1 until s - 1) {
            val lap = 4f * lum[y * s + x] - lum[(y - 1) * s + x] - lum[(y + 1) * s + x] - lum[y * s + x - 1] - lum[y * s + x + 1]
            sum += lap; sumSq += lap * lap; n++
        }
        val mean = sum / n
        return sqrt(((sumSq / n) - mean * mean).coerceAtLeast(0.0)).toFloat()
    }

    // ---------------------------------------------------------------- disk cache

    private fun quantize(v: FloatArray): ByteArray = ByteArray(v.size) { (v[it] * 127f).roundToInt().coerceIn(-127, 127).toByte() }

    private fun dequantize(q: ByteArray): FloatArray {
        val v = FloatArray(q.size) { q[it] / 127f }
        return l2(v)
    }

    private fun cacheFile() = File(app.noBackupFilesDir, "similar_v1.bin")

    private fun ensureCacheLoaded() {
        if (cacheLoaded) return
        cacheLoaded = true
        val f = cacheFile()
        if (!f.exists()) return
        runCatching {
            DataInputStream(BufferedInputStream(FileInputStream(f), 1 shl 16)).use { d ->
                if (d.readInt() != Magic) return@use
                val n = d.readInt()
                repeat(n) {
                    val id = d.readLong()
                    val mod = d.readLong()
                    val s = d.readFloat()
                    val dim = d.readInt()
                    val q = ByteArray(dim)
                    d.readFully(q)
                    cache[id] = Entry(mod, s, q)
                }
            }
        }.onFailure { cache.clear() }
    }

    private fun saveCache() {
        runCatching {
            val tmp = File(app.noBackupFilesDir, "similar_v1.tmp")
            DataOutputStream(BufferedOutputStream(FileOutputStream(tmp), 1 shl 16)).use { d ->
                d.writeInt(Magic)
                d.writeInt(cache.size)
                for ((id, e) in cache) {
                    d.writeLong(id); d.writeLong(e.modified); d.writeFloat(e.sharp)
                    d.writeInt(e.q.size); d.write(e.q)
                }
            }
            tmp.renameTo(cacheFile())
        }
    }

    private companion object {
        const val Magic = 0x53494D31 // "SIM1"
        const val WindowMs = 10 * 60 * 1000L
        const val Threshold = 0.85f
        const val DecodeBatch = 6
    }
}
