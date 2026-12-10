package app.fliphoto.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AColor
import android.util.AtomicFile
import android.util.Log
import android.util.Size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import app.fliphoto.cleanup.shotScore
import app.fliphoto.data.Photo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.sqrt

/** A set of near-identical shots; [bestId] is the recommended one to keep. */
@Immutable
data class SimilarGroup(val ids: List<Long>, val bestId: Long, val sharpnessById: Map<Long, Float> = emptyMap())

/**
 * Groups visually similar photos, close in time.
 *
 * MobileNetV3 embeddings are compared within a capture-time window. Quantized vectors and
 * Laplacian sharpness are cached on disk by media ID and modification time.
 */
class SimilarIndex(context: Context) {

    private val app = context.applicationContext
    private val computeMutex = Mutex()
    private val groupById = ConcurrentHashMap<Long, SimilarGroup>()
    private val cache = HashMap<Long, Entry>()
    private var cacheLoaded = false
    private val embedder = lazy { ImageEmbedder.open(app) }
    @Volatile private var closed = false
    private var indexedPhotos: List<Photo>? = null
    private var indexedGroups = emptyList<SimilarGroup>()

    /** Diagnostics of the last [groupsFor] call. */
    data class Stats(val photos: Int, val computed: Int, val fromCache: Int, val groups: Int, val millis: Long)

    @Volatile
    var lastStats: Stats = Stats(0, 0, 0, 0, 0)
        private set

    private class Entry(val modified: Long, val sharp: Float, val q: ByteArray) {
        val norm = sqrt(q.sumOf { it * it }.toFloat())
    }

    /** Groups among [photos] (computed off the main thread). Results are remembered for [groupOf]. */
    suspend fun groupsFor(
        photos: List<Photo>,
        onProgress: (Float) -> Unit = {},
    ): List<SimilarGroup> = withContext(Dispatchers.Default) {
        computeMutex.withLock {
            if (closed) return@withLock emptyList()
            if (indexedPhotos === photos) return@withLock indexedGroups
            val t0 = System.nanoTime()
            val stills = photos.filter { !it.isVideo }.sortedBy { it.dateMillis }
            ensureCacheLoaded()

            val vectors = arrayOfNulls<Entry>(stills.size)
            var computed = 0
            var cached = 0

            // Cache hits first.
            val missing = ArrayList<Int>()
            for ((i, p) in stills.withIndex()) {
                val e = cache[p.id]
                if (e != null && e.modified == p.modifiedMillis) {
                    vectors[i] = e
                    cached++
                } else {
                    missing += i
                }
            }

            // Decode small thumbnails in parallel, run the model one at a time.
            val model = if (missing.isNotEmpty()) embedder.value else null
            if (model != null) {
                var done = 0
                for (chunk in missing.chunked(DecodeBatch)) {
                    coroutineContext.ensureActive()
                    val bitmaps = arrayOfNulls<Bitmap>(chunk.size)
                    try {
                        coroutineScope {
                            chunk.mapIndexed { k, idx ->
                                async(Dispatchers.IO) { bitmaps[k] = decodeSmall(stills[idx]) }
                            }.awaitAll()
                        }
                        for ((k, idx) in chunk.withIndex()) {
                            coroutineContext.ensureActive()
                            if (closed) return@withLock emptyList()
                            val bmp = bitmaps[k] ?: continue
                            val q = model.quantizedEmbedding(bmp) ?: continue
                            val p = stills[idx]
                            val entry = Entry(p.modifiedMillis, sharpness(bmp), q)
                            vectors[idx] = entry
                            cache[p.id] = entry
                            computed++
                        }
                    } finally {
                        bitmaps.forEach { it?.recycle() }
                    }
                    done += chunk.size
                    onProgress(done.toFloat() / missing.size)
                }
            }
            if (computed > 0) saveCache()

            val groups = cluster(stills, vectors)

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
            indexedPhotos = photos
            indexedGroups = groups
            groups
        }
    }

    internal fun close() {
        if (closed) return
        closed = true
        CoroutineScope(Dispatchers.Default).launch {
            computeMutex.withLock {
                if (embedder.isInitialized()) {
                    runCatching { embedder.value?.close() }
                        .onFailure { Log.w("SimilarIndex", "Could not close the image embedder", it) }
                }
            }
        }
    }

    /** Forgets all cached vectors (memory and disk). For tests and the debug lab. */
    suspend fun clearCache() = computeMutex.withLock {
        cache.clear()
        cacheLoaded = true
        groupById.clear()
        indexedPhotos = null
        indexedGroups = emptyList()
        runCatching { diskCache().delete() }
        Unit
    }

    /** The group that [photoId] belongs to, from results already computed; null if none. */
    fun groupOf(photoId: Long): SimilarGroup? = groupById[photoId]

    /**
     * The best-shot score ([shotScore]: sharpness + resolution) of each of [photos] whose sharpness
     * is cached; photos never indexed (or changed since) are left out.
     */
    suspend fun shotScores(photos: List<Photo>): Map<Long, Float> = withContext(Dispatchers.Default) {
        computeMutex.withLock {
            if (closed) return@withLock emptyMap()
            ensureCacheLoaded()
            val out = HashMap<Long, Float>(photos.size * 2)
            for (p in photos) {
                val e = cache[p.id] ?: continue
                if (e.modified == p.modifiedMillis) out[p.id] = shotScore(e.sharp, p.megapixels)
            }
            out
        }
    }

    // ---------------------------------------------------------------- clustering

    private fun cluster(stills: List<Photo>, vectors: Array<Entry?>): List<SimilarGroup> {
        val used = BooleanArray(stills.size)
        val out = ArrayList<SimilarGroup>()
        for (i in stills.indices) {
            if (used[i]) continue
            val a = vectors[i] ?: continue
            val members = ArrayList<Int>(4)
            members += i
            used[i] = true
            var j = i + 1
            while (j < stills.size && stills[j].dateMillis - stills[i].dateMillis <= WindowMs) {
                val b = vectors[j]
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
                    val score = shotScore(vectors[m]!!.sharp, p.megapixels)
                    if (score > bestScore) { bestScore = score; best = m }
                }
                out += SimilarGroup(members.map { stills[it].id }, stills[best].id, members.associate { stills[it].id to vectors[it]!!.sharp })
            }
        }
        return out.sortedByDescending { it.ids.size }
    }

    private fun cosine(a: Entry, b: Entry): Float {
        if (a.q.size != b.q.size || a.norm == 0f || b.norm == 0f) return 0f
        var dot = 0
        for (i in a.q.indices) dot += a.q[i] * b.q[i]
        return dot / (a.norm * b.norm)
    }

    // ---------------------------------------------------------------- features

    private fun decodeSmall(p: Photo): Bitmap? {
        val thumbnail = runCatching { app.contentResolver.loadThumbnail(p.uri, Size(256, 256), null) }.getOrNull()
        if (thumbnail != null) {
            return if (thumbnail.config == Bitmap.Config.HARDWARE) {
                thumbnail.copy(Bitmap.Config.ARGB_8888, false).also { thumbnail.recycle() }
            } else thumbnail
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        runCatching { app.contentResolver.openInputStream(p.uri)?.use { BitmapFactory.decodeStream(it, null, bounds) } }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 256) sample *= 2
        return runCatching {
            app.contentResolver.openInputStream(p.uri)?.use {
                BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
            }
        }.getOrNull()
    }

    /** Laplacian standard deviation on a 64x64 luma patch. Higher is sharper. */
    private fun sharpness(bmp: Bitmap): Float {
        val s = 64
        val small = Bitmap.createScaledBitmap(bmp, s, s, true)
        val px = IntArray(s * s)
        small.getPixels(px, 0, s, 0, 0, s, s)
        if (small !== bmp) small.recycle()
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

    private fun diskCache() = AtomicFile(File(app.noBackupFilesDir, "similar_v3.bin"))

    private fun ensureCacheLoaded() {
        if (cacheLoaded) return
        cacheLoaded = true
        for (name in listOf("similar_v1.bin", "similar_v1.tmp", "similar_v2.bin", "similar_v2.tmp")) {
            File(app.noBackupFilesDir, name).delete()
        }
        val file = diskCache()
        if (!file.baseFile.exists()) return
        runCatching {
            DataInputStream(BufferedInputStream(file.openRead(), 1 shl 16)).use { d ->
                if (d.readInt() != Magic) return@use
                val n = d.readInt()
                require(n in 0..1_000_000)
                repeat(n) {
                    val id = d.readLong()
                    val mod = d.readLong()
                    val s = d.readFloat()
                    val dim = d.readInt()
                    require(dim in 1..2048)
                    val q = ByteArray(dim)
                    d.readFully(q)
                    cache[id] = Entry(mod, s, q)
                }
            }
        }.onFailure { cache.clear() }
    }

    private fun saveCache() {
        val file = diskCache()
        val stream = runCatching { file.startWrite() }.getOrNull() ?: return
        try {
            val d = DataOutputStream(BufferedOutputStream(stream, 1 shl 16))
            d.writeInt(Magic)
            d.writeInt(cache.size)
            for ((id, entry) in cache) {
                d.writeLong(id)
                d.writeLong(entry.modified)
                d.writeFloat(entry.sharp)
                d.writeInt(entry.q.size)
                d.write(entry.q)
            }
            d.flush()
            file.finishWrite(stream)
        } catch (_: IOException) {
            file.failWrite(stream)
        }
    }

    private companion object {
        const val Magic = 0x53494D33 // "SIM3"
        const val WindowMs = 10 * 60 * 1000L
        const val Threshold = 0.85f
        const val DecodeBatch = 6
    }
}

@Composable
internal fun rememberSimilarIndex(context: Context): SimilarIndex {
    val index = remember(context) { SimilarIndex(context) }
    DisposableEffect(index) { onDispose { index.close() } }
    return index
}
