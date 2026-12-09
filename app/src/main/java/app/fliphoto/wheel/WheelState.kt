package app.fliphoto.wheel

import androidx.compose.animation.core.DecayAnimationSpec
import androidx.compose.animation.core.calculateTargetValue
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.positionInRoot
import app.fliphoto.stage.Stage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Where one wheel item is drawn right now, in wheel-local pixels (or root pixels, see
 * [WheelState.itemPoseInRoot]). [rotationDeg] includes the landscape content rotation.
 * The item box of [size] is scaled by [scale] and turned by [rotationDeg] around [center].
 */
@Immutable
data class WheelItemPose(
    val center: Offset,
    val rotationDeg: Float,
    val scale: Float,
    val size: Size,
) {
    /** Axis-aligned bounds of the scaled box before rotation (exact when the item is upright). */
    val bounds: Rect
        get() = Rect(
            left = center.x - size.width * scale / 2f,
            top = center.y - size.height * scale / 2f,
            right = center.x + size.width * scale / 2f,
            bottom = center.y + size.height * scale / 2f,
        )
}

/**
 * State of an [OrbitalWheel].
 *
 * [position] changes every frame while the wheel moves: read it only inside draw / layout /
 * `graphicsLayer {}` lambdas. [nearestIndex] and [isMoving] change rarely and are safe to read
 * in composition.
 *
 * Programmatic motion ([animateToIndex], [snapToIndex]) must be called from a coroutine that
 * has a frame clock (`rememberCoroutineScope()` / `LaunchedEffect`). A touch cancels it.
 */
@Stable
class WheelState internal constructor(initialIndex: Int, itemCount: Int) {

    private var count by mutableIntStateOf(itemCount.coerceAtLeast(0))

    /** Raw position (see [WheelPhysics]); source of truth while dragging / animating. */
    private var raw: Float = initialIndex.coerceIn(0, max(itemCount - 1, 0)).toFloat()

    private var shown by mutableFloatStateOf(raw)
    private var nearest by mutableIntStateOf(raw.roundToInt())
    private var anchor by mutableIntStateOf(floor(raw).toInt())
    private var labelAnchor by mutableIntStateOf(floor(raw + LabelPhase).toInt())

    /**
     * One flag per index that has been composed: at a detent exactly two flip, so exactly two
     * slots are invalidated (cheaper than every slot re-deriving it from [nearestIndex]).
     */
    private val selectionFlags = HashMap<Int, MutableState<Boolean>>()
    private var dragging by mutableStateOf(false)
    private var animating by mutableStateOf(false)

    /** Fractional index at the focus. Draw / layout phase only. */
    val position: Float get() = shown

    /** Whole index closest to the focus, clamped to the valid range. Changes once per detent. */
    val nearestIndex: Int get() = nearest

    /**
     * Left end of the unit interval the position is in (`floor(position)`, with a little
     * hysteresis). The composed window follows this, not [nearestIndex]: the window moves at
     * whole positions and the selection at half positions, so the two never land in one frame.
     */
    internal val windowAnchor: Int get() = anchor

    /** Same for the labels, a quarter step off, so labels enter in other frames than items. */
    internal val labelWindowAnchor: Int get() = labelAnchor

    /** Bumped when a slot starts showing another index without the window moving (a list edit). */
    internal var slotEpoch by mutableIntStateOf(0)

    /** Whether [index] is the selected item; flips once at the detent that enters / leaves it. */
    internal fun selectionOf(index: Int): State<Boolean> = selectionFlags.getOrPut(index) {
        mutableStateOf(index == Snapshot.withoutReadObservation { nearest })
    }

    /** True while a finger drags the wheel or it is flinging / settling. */
    val isMoving: Boolean get() = dragging || animating

    var itemCount: Int
        get() = count
        set(value) {
            val v = value.coerceAtLeast(0)
            if (v == count) return
            count = v
            val maxI = maxIndex
            if (raw > maxI || nearest > maxI.toInt()) {
                stopMotion()
                setRaw(raw.coerceIn(0f, maxI))
            }
        }

    private val maxIndex: Float get() = max(count - 1, 0).toFloat()

    // ----------------------------------------------------------- set by OrbitalWheel

    internal var geometry: WheelGeometry = WheelGeometry()
    internal var decay: DecayAnimationSpec<Float>? = null
    internal var viewportWidth: Float = 0f
    internal var viewportHeight: Float = 0f
    internal var itemBoxPx: Size = Size.Zero
    internal var coordinates: LayoutCoordinates? = null
    internal var extraRotation: () -> Float = { 0f }
    internal var settleStiffness: Float = Stage.SettleStiffness
    internal var settleDamping: Float = Stage.SettleDamping

    /** Index of the slot that received the latest press, and that press's uptime. */
    private var touchedIndex = -1
    private var touchedAt = Long.MIN_VALUE

    private val pitch: Float get() = geometry.pitchPx(viewportWidth).takeIf { it > 0f } ?: 1f

    // ------------------------------------------------------------------ public API

    /** Signed distance of [index] from the focus (`index − position`). Draw / layout phase only. */
    fun offsetFromFocus(index: Int): Float = index - shown

    /** Current pose of item [index] in wheel-local pixels, or null before the first layout. */
    fun itemPose(index: Int): WheelItemPose? {
        val w = viewportWidth
        if (w <= 0f) return null
        val d = displayIndex(index) - shown
        val g = geometry
        return WheelItemPose(
            center = Offset(g.itemCenterX(d, w), g.itemCenterY(d, w, viewportHeight)),
            rotationDeg = g.itemAngleDeg(d) + extraRotation(),
            scale = g.itemScale(d),
            size = itemBoxPx,
        )
    }

    /** Same as [itemPose] but in root coordinates (for transitions). */
    fun itemPoseInRoot(index: Int): WheelItemPose? {
        val pose = itemPose(index) ?: return null
        val origin = coordinates?.takeIf { it.isAttached }?.positionInRoot() ?: Offset.Zero
        return pose.copy(center = pose.center + origin)
    }

    /** Bounds of item [index]'s box in root coordinates (scaled, unrotated). */
    fun itemBoundsInRoot(index: Int): Rect? = itemPoseInRoot(index)?.bounds

    /** Springs to [index] (clamped). Cancelled by a touch or another motion call. */
    suspend fun animateToIndex(index: Int) {
        if (dragging || count == 0) return
        val target = index.coerceIn(0, maxIndex.toInt()).toFloat()
        val distance = abs(target - raw)
        // Long jumps use a softer spring so they read as travel rather than a teleport.
        val k = if (distance <= 1.2f) settleStiffness else (settleStiffness / (1f + 0.55f * (distance - 1f))).coerceAtLeast(70f)
        val z = if (distance <= 1.2f) settleDamping else 0.94f
        runMotion(WheelPhysics.settle(raw, 0f, target, k, z), startNanos = -1L)
    }

    /** Jumps to [index] (clamped) without animation. */
    suspend fun snapToIndex(index: Int) {
        if (dragging) return
        stopMotion()
        setRaw(index.coerceIn(0, maxIndex.toInt()).toFloat())
    }

    // ------------------------------------------------------------- list edits

    /** Items at or after [shiftFrom] are drawn [shiftAmount] items further along (see [animateShift]). */
    private var shiftFrom: Int = Int.MAX_VALUE
    private var shiftsByIndex: FloatArray? = null
    private var shiftAmount by mutableFloatStateOf(0f)
    private var shiftJob: Job? = null

    /**
     * Where item [index] is drawn, as a fractional index: its own index unless a list edit is
     * settling. Always reads the shift, so the wheel's draw is subscribed to it before it starts.
     */
    internal fun displayIndex(index: Int): Float {
        val s = shiftAmount
        val shifts = shiftsByIndex
        if (shifts != null) return index + s * (shifts.getOrNull(index) ?: 0f)
        return if (index >= shiftFrom) index + s else index.toFloat()
    }

    /**
     * Animates a list edit made under the wheel, so neighbours slide instead of jumping: items at
     * or after [fromIndex] start drawn [initialShift] items further along and spring back to their
     * own places. The wheel position is not touched.
     *
     *  - removed item `i` (others moved up one): `animateShift(i, 1f)`; removed the last item
     *    (the position was clamped back by one): `animateShift(0, -1f)`.
     *  - inserted item `k` (others moved down one): `animateShift(k + 1, -1f)`.
     *
     * The shift is applied before the first suspension, so launch this with
     * `CoroutineStart.UNDISPATCHED` from the same callback that changes the list (and
     * [itemCount]); then no frame shows the new list without it. A new edit replaces a running
     * one (carrying over what is left of it when [fromIndex] is the same).
     */
    suspend fun animateShift(fromIndex: Int, initialShift: Float) {
        val carried = if (shiftsByIndex == null && fromIndex == shiftFrom) shiftAmount else 0f
        settleShift(fromIndex, initialShift + carried, offsets = null)
    }

    /** Same list-edit spring for a reorder, with one offset per new index. */
    suspend fun animateShift(offsets: FloatArray) = settleShift(Int.MAX_VALUE, 1f, offsets)

    private suspend fun settleShift(fromIndex: Int, initialShift: Float, offsets: FloatArray?) = coroutineScope {
        val me = coroutineContext.job
        shiftJob?.cancel()
        shiftJob = me
        shiftFrom = fromIndex
        shiftsByIndex = offsets
        shiftAmount = initialShift
        try {
            androidx.compose.animation.core.animate(
                initialValue = shiftAmount,
                targetValue = 0f,
                animationSpec = androidx.compose.animation.core.spring(
                    dampingRatio = settleDamping,
                    stiffness = settleStiffness,
                    visibilityThreshold = 0.0005f,
                ),
            ) { v, _ -> shiftAmount = v }
        } finally {
            if (shiftJob === me) {
                shiftJob = null
                shiftFrom = Int.MAX_VALUE
                shiftsByIndex = null
                shiftAmount = 0f
            }
        }
    }

    // -------------------------------------------------------- gesture plumbing

    private var motionJob: Job? = null

    private fun setRaw(value: Float) {
        raw = value
        val m = maxIndex
        shown = WheelPhysics.display(value, m)
        val n = value.roundToInt().coerceIn(0, m.toInt())
        val old = nearest
        if (n != old) {
            nearest = n
            selectionFlags[old]?.value = false
            selectionFlags[n]?.value = true
        }
        val p = shown
        val a = follow(anchor, p, m)
        if (a != anchor) anchor = a
        val l = follow(labelAnchor, p + LabelPhase, m + 1f)
        if (l != labelAnchor) labelAnchor = l
    }

    /** `floor(p)` with [AnchorSlack] of hysteresis around the current anchor [a]. */
    private fun follow(a: Int, p: Float, max: Float): Int =
        if (p < a - AnchorSlack || p >= a + 1 + AnchorSlack) floor(p).toInt().coerceIn(-1, max.toInt()) else a

    /** Cancels any fling / settle right where it is. Returns true if something was moving. */
    internal fun stopMotion(): Boolean {
        val job = motionJob ?: return false
        motionJob = null
        animating = false
        job.cancel()
        return true
    }

    internal fun recordTouch(index: Int, uptimeMillis: Long) {
        touchedIndex = index
        touchedAt = uptimeMillis
    }

    internal fun touchedIndexFor(uptimeMillis: Long): Int =
        if (touchedAt == uptimeMillis) touchedIndex else -1

    internal fun beginDrag() {
        stopMotion()
        // Continue from what is on screen (a cancelled spring may sit past an end).
        raw = WheelPhysics.undisplay(shown, maxIndex)
        dragging = true
    }

    /** Finger moved [dyPx] (positive = down). */
    internal fun dragBy(dyPx: Float) {
        if (!dragging) return
        setRaw(raw - dyPx / pitch)
    }

    /**
     * Finger lifted with vertical velocity [vyPx] px/s (positive = down) at [uptimeMillis].
     * Launches the snapping fling in [scope] (one launch per gesture).
     */
    internal fun endDrag(vyPx: Float, uptimeMillis: Long, scope: CoroutineScope) {
        if (!dragging) return
        dragging = false
        if (count == 0) return
        val v = -vyPx / pitch
        val naturalPx = decay?.calculateTargetValue(0f, vyPx) ?: (vyPx * 0.3f)
        val natural = -naturalPx / pitch
        val curve = WheelPhysics.planFling(raw, v, natural, maxIndex, settleStiffness, settleDamping)
        val start = uptimeMillis * 1_000_000L
        scope.launch { runMotion(curve, start) }
    }

    /** Puts the wheel back on a detent after an interrupted gesture. */
    internal fun settleNow(scope: CoroutineScope) {
        dragging = false
        if (count == 0) return
        val target = raw.roundToInt().toFloat().coerceIn(0f, maxIndex)
        if (target == raw && shown == raw) return
        scope.launch { runMotion(WheelPhysics.settle(raw, 0f, target, settleStiffness, settleDamping), -1L) }
    }

    /**
     * Runs [curve] frame by frame. [startNanos] (System.nanoTime base) lets a fling continue
     * from the instant the finger lifted instead of the next frame; -1 = start on next frame.
     */
    private suspend fun runMotion(curve: WheelCurve, startNanos: Long) = coroutineScope {
        val me = coroutineContext.job
        motionJob?.cancel()
        motionJob = me
        animating = true
        try {
            var start = startNanos
            var done = false
            while (!done) {
                done = withFrameNanos { now ->
                    if (WheelTrace.enabled) android.os.Trace.beginSection("wheel:frame")
                    if (start < 0L || start > now) start = now
                    val t = (now - start) / 1_000_000_000f
                    val finished = curve.isFinished(t)
                    setRaw(if (finished) curve.end else curve.value(t))
                    if (WheelTrace.enabled) android.os.Trace.endSection()
                    finished
                }
            }
        } finally {
            if (motionJob === me) {
                motionJob = null
                animating = false
            }
        }
    }

    companion object {
        /** How far past a whole position the window waits before it moves (no flapping at rest). */
        private const val AnchorSlack = 0.05f

        /** Label window phase: moves at positions k + 0.75, between item moves and detents. */
        private const val LabelPhase = 0.25f

        val Saver: Saver<WheelState, IntArray> = Saver(
            save = { intArrayOf(it.nearestIndex, it.itemCount) },
            restore = { WheelState(it[0], it[1]) },
        )
    }
}

/** Remembers a [WheelState] focused on [initialIndex]; keeps its item count in sync. */
@Composable
fun rememberWheelState(initialIndex: Int = 0, itemCount: Int): WheelState {
    val state = rememberSaveable(saver = WheelState.Saver) { WheelState(initialIndex, itemCount) }
    SideEffect { state.itemCount = itemCount }
    return state
}
