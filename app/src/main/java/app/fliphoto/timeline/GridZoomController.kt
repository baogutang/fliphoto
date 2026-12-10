package app.fliphoto.timeline

import android.animation.ValueAnimator
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.stopScroll
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.isCtrlPressed
import androidx.compose.ui.unit.IntSize
import app.fliphoto.app.PerfTrace
import app.fliphoto.picker.ThumbLoads
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Pinch zoom of the whole month grid, like the system gallery: the photo under the fingers stays
 * under them, the grid follows the fingers continuously, and every time the cells pass the size of
 * another level the grid lays itself out again with that level's columns while each photo glides
 * from where it was to its new cell. Letting go settles on a level (the speed of the pinch counts),
 * critically damped, so it never overshoots.
 *
 * The grid is always drawn from the level with the largest cells that are not bigger than what the
 * fingers ask for ([GridZoom.floorLevel]), scaled up, so it fills the screen between levels; only the
 * rubber band past the densest level shows it smaller.
 *
 * Positions come from [GridGeometry] (the layout is computed, not measured), so a switch knows the
 * new layout in the frame it asks for it. Transform, morph and fade are read in draw only.
 */
@Stable
internal class GridZoomController(
    private val scope: CoroutineScope,
    private val gridState: LazyGridState,
    initialPosition: Int,
    /** Told the L-number ([GridZoom.Level.index]) the grid came to rest on. */
    private val onSettled: (level: Int) -> Unit,
) {
    // ---- set by the screen on every composition
    var levels: List<GridZoom.Level> = emptyList()
    var geometries: List<GridGeometry> = emptyList()
    var padTop = 0
    var padBottom = 0
    var viewport: IntSize = IntSize.Zero

    // ---- read by the screen
    /** Position in [levels] of the layout the grid shows. */
    var position by mutableIntStateOf(initialPosition)
        private set

    /** How the laid-out grid is drawn (identity at rest). Read in draw only. */
    var transform by mutableStateOf(ZoomTransform.Identity)
        private set

    /** Opacity of the grid during a reduced-motion level change. Read in draw only. */
    var fade by mutableFloatStateOf(1f)
        private set

    /** True from the first touch of a pinch until the grid is at rest again. */
    var active by mutableStateOf(false)
        private set

    private val morph = Animatable(0f)
    private var morphFrom = HashMap<Any, FloatArray>()
    private var morphJob: Job? = null

    private var settleJob: Job? = null
    private var settleTarget = -1

    /** Content y at the top of the window while active (the controller owns the scroll then). */
    private var scroll = 0f

    /** Cell size the fingers ask for (before and after the rubber band). */
    private var rawV = 0f
    private var shownV = 0f
    private var pivotX = 0f
    private var pivotY = 0f
    private val times = LongArray(16)
    private val values = FloatArray(16)
    private var sampleCount = 0

    private val cells: FloatArray get() = FloatArray(geometries.size) { geometries[it].slot.toFloat() }

    private val geometry: GridGeometry? get() = geometries.getOrNull(position)

    val canZoomIn: Boolean get() = position > 0
    val canZoomOut: Boolean get() = position < levels.lastIndex

    /** Keeps [position] valid when the screen width (and so the levels) changes. */
    fun fit(newPosition: Int) {
        if (newPosition != position && !active) position = newPosition
    }

    private fun reducedMotion(): Boolean = !ValueAnimator.areAnimatorsEnabled()

    // ------------------------------------------------------------------ gestures

    private fun begin(cx: Float, cy: Float) {
        val g = geometry ?: return
        settleJob?.cancel()
        settleJob = null
        settleTarget = -1
        if (!active) {
            scroll = g.scrollOf(gridState.firstVisibleItemIndex, gridState.firstVisibleItemScrollOffset).toFloat()
            active = true
            ThumbLoads.paused = true
        }
        shownV = g.slot * transform.scale
        rawV = shownV
        pivotX = cx
        pivotY = cy
        sampleCount = 0
    }

    private fun pinch(factor: Float, from: Offset, to: Offset, timeMs: Long) {
        val cells = cells
        if (cells.isEmpty() || factor <= 0f || !factor.isFinite()) return
        rawV *= factor
        sample(timeMs)
        pivotX = to.x
        pivotY = to.y
        if (reducedMotion()) return
        val next = GridZoom.rubber(rawV, cells.last(), cells.first())
        val f = next / shownV
        shownV = next
        transform = transform.pinch(f, from.x, from.y, to.x, to.y)
        keepCovered()
        followLevel()
    }

    private fun end() {
        val cells = cells
        if (cells.isEmpty()) return finish()
        val velocity = velocity()
        if (reducedMotion()) {
            val target = GridZoom.settleLevel(cells, rawV, 0f)
            return fadeTo(target)
        }
        val target = GridZoom.settleLevel(cells, shownV, velocity)
        settleTo(target, pivotX, pivotY, velocity)
    }

    /**
     * One level in or out ([direction] −1 = larger photos), about the screen point ([cx], [cy]).
     * Keys and accessibility actions zoom about the leading edge, where every row starts, so a
     * sparse month's few photos stay in view instead of growing off the side before the reflow.
     */
    fun step(direction: Int, cx: Float = 0f, cy: Float = (padTop + viewport.height) / 2f) {
        val from = if (settleTarget >= 0) settleTarget else position
        val target = (from + direction).coerceIn(0, levels.lastIndex)
        if (target == from || geometries.isEmpty()) return
        if (reducedMotion()) return fadeTo(target)
        begin(cx, cy)
        settleTo(target, cx, cy, 0f)
    }

    /**
     * Settles on level [target] about the screen point ([cx], [cy]), starting at [velocity] (ln of
     * the cell size per second). Animated in ln of the cell size, so a step takes the same time at
     * every level.
     */
    private fun settleTo(target: Int, cx: Float, cy: Float, velocity: Float) {
        val cells = cells
        settleTarget = target
        settleJob?.cancel()
        settleJob = scope.launch {
            val t0 = System.nanoTime()
            var last = 0L
            var frames = 0
            var longest = 0L
            val goal = ln(cells[target])
            val anim = Animatable(ln(shownV), visibilityThreshold = SETTLE_THRESHOLD)
            // Critically damped: a start speed toward the level faster than this would carry it past.
            val toward = goal - anim.value
            val limit = sqrt(SETTLE_STIFFNESS) * abs(toward)
            val v0 = if (velocity * toward > 0f) velocity.coerceIn(-limit, limit) else velocity
            anim.animateTo(
                goal,
                spring(dampingRatio = 1f, stiffness = SETTLE_STIFFNESS, visibilityThreshold = SETTLE_THRESHOLD),
                initialVelocity = v0,
            ) {
                if (PerfTrace.ENABLED) {
                    val now = System.nanoTime()
                    if (last != 0L) longest = maxOf(longest, now - last)
                    last = now
                    frames++
                }
                val v = exp(value)
                val f = v / shownV
                shownV = v
                rawV = v
                transform = transform.about(transform.scale * f, cx, cy)
                keepCovered()
                followLevel()
            }
            shownV = cells[target]
            if (position != target) switchTo(target)
            if (PerfTrace.ENABLED) {
                PerfTrace.note("grid zoom settle ${PerfTrace.since(t0)} ms: $frames frames, longest gap ${"%.1f".format(longest / 1e6)} ms")
            }
            finish()
        }
    }

    private fun finish() {
        val g = geometry
        if (g != null && transform != ZoomTransform.Identity) {
            // At scale 1 the move left over (the list could not scroll further) goes into the scroll.
            val max = g.maxScroll(viewport.height, padTop, padBottom).toFloat()
            scroll = (scroll - transform.ty).coerceIn(0f, max)
            requestScroll()
        }
        transform = ZoomTransform.Identity
        active = false
        settleTarget = -1
        settleJob = null
        ThumbLoads.paused = false
        levels.getOrNull(position)?.let { onSettled(it.index) }
    }

    /** Reduced motion: no scaling, the grid fades out, changes level and fades back in. */
    private fun fadeTo(target: Int) {
        settleJob?.cancel()
        settleTarget = target
        settleJob = scope.launch {
            val g0 = geometry
            if (!active && g0 != null) {
                scroll = g0.scrollOf(gridState.firstVisibleItemIndex, gridState.firstVisibleItemScrollOffset).toFloat()
                active = true
            }
            val a = Animatable(fade)
            a.animateTo(0f, tween(90)) { fade = value }
            val old = geometry
            val new = geometries.getOrNull(target)
            if (old != null && new != null && target != position) {
                // The entry at the top of the window stays at the top.
                val anchor = old.indexAt(1f, scroll + 1f)
                val into = scroll - old.top(anchor)
                position = target
                scroll = (new.top(anchor) + into * new.cellH / old.cellH.toFloat())
                    .coerceIn(0f, new.maxScroll(viewport.height, padTop, padBottom).toFloat())
                requestScroll()
            }
            transform = ZoomTransform.Identity
            a.animateTo(1f, tween(120)) { fade = value }
            finish()
        }
    }

    // ------------------------------------------------------------------ frame maths

    /** Keeps the drawn grid over its whole window: sideways by clamping, up and down by scrolling. */
    private fun keepCovered() {
        val g = geometry ?: return
        var t = transform
        if (t.scale >= 1f) {
            val xr = ZoomAnchor.coverRange(viewport.width.toFloat(), t.scale)
            t = t.copy(tx = t.tx.coerceIn(xr[0], xr[1]))
            val max = g.maxScroll(viewport.height, padTop, padBottom).toFloat()
            val a = ZoomAnchor.absorb(t.ty, t.scale, viewport.height.toFloat(), scroll, max)
            if (a[0] != scroll) {
                scroll = a[0]
                requestScroll()
            }
            // At the top or the end of the list what the scroll cannot take stays covered too:
            // the grid keeps to its edge rather than leaving a gap (the anchor gives way there).
            val yr = ZoomAnchor.coverRange(viewport.height.toFloat(), t.scale)
            t = t.copy(ty = a[1].coerceIn(yr[0], yr[1]))
        }
        transform = t
    }

    private fun followLevel() {
        val target = GridZoom.floorLevel(cells, shownV)
        if (target != position) switchTo(target)
    }

    /**
     * Lays the grid out with level [target], drawn at the same visual size, the photo under the
     * fingers kept at its height, and every photo in view gliding from where it was.
     */
    private fun switchTo(target: Int) {
        val old = geometry ?: return
        val new = geometries.getOrNull(target) ?: return
        val t0 = if (PerfTrace.ENABLED) System.nanoTime() else 0L
        val t = transform
        val p = morph.value
        val entries = gridState.layoutInfo.visibleItemsInfo
        // Where everything in view is drawn now (with what is left of a running glide).
        val rects = HashMap<Any, FloatArray>(entries.size * 2)
        for (info in entries) {
            val i = info.index
            if (i >= old.count) continue
            var l = old.left(i).toFloat()
            var top = padTop + old.top(i) - scroll
            var w = old.widthOf(i).toFloat()
            var h = old.heightOf(i).toFloat()
            val d = morphFrom[info.key]
            if (d != null && p > 0f) {
                l += d[0] * p
                top += d[1] * p
                w *= 1f + (d[2] - 1f) * p
                h *= 1f + (d[3] - 1f) * p
            }
            rects[info.key] = floatArrayOf(t.screenX(l), t.screenY(top), w * t.scale, h * t.scale)
        }
        // The photo under the fingers.
        val anchor = old.indexAt(t.layoutX(pivotX), t.layoutY(pivotY) - padTop + scroll)
        val anchorRect = floatArrayOf(
            t.screenX(old.left(anchor).toFloat()),
            t.screenY(padTop + old.top(anchor) - scroll),
        )
        val scale = shownV / new.slot
        val max = new.maxScroll(viewport.height, padTop, padBottom).toFloat()
        var next = scroll
        var ty = t.ty
        var tx = anchorRect[0] - new.left(anchor) * scale
        if (scale >= 1f) {
            val xr = ZoomAnchor.coverRange(viewport.width.toFloat(), scale)
            tx = tx.coerceIn(xr[0], xr[1])
            val yr = ZoomAnchor.coverRange(viewport.height.toFloat(), scale)
            ty = ty.coerceIn(yr[0], yr[1])
        } else {
            tx = pivotX * (1f - scale)
            ty = pivotY * (1f - scale)
        }
        // Scroll so the anchor's line is at the same height on screen, then take up what the list
        // cannot scroll in the move.
        next = (padTop + new.top(anchor) - (anchorRect[1] - ty) / scale).coerceIn(0f, max)
        ty = anchorRect[1] - (padTop + new.top(anchor) - next) * scale
        if (scale >= 1f) {
            val yr = ZoomAnchor.coverRange(viewport.height.toFloat(), scale)
            ty = ty.coerceIn(yr[0], yr[1])
        }
        val nt = ZoomTransform(scale, tx, ty)

        val from = HashMap<Any, FloatArray>(rects.size * 2)
        val keys = HashMap<Any, Int>(entries.size * 2)
        for (info in entries) keys[info.key] = info.index
        for ((key, r) in rects) {
            val i = keys[key] ?: continue
            if (i >= new.count) continue
            val d = ZoomAnchor.morph(
                r,
                new.left(i).toFloat(),
                padTop + new.top(i) - next,
                new.widthOf(i).toFloat(),
                new.heightOf(i).toFloat(),
                nt,
            )
            // A month title spans the width at every level while its height changes (the compact
            // one at the densest): scale it evenly by height, so its text never stretches.
            if (new.isHeader(i)) d[2] = d[3]
            from[key] = d
        }
        position = target
        scroll = next
        requestScroll()
        transform = nt
        morphFrom = from
        morphJob?.cancel()
        morphJob = scope.launch {
            morph.snapTo(1f)
            morph.animateTo(0f, tween(MORPH_MS, easing = FastOutSlowInEasing))
        }
        if (PerfTrace.ENABLED) {
            PerfTrace.note("grid zoom -> L${levels.getOrNull(target)?.index} cols ${new.columns} switch ${PerfTrace.since(t0)} ms")
        }
    }

    private fun requestScroll() {
        val g = geometry ?: return
        val p = g.position(scroll.roundToInt())
        gridState.requestScrollToItem(p[0], p[1])
    }

    /** Layer of the entry [key]: the glide from its old place, or a fade in if it was not in view. */
    fun applyItem(scope: GraphicsLayerScope, key: Any) {
        val p = morph.value
        if (p <= 0f) return
        val d = morphFrom[key]
        if (d == null) {
            scope.alpha = 1f - p
            return
        }
        scope.transformOrigin = TransformOrigin(0f, 0f)
        scope.translationX = d[0] * p
        scope.translationY = d[1] * p
        scope.scaleX = 1f + (d[2] - 1f) * p
        scope.scaleY = 1f + (d[3] - 1f) * p
    }

    /** Layer of the whole grid. */
    fun applyGrid(scope: GraphicsLayerScope) {
        val t = transform
        scope.alpha = fade
        if (t == ZoomTransform.Identity) return
        scope.transformOrigin = TransformOrigin(0f, 0f)
        scope.scaleX = t.scale
        scope.scaleY = t.scale
        scope.translationX = t.tx
        scope.translationY = t.ty
    }

    private fun sample(timeMs: Long) {
        val i = sampleCount % times.size
        times[i] = timeMs
        values[i] = ln(rawV)
        sampleCount++
    }

    /** ln(cell size) per second over the last ~100 ms of the pinch. */
    private fun velocity(): Float {
        val n = minOf(sampleCount, times.size)
        if (n < 2) return 0f
        val last = (sampleCount - 1) % times.size
        var first = last
        for (k in 1 until n) {
            val i = (sampleCount - 1 - k) % times.size
            if (times[last] - times[i] > 100L) break
            first = i
        }
        val dt = (times[last] - times[first]) / 1000f
        if (dt < 0.012f) return 0f
        return ((values[last] - values[first]) / dt).coerceIn(-20f, 20f)
    }

    // ------------------------------------------------------------------ input

    /**
     * Two fingers anywhere on the grid: from the moment the second finger is down, every change is
     * taken here (first pass), so the list does not scroll and no cell is clicked or long-pressed.
     */
    suspend fun PointerInputScope.pinchGestures(enabled: () -> Boolean) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            var pinching = false
            while (true) {
                val e = awaitPointerEvent(PointerEventPass.Initial)
                val pressed = e.changes.count { it.pressed }
                if (!pinching && pressed >= 2 && enabled()) {
                    pinching = true
                    val c = centroid(e.changes.filter { it.pressed }.map { it.position })
                    gridState.let { scope.launch { it.stopScroll() } }
                    begin(c.x, c.y)
                }
                if (pinching) {
                    val both = e.changes.filter { it.pressed && it.previousPressed }
                    if (both.size >= 2) {
                        val now = both.map { it.position }
                        val before = both.map { it.previousPosition }
                        val c1 = centroid(now)
                        val c0 = centroid(before)
                        val s1 = spread(now, c1)
                        val s0 = spread(before, c0)
                        if (s0 > 1f && s1 > 1f) pinch(s1 / s0, c0, c1, e.changes.first().uptimeMillis)
                    }
                    e.changes.forEach { it.consume() }
                }
                if (e.changes.none { it.pressed }) break
            }
            if (pinching) end()
        }
    }

    /** Ctrl + mouse wheel: one level per notch, about the pointer. */
    suspend fun PointerInputScope.wheelZoom(enabled: () -> Boolean) {
        awaitPointerEventScope {
            while (true) {
                val e = awaitPointerEvent(PointerEventPass.Initial)
                if (e.type != PointerEventType.Scroll || !e.keyboardModifiers.isCtrlPressed || !enabled()) continue
                val c = e.changes.firstOrNull() ?: continue
                val dy = c.scrollDelta.y
                if (abs(dy) < 0.01f) continue
                step(if (dy < 0f) -1 else 1, c.position.x, c.position.y)
                e.changes.forEach { it.consume() }
            }
        }
    }

    private fun centroid(points: List<Offset>): Offset {
        var x = 0f
        var y = 0f
        for (p in points) {
            x += p.x
            y += p.y
        }
        return Offset(x / points.size, y / points.size)
    }

    private fun spread(points: List<Offset>, c: Offset): Float {
        var s = 0f
        for (p in points) s += (p - c).getDistance()
        return s / points.size
    }

    companion object {
        /** Critically damped: one level in 220–250 ms (to within 0.1 % of the size), never past it. */
        const val SETTLE_STIFFNESS = 1300f
        const val SETTLE_THRESHOLD = 0.001f
        const val MORPH_MS = 220
    }
}
