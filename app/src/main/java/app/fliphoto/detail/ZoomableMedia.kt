package app.fliphoto.detail

import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import app.fliphoto.data.Photo
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.animateStageRotation
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/** Composition counters, read by the debug lab to show that gestures do not recompose. */
object DetailDebug {
    @JvmField var zoomableComposes = 0
    @JvmField var screenComposes = 0
}

@Composable
fun rememberZoomableState(): ZoomableState = remember { ZoomableState() }

/** Cross-fade from the placeholder to the sharp picture (and from that to the full-size one), ms. */
private const val SharpFadeMs = 150

/** A placeholder at least this long (px) is not worth replacing with the 680 px system thumbnail. */
private const val PreviewEnoughPx = 600

/** Second tap of a double tap must come down within this long after the first went up. */
private const val DoubleTapWindowMs = 320L

private enum class GestureMode { Undecided, Transform, Dismiss, SwipeUp, SwipeDown, Ignore }

/**
 * The picture or video of one photo, in the place [detailMediaFrame] says, with all touch handling.
 *
 * Fills the space it is given (the whole detail screen); the media sits in the frame inside it and can
 * grow past the frame when zoomed.
 *
 * Images: the biggest picture already in memory on the first frame ([preview], or a cached grid
 * thumbnail), then [DetailPicture]'s decodes cross-faded in as they arrive: one at the size shown
 * at rest, then the full-size one (EXIF applied, capped to [FullDecodeMaxEdge]).
 * Pinch 1x..5x works from 1x (the pinch is recognised at any scale, there is no "zoomed only" gate)
 * and zooms about the fingers, double tap toggles 1x / 2.5x around the tap point, a zoomed picture
 * pans with edge bounds and momentum. At 1x a one-finger vertical drag dismisses (down, if
 * [dismissEnabled]) or reports a swipe ([onSwipe]). A single tap at 1x is reported to [onTap] once
 * the double-tap window has passed (the screens use it to hide / show their chrome).
 *
 * Videos: ExoPlayer, starts at once and loops, with a slim control bar under the frame (or over its
 * lower part when there is no room below), shown while [showVideoControls]. The player is
 * released when the screen leaves composition or the app goes to the background.
 *
 * [rotation] is the content rotation in degrees (see `animateStageRotation`); [quarterTurn] must be
 * true while the content is turned by 90 degrees, so the frame is computed for the swapped aspect.
 *
 * [preview] is a picture of the photo the caller already has in memory, for the first frame.
 * [overPicture] is drawn over the picture and under the video bar (the detail's scrims).
 *
 * [onDismiss] is called at release when the drag passed the threshold or was thrown downwards. The
 * content stays where the finger left it; the caller continues the exit ([ZoomableState.flingOut])
 * or takes over with its own transition. Otherwise the content springs back.
 */
@Composable
fun ZoomableMedia(
    photo: Photo,
    modifier: Modifier = Modifier,
    state: ZoomableState = rememberZoomableState(),
    rotation: () -> Float = { 0f },
    quarterTurn: Boolean = false,
    dismissEnabled: Boolean = true,
    showVideoControls: Boolean = true,
    onDismiss: () -> Unit = {},
    onSwipe: ((up: Boolean) -> Unit)? = null,
    onTap: (() -> Unit)? = null,
    preview: ImageBitmap? = null,
    overPicture: @Composable () -> Unit = {},
) {
    SideEffect { DetailDebug.zoomableComposes++ }
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    var container by remember { mutableStateOf(Size.Zero) }
    val frame = remember(container, photo.aspectRatio, quarterTurn) {
        detailMediaFrame(container, photo.aspectRatio, quarterTurn)
    }
    state.layout(container, frame)

    val dismissEnabledNow by rememberUpdatedState(dismissEnabled)
    val onDismissNow by rememberUpdatedState(onDismiss)
    val onSwipeNow by rememberUpdatedState(onSwipe)
    val onTapNow by rememberUpdatedState(onTap)

    LaunchedEffect(photo.id) { state.reset() }
    val video = rememberVideoController(photo.takeIf { it.isVideo })

    val frameWDp = with(density) { frame.width.toDp() }
    val frameHDp = with(density) { frame.height.toDp() }
    val shape = remember(container) { RoundedCornerShape(with(density) { (container.width * DetailLayout.CornerRadius).toDp() }) }

    Box(
        modifier = modifier
            .fillMaxSize()
            .onSizeChanged { container = Size(it.width.toFloat(), it.height.toFloat()) }
            .pointerInput(Unit) {
                val slop = viewConfiguration.touchSlop
                var lastTapUp = 0L
                var lastTapPos = Offset.Zero
                var pendingTap: Job? = null
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = true)
                    state.cancelAnimation()
                    // A second touch inside the double-tap window: the first was not a single tap.
                    pendingTap?.cancel()
                    pendingTap = null
                    val tracker = VelocityTracker()
                    tracker.addPosition(down.uptimeMillis, down.position)
                    var mode = GestureMode.Undecided
                    var zoomMotion = 0f
                    var panMotion = Offset.Zero
                    var drag = Offset.Zero
                    var maxPointers = 1
                    var aborted = false
                    var lastUp = down.uptimeMillis
                    var lastFocus: Offset? = null
                    var event: PointerEvent
                    do {
                        event = awaitPointerEvent()
                        if (event.changes.any { it.isConsumed }) { aborted = true; break }
                        val pressed = event.changes.count { it.pressed }
                        if (pressed > maxPointers) maxPointers = pressed
                        val zoomChange = event.calculateZoom()
                        val pan = event.calculatePan()
                        val centroid = event.calculateCentroid(useCurrent = true)
                        val first = event.changes.first()
                        lastUp = first.uptimeMillis
                        if (centroid.isSpecified) tracker.addPosition(first.uptimeMillis, centroid)

                        if (mode == GestureMode.Undecided) {
                            zoomMotion += abs(1f - zoomChange)
                            panMotion += pan
                            val cs = event.calculateCentroidSize(useCurrent = false)
                            if (zoomMotion * cs > slop || panMotion.getDistance() > slop) {
                                val vertical = abs(panMotion.y) > abs(panMotion.x) * 1.1f
                                mode = when {
                                    maxPointers >= 2 || state.isZoomed -> GestureMode.Transform
                                    vertical && panMotion.y > 0f && dismissEnabledNow -> GestureMode.Dismiss
                                    vertical && panMotion.y < 0f && onSwipeNow != null -> GestureMode.SwipeUp
                                    vertical && panMotion.y > 0f && onSwipeNow != null -> GestureMode.SwipeDown
                                    else -> GestureMode.Ignore
                                }
                                // A drag spring cut short by this touch: pinch from where the picture is,
                                // or drag on from it.
                                if (mode == GestureMode.Transform) state.absorbDrag()
                                drag = if (mode == GestureMode.Dismiss && state.dragY > 0f) Offset(state.dragX, state.dragY) else Offset.Zero
                            } else {
                                continue
                            }
                        } else if (pressed >= 2 && mode != GestureMode.Transform) {
                            // A second finger joined a drag (or a sideways move we left alone): pinch,
                            // starting exactly from where the drag left the picture.
                            mode = GestureMode.Transform
                            state.absorbDrag()
                        }
                        if (mode == GestureMode.Ignore) continue

                        when (mode) {
                            GestureMode.Transform -> {
                                // Zoom about the centroid of the previous event, then move by the pan:
                                // the picture point under the fingers stays under them.
                                val focus = event.calculateCentroid(useCurrent = false)
                                if (focus.isSpecified && (zoomChange != 1f || pan != Offset.Zero)) {
                                    state.applyTransform(focus, zoomChange, pan, pinch = pressed >= 2)
                                }
                                if (centroid.isSpecified) lastFocus = centroid
                            }
                            GestureMode.Dismiss -> {
                                drag += pan
                                state.dragX = drag.x
                                state.dragY = max(0f, drag.y)
                            }
                            GestureMode.SwipeUp -> {
                                drag += pan
                                state.dragY = drag.y.coerceAtMost(0f) * 0.25f
                            }
                            GestureMode.SwipeDown -> {
                                drag += pan
                                state.dragY = drag.y.coerceAtLeast(0f) * 0.25f
                            }
                            else -> Unit
                        }
                        event.changes.forEach { if (it.positionChanged()) it.consume() }
                    } while (event.changes.any { it.pressed })

                    if (aborted) {
                        if (mode == GestureMode.Transform) {
                            state.launchAnimation(scope) { state.settle(0f, 0f, lastFocus) }
                        } else if (mode != GestureMode.Undecided && (state.dragX != 0f || state.dragY != 0f)) {
                            state.launchAnimation(scope) { state.springDragHome() }
                        }
                        return@awaitEachGesture
                    }

                    val v = tracker.calculateVelocity()
                    val h = container.height
                    when (mode) {
                        GestureMode.Undecided -> {
                            // A tap. Two taps close together zoom; a lone one (once the second
                            // can no longer come) is reported to [onTap].
                            if (maxPointers == 1 && lastUp - down.uptimeMillis < 300L) {
                                if (lastTapUp > 0L && down.uptimeMillis - lastTapUp < DoubleTapWindowMs &&
                                    (down.position - lastTapPos).getDistance() < slop * 10f
                                ) {
                                    lastTapUp = 0L
                                    state.launchAnimation(scope) { state.toggleZoom(down.position) }
                                } else {
                                    lastTapUp = lastUp
                                    lastTapPos = down.position
                                    val tap = onTapNow
                                    if (tap != null && !state.isZoomed) {
                                        pendingTap = scope.launch {
                                            delay(DoubleTapWindowMs)
                                            tap()
                                        }
                                    }
                                }
                            }
                        }
                        GestureMode.Transform -> {
                            state.launchAnimation(scope) { state.settle(v.x, v.y, lastFocus) }
                        }
                        GestureMode.Dismiss -> {
                            if (state.dragY > h * 0.16f || v.y > 1400f) {
                                onDismissNow()
                            } else {
                                state.launchAnimation(scope) { state.springDragHome() }
                            }
                        }
                        GestureMode.SwipeUp -> {
                            if (drag.y < -h * 0.06f || v.y < -900f) onSwipeNow?.invoke(true)
                            state.launchAnimation(scope) { state.springDragHome() }
                        }
                        GestureMode.SwipeDown -> {
                            if (drag.y > h * 0.06f || v.y > 900f) onSwipeNow?.invoke(false)
                            state.launchAnimation(scope) { state.springDragHome() }
                        }
                        GestureMode.Ignore -> Unit
                    }
                }
            },
    ) {
        // Media, positioned at the frame and transformed by the gesture state.
        Box(
            modifier = Modifier
                .offset { IntOffset(frame.left.roundToInt(), frame.top.roundToInt()) }
                .size(frameWDp, frameHDp)
                .graphicsLayer {
                    val s = state.scale * state.dragScale
                    scaleX = s
                    scaleY = s
                    translationX = state.offsetX + state.dragX
                    translationY = state.offsetY + state.dragY
                    this.shape = shape
                    clip = true
                },
            contentAlignment = Alignment.Center,
        ) {
            val innerW = if (quarterTurn) frameHDp else frameWDp
            val innerH = if (quarterTurn) frameWDp else frameHDp
            Box(
                modifier = Modifier
                    .requiredSize(innerW, innerH)
                    .graphicsLayer { rotationZ = rotation() },
            ) {
                if (photo.isVideo) {
                    VideoSurface(photo = photo, controller = video)
                } else {
                    PhotoSurface(photo, quarterTurn, preview)
                }
            }
        }

        // Over the picture, under the video bar: the caller's scrims, so they darken the picture
        // behind the bar and not the bar itself.
        overPicture()

        if (video != null) {
            // Leaves composition once faded out, so a hidden bar takes no touches.
            AnimatedVisibility(
                visible = showVideoControls,
                enter = fadeIn(tween(DetailLayout.ChromeFadeInMs)),
                exit = fadeOut(tween(DetailLayout.ChromeFadeOutMs)),
            ) {
                VideoControlsPlacement(
                    controller = video,
                    state = state,
                    frameW = frame.width,
                    frameH = frame.height,
                    frameCx = frame.center.x,
                    frameCy = frame.center.y,
                    containerW = container.width,
                    containerH = container.height,
                    rotation = rotation,
                )
            }
        }
    }
}

/** Convenience: [ZoomableMedia] wired to the current stage orientation. */
@Composable
fun ZoomableMediaOriented(
    photo: Photo,
    modifier: Modifier = Modifier,
    state: ZoomableState = rememberZoomableState(),
    dismissEnabled: Boolean = true,
    onDismiss: () -> Unit = {},
    onSwipe: ((up: Boolean) -> Unit)? = null,
) {
    val orientation = LocalStageOrientation.current
    val rot = animateStageRotation(orientation)
    ZoomableMedia(
        photo = photo,
        modifier = modifier,
        state = state,
        rotation = { rot.value },
        quarterTurn = orientation.isLandscape,
        dismissEnabled = dismissEnabled,
        onDismiss = onDismiss,
        onSwipe = onSwipe,
    )
}

/**
 * A still photo: a placeholder from memory under the sharp decodes of [DetailPicture], each new
 * one faded in over the one before ([SharpFadeMs]) instead of cut in.
 */
@Composable
private fun PhotoSurface(photo: Photo, quarterTurn: Boolean, preview: ImageBitmap?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    // First frame: the biggest picture of it already in memory. A small one (a grid cell) gets the
    // 680 px system thumbnail over it as soon as that is there.
    val placeholder = remember(photo.id) { cachedPreview(context, photo, preview) }
    Spacer(
        Modifier
            .fillMaxSize()
            .drawBehind { placeholder?.let { drawImage(it, dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt())) } },
    )
    if (placeholder == null || max(placeholder.width, placeholder.height) < PreviewEnoughPx) {
        val thumb = remember(photo.id) { ImageRequest.Builder(context).data(photo.uri).size(680).build() }
        AsyncImage(
            model = thumb,
            contentDescription = null,
            contentScale = ContentScale.FillBounds,
            modifier = Modifier.fillMaxSize(),
        )
    }

    // The sharp picture(s), faded in over whatever is showing as they arrive.
    val fade = remember(photo.id) { SharpFade() }
    DisposableEffect(photo.id) {
        val load = DetailPicture.acquire(context, photo, detailRestLongEdge(screenSize(context), photo.aspectRatio, quarterTurn))
        val job = scope.launch { snapshotFlow { load.bitmap }.collect { b -> if (b != null) fade.show(b) } }
        onDispose {
            job.cancel()
            DetailPicture.release(load)
        }
    }
    Spacer(
        Modifier
            .fillMaxSize()
            .drawBehind {
                val dst = IntSize(size.width.roundToInt(), size.height.roundToInt())
                fade.under?.let { drawImage(it, dstSize = dst) }
                fade.top?.let { drawImage(it, dstSize = dst, alpha = fade.alpha.value) }
            },
    )
}

/**
 * About the size of the detail's container (the whole screen), px, known before the first layout.
 * Only picks a decode sample size, so the system bars it may leave out do not matter.
 */
private fun screenSize(context: Context): Size {
    val m = context.resources.displayMetrics
    return Size(m.widthPixels.toFloat(), m.heightPixels.toFloat())
}

/** The sharp picture on top and the one it is fading in over. Read only while drawing. */
@Stable
private class SharpFade {
    var top: ImageBitmap? by mutableStateOf(null)
        private set
    var under: ImageBitmap? by mutableStateOf(null)
        private set
    val alpha = Animatable(1f)

    suspend fun show(next: ImageBitmap) {
        if (next === top) return
        under = top
        top = next
        alpha.snapTo(0f)
        alpha.animateTo(1f, tween(SharpFadeMs, easing = LinearEasing))
        under = null
    }
}
