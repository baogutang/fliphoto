package app.fliphoto.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color as AColor
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.net.Uri
import android.util.LruCache
import androidx.compose.ui.graphics.Color
import androidx.exifinterface.media.ExifInterface
import androidx.palette.graphics.Palette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

enum class CutoutEngineMode(val label: String) {
    AUTO("智能识别"),
    PORTRAIT("人像精抠"),
    OBJECT("万物主体"),
}

data class CutoutResult(
    val stickerCropped: Bitmap, // Tight cropped transparent PNG (with optional die-cut white border)
    val depthOverlayFull: Bitmap, // Aligned 1:1 with source photo for Magazine Depth cover effect!
    val foregroundRatio: Float,
    val engineUsed: String,
)

data class SimilarCluster(
    val photos: List<Photo>,
    val bestPhotoId: Long,
    val avgSimilarity: Float,
    val scores: Map<Long, Float>,
)

data class SmartCleanupReport(
    val similarClusters: List<SimilarCluster>,
    val blurryPhotos: List<Photo>,
    val screenshots: List<Photo>,
    val largePhotos: List<Photo>,
    val sharpnessMap: Map<Long, Float>,
)

/**
 * Pure on-device AI & Computer Vision suite (ZERO network, ZERO GMS):
 * 1. SubjectCutoutEngine: TFLite SelfieSegmenter + DeepLabV3 + edge refinement + die-cut sticker generator.
 * 2. SimilarityAndQualityEngine: TFLite MobileNetV3 embeddings + Laplacian sharpness ranking.
 * 3. PaletteEngine: Cached atmospheric palette extraction for live AGSL aura backgrounds.
 */
object SmartEngines {

    private val cutoutMutex = Mutex()
    private val embedMutex = Mutex()
    private var selfieInterpreter: Interpreter? = null
    private var deeplabInterpreter: Interpreter? = null
    private var embedInterpreter: Interpreter? = null

    private val paletteCache = LruCache<Long, AuraPalette>(160)
    private val embeddingCache = HashMap<Long, FloatArray>()
    private val sharpnessCache = HashMap<Long, Float>()
    private val depthMaskCache = LruCache<Long, Bitmap>(12)

    private fun loadModelBuffer(context: Context, assetPath: String): MappedByteBuffer {
        val afd = context.assets.openFd(assetPath)
        FileInputStream(afd.fileDescriptor).use { fis ->
            return fis.channel.map(FileChannel.MapMode.READ_ONLY, afd.startOffset, afd.declaredLength)
        }
    }

    private fun getSelfie(context: Context): Interpreter? {
        selfieInterpreter?.let { return it }
        return runCatching {
            val opts = Interpreter.Options().apply { setNumThreads(4) }
            Interpreter(loadModelBuffer(context, "models/selfie_segmenter.tflite"), opts)
                .also { selfieInterpreter = it }
        }.getOrNull()
    }

    private fun getDeeplab(context: Context): Interpreter? {
        deeplabInterpreter?.let { return it }
        return runCatching {
            val opts = Interpreter.Options().apply { setNumThreads(4) }
            Interpreter(loadModelBuffer(context, "models/deeplab_v3.tflite"), opts)
                .also { deeplabInterpreter = it }
        }.getOrNull()
    }

    private fun getEmbedder(context: Context): Interpreter? {
        embedInterpreter?.let { return it }
        return runCatching {
            val opts = Interpreter.Options().apply { setNumThreads(4) }
            Interpreter(loadModelBuffer(context, "models/mobilenet_v3_embedder.tflite"), opts)
                .also { embedInterpreter = it }
        }.getOrNull()
    }

    /** Safely decodes a bitmap with EXIF orientation applied and max-edge size cap to avoid OOM on 48MP photos. */
    fun decodeOrientedBitmap(context: Context, uri: Uri, maxEdge: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        runCatching {
            context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxEdge) {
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
        return if (longest > maxEdge) {
            val scale = maxEdge.toFloat() / longest
            val nw = (oriented.width * scale).toInt().coerceAtLeast(1)
            val nh = (oriented.height * scale).toInt().coerceAtLeast(1)
            val scaled = Bitmap.createScaledBitmap(oriented, nw, nh, true)
            if (scaled !== oriented) oriented.recycle()
            scaled
        } else {
            oriented
        }
    }

    private fun readOrientationDegrees(context: Context, uri: Uri): Float {
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { stream ->
                when (ExifInterface(stream).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            } ?: 0f
        }.getOrDefault(0f)
    }

    // -------------------------------------------------------------------------
    // 1. SUBJECT CUTOUT ENGINE (TFLite SelfieSegmenter + DeepLabV3 + Die-Cut)
    // -------------------------------------------------------------------------

    suspend fun getCachedDepthOverlay(context: Context, photo: Photo): Bitmap? {
        depthMaskCache.get(photo.id)?.let { return it }
        val res = runCutout(
            context = context,
            uri = photo.uri,
            mode = CutoutEngineMode.AUTO,
            whiteStickerBorder = false,
            addDropShadow = false,
            maxEdge = 768,
        ) ?: return null
        if (res.foregroundRatio in 0.06f..0.84f) {
            depthMaskCache.put(photo.id, res.depthOverlayFull)
            return res.depthOverlayFull
        }
        return null
    }

    suspend fun runCutout(
        context: Context,
        uri: Uri,
        mode: CutoutEngineMode = CutoutEngineMode.AUTO,
        whiteStickerBorder: Boolean = true,
        addDropShadow: Boolean = true,
        maxEdge: Int = 960,
    ): CutoutResult? = withContext(Dispatchers.Default) {
        cutoutMutex.withLock {
            val src = decodeOrientedBitmap(context, uri, maxEdge) ?: return@withLock null
            var chosenMask: Pair<FloatArray, IntArray>? = null // (alpha 0..1 array, [w, h])
            var engineName = "Saliency"

            val selfieMask = if (mode == CutoutEngineMode.AUTO || mode == CutoutEngineMode.PORTRAIT) {
                getSelfie(context)?.let { runSelfieModel(it, src) }
            } else {
                null
            }
            val selfieRatio = selfieMask?.let { foregroundCoverage(it.first) } ?: 0f

            if (mode == CutoutEngineMode.PORTRAIT && selfieMask != null) {
                chosenMask = selfieMask
                engineName = "SelfieSeg Neural"
            } else if (mode == CutoutEngineMode.AUTO && selfieMask != null && selfieRatio in 0.08f..0.86f) {
                chosenMask = selfieMask
                engineName = "SelfieSeg Neural"
            } else {
                val dlMask = getDeeplab(context)?.let { runDeeplabModel(it, src) }
                val dlRatio = dlMask?.let { foregroundCoverage(it.first) } ?: 0f
                if (dlMask != null && dlRatio in 0.05f..0.88f) {
                    chosenMask = dlMask
                    engineName = "DeepLabV3 Neural"
                } else if (selfieMask != null && selfieRatio > 0.03f) {
                    chosenMask = selfieMask
                    engineName = "SelfieSeg Neural"
                } else {
                    chosenMask = computeCenterSaliencyMask(src)
                    engineName = "Smart Saliency"
                }
            }

            val (maskArr, dims) = chosenMask
            val mw = dims[0]
            val mh = dims[1]
            val fgRatio = foregroundCoverage(maskArr)

            // Composite full-size aligned transparent foreground using direct ARGB_8888 pixel math
            // (immune to Skia ALPHA_8 DST_IN quirks so background is strictly 0x00000000 transparent!)
            val sw = src.width
            val sh = src.height
            val srcPixels = IntArray(sw * sh)
            src.getPixels(srcPixels, 0, sw, 0, 0, sw, sh)
            val fgPixels = IntArray(sw * sh)

            for (y in 0 until sh) {
                val fy = (y.toFloat() / sh) * (mh - 1).coerceAtLeast(1)
                val y0 = fy.toInt().coerceIn(0, mh - 1)
                val y1 = (y0 + 1).coerceAtMost(mh - 1)
                val wy = fy - y0
                val row0 = y0 * mw
                val row1 = y1 * mw
                val dstRow = y * sw

                for (x in 0 until sw) {
                    val fx = (x.toFloat() / sw) * (mw - 1).coerceAtLeast(1)
                    val x0 = fx.toInt().coerceIn(0, mw - 1)
                    val x1 = (x0 + 1).coerceAtMost(mw - 1)
                    val wx = fx - x0

                    val m00 = maskArr[row0 + x0]
                    val m10 = maskArr[row0 + x1]
                    val m01 = maskArr[row1 + x0]
                    val m11 = maskArr[row1 + x1]
                    val interp = (m00 * (1f - wx) + m10 * wx) * (1f - wy) +
                        (m01 * (1f - wx) + m11 * wx) * wy

                    val a = (smoothStep(0.38f, 0.68f, interp) * 255f).toInt().coerceIn(0, 255)
                    fgPixels[dstRow + x] = if (a <= 4) 0 else (a shl 24) or (srcPixels[dstRow + x] and 0x00FFFFFF)
                }
            }

            val depthFull = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888)
            depthFull.setPixels(fgPixels, 0, sw, 0, 0, sw, sh)

            // Tight crop around foreground pixels
            val bounds = computeAlphaBounds(depthFull)
            val croppedRaw = Bitmap.createBitmap(
                depthFull,
                bounds.left,
                bounds.top,
                bounds.width().coerceAtLeast(1),
                bounds.height().coerceAtLeast(1),
            )

            // Build stylized die-cut vinyl sticker (optional crisp white outline + soft drop shadow)
            val stickerOut = buildStylizedSticker(
                rawFg = croppedRaw,
                whiteBorder = whiteStickerBorder,
                dropShadow = addDropShadow,
            )
            if (stickerOut !== croppedRaw) croppedRaw.recycle()
            src.recycle()

            CutoutResult(
                stickerCropped = stickerOut,
                depthOverlayFull = depthFull,
                foregroundRatio = fgRatio,
                engineUsed = engineName,
            )
        }
    }

    private fun runSelfieModel(interpreter: Interpreter, src: Bitmap): Pair<FloatArray, IntArray>? {
        return runCatching {
            val inTensor = interpreter.getInputTensor(0)
            val inShape = inTensor.shape() // [1, H, W, 3]
            val h = inShape[1]
            val w = inShape[2]
            val resized = Bitmap.createScaledBitmap(src, w, h, true)
            val inputBuf = bitmapToTensorBuffer(resized, inTensor.dataType(), normalizeZeroToOne = true)
            resized.recycle()

            val outTensor = interpreter.getOutputTensor(0)
            val outShape = outTensor.shape() // [1, H, W, C]
            val oh = outShape[1]
            val ow = outShape[2]
            val oc = if (outShape.size >= 4) outShape[3] else 1
            val outBuf = ByteBuffer.allocateDirect(4 * oh * ow * oc).order(ByteOrder.nativeOrder())

            interpreter.run(inputBuf, outBuf)
            outBuf.rewind()
            val floats = FloatArray(oh * ow * oc)
            outBuf.asFloatBuffer().get(floats)

            val mask = FloatArray(oh * ow)
            if (oc == 1) {
                for (i in mask.indices) mask[i] = floats[i].coerceIn(0f, 1f)
            } else {
                // Channel 1 is foreground probability (or softmax over [bg, fg])
                for (i in mask.indices) {
                    val bg = floats[i * oc]
                    val fg = floats[i * oc + 1]
                    mask[i] = if (bg in 0f..1f && fg in 0f..1f && abs(bg + fg - 1f) < 0.08f) {
                        fg
                    } else {
                        val m = max(bg, fg)
                        val eFg = exp((fg - m).toDouble())
                        val eBg = exp((bg - m).toDouble())
                        (eFg / (eFg + eBg)).toFloat()
                    }
                }
            }
            mask to intArrayOf(ow, oh)
        }.getOrNull()
    }

    private fun runDeeplabModel(interpreter: Interpreter, src: Bitmap): Pair<FloatArray, IntArray>? {
        return runCatching {
            val inTensor = interpreter.getInputTensor(0)
            val inShape = inTensor.shape()
            val h = inShape[1]
            val w = inShape[2]
            val resized = Bitmap.createScaledBitmap(src, w, h, true)
            val inputBuf = bitmapToTensorBuffer(resized, inTensor.dataType(), normalizeZeroToOne = false)
            resized.recycle()

            val outTensor = interpreter.getOutputTensor(0)
            val outShape = outTensor.shape() // [1, H, W, 21]
            val oh = outShape[1]
            val ow = outShape[2]
            val oc = if (outShape.size >= 4) outShape[3] else 1
            val outBuf = ByteBuffer.allocateDirect(4 * oh * ow * oc).order(ByteOrder.nativeOrder())

            interpreter.run(inputBuf, outBuf)
            outBuf.rewind()
            val floats = FloatArray(oh * ow * oc)
            outBuf.asFloatBuffer().get(floats)

            val mask = FloatArray(oh * ow)
            for (i in mask.indices) {
                val base = i * oc
                // True 21-class softmax: foreground probability = 1 - P(background_class_0)
                var maxLogit = floats[base]
                for (c in 1 until oc) {
                    val v = floats[base + c]
                    if (v > maxLogit) maxLogit = v
                }
                var sumExp = 0.0
                val bgExp = exp((floats[base] - maxLogit).toDouble())
                sumExp += bgExp
                for (c in 1 until oc) {
                    sumExp += exp((floats[base + c] - maxLogit).toDouble())
                }
                val bgProb = (bgExp / sumExp).toFloat()
                mask[i] = (1f - bgProb).coerceIn(0f, 1f)
            }
            mask to intArrayOf(ow, oh)
        }.getOrNull()
    }

    private fun computeCenterSaliencyMask(src: Bitmap): Pair<FloatArray, IntArray> {
        val w = 128
        val h = 128
        val small = Bitmap.createScaledBitmap(src, w, h, true)
        val px = IntArray(w * h)
        small.getPixels(px, 0, w, 0, 0, w, h)
        small.recycle()

        // Estimate border background average RGB
        var br = 0.0
        var bg = 0.0
        var bb = 0.0
        var cnt = 0
        for (y in 0 until h) {
            for (x in 0 until w) {
                if (x < 8 || x >= w - 8 || y < 8 || y >= h - 8) {
                    val c = px[y * w + x]
                    br += AColor.red(c)
                    bg += AColor.green(c)
                    bb += AColor.blue(c)
                    cnt++
                }
            }
        }
        br /= cnt; bg /= cnt; bb /= cnt

        val mask = FloatArray(w * h)
        for (y in 0 until h) {
            val dy = (y - h * 0.5f) / (h * 0.45f)
            for (x in 0 until w) {
                val dx = (x - w * 0.5f) / (w * 0.45f)
                val centerPrior = exp(-(dx * dx + dy * dy) * 0.85).toFloat()
                val c = px[y * w + x]
                val dr = AColor.red(c) - br
                val dg = AColor.green(c) - bg
                val db = AColor.blue(c) - bb
                val dist = (sqrt(dr * dr + dg * dg + db * db) / 140.0).toFloat().coerceIn(0f, 1f)
                mask[y * w + x] = (dist * 0.65f + centerPrior * 0.55f).coerceIn(0f, 1f)
            }
        }
        return mask to intArrayOf(w, h)
    }

    private fun buildStylizedSticker(
        rawFg: Bitmap,
        whiteBorder: Boolean,
        dropShadow: Boolean,
    ): Bitmap {
        if (!whiteBorder && !dropShadow) return rawFg
        val pad = (max(rawFg.width, rawFg.height) * 0.075f).toInt().coerceIn(18, 56)
        val out = Bitmap.createBitmap(rawFg.width + pad * 2, rawFg.height + pad * 2, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)

        // Build clean ARGB_8888 solid silhouette bitmaps for white border and shadow (zero ALPHA_8 quirks!)
        val w = rawFg.width
        val h = rawFg.height
        val px = IntArray(w * h)
        rawFg.getPixels(px, 0, w, 0, 0, w, h)
        val whiteSilhouette = IntArray(w * h)
        val shadowSilhouette = IntArray(w * h)
        for (i in px.indices) {
            val a = (px[i] ushr 24)
            if (a > 64) {
                whiteSilhouette[i] = (a shl 24) or 0x00FCFAF6
                shadowSilhouette[i] = (((a * 90) / 255) shl 24)
            }
        }

        if (dropShadow) {
            val shadowBmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            shadowBmp.setPixels(shadowSilhouette, 0, w, 0, 0, w, h)
            val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            // Soft layered offset shadow
            for (ring in 1..3) {
                shadowPaint.alpha = 70 / ring
                canvas.drawBitmap(shadowBmp, pad.toFloat(), pad + pad * 0.16f * ring, shadowPaint)
            }
            shadowBmp.recycle()
        }

        if (whiteBorder) {
            val whiteBmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            whiteBmp.setPixels(whiteSilhouette, 0, w, 0, 0, w, h)
            val borderRadius = (pad * 0.34f).coerceAtLeast(7f)
            val whitePaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val steps = 18
            for (i in 0 until steps) {
                val ang = (2.0 * Math.PI * i / steps)
                val ox = (kotlin.math.cos(ang) * borderRadius).toFloat()
                val oy = (kotlin.math.sin(ang) * borderRadius).toFloat()
                canvas.drawBitmap(whiteBmp, pad + ox, pad + oy, whitePaint)
            }
            for (i in 0 until 10) {
                val ang = (2.0 * Math.PI * i / 10.0)
                val ox = (kotlin.math.cos(ang) * borderRadius * 0.52f).toFloat()
                val oy = (kotlin.math.sin(ang) * borderRadius * 0.52f).toFloat()
                canvas.drawBitmap(whiteBmp, pad + ox, pad + oy, whitePaint)
            }
            whiteBmp.recycle()
        }

        canvas.drawBitmap(rawFg, pad.toFloat(), pad.toFloat(), Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        return out
    }

    private fun computeAlphaBounds(bmp: Bitmap): Rect {
        val w = bmp.width
        val h = bmp.height
        val row = IntArray(w)
        var minX = w
        var minY = h
        var maxX = 0
        var maxY = 0
        for (y in 0 until h) {
            bmp.getPixels(row, 0, w, 0, y, w, 1)
            for (x in 0 until w) {
                if ((row[x] ushr 24) > 24) {
                    if (x < minX) minX = x
                    if (x > maxX) maxX = x
                    if (y < minY) minY = y
                    if (y > maxY) maxY = y
                }
            }
        }
        return if (maxX <= minX || maxY <= minY) {
            Rect(0, 0, w, h)
        } else {
            Rect(minX, minY, (maxX + 1).coerceAtMost(w), (maxY + 1).coerceAtMost(h))
        }
    }

    private fun foregroundCoverage(mask: FloatArray): Float {
        var count = 0
        for (v in mask) if (v >= 0.5f) count++
        return count.toFloat() / mask.size.coerceAtLeast(1)
    }

    private fun smoothStep(edge0: Float, edge1: Float, x: Float): Float {
        val t = ((x - edge0) / (edge1 - edge0)).coerceIn(0f, 1f)
        return t * t * (3f - 2f * t)
    }

    private fun bitmapToTensorBuffer(
        bmp: Bitmap,
        dataType: DataType,
        normalizeZeroToOne: Boolean,
    ): ByteBuffer {
        val w = bmp.width
        val h = bmp.height
        val pixels = IntArray(w * h)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)

        return if (dataType == DataType.UINT8) {
            val buf = ByteBuffer.allocateDirect(w * h * 3).order(ByteOrder.nativeOrder())
            for (p in pixels) {
                buf.put(((p shr 16) and 0xFF).toByte())
                buf.put(((p shr 8) and 0xFF).toByte())
                buf.put((p and 0xFF).toByte())
            }
            buf.rewind()
            buf
        } else {
            val buf = ByteBuffer.allocateDirect(4 * w * h * 3).order(ByteOrder.nativeOrder())
            for (p in pixels) {
                val r = ((p shr 16) and 0xFF)
                val g = ((p shr 8) and 0xFF)
                val b = (p and 0xFF)
                if (normalizeZeroToOne) {
                    buf.putFloat(r / 255f)
                    buf.putFloat(g / 255f)
                    buf.putFloat(b / 255f)
                } else {
                    buf.putFloat((r - 127.5f) / 127.5f)
                    buf.putFloat((g - 127.5f) / 127.5f)
                    buf.putFloat((b - 127.5f) / 127.5f)
                }
            }
            buf.rewind()
            buf
        }
    }

    fun saveStickerToFile(bitmap: Bitmap, dir: File, photoId: Long): File {
        dir.mkdirs()
        val file = File(dir, "stk_${photoId}_${System.currentTimeMillis()}.png")
        FileOutputStream(file).use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        }
        return file
    }

    // -------------------------------------------------------------------------
    // 2. SIMILARITY (MobileNetV3 Embeddings) + SHARPNESS "BEST SHOT" ENGINE
    // -------------------------------------------------------------------------

    suspend fun analyzeCleanup(
        context: Context,
        photos: List<Photo>,
        onProgress: (Float) -> Unit = {},
    ): SmartCleanupReport = withContext(Dispatchers.Default) {
        embedMutex.withLock {
            val sorted = photos.sortedByDescending { it.dateMillis }
            val interpreter = getEmbedder(context)
            val embeddings = ArrayList<Pair<Photo, FloatArray>>(sorted.size)
            val sharpness = HashMap<Long, Float>(sorted.size)

            val total = sorted.size.coerceAtLeast(1)
            for ((idx, photo) in sorted.withIndex()) {
                val cachedEmb = embeddingCache[photo.id]
                val cachedSharp = sharpnessCache[photo.id]
                if (cachedEmb != null && cachedSharp != null) {
                    embeddings += photo to cachedEmb
                    sharpness[photo.id] = cachedSharp
                } else {
                    val bmp = decodeSmallFast(context, photo.uri, 224)
                    if (bmp != null) {
                        val s = computeSharpnessScore(bmp)
                        sharpness[photo.id] = s
                        sharpnessCache[photo.id] = s

                        val emb = if (interpreter != null) {
                            runEmbeddingModel(interpreter, bmp) ?: computeColorHistogramFallback(bmp)
                        } else {
                            computeColorHistogramFallback(bmp)
                        }
                        embeddingCache[photo.id] = emb
                        embeddings += photo to emb
                        bmp.recycle()
                    }
                }
                if (idx % 4 == 0 || idx == sorted.lastIndex) {
                    onProgress((idx + 1).toFloat() / total)
                }
            }

            // Cluster visually similar photos (sliding window + global high-sim merge)
            val used = BooleanArray(embeddings.size)
            val clusters = mutableListOf<SimilarCluster>()

            for (i in embeddings.indices) {
                if (used[i]) continue
                val (pA, eA) = embeddings[i]
                val group = mutableListOf(pA)
                val sims = mutableListOf<Float>()
                used[i] = true

                // Compare against nearby time window (48h) with relaxed threshold, or anywhere with strict threshold
                for (j in i + 1 until embeddings.size) {
                    if (used[j]) continue
                    val (pB, eB) = embeddings[j]
                    val sim = cosine(eA, eB)
                    val timeGapHours = abs(pA.dateMillis - pB.dateMillis) / 3_600_000L
                    val threshold = if (timeGapHours <= 24L) 0.80f else 0.89f
                    if (sim >= threshold) {
                        group += pB
                        sims += sim
                        used[j] = true
                    }
                }
                if (group.size >= 2) {
                    val scores = group.associate { p ->
                        val sharp = sharpness[p.id] ?: 50f
                        val resBonus = (p.megapixels.coerceAtMost(24f) / 24f) * 18f
                        p.id to (sharp + resBonus)
                    }
                    val bestId = scores.maxByOrNull { it.value }?.key ?: group.first().id
                    clusters += SimilarCluster(
                        photos = group,
                        bestPhotoId = bestId,
                        avgSimilarity = sims.average().toFloat(),
                        scores = scores,
                    )
                }
            }

            val blurry = sorted.filter { p ->
                !p.isScreenshot && (sharpness[p.id] ?: 100f) < 18f
            }
            val screenshots = sorted.filter { it.isScreenshot }
            val large = sorted.filter { it.isLarge }.sortedByDescending { it.sizeBytes }

            SmartCleanupReport(
                similarClusters = clusters.sortedByDescending { it.photos.size },
                blurryPhotos = blurry,
                screenshots = screenshots,
                largePhotos = large,
                sharpnessMap = sharpness,
            )
        }
    }

    private fun runEmbeddingModel(interpreter: Interpreter, bmp: Bitmap): FloatArray? {
        return runCatching {
            val inTensor = interpreter.getInputTensor(0)
            val inShape = inTensor.shape()
            val h = inShape[1]
            val w = inShape[2]
            val resized = if (bmp.width == w && bmp.height == h) bmp else Bitmap.createScaledBitmap(bmp, w, h, true)
            val input = bitmapToTensorBuffer(resized, inTensor.dataType(), normalizeZeroToOne = true)
            if (resized !== bmp) resized.recycle()

            val outTensor = interpreter.getOutputTensor(0)
            val outElements = outTensor.numElements()
            val outBuf = ByteBuffer.allocateDirect(4 * outElements).order(ByteOrder.nativeOrder())
            interpreter.run(input, outBuf)
            outBuf.rewind()
            val vec = FloatArray(outElements)
            outBuf.asFloatBuffer().get(vec)
            l2Normalize(vec)
        }.getOrNull()
    }

    private fun computeColorHistogramFallback(bmp: Bitmap): FloatArray {
        val small = Bitmap.createScaledBitmap(bmp, 16, 16, true)
        val px = IntArray(256)
        small.getPixels(px, 0, 16, 0, 0, 16, 16)
        small.recycle()
        val vec = FloatArray(64)
        for (i in px.indices) {
            val c = px[i]
            val r = (AColor.red(c) ushr 6)
            val g = (AColor.green(c) ushr 6)
            val b = (AColor.blue(c) ushr 6)
            vec[(r shl 4) or (g shl 2) or b] += 1f
        }
        return l2Normalize(vec)
    }

    private fun l2Normalize(v: FloatArray): FloatArray {
        var sum = 0.0
        for (x in v) sum += x * x
        val norm = sqrt(sum).toFloat().coerceAtLeast(1e-6f)
        for (i in v.indices) v[i] /= norm
        return v
    }

    private fun cosine(a: FloatArray, b: FloatArray): Float {
        if (a.size != b.size) return 0f
        var dot = 0f
        for (i in a.indices) dot += a[i] * b[i]
        return dot
    }

    /** Laplacian variance sharpness metric on center 64x64 luma patch. Higher = sharper. */
    private fun computeSharpnessScore(bmp: Bitmap): Float {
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
        for (y in 1 until s - 1) {
            for (x in 1 until s - 1) {
                val lap = 4f * lum[y * s + x] -
                    lum[(y - 1) * s + x] - lum[(y + 1) * s + x] -
                    lum[y * s + (x - 1)] - lum[y * s + (x + 1)]
                sum += lap
                sumSq += lap * lap
                n++
            }
        }
        val mean = sum / n
        val variance = (sumSq / n) - mean * mean
        return sqrt(variance.coerceAtLeast(0.0)).toFloat()
    }

    private fun decodeSmallFast(context: Context, uri: Uri, target: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        runCatching {
            context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (min(bounds.outWidth, bounds.outHeight) / (sample * 2) >= target) sample *= 2
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(
                    it,
                    null,
                    BitmapFactory.Options().apply { inSampleSize = sample },
                )
            }
        }.getOrNull()
    }

    // -------------------------------------------------------------------------
    // 3. REAL-TIME AMBIENT PALETTE ENGINE
    // -------------------------------------------------------------------------

    suspend fun extractPalette(context: Context, photo: Photo, darkMode: Boolean): AuraPalette {
        val key = photo.id * 2L + if (darkMode) 1L else 0L
        paletteCache.get(key)?.let { return it }
        return withContext(Dispatchers.Default) {
            val bmp = decodeSmallFast(context, photo.uri, 96)
            val result = if (bmp != null) {
                val p = Palette.from(bmp).maximumColorCount(12).generate()
                bmp.recycle()
                if (darkMode) {
                    val primary = Color(p.getDarkVibrantColor(p.getDarkMutedColor(0xFF3A2D21.toInt())))
                    val secondary = Color(p.getMutedColor(p.getDominantColor(0xFF1E2634.toInt())))
                    val accent = Color(p.getVibrantColor(p.getLightVibrantColor(0xFFE0B86A.toInt())))
                    AuraPalette(primary, secondary, accent)
                } else {
                    val primary = Color(p.getLightMutedColor(p.getLightVibrantColor(0xFFDCCBB4.toInt())))
                    val secondary = Color(p.getMutedColor(p.getDominantColor(0xFFC9D2DB.toInt())))
                    val accent = Color(p.getDarkVibrantColor(p.getVibrantColor(0xFF9F6E2E.toInt())))
                    AuraPalette(primary, secondary, accent)
                }
            } else {
                if (darkMode) AuraPalette.DefaultDark else AuraPalette.DefaultPaper
            }
            paletteCache.put(key, result)
            result
        }
    }
}
