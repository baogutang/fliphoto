package app.fliphoto.export

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Camera
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import androidx.core.content.res.ResourcesCompat
import app.fliphoto.R
import app.fliphoto.data.BookCollection
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.data.SmartEngines
import app.fliphoto.data.YearbookTemplate
import java.io.File
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Hardware-accelerated 1080p MP4 Yearbook Film Exporter (H.264 + AAC Audio Muxer):
 * Uses MediaCodec Surface + lockHardwareCanvas() — immune to EGL config mismatches across SoCs,
 * renders genuine 3D Camera page-flip transitions, hardcover intro, Ken Burns motion,
 * AI Depth Cutout cover overlay, editorial serif typography, and our warm Rhodes BGM soundtrack!
 */
class BookVideoExporter(
    private val width: Int = 1080,
    private val height: Int = 1920,
    private val fps: Int = 30,
) {
    private data class EncodedAudioPacket(val data: ByteArray, val ptsUs: Long, val flags: Int)
    private data class AudioTrackBundle(val format: MediaFormat, val packets: List<EncodedAudioPacket>)

    private data class PreparedScene(
        val photo: Photo,
        val bitmap: Bitmap,
        val dateText: String,
        val caption: String,
    )

    suspend fun export(
        context: Context,
        book: BookCollection,
        selectedPhotos: List<Photo>,
        template: YearbookTemplate,
        title: String,
        subtitle: String,
        includeMusic: Boolean,
        outFile: File,
        onProgress: (Float) -> Unit = {},
    ): Boolean {
        val picks = selectedPhotos.take(14)
        if (picks.isEmpty()) return false

        onProgress(0.03f)
        val serifType = runCatching { ResourcesCompat.getFont(context, R.font.instrument_serif_regular) }.getOrNull() ?: Typeface.SERIF
        val serifItalic = runCatching { ResourcesCompat.getFont(context, R.font.instrument_serif_italic) }.getOrNull() ?: Typeface.SERIF
        val displayType = runCatching { ResourcesCompat.getFont(context, R.font.playfair_display) }.getOrNull() ?: Typeface.SERIF
        val monoType = runCatching { ResourcesCompat.getFont(context, R.font.jetbrains_mono) }.getOrNull() ?: Typeface.MONOSPACE

        // 1. Decode oriented bitmaps cleanly (no OOM)
        val scenes = ArrayList<PreparedScene>(picks.size)
        for ((idx, photo) in picks.withIndex()) {
            val bmp = SmartEngines.decodeOrientedBitmap(context, photo.uri, 1080) ?: continue
            scenes += PreparedScene(
                photo = photo,
                bitmap = bmp,
                dateText = PhotoRepository.formatDateShort(photo.dateMillis),
                caption = "${PhotoRepository.monthOf(photo.dateMillis)}月 · 第${idx + 1}张",
            )
            onProgress(0.03f + 0.14f * (idx + 1).toFloat() / picks.size)
        }
        if (scenes.isEmpty()) return false

        // Optional AI depth cutout for the cover hero when Editorial Depth template is chosen!
        val coverDepthBmp = if (template == YearbookTemplate.EDITORIAL_DEPTH) {
            runCatching { SmartEngines.getCachedDepthOverlay(context, scenes.first().photo) }.getOrNull()
        } else {
            null
        }

        val introFrames = 45 // 1.5s cover hero + swing open
        val holdFramesPerPage = 32 // ~1.07s calm Ken Burns viewing
        val flipFrames = 18 // 0.6s crisp 3D physical page turn
        val outroFrames = 45 // 1.5s colophon close
        val totalFrames = introFrames + scenes.size * holdFramesPerPage + (scenes.size - 1).coerceAtLeast(0) * flipFrames + outroFrames
        val totalDurationUs = totalFrames * 1_000_000L / fps

        // 2. Pre-encode warm AAC BGM audio track into memory (fast, 100% deadlock-free muxing!)
        val audioBundle = if (includeMusic) {
            runCatching { encodeBgmTrack(context, totalDurationUs) }.getOrNull()
        } else {
            null
        }
        onProgress(0.22f)

        // 3. Configure H.264 Hardware Encoder
        val videoFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 9_500_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var inputSurface: android.view.Surface? = null
        var muxerStarted = false
        var videoTrack = -1
        var audioTrack = -1
        var encodedFrameCount = 0L
        var ok = true

        val info = MediaCodec.BufferInfo()

        fun ensureMuxerStarted() {
            if (!muxerStarted) {
                videoTrack = muxer.addTrack(encoder.outputFormat)
                if (audioBundle != null) {
                    audioTrack = muxer.addTrack(audioBundle.format)
                }
                muxer.start()
                muxerStarted = true
            }
        }

        fun drainVideo(endOfStream: Boolean) {
            while (true) {
                val status = encoder.dequeueOutputBuffer(info, if (endOfStream) 12_000 else 0)
                when {
                    status == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        if (!endOfStream) return
                    }
                    status == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        ensureMuxerStarted()
                    }
                    status >= 0 -> {
                        val outBuf = encoder.getOutputBuffer(status)
                        val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        if (outBuf != null && info.size > 0 && !isConfig && muxerStarted) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            val writeInfo = MediaCodec.BufferInfo().apply {
                                offset = info.offset
                                size = info.size
                                flags = info.flags
                                presentationTimeUs = encodedFrameCount * 1_000_000L / fps
                            }
                            muxer.writeSampleData(videoTrack, outBuf, writeInfo)
                            encodedFrameCount++
                        }
                        val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                        encoder.releaseOutputBuffer(status, false)
                        if (eos) return
                    }
                }
            }
        }

        try {
            encoder.configure(videoFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            inputSurface = encoder.createInputSurface()
            encoder.start()

            val camera = Camera()
            val camMatrix = Matrix()
            var frameCursor = 0

            fun postFrame(drawBlock: (Canvas) -> Unit) {
                val surface = inputSurface ?: return
                val canvas = surface.lockHardwareCanvas()
                try {
                    drawBlock(canvas)
                } finally {
                    surface.unlockCanvasAndPost(canvas)
                }
                // Give the hardware surface consumer a tiny pacing beat so BufferQueue never drops frames!
                drainVideo(false)
                Thread.sleep(10L)
                drainVideo(false)
                frameCursor++
                if (frameCursor % 4 == 0 || frameCursor == totalFrames) {
                    onProgress(0.22f + 0.72f * (frameCursor.toFloat() / totalFrames.coerceAtLeast(1)))
                }
            }

            // PHASE A: Cover Intro + 3D Hardcover Opening
            for (f in 0 until introFrames) {
                val t = f.toFloat() / (introFrames - 1).coerceAtLeast(1)
                val openT = ((t - 0.42f) / 0.58f).coerceIn(0f, 1f)
                val easedOpen = easeInOutCubic(openT)
                postFrame { canvas ->
                    drawBackdrop(canvas, template)
                    // First scene peeking underneath as cover opens
                    if (easedOpen > 0.02f) {
                        drawPageCard(canvas, scenes.first(), template, 0f, serifType, serifItalic, monoType)
                        // Cast shadow from opening cover
                        val shadowPaint = Paint().apply {
                            color = Color.argb(((1f - easedOpen) * 140).toInt().coerceIn(0, 140), 0, 0, 0)
                        }
                        canvas.drawRect(bookRect(), shadowPaint)
                    }
                    // 3D pivoting cover flap
                    if (easedOpen < 0.99f) {
                        val angle = -easedOpen * 105f
                        canvas.save()
                        apply3DPageFlip(canvas, camera, camMatrix, bookRect(), angle)
                        drawCoverPage(canvas, scenes.first(), coverDepthBmp, template, title, subtitle, displayType, serifItalic, monoType)
                        canvas.restore()
                    }
                }
            }

            // PHASE B: Scene Holds + 3D Physical Page Flips
            for (sIdx in scenes.indices) {
                val cur = scenes[sIdx]
                for (f in 0 until holdFramesPerPage) {
                    val kenBurns = f.toFloat() / holdFramesPerPage
                    postFrame { canvas ->
                        drawBackdrop(canvas, template)
                        drawPageStackEdge(canvas, template, sIdx, scenes.size)
                        drawPageCard(canvas, cur, template, kenBurns, serifType, serifItalic, monoType)
                    }
                }

                if (sIdx < scenes.lastIndex) {
                    val next = scenes[sIdx + 1]
                    for (f in 0 until flipFrames) {
                        val t = easeInOutCubic((f + 1).toFloat() / flipFrames)
                        val angle = -t * 100f
                        postFrame { canvas ->
                            drawBackdrop(canvas, template)
                            drawPageStackEdge(canvas, template, sIdx + 1, scenes.size)
                            // Next page underneath with dynamic retreating cast shadow
                            drawPageCard(canvas, next, template, 0f, serifType, serifItalic, monoType)
                            val underShadow = Paint().apply {
                                shader = LinearGradient(
                                    bookRect().left, 0f, bookRect().right, 0f,
                                    Color.argb(((1f - t) * 145).toInt(), 0, 0, 0),
                                    Color.TRANSPARENT,
                                    Shader.TileMode.CLAMP,
                                )
                            }
                            canvas.drawRoundRect(bookRect(), 26f, 26f, underShadow)

                            // Turning leaf pivoting around left spine!
                            canvas.save()
                            apply3DPageFlip(canvas, camera, camMatrix, bookRect(), angle)
                            drawPageCard(canvas, cur, template, 1f, serifType, serifItalic, monoType)
                            // Turning leaf curved shading
                            val sheen = Paint().apply {
                                color = Color.argb((sin(t * PI).toFloat() * 72).toInt(), 0, 0, 0)
                            }
                            canvas.drawRoundRect(bookRect(), 26f, 26f, sheen)
                            canvas.restore()
                        }
                    }
                }
            }

            // PHASE C: Editorial Colophon Outro
            for (f in 0 until outroFrames) {
                val t = f.toFloat() / (outroFrames - 1).coerceAtLeast(1)
                postFrame { canvas ->
                    drawBackdrop(canvas, template)
                    drawOutroColophon(canvas, book, template, title, t, serifItalic, monoType)
                }
            }

            encoder.signalEndOfInputStream()
            drainVideo(true)

            // 4. Write synchronized AAC Audio Track trimmed cleanly to exact encoded video duration!
            val actualVideoDurationUs = encodedFrameCount * 1_000_000L / fps
            if (muxerStarted && audioBundle != null && audioTrack >= 0 && actualVideoDurationUs > 0L) {
                val audioInfo = MediaCodec.BufferInfo()
                for (pkt in audioBundle.packets) {
                    if (pkt.ptsUs > actualVideoDurationUs) break
                    audioInfo.offset = 0
                    audioInfo.size = pkt.data.size
                    audioInfo.presentationTimeUs = pkt.ptsUs
                    audioInfo.flags = pkt.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM.inv()
                    muxer.writeSampleData(audioTrack, java.nio.ByteBuffer.wrap(pkt.data), audioInfo)
                }
            }
            onProgress(1f)
        } catch (_: Throwable) {
            ok = false
        } finally {
            scenes.forEach { runCatching { it.bitmap.recycle() } }
            runCatching { encoder.stop() }
            runCatching { encoder.release() }
            runCatching { inputSurface?.release() }
            runCatching { if (muxerStarted) muxer.stop() }
            runCatching { muxer.release() }
        }

        return ok && outFile.exists() && outFile.length() > 10_000L
    }

    /** Generates a crisp 1080x1440 shareable editorial poster PNG of the Yearbook cover! */
    fun renderPosterBitmap(
        context: Context,
        heroBitmap: Bitmap,
        depthOverlay: Bitmap?,
        template: YearbookTemplate,
        title: String,
        subtitle: String,
    ): Bitmap {
        val out = Bitmap.createBitmap(1080, 1440, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val displayType = runCatching { ResourcesCompat.getFont(context, R.font.playfair_display) }.getOrNull() ?: Typeface.SERIF
        val serifItalic = runCatching { ResourcesCompat.getFont(context, R.font.instrument_serif_italic) }.getOrNull() ?: Typeface.SERIF
        val monoType = runCatching { ResourcesCompat.getFont(context, R.font.jetbrains_mono) }.getOrNull() ?: Typeface.MONOSPACE

        canvas.drawColor(toArgb(template.paperColor))
        val rect = RectF(64f, 64f, 1016f, 1376f)
        drawCoverIntoRect(canvas, rect, heroBitmap, depthOverlay, template, title, subtitle, displayType, serifItalic, monoType)
        return out
    }

    private fun bookRect(): RectF = RectF(92f, 220f, width - 92f, height - 240f)

    private fun apply3DPageFlip(canvas: Canvas, camera: Camera, matrix: Matrix, rect: RectF, angleDeg: Float) {
        camera.save()
        camera.setLocation(0f, 0f, -24f)
        camera.rotateY(angleDeg)
        camera.getMatrix(matrix)
        camera.restore()
        matrix.preTranslate(-rect.left, -rect.centerY())
        matrix.postTranslate(rect.left, rect.centerY())
        canvas.concat(matrix)
    }

    private fun drawBackdrop(canvas: Canvas, template: YearbookTemplate) {
        val isDark = template == YearbookTemplate.FILM_POETRY
        val bg = if (isDark) Color.rgb(12, 12, 15) else Color.rgb(22, 20, 18)
        canvas.drawColor(bg)
        val glow = Paint().apply {
            shader = RadialGradient(
                width * 0.5f, height * 0.42f, width * 0.88f,
                Color.argb(95, Color.red(toArgb(template.accentColor)), Color.green(toArgb(template.accentColor)), Color.blue(toArgb(template.accentColor))),
                Color.TRANSPARENT,
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), glow)
    }

    private fun drawPageStackEdge(canvas: Canvas, template: YearbookTemplate, pageIdx: Int, total: Int) {
        val r = bookRect()
        val remaining = (total - pageIdx).coerceIn(1, 12)
        val edgeW = 10f + remaining * 1.8f
        val stackRect = RectF(r.right - 10f, r.top + 14f, r.right + edgeW, r.bottom - 14f)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                stackRect.left, 0f, stackRect.right, 0f,
                Color.rgb(205, 196, 180),
                Color.rgb(240, 233, 220),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRoundRect(stackRect, 12f, 12f, p)
        val lineP = Paint().apply { color = Color.argb(42, 0, 0, 0); strokeWidth = 1.5f }
        for (i in 1..6) {
            val x = stackRect.left + (stackRect.width() * i / 7f)
            canvas.drawLine(x, stackRect.top + 14f, x, stackRect.bottom - 14f, lineP)
        }
    }

    private fun drawCoverPage(
        canvas: Canvas,
        scene: PreparedScene,
        depthOverlay: Bitmap?,
        template: YearbookTemplate,
        title: String,
        subtitle: String,
        displayType: Typeface,
        serifItalic: Typeface,
        monoType: Typeface,
    ) {
        drawCoverIntoRect(canvas, bookRect(), scene.bitmap, depthOverlay, template, title, subtitle, displayType, serifItalic, monoType)
    }

    private fun drawCoverIntoRect(
        canvas: Canvas,
        r: RectF,
        heroBitmap: Bitmap,
        depthOverlay: Bitmap?,
        template: YearbookTemplate,
        title: String,
        subtitle: String,
        displayType: Typeface,
        serifItalic: Typeface,
        monoType: Typeface,
    ) {
        val path = android.graphics.Path().apply { addRoundRect(r, 26f, 26f, android.graphics.Path.Direction.CW) }
        canvas.save()
        canvas.clipPath(path)

        // Full-bleed cover photograph
        drawCenterCrop(canvas, heroBitmap, r, zoom = 1.04f)

        // Subtle dark scrim top & bottom
        val scrim = Paint().apply {
            shader = LinearGradient(
                0f, r.top, 0f, r.bottom,
                intArrayOf(Color.argb(130, 0, 0, 0), Color.TRANSPARENT, Color.TRANSPARENT, Color.argb(200, 0, 0, 0)),
                floatArrayOf(0f, 0.34f, 0.65f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(r, scrim)

        // Masthead giant serif year (sits BEHIND AI cutout if available!)
        val mastP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 24f
            letterSpacing = 0.28f
            color = Color.argb(225, 250, 232, 185)
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText("年度影集", r.centerX(), r.top + 108f, mastP)

        val yearP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = displayType
            textSize = if (title.length <= 4) 220f else 130f
            color = Color.rgb(252, 245, 230)
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(title, r.centerX(), r.top + 310f, yearP)

        // AI Cutout foreground layered OVER giant year text!
        if (depthOverlay != null) {
            drawCenterCrop(canvas, depthOverlay, r, zoom = 1.04f)
        }

        // Left spine hinge shadow
        val spine = Paint().apply {
            shader = LinearGradient(
                r.left, 0f, r.left + 44f, 0f,
                Color.argb(115, 0, 0, 0), Color.TRANSPARENT, Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(r.left, r.top, r.left + 44f, r.bottom, spine)

        // Footer caption
        val subP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = serifItalic
            textSize = 48f
            color = Color.rgb(248, 244, 235)
            textAlign = Paint.Align.LEFT
        }
        canvas.drawText(subtitle, r.left + 64f, r.bottom - 96f, subP)

        val tagP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 22f
            letterSpacing = 0.14f
            color = toArgb(template.accentColor)
        }
        canvas.drawText(template.label.uppercase(), r.left + 64f, r.bottom - 54f, tagP)
        canvas.restore()
    }

    private fun drawPageCard(
        canvas: Canvas,
        scene: PreparedScene,
        template: YearbookTemplate,
        kenBurns: Float,
        serifType: Typeface,
        serifItalic: Typeface,
        monoType: Typeface,
    ) {
        val r = bookRect()
        val path = android.graphics.Path().apply { addRoundRect(r, 24f, 24f, android.graphics.Path.Direction.CW) }
        canvas.save()
        canvas.clipPath(path)

        // Archival paper / darkroom film background
        canvas.drawColor(toArgb(template.paperColor))

        // Photo frame area
        val photoRect = when (template) {
            YearbookTemplate.FILM_POETRY -> RectF(r.left + 72f, r.top + 170f, r.right - 72f, r.bottom - 290f)
            YearbookTemplate.POLAROID_DIARY -> RectF(r.left + 86f, r.top + 165f, r.right - 86f, r.bottom - 350f)
            else -> RectF(r.left + 58f, r.top + 140f, r.right - 58f, r.bottom - 310f)
        }

        // Polaroid white mat card behind image
        if (template == YearbookTemplate.POLAROID_DIARY) {
            val mat = RectF(photoRect.left - 28f, photoRect.top - 28f, photoRect.right + 28f, photoRect.bottom + 120f)
            val matPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.rgb(252, 249, 243)
                setShadowLayer(26f, 0f, 14f, Color.argb(65, 0, 0, 0))
            }
            canvas.drawRoundRect(mat, 10f, 10f, matPaint)
        }

        // Kodak film sprocket holes on left & right rails!
        if (template == YearbookTemplate.FILM_POETRY) {
            val holePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(34, 34, 40) }
            var y = r.top + 70f
            while (y < r.bottom - 70f) {
                canvas.drawRoundRect(RectF(r.left + 18f, y, r.left + 44f, y + 36f), 6f, 6f, holePaint)
                canvas.drawRoundRect(RectF(r.right - 44f, y, r.right - 18f, y + 36f), 6f, 6f, holePaint)
                y += 72f
            }
        }

        // Draw photo with gentle smooth Ken Burns zoom!
        val photoClip = android.graphics.Path().apply { addRoundRect(photoRect, 12f, 12f, android.graphics.Path.Direction.CW) }
        canvas.save()
        canvas.clipPath(photoClip)
        drawCenterCrop(canvas, scene.bitmap, photoRect, zoom = 1.0f + kenBurns * 0.065f)
        canvas.restore()

        // Top editorial folio header
        val headP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 24f
            letterSpacing = 0.16f
            color = toArgb(template.accentColor)
        }
        canvas.drawText(scene.caption, photoRect.left, r.top + 88f, headP)

        val dateTopP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 24f
            color = Color.argb(150, Color.red(toArgb(template.inkColor)), Color.green(toArgb(template.inkColor)), Color.blue(toArgb(template.inkColor)))
            textAlign = Paint.Align.RIGHT
        }
        canvas.drawText(scene.dateText, photoRect.right, r.top + 88f, dateTopP)

        // Bottom typography
        val bigDate = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = serifItalic
            textSize = 68f
            color = toArgb(template.inkColor)
        }
        canvas.drawText(scene.dateText, photoRect.left, r.bottom - 145f, bigDate)

        val subP = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = serifType
            textSize = 30f
            color = Color.argb(165, Color.red(toArgb(template.inkColor)), Color.green(toArgb(template.inkColor)), Color.blue(toArgb(template.inkColor)))
        }
        canvas.drawText("FliPhoto", photoRect.left, r.bottom - 84f, subP)

        // Left binding gutter crease shadow
        val gutter = Paint().apply {
            shader = LinearGradient(
                r.left, 0f, r.left + 68f, 0f,
                Color.argb(82, 0, 0, 0), Color.TRANSPARENT, Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(r.left, r.top, r.left + 68f, r.bottom, gutter)

        canvas.restore()
    }

    private fun drawOutroColophon(
        canvas: Canvas,
        book: BookCollection,
        template: YearbookTemplate,
        title: String,
        t: Float,
        serifItalic: Typeface,
        monoType: Typeface,
    ) {
        val alpha = (sin(t.coerceIn(0f, 0.85f) / 0.85f * (PI / 2)).toFloat() * 255).toInt().coerceIn(0, 255)
        val pMain = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = serifItalic
            textSize = 148f
            color = Color.argb(alpha, 246, 242, 234)
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText("完", width * 0.5f, height * 0.45f, pMain)

        val pSub = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 30f
            letterSpacing = 0.2f
            color = Color.argb(alpha, Color.red(toArgb(template.accentColor)), Color.green(toArgb(template.accentColor)), Color.blue(toArgb(template.accentColor)))
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText("$title · ${book.photos.size} 张", width * 0.5f, height * 0.52f, pSub)

        val pBrand = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = monoType
            textSize = 22f
            letterSpacing = 0.24f
            color = Color.argb((alpha * 0.55f).toInt(), 246, 242, 234)
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText("FliPhoto · 在这台手机上本地制作", width * 0.5f, height * 0.88f, pBrand)
    }

    private fun drawCenterCrop(canvas: Canvas, bmp: Bitmap, dst: RectF, zoom: Float) {
        val bw = bmp.width.toFloat()
        val bh = bmp.height.toFloat()
        val scale = maxOf(dst.width() / bw, dst.height() / bh) * zoom
        val drawW = bw * scale
        val drawH = bh * scale
        val left = dst.centerX() - drawW / 2f
        val top = dst.centerY() - drawH / 2f
        val src = Rect(0, 0, bmp.width, bmp.height)
        val target = RectF(left, top, left + drawW, top + drawH)
        canvas.drawBitmap(bmp, src, target, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
    }

    /** Encodes our bundled synthesized warm Rhodes/piano WAV loop into AAC packets up to durationUs. */
    private fun encodeBgmTrack(context: Context, targetDurationUs: Long): AudioTrackBundle? {
        val rawWav = context.resources.openRawResource(R.raw.bgm_atelier_warm).use { it.readBytes() }
        if (rawWav.size <= 44) return null
        val pcmLoop = rawWav.copyOfRange(44, rawWav.size) // 44.1kHz, 16-bit signed mono
        val sampleRate = 44100
        val channels = 1
        val bytesPerSample = 2
        val totalSamplesNeeded = ((targetDurationUs * sampleRate) / 1_000_000L).toInt()
        val totalBytesNeeded = totalSamplesNeeded * bytesPerSample

        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        val packets = mutableListOf<EncodedAudioPacket>()
        var outFormat: MediaFormat? = null
        try {
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()

            val info = MediaCodec.BufferInfo()
            var bytesFed = 0
            var inputDone = false
            var outputDone = false
            val fadeOutBytes = (sampleRate * 1.2 * bytesPerSample).toInt()

            while (!outputDone) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(5_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        inBuf.clear()
                        val remaining = totalBytesNeeded - bytesFed
                        if (remaining <= 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, targetDurationUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            val chunk = minOf(inBuf.capacity(), remaining, 4096)
                            val ptsUs = (bytesFed.toLong() / bytesPerSample) * 1_000_000L / sampleRate
                            for (i in 0 until chunk step 2) {
                                val srcPos = (bytesFed + i) % (pcmLoop.size - (pcmLoop.size % 2))
                                val lo = pcmLoop[srcPos].toInt() and 0xFF
                                val hi = pcmLoop[srcPos + 1].toInt()
                                var sample = (hi shl 8) or lo
                                // Smooth 1.2s fade-out at the end of the film!
                                val remBytes = totalBytesNeeded - (bytesFed + i)
                                if (remBytes < fadeOutBytes) {
                                    val gain = (remBytes.toFloat() / fadeOutBytes).coerceIn(0f, 1f)
                                    sample = (sample * gain).toInt()
                                }
                                inBuf.put((sample and 0xFF).toByte())
                                inBuf.put(((sample shr 8) and 0xFF).toByte())
                            }
                            codec.queueInputBuffer(inIdx, 0, chunk, ptsUs, 0)
                            bytesFed += chunk
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 5_000)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> outFormat = codec.outputFormat
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        if (outBuf != null && info.size > 0 && !isConfig) {
                            val copy = ByteArray(info.size)
                            outBuf.position(info.offset)
                            outBuf.get(copy)
                            packets += EncodedAudioPacket(copy, info.presentationTimeUs, info.flags)
                        }
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                        codec.releaseOutputBuffer(outIdx, false)
                    }
                }
            }
        } finally {
            runCatching { codec.stop() }
            runCatching { codec.release() }
        }

        val finalFmt = outFormat ?: return null
        return AudioTrackBundle(finalFmt, packets)
    }

    private fun easeInOutCubic(x: Float): Float {
        val t = x.coerceIn(0f, 1f)
        return if (t < 0.5f) 4f * t * t * t else 1f - (-2f * t + 2f).let { it * it * it } / 2f
    }

    private fun toArgb(c: androidx.compose.ui.graphics.Color): Int =
        Color.argb((c.alpha * 255).toInt(), (c.red * 255).toInt(), (c.green * 255).toInt(), (c.blue * 255).toInt())
}
