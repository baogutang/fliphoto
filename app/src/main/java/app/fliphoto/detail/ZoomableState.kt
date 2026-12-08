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

    private fun minOffX(s: Float) = axisBounds(containerW, frameW * s, frameCx).first
    private fun maxOffX(s: Float) = axisBounds(containerW, frameW * s, frameCx).second
    private fun minOffY(s: Float) = axisBounds(containerH, frameH * s, frameCy).first
    private fun maxOffY(s: Float) = axisBounds(containerH, frameH * s, frameCy).second

    /** Offset range that keeps the scaled picture covering the container; centred when it is smaller. */
    private fun axisBounds(container: Float, scaled: Float, center: Float): Pair<Float, Float> {
        val lo = container - scaled / 2f - center
        val hi = scaled / 2f - center
        return if (lo > hi) {
            val mid = container / 2f - center
            mid to mid
        } else {
            lo to hi
        }
    }

    // ---------------------------------------------------------------- gesture steps

    /**
     * One step of a two-finger / zoomed one-finger gesture. [centroid] is in container coordinates.
     * The point under the fingers stays under the fingers.
     */
    internal fun applyTransform(centroid: Offset, zoomChange: Float, pan: Offset) {
        val old = scale
        val next = (old * zoomChange).coerceIn(MinPinchScale, MaxPinchScale)
        val k = next / old
        val cx = centroid.x - frameCx
        val cy = centroid.y - frameCy
        var nx = cx - k * (cx - offsetX) + pan.x
        var ny = cy - k * (cy - offsetY) + pan.y
        nx = resist(nx, minOffX(next), maxOffX(next))
        ny = resist(ny, minOffY(next), maxOffY(next))
        scale = next
        offsetX = nx
        offsetY = ny
    }

    /** Past the edge the content still follows the finger, but with growing resistance. */
    private fun resist(v: Float, lo: Float, hi: Float): Float = when {
        v < lo -> lo + (v - lo) * 0.35f
        v > hi -> hi + (v - hi) * 0.35f
        else -> v
    }

    /** Called when the fingers lift after a transform: bring scale and offset in range, keep momentum. */
    internal suspend fun settle(vx: Float, vy: Float) {
        val s = scale
        if (s < 1f || s > MaxScale) {
            val target = s.coerceIn(1f, MaxScale)
            val tx = (offsetX * target / s).coerceIn(minOffX(target), maxOffX(target))
            val ty = (offsetY * target / s).coerceIn(minOffY(target), maxOffY(target))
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

    /** Double tap: 1x <-> [DoubleTapScale], centred on [at] (container coordinates). */
    internal suspend fun toggleZoom(at: Offset) {
        val s0 = scale
        val target = if (s0 > 1.05f) 1f else DoubleTapScale
        val k = target / s0
        val cx = at.x - frameCx
        val cy = at.y - frameCy
        val tx = (cx - k * (cx - offsetX)).coerceIn(minOffX(target), maxOffX(target))
        val ty = (cy - k * (cy - offsetY)).coerceIn(minOffY(target), maxOffY(target))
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
