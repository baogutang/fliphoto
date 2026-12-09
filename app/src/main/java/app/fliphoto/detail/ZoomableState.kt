package app.fliphoto.detail

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.exponentialDecay
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.util.lerp
import app.fliphoto.stage.Stage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * Transform + dismiss-drag state of [ZoomableMedia].
 *
 * Every number here changes per frame while a finger is down. Read them only inside
 * `graphicsLayer { }`, `drawBehind { }` or `layout { }` lambdas, never during composition.
 *
 * Geometry (container size and media frame) is pushed in by [ZoomableMedia]; it is plain data, not
 * observable state.
 */
@Stable
class ZoomableState {
    /** 1 = fitted into the frame. Pinch range is 1..[MaxScale]. */
    var scale by mutableFloatStateOf(1f)
        internal set
    /** Pan, in container pixels, relative to the frame centre. */
    var offsetX by mutableFloatStateOf(0f)
        internal set
    var offsetY by mutableFloatStateOf(0f)
        internal set
    /** Follow-the-finger offset while dragging down to dismiss (or a short up / down swipe). */
    var dragX by mutableFloatStateOf(0f)
        internal set
    var dragY by mutableFloatStateOf(0f)
        internal set

    private var containerW = 0f
    private var containerH = 0f
    private var frameCx = 0f
    private var frameCy = 0f
    private var frameW = 0f
    private var frameH = 0f
    private var job: Job? = null

    val isZoomed: Boolean get() = scale > 1.01f

    /** 0 at rest, 1 when dragged down by 30% of the height. Read in a draw / layer lambda. */
    val dismissProgress: Float
        get() = if (containerH <= 0f) 0f else (dragY / (containerH * 0.30f)).coerceIn(0f, 1f)

    /** Extra shrink while dragging down (1 at rest). */
    val dragScale: Float get() = 1f - 0.4f * dismissProgress

    internal fun layout(container: Size, frame: Rect) {
        containerW = container.width
        containerH = container.height
        frameCx = frame.center.x
        frameCy = frame.center.y
        frameW = frame.width
        frameH = frame.height
    }

    internal fun cancelAnimation() {
        job?.cancel()
        job = null
    }

    internal fun launchAnimation(scope: CoroutineScope, block: suspend () -> Unit) {
        job?.cancel()
        job = scope.launch { block() }
    }

    // ---------------------------------------------------------------- bounds

    // Offsets are relative to the frame centre (the layer's pivot); the viewport is the container.
    private fun minOffX(s: Float) = ZoomMath.minOffset(frameW * s, -frameCx, containerW - frameCx)
    private fun maxOffX(s: Float) = ZoomMath.maxOffset(frameW * s, -frameCx, containerW - frameCx)
    private fun minOffY(s: Float) = ZoomMath.minOffset(frameH * s, -frameCy, containerH - frameCy)
    private fun maxOffY(s: Float) = ZoomMath.maxOffset(frameH * s, -frameCy, containerH - frameCy)

    // ---------------------------------------------------------------- gesture steps

    /**
     * One step of a pinch or of a one-finger pan of a zoomed picture. [focus] is the fingers'
     * centroid BEFORE this step (container coordinates), [pan] how far it moved in this step.
     *
     * Pinch ([pinch] true): the picture point under the fingers stays exactly under them; nothing
     * is clamped while they are down (it used to be pulled back to the bounds on every event, which
     * dragged the picture away from the fingers whenever it was still smaller than the screen on
     * one axis). One finger: the pan is resisted past the bounds ([ZoomMath.resistedMove]).
     * [settle] brings everything back in range when the fingers lift.
     */
    internal fun applyTransform(focus: Offset, zoomChange: Float, pan: Offset, pinch: Boolean) {
        if (pinch) {
            val old = scale
            val next = (old * zoomChange).coerceIn(MinPinchScale, MaxPinchScale)
            offsetX = ZoomMath.focalOffset(offsetX, old, next, focus.x - frameCx, pan.x)
            offsetY = ZoomMath.focalOffset(offsetY, old, next, focus.y - frameCy, pan.y)
            scale = next
        } else {
            val s = scale
            offsetX = ZoomMath.resistedMove(offsetX, pan.x, minOffX(s), maxOffX(s))
            offsetY = ZoomMath.resistedMove(offsetY, pan.y, minOffY(s), maxOffY(s))
        }
    }

    /**
     * A pinch takes over from a dismiss drag (or a short swipe): the drag offset and its shrink
     * become part of the transform, so the picture stays exactly where it is under the fingers
     * instead of springing home while they pinch.
     */
    internal fun absorbDrag() {
        if (dragX == 0f && dragY == 0f) return
        val ds = dragScale
        scale *= ds
        offsetX += dragX
        offsetY += dragY
        dragX = 0f
        dragY = 0f
    }

    /**
     * Called when the fingers lift after a transform: bring scale and offset in range, keep
     * momentum. An over- or under-zoom springs back about [focus] (container coordinates, where
     * the fingers last were), so the part being looked at stays put.
     */
    internal suspend fun settle(vx: Float, vy: Float, focus: Offset? = null) {
        val s = scale
        if (s < 1f || s > MaxScale) {
            val target = s.coerceIn(1f, MaxScale)
            val fx = focus?.x?.minus(frameCx) ?: 0f
            val fy = focus?.y?.minus(frameCy) ?: 0f
            val tx = ZoomMath.clampOffset(ZoomMath.focalOffset(offsetX, s, target, fx), minOffX(target), maxOffX(target))
            val ty = ZoomMath.clampOffset(ZoomMath.focalOffset(offsetY, s, target, fy), minOffY(target), maxOffY(target))
            val s0 = s
            val x0 = offsetX
            val y0 = offsetY
            animate(0f, 1f, animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness)) { f, _ ->
                scale = lerp(s0, target, f)
                offsetX = lerp(x0, tx, f)
                offsetY = lerp(y0, ty, f)
            }
            return
        }
        coroutineScope {
            launch { settleAxis(offsetX, vx, minOffX(s), maxOffX(s)) { offsetX = it } }
            launch { settleAxis(offsetY, vy, minOffY(s), maxOffY(s)) { offsetY = it } }
        }
    }

    private suspend fun settleAxis(start: Float, velocity: Float, lo: Float, hi: Float, set: (Float) -> Unit) {
        if (start < lo || start > hi) {
            val target = start.coerceIn(lo, hi)
            animate(start, target, velocity, spring(Stage.SettleDamping, Stage.SettleStiffness)) { v, _ -> set(v) }
            return
        }
        if (abs(velocity) < 120f || lo == hi) return
        val a = Animatable(start)
        a.updateBounds(lo, hi)
        a.animateDecay(velocity, exponentialDecay(frictionMultiplier = 1.4f)) { set(value) }
    }

    /**
     * Double tap: 1x <-> [DoubleTapScale] about [at] (container coordinates): the tapped point stays
     * under the finger, unless that would leave a gap at an edge (then the bounds win).
     */
    internal suspend fun toggleZoom(at: Offset) {
        val s0 = scale
        val target = if (s0 > 1.05f) 1f else DoubleTapScale
        val tx = ZoomMath.clampOffset(ZoomMath.focalOffset(offsetX, s0, target, at.x - frameCx), minOffX(target), maxOffX(target))
        val ty = ZoomMath.clampOffset(ZoomMath.focalOffset(offsetY, s0, target, at.y - frameCy), minOffY(target), maxOffY(target))
        val x0 = offsetX
        val y0 = offsetY
        animate(0f, 1f, animationSpec = spring(0.88f, 360f)) { f, _ ->
            scale = lerp(s0, target, f)
            offsetX = lerp(x0, tx, f)
            offsetY = lerp(y0, ty, f)
        }
        scale = target
        offsetX = tx
        offsetY = ty
    }

    /**
     * Back to the resting size, with the double tap's motion: scale and pan ease together, which
     * is a plain zoom about the one screen point that is already where it ends up, so nothing
     * drifts sideways on the way. Back uses this while zoomed in ([detailBackStep]).
     */
    internal suspend fun zoomOut() {
        val s0 = scale
        val x0 = offsetX
        val y0 = offsetY
        // At rest the frame is centred in the container: pan 0 (exactly the state it opened in).
        animate(0f, 1f, animationSpec = spring(0.88f, 360f)) { f, _ ->
            scale = lerp(s0, 1f, f)
            offsetX = lerp(x0, 0f, f)
            offsetY = lerp(y0, 0f, f)
        }
        scale = 1f
        offsetX = 0f
        offsetY = 0f
    }

    /** Springs the dismiss drag back to rest. */
    internal suspend fun springDragHome() {
        val x0 = dragX
        val y0 = dragY
        if (x0 == 0f && y0 == 0f) return
        animate(1f, 0f, animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness)) { f, _ ->
            dragX = x0 * f
            dragY = y0 * f
        }
        dragX = 0f
        dragY = 0f
    }

    /** Slides the content off the bottom (continuation of a dismiss), then returns. */
    suspend fun flingOut() {
        val y0 = dragY
        val target = containerH * 0.55f
        if (target <= y0) return
        animate(y0, target, animationSpec = tween(200, easing = FastOutLinearInEasing)) { v, _ -> dragY = v }
    }

    /** Back to 1x and no drag, no animation. */
    fun reset() {
        cancelAnimation()
        scale = 1f
        offsetX = 0f
        offsetY = 0f
        dragX = 0f
        dragY = 0f
    }

    companion object {
        const val MaxScale = 5f
        const val DoubleTapScale = 2.5f
        private const val MinPinchScale = 0.75f
        private const val MaxPinchScale = 6.5f
    }
}
