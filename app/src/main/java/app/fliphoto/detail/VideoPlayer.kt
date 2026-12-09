package app.fliphoto.detail

import android.content.Context
import android.os.Looper
import android.util.Log
import android.view.TextureView
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.stage.Stage
import app.fliphoto.stage.rememberLocalizedFormats
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Playback state of one video. Created and released by [rememberVideoController].
 *
 * [fraction] changes every frame while playing: read it only in draw / layer lambdas.
 * [remainingSeconds] and [isPlaying] change rarely and may be read in composition.
 */
@Stable
class VideoController internal constructor(val player: ExoPlayer, private val fallbackDurationMs: Long) {
    var isPlaying by mutableStateOf(true)
        private set
    var fraction by mutableFloatStateOf(0f)
        private set
    var remainingSeconds by mutableLongStateOf(fallbackDurationMs / 1000L)
        private set
    private var scrubbing = false
    private var resumeAfterScrub = false

    private val listener = object : Player.Listener {
        override fun onIsPlayingChanged(playing: Boolean) {
            if (!scrubbing) isPlaying = playing
        }
    }

    init {
        player.addListener(listener)
    }

    private fun durationMs(): Long = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: fallbackDurationMs

    /** Pull the current position into the observable fields. */
    internal fun refresh() {
        val d = durationMs().coerceAtLeast(1L)
        val p = player.currentPosition.coerceIn(0L, d)
        fraction = p.toFloat() / d
        val rem = ((d - p) / 1000.0).roundToInt().toLong()
        if (rem != remainingSeconds) remainingSeconds = rem
    }

    fun toggle() {
        if (player.isPlaying) player.pause() else player.play()
    }

    fun beginScrub() {
        scrubbing = true
        resumeAfterScrub = player.playWhenReady
        player.pause()
    }

    fun scrubTo(f: Float) {
        val d = durationMs()
        player.seekTo((f.coerceIn(0f, 1f) * d).toLong())
        refresh()
    }

    fun endScrub() {
        scrubbing = false
        if (resumeAfterScrub) player.play()
        isPlaying = player.playWhenReady
    }

    internal fun release() {
        player.removeListener(listener)
        VideoPlayerPool.recycle(player)
    }
}

/**
 * Keeps one idle ExoPlayer around. Building one on the main thread costs a whole frame (about 38 ms
 * the first time, mostly class loading), and the detail card asks for it on the frame it lands.
 * [prewarm] builds it on a background thread (ExoPlayer allows construction off the application
 * thread when the looper is given), and a player that is let go is stopped and kept for the next
 * video instead of being released. Everything except the background build runs on the main thread.
 */
object VideoPlayerPool {
    /** Debug switch for before/after measurements: false = build a new player every time. */
    @JvmField var enabled: Boolean = true
    /** Debug: log how long getting a player took on the main thread (tag FpVideo). */
    @JvmField var trace: Boolean = false

    private var idle: ExoPlayer? = null
    private var warming = false
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Builds the idle player in the background if there is none. Call from the main thread. */
    fun prewarm(context: Context) {
        if (!enabled || idle != null || warming) return
        warming = true
        val app = context.applicationContext
        scope.launch {
            val player = runCatching { withContext(Dispatchers.Default) { build(app) } }.getOrNull()
            warming = false
            if (player == null) return@launch
            if (idle == null) idle = player.also(::configure) else player.release()
        }
    }

    internal fun acquire(context: Context): ExoPlayer =
        idle?.also { idle = null }
            ?: build(context.applicationContext).also(::configure)

    internal val hasIdle: Boolean get() = idle != null

    internal fun recycle(player: ExoPlayer) {
        if (!enabled || idle != null) {
            player.release()
            return
        }
        player.playWhenReady = false
        player.stop()
        player.clearMediaItems()
        player.clearVideoSurface()
        idle = player
    }

    private fun build(app: Context): ExoPlayer =
        ExoPlayer.Builder(app).setLooper(Looper.getMainLooper()).build()

    private fun configure(player: ExoPlayer) {
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        player.repeatMode = Player.REPEAT_MODE_ONE
    }
}

/**
 * An ExoPlayer for [photo] (null when it is not a video): starts at once, loops, and is handed back to
 * [VideoPlayerPool] when the composition is left or the app goes to the background (position is
 * kept and resumed).
 */
@Composable
fun rememberVideoController(photo: Photo?): VideoController? {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    var controller by remember(photo?.id) { mutableStateOf<VideoController?>(null) }
    var resumePos by remember(photo?.id) { mutableLongStateOf(0L) }
    var resumePlaying by remember(photo?.id) { mutableStateOf(true) }

    DisposableEffect(photo?.id, lifecycleOwner) {
        if (photo == null) return@DisposableEffect onDispose { }
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> if (controller == null) {
                    val t0 = System.nanoTime()
                    val warm = VideoPlayerPool.hasIdle
                    val player = VideoPlayerPool.acquire(context).apply {
                        setMediaItem(MediaItem.fromUri(photo.uri))
                        prepare()
                        if (resumePos > 0L) seekTo(resumePos)
                        playWhenReady = resumePlaying
                    }
                    controller = VideoController(player, photo.durationMs)
                    if (VideoPlayerPool.trace) {
                        Log.i("FpVideo", "player ready warm=$warm ${(System.nanoTime() - t0) / 1000} us")
                    }
                }
                Lifecycle.Event.ON_STOP -> controller?.let {
                    resumePos = it.player.currentPosition
                    resumePlaying = it.player.playWhenReady
                    it.release()
                    controller = null
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            controller?.release()
            controller = null
        }
    }

    val c = controller
    if (c != null) {
        LaunchedEffect(c, c.isPlaying) {
            c.refresh()
            if (c.isPlaying) {
                while (isActive) {
                    androidx.compose.runtime.withFrameNanos { }
                    c.refresh()
                }
            }
        }
    }
    return c
}

/** Poster frame under a TextureView that the player renders into. */
@Composable
internal fun VideoSurface(photo: Photo, controller: VideoController?) {
    val context = LocalContext.current
    val poster = remember(photo.id) { ImageRequest.Builder(context).data(photo.uri).size(680).build() }
    AsyncImage(
        model = poster,
        contentDescription = null,
        contentScale = ContentScale.FillBounds,
        modifier = Modifier.fillMaxSize(),
    )
    if (controller != null) {
        AndroidView(
            factory = { TextureView(it) },
            update = { controller.player.setVideoTextureView(it) },
            modifier = Modifier.fillMaxSize(),
        )
    }
}

/**
 * Puts the control bar just below the frame as the viewer sees it, following the content rotation:
 * in landscape "below" is a side of the physical screen and the bar is turned to read upright.
 * In portrait it never goes lower than [DetailLayout.VideoBarMaxCenterY] (clear of the action bar):
 * a video that reaches that far gets the bar over its lower part, on the bottom gradient.
 */
@Composable
internal fun VideoControlsPlacement(
    controller: VideoController,
    state: ZoomableState,
    frameW: Float,
    frameH: Float,
    frameCx: Float,
    frameCy: Float,
    containerW: Float,
    containerH: Float,
    rotation: () -> Float,
) {
    val density = LocalDensity.current
    val barH = with(density) { DetailLayout.VideoBarHeight.toPx() }
    val gap = with(density) { DetailLayout.VideoBarGap.toPx() }
    Box(
        modifier = Modifier
            .layoutOffsetFromRotation(rotation, frameW, frameH, frameCx, frameCy, containerW, containerH, barH, gap)
            .graphicsLayer {
                rotationZ = rotation()
                alpha = (1f - state.dismissProgress) * (1f - ((state.scale - 1f) / 0.25f).coerceIn(0f, 1f))
            }
            .drawBehind {
                val s = abs(sin(Math.toRadians(rotation().toDouble()))).toFloat()
                if (s > 0.01f) drawRoundRect(Color.Black.copy(alpha = 0.45f * s), cornerRadius = CornerRadius(size.height / 2f))
            },
    ) {
        VideoControlBar(controller, Modifier.fillMaxSize())
    }
}

private fun Modifier.layoutOffsetFromRotation(
    rotation: () -> Float,
    frameW: Float,
    frameH: Float,
    frameCx: Float,
    frameCy: Float,
    containerW: Float,
    containerH: Float,
    barH: Float,
    gap: Float,
): Modifier = this.then(
    Modifier.layout { measurable, constraints ->
        val theta = rotation()
        val s = abs(sin(Math.toRadians(theta.toDouble()))).toFloat()
        // Frame extent as the viewer sees it (after the content turn).
        val viewW = frameW * (1f - s) + frameH * s
        val viewH = frameH * (1f - s) + frameW * s
        // The frame can be as wide as the screen: keep the bar inside the chrome's margins
        // (portrait) or between the date line and the action bar (landscape, along the long side).
        val maxLen = containerW * (1f - 2f * DetailLayout.SideInset) * (1f - s) + containerH * 0.62f * s
        val len = viewW.coerceAtMost(maxLen.coerceAtLeast(1f))
        val p = measurable.measure(
            androidx.compose.ui.unit.Constraints.fixed(len.roundToInt().coerceAtLeast(1), barH.roundToInt()),
        )
        layout(constraints.maxWidth, constraints.maxHeight) {
            val rad = Math.toRadians(theta.toDouble())
            // Viewer's "down" in container coordinates.
            val dx = (-sin(rad)).toFloat()
            val dy = kotlin.math.cos(rad).toFloat()
            // Outside (below) the frame in portrait, but no lower than the action bar allows;
            // tucked inside its lower edge in landscape, where the side of the screen has no room.
            val below = videoBarBelow(viewH, frameCy, containerH, barH, gap)
            val inside = viewH / 2f - gap - barH / 2f
            val dist = below * (1f - s) + inside * s
            val cx = frameCx + dx * dist
            val cy = frameCy + dy * dist
            p.place((cx - p.width / 2f).roundToInt(), (cy - p.height / 2f).roundToInt())
        }
    },
)

@Composable
private fun VideoControlBar(controller: VideoController, modifier: Modifier = Modifier) {
    val formats = rememberLocalizedFormats()
    val remaining = controller.remainingSeconds
    val countdown = remember(formats, remaining) { formats.duration(remaining, showHours = false) }
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(48.dp)
                .pointerInput(controller) {
                    awaitEachGesture {
                        awaitFirstDown()
                        val up = waitForUpOrCancellation()
                        if (up != null) { up.consume(); controller.toggle() }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = if (controller.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                contentDescription = if (controller.isPlaying) stringResource(R.string.video_pause) else stringResource(R.string.video_play),
                tint = Stage.Night.ink,
                modifier = Modifier.size(22.dp),
            )
        }
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight()
                .pointerInput(controller) {
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        down.consume()
                        controller.beginScrub()
                        controller.scrubTo(down.position.x / size.width)
                        drag(down.id) { change ->
                            change.consume()
                            controller.scrubTo(change.position.x / size.width)
                        }
                        controller.endScrub()
                    }
                }
                .drawBehind {
                    val h = 3.dp.toPx()
                    val y = (size.height - h) / 2f
                    val r = CornerRadius(h / 2f)
                    drawRoundRect(Color(0x47FFFFFF), Offset(0f, y), Size(size.width, h), r)
                    drawRoundRect(Stage.Night.ink, Offset(0f, y), Size(size.width * controller.fraction, h), r)
                },
        )
        Text(
            text = stringResource(R.string.video_remaining, countdown),
            style = Stage.body(12.sp, OverlaySoftInk).copy(shadow = overlayTextShadow()),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.width(52.dp).padding(start = 8.dp),
        )
    }
}
