package app.fliphoto.photowheel

import android.os.SystemClock
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.util.lerp
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.detail.DetailLayout
import app.fliphoto.detail.ZoomableState
import app.fliphoto.detail.detailMediaFrame
import app.fliphoto.media.DeleteQueue
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.Stage
import app.fliphoto.wheel.WheelItemPose
import app.fliphoto.wheel.WheelState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.atanh
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sign
import kotlin.math.tanh

/** Where the lifted card is in the detail transition. */
internal enum class DetailPhase { None, Opening, Open, Closing }

private const val NoId = Long.MIN_VALUE

/** Right drag past this (× W) deletes on release. */
private const val DeleteAt = 0.22f
/** Left drag past this (× W, as shown) means "keep, next one". */
private const val KeepAt = 0.10f
/** The left drag is resisted and never shows more than this (× W). */
private const val KeepMax = 0.20f
/** Card tilt per screen width of drag, degrees (clockwise to the right). */
private const val TiltDeg = 14f
/** Release speeds (px/s) that decide on their own. */
private const val FlingDelete = 1600f
private const val FlingBack = -600f

/**
 * The card that is off the wheel — being swiped, flying out, flying back in after an undo, or
 * on its way into / out of the detail view — and everything that moves with it.
 *
 * Only one card is ever lifted. While it is, the wheel draws its slot empty and [LiftedCard]
 * draws it on top, posed from the wheel ([WheelState.itemPose], live, or [frozen] once its
 * place on the wheel has been given to the next photo), plus the swipe offset, blended by
 * [detail] toward the detail frame ([detailMediaFrame]).
 *
 * Per-frame values ([swipeX], [glow], [detail], [chrome], …) are snapshot state read only in
 * draw / layer lambdas; [lifted], [phase], [armed] change a few times per gesture and may be
 * read in composition.
 */
@Stable
internal class CardStage(
    private val scope: CoroutineScope,
    val wheel: WheelState,
    private val model: PhotoWheelModel,
    private val queue: DeleteQueue,
    private val haptics: HapticEngine,
    private val sounds: BookSoundEngine,
    val zoom: ZoomableState,
) {
    // ------------------------------------------------------------ wiring (set by the screen)

    /** Screen (container) size in px. */
    var container: Size = Size.Zero
    var rotation: () -> Float = { 0f }
    var quarterTurn: Boolean = false

    private val widthPx: Float get() = container.width.takeIf { it > 0f } ?: wheel.viewportWidth

    // ------------------------------------------------------------ state

    var lifted: WheelEntry? by mutableStateOf(null)
        private set
    var liftedIndex: Int = -1
        private set

    /** Id of the lifted card, or none. Reading it subscribes to [lifted]. */
    val liftedId: Long get() = lifted?.id ?: NoId

    var phase: DetailPhase by mutableStateOf(DetailPhase.None)
        private set

    /** Shooting details card in the detail view. */
    var infoShown: Boolean by mutableStateOf(false)

    /** The detail's date line, buttons and video bar are hidden (a tap on the picture toggles it). */
    var chromeHidden: Boolean by mutableStateOf(false)

    /** Past the delete threshold (trash grows, release deletes). */
    var armed: Boolean by mutableStateOf(false)
        private set

    /** Past the keep threshold on the left. */
    var keepArmed: Boolean by mutableStateOf(false)
        private set

    /** Shown horizontal offset of the lifted card, px (positive = right). */
    var swipeX: Float by mutableFloatStateOf(0f)
        private set
    private var swipeRaw = 0f

    /** Red edge glow, 0..1. */
    var glow: Float by mutableFloatStateOf(0f)
        private set

    /** Red wash on the lifted card follows the drag; off while a card flies back in. */
    private var tintOn by mutableStateOf(true)

    /** 0 = on the wheel, 1 = in the detail frame. */
    var detail: Float by mutableFloatStateOf(0f)
        private set
    private var detailVelocity = 0f

    /** Detail chrome (date, action bar) opacity. */
    var chrome: Float by mutableFloatStateOf(0f)
        private set

    /** Where the detail picture was (pan / zoom / dismiss drag) when the detail began to close. */
    private var endDx by mutableFloatStateOf(0f)
    private var endDy by mutableFloatStateOf(0f)
    private var endScale by mutableFloatStateOf(1f)

    /** Pose on the wheel once the card's slot is no longer its own. */
    private var frozen: WheelItemPose? by mutableStateOf(null)

    private var dragging = false
    private var flying = false
    private var swipeJob: Job? = null
    private var detailJob: Job? = null
    private var chromeJob: Job? = null

    /** The screen skips the detent tick until then (a list edit moved the selection, not a finger). */
    var muteDetentsUntil: Long = 0L
        private set

    /** Nothing lifted, no transition: list edits may run. */
    val isIdle: Boolean get() = lifted == null

    /** False on a viewing wheel: no swipe picks or keeps, the buttons do nothing. */
    var decisions: Boolean = true

    /** Hears of each 留着 / 待删 decided here (for the cleanup progress), and of each undone. */
    var onDecided: (Photo) -> Unit = {}
    var onUndone: (Photo) -> Unit = {}

    /** Photos this wheel marked, oldest first: "undo last" only ever takes back this wheel's own. */
    private var ownMarks by mutableStateOf<List<Long>>(emptyList())

    /** The newest of [ownMarks] that is still pending, or null. */
    val undoable: Long?
        get() {
            val pending = queue.pendingIds
            return ownMarks.lastOrNull { it in pending }
        }

    fun discardInaccessibleCard() {
        swipeJob?.cancel()
        detailJob?.cancel()
        chromeJob?.cancel()
        phase = DetailPhase.None
        infoShown = false
        chromeHidden = false
        dragging = false
        flying = false
        detail = 0f
        detailVelocity = 0f
        chrome = 0f
        glow = 0f
        endDx = 0f
        endDy = 0f
        endScale = 1f
        zoom.reset()
        releaseIfDone()
    }

    // ------------------------------------------------------------ lift / release

    private fun lift(entry: WheelEntry, index: Int) {
        lifted = entry
        liftedIndex = index
        frozen = null
        tintOn = true
        swipeRaw = 0f
        swipeX = 0f
    }

    private fun releaseIfDone() {
        if (dragging || flying || phase != DetailPhase.None) return
        lifted = null
        liftedIndex = -1
        frozen = null
        swipeRaw = 0f
        swipeX = 0f
        armed = false
        keepArmed = false
        tintOn = true
    }

    // ------------------------------------------------------------ swipe

    /** May a finger on card [id] start (or catch) a horizontal swipe? */
    fun canStartSwipe(id: Long): Boolean {
        if (!decisions || wheel.isMoving) return false
        val l = lifted
        if (l != null) return l.id == id && phase == DetailPhase.None && !flying
        val i = model.indexOf(id)
        return i >= 0 && i == wheel.nearestIndex
    }

    /** True while card [id] springs back from a swipe (a touch catches it at once). */
    fun isSettling(id: Long): Boolean = lifted?.id == id && phase == DetailPhase.None && !dragging && !flying

    /** Lifts card [id] for a swipe; returns the raw offset the finger continues from. */
    fun beginSwipe(id: Long): Float {
        swipeJob?.cancel()
        swipeJob = null
        if (lifted?.id != id) {
            val i = model.indexOf(id)
            val e = model.entries.getOrNull(i) ?: return 0f
            lift(e, i)
        }
        dragging = true
        tintOn = true
        return swipeRaw
    }

    /** Finger at raw horizontal offset [raw] px from where the swipe started. */
    fun dragTo(raw: Float) {
        if (!dragging) return
        swipeRaw = raw
        setSwipe(shown(raw))
        val w = widthPx
        val a = swipeX > DeleteAt * w
        if (a != armed) {
            armed = a
            if (a) haptics.tapClick()
        }
        val k = swipeX < -KeepAt * w
        if (k != keepArmed) {
            keepArmed = k
            if (k) haptics.wheelDetent(0.7f)
        }
    }

    /** Finger lifted with horizontal velocity [vx] px/s. */
    fun endSwipe(vx: Float) {
        if (!dragging) return
        dragging = false
        val w = widthPx
        val x = swipeX
        val delete = (x > DeleteAt * w && vx > FlingBack) || (vx > FlingDelete && x > 0.04f * w)
        val keep = !delete && ((x < -KeepAt * w && vx < -FlingBack) || (vx < -FlingDelete && x < -0.03f * w))
        when {
            delete -> deleteLifted(vx)
            keep -> {
                lifted?.let { onDecided(it.photo) }
                val next = liftedIndex + 1
                springBack(vx)
                scope.launch { wheel.animateToIndex(next) }
            }
            else -> springBack(vx)
        }
    }

    /** The 留着 button: as a left swipe, on to the next photo. */
    fun keepSelected() {
        if (!decisions || lifted != null || wheel.isMoving) return
        val next = wheel.nearestIndex + 1
        val entry = model.entries.getOrNull(next - 1) ?: return
        onDecided(entry.photo)
        haptics.wheelDetent(0.7f)
        scope.launch { wheel.animateToIndex(next) }
    }

    /** The 待删 button: as a right swipe, the selected card flies off and is marked. */
    fun deleteSelected() {
        if (!decisions || lifted != null || wheel.isMoving) return
        val i = wheel.nearestIndex
        val e = model.entries.getOrNull(i) ?: return
        lift(e, i)
        glow = 0.7f
        deleteLifted(0f)
    }

    /** The gesture was cancelled (the card left, the system took the touch). */
    fun cancelSwipe() {
        if (!dragging) return
        dragging = false
        springBack(0f)
    }

    private fun setSwipe(x: Float) {
        swipeX = x
        if (!flying) glow = (x / (0.40f * widthPx)).coerceIn(0f, 1f)
    }

    /** Raw finger offset → shown offset: 1:1 to the right, resisted to the left. */
    private fun shown(raw: Float): Float {
        if (raw >= 0f) return raw
        val m = KeepMax * widthPx
        return -m * tanh(-raw / m)
    }

    private fun unshown(x: Float): Float {
        if (x >= 0f) return x
        val m = KeepMax * widthPx
        return -m * atanh((-x / m).coerceAtMost(0.995f))
    }

    private fun springBack(velocity: Float) {
        armed = false
        keepArmed = false
        swipeJob?.cancel()
        swipeJob = scope.launch {
            animate(
                initialValue = swipeX,
                targetValue = 0f,
                initialVelocity = velocity,
                animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness, visibilityThreshold = 0.5f),
            ) { v, _ ->
                setSwipe(v)
                swipeRaw = unshown(v)
            }
            setSwipe(0f)
            swipeRaw = 0f
            releaseIfDone()
        }
    }

    // ------------------------------------------------------------ delete / undo

    private fun deleteLifted(vx: Float) {
        val entry = lifted ?: return
        val i = liftedIndex
        armed = false
        frozen = wheel.itemPose(i)
        feedbackDelete()
        commitDelete(entry, i)
        flyOut(vx)
    }

    fun muteListEditDetents() {
        muteDetentsUntil = SystemClock.uptimeMillis() + 200L
    }

    fun markFromComparison(photo: Photo) {
        onDecided(photo)
        queue.mark(photo)
        ownMarks = ownMarks + photo.id
        model.hide(photo.id)
        feedbackDelete()
    }

    private fun feedbackDelete() {
        haptics.bookThud(heavy = true)
        sounds.playTrashWhoosh()
    }

    /**
     * Marks [entry] and takes it off the wheel in one step; the cards after it slide up into
     * its place (the wheel draws them one place further along and springs them back).
     */
    private fun commitDelete(entry: WheelEntry, index: Int) {
        onDecided(entry.photo)
        queue.mark(entry.photo)
        ownMarks = ownMarks + entry.id
        model.hide(entry.id)
        val n = model.entries.size
        muteListEditDetents()
        wheel.itemCount = n
        if (n > 0) {
            if (index >= n) {
                // The last card went: the wheel was moved back one, so everything slides down.
                scope.launch(start = CoroutineStart.UNDISPATCHED) { wheel.animateShift(0, -1f) }
            } else {
                scope.launch(start = CoroutineStart.UNDISPATCHED) { wheel.animateShift(index, 1f) }
            }
        }
        PhotoWheelDebug.deletes++
    }

    /** Throws the lifted card off the right edge (it is already off the wheel). */
    private fun flyOut(vx: Float) {
        val entry = lifted ?: return
        flying = true
        armed = false
        swipeJob?.cancel()
        swipeJob = scope.launch {
            launch {
                delay(80)
                animate(glow, 0f, animationSpec = tween(320)) { g, _ -> glow = g }
            }
            val w = widthPx
            val pose = frozen
            val box = wheel.itemBoxPx
            val card = cardSize(entry.photo.aspectRatio, box.width, box.height)
            val reach = max(card.width, card.height) * (pose?.scale ?: 1f) * 0.75f
            val target = w - (pose?.center?.x ?: (0.683f * w)) + reach + 0.03f * w
            var x = swipeX
            var v = max(vx, 1800f)
            var last = -1L
            while (x < target) {
                androidx.compose.runtime.withFrameNanos { now ->
                    val dt = if (last < 0L) 1f / 120f else ((now - last) / 1e9f).coerceIn(0f, 0.05f)
                    last = now
                    v += 9000f * dt
                    x += v * dt
                }
                swipeX = x
            }
            flying = false
            releaseIfDone()
        }
    }

    /**
     * Undo the last mark: the photo goes back to its place on the wheel, the wheel turns to it
     * and the card flies back in from the right.
     */
    fun undoLast() {
        if (lifted != null && (phase != DetailPhase.None || dragging)) return
        val id = undoable ?: return
        ownMarks = ownMarks.dropLastWhile { it != id }.dropLast(1)
        queue.unmark(id)
        val photo = model.source.firstOrNull { it.id == id } ?: return
        onUndone(photo)
        // A card still flying out (or springing back) is done with.
        swipeJob?.cancel()
        swipeJob = null
        flying = false
        dragging = false
        lifted = null
        glow = 0f
        armed = false
        keepArmed = false
        model.unhide(photo.id)
        val k = model.indexOf(photo.id)
        if (k < 0) return
        val n = model.entries.size
        val p = wheel.nearestIndex
        muteListEditDetents()
        wheel.itemCount = n
        if (k == p) {
            // Back where it was taken from: the photo that moved up slides back down.
            scope.launch(start = CoroutineStart.UNDISPATCHED) { wheel.animateShift(k + 1, -1f) }
        } else {
            // Keep the view where it is (the insert moved the photos after it one place on),
            // then turn to the restored one.
            val keep = if (k < p) p + 1 else p
            scope.launch(start = CoroutineStart.UNDISPATCHED) { wheel.snapToIndex(keep) }
            scope.launch { wheel.animateToIndex(k) }
        }
        val e = model.entries.getOrNull(k) ?: return
        lift(e, k)
        tintOn = false
        flying = true
        swipeX = 1.05f * widthPx
        swipeJob = scope.launch {
            animate(
                initialValue = swipeX,
                targetValue = 0f,
                animationSpec = spring(0.82f, 260f, visibilityThreshold = 0.5f),
            ) { v, _ -> swipeX = v }
            swipeX = 0f
            flying = false
            releaseIfDone()
        }
    }

    // ------------------------------------------------------------ detail

    /** The wheel's tap on the selected card. */
    fun onSelectedTap(index: Int) {
        val l = lifted
        if (l != null) {
            // Tapping the card on its way back reopens it.
            if (phase == DetailPhase.Closing && index == liftedIndex && !flying) openDetail()
            return
        }
        if (wheel.isMoving) return
        val e = model.entries.getOrNull(index) ?: return
        lift(e, index)
        openDetail()
    }

    private fun openDetail() {
        phase = DetailPhase.Opening
        infoShown = false
        chromeHidden = false
        haptics.tapClick()
        detailJob?.cancel()
        detailJob = scope.launch {
            val t0 = detail
            val dx0 = endDx
            val dy0 = endDy
            val s0 = endScale
            var chromeStarted = false
            animate(
                initialValue = t0,
                targetValue = 1f,
                initialVelocity = detailVelocity,
                animationSpec = spring(0.9f, 360f, visibilityThreshold = 0.002f),
            ) { v, vel ->
                detail = v
                detailVelocity = vel
                // A re-open from a zoomed / dragged close eases those offsets out on the way.
                val f = if (t0 >= 1f) 1f else ((v - t0) / (1f - t0)).coerceIn(0f, 1f)
                endDx = dx0 * (1f - f)
                endDy = dy0 * (1f - f)
                endScale = s0 + (1f - s0) * f
                // The date and the buttons start to come in as the picture lands.
                if (!chromeStarted && v > 0.93f) {
                    chromeStarted = true
                    fadeChrome(1f, 220)
                }
            }
            detail = 1f
            detailVelocity = 0f
            endDx = 0f
            endDy = 0f
            endScale = 1f
            zoom.reset()
            phase = DetailPhase.Open
            if (!chromeStarted) fadeChrome(1f, 220)
        }
    }

    /** What happens once the detail has closed. */
    enum class After { Nothing, Next }

    /**
     * Closes the detail: the picture goes back the way it came, from wherever the fingers left
     * it (zoomed, panned, dragged down). Interrupting an opening reverses it.
     */
    fun closeDetail(after: After = After.Nothing) {
        if (phase == DetailPhase.None || phase == DetailPhase.Closing) return
        if (phase == DetailPhase.Open) {
            val z = zoom
            endDx = z.offsetX + z.dragX
            endDy = z.offsetY + z.dragY
            endScale = z.scale * z.dragScale
            z.reset()
        }
        phase = DetailPhase.Closing
        infoShown = false
        fadeChrome(0f, 120)
        val index = liftedIndex
        detailJob?.cancel()
        detailJob = scope.launch {
            animate(
                initialValue = detail,
                targetValue = 0f,
                initialVelocity = detailVelocity,
                animationSpec = spring(0.88f, 320f, visibilityThreshold = 0.0005f),
            ) { v, vel ->
                detail = v
                detailVelocity = vel
            }
            detail = 0f
            detailVelocity = 0f
            endDx = 0f
            endDy = 0f
            endScale = 1f
            phase = DetailPhase.None
            releaseIfDone()
            if (after == After.Next) wheel.animateToIndex(index + 1)
        }
    }

    /** Detail 留着: close, then turn to the next photo. */
    fun keepFromDetail() {
        if (phase != DetailPhase.Open) return
        if (decisions) lifted?.let { onDecided(it.photo) }
        closeDetail(After.Next)
    }

    /** Detail 删除: close and delete, exactly as a right swipe does. */
    fun deleteFromDetail() {
        if (!decisions || phase != DetailPhase.Open) return
        val e = lifted ?: return
        val i = liftedIndex
        frozen = wheel.itemPose(i)
        feedbackDelete()
        closeDetail()
        commitDelete(e, i)
        glow = 0.9f
        flyOut(0f)
    }

    private fun fadeChrome(to: Float, ms: Int) {
        chromeJob?.cancel()
        chromeJob = scope.launch {
            animate(chrome, to, animationSpec = tween(ms)) { v, _ -> chrome = v }
        }
    }

    // ------------------------------------------------------------ drawing helpers

    /** Opacity of the lifted card's label: it fades as the card is pulled off to the right. */
    val liftedLabelAlpha: Float
        get() = 1f - (swipeX / (0.55f * widthPx)).coerceIn(0f, 1f)

    /** Opacity of the trash mark at the right edge. */
    val trashAlpha: Float
        get() = if (!tintOn) 0f else (glow * 2.6f - 0.15f).coerceIn(0f, 1f)

    /** Opacity of the check mark (left drag). */
    val checkAlpha: Float
        get() = ((-swipeX - 0.02f * widthPx) / (0.07f * widthPx)).coerceIn(0f, 1f)

    /** Red wash on the lifted card, 0..1. */
    val tint: Float
        get() = if (!tintOn) 0f else (swipeX / (0.30f * widthPx)).coerceIn(0f, 1f)

    /** Opacity of the wheel stage behind the detail (peeks back while the picture is dragged down). */
    val stageAlpha: Float
        get() {
            val t = detail
            val peek = if (phase == DetailPhase.Open) 0.85f * zoom.dismissProgress else 0f
            return max(1f - t, peek).coerceIn(0f, 1f)
        }

    /** The detail picture has been touched (zoom / pan / drag): it now draws alone. */
    private val zoomTouched: Boolean
        get() {
            val z = zoom
            return z.scale != 1f || z.offsetX != 0f || z.offsetY != 0f || z.dragX != 0f || z.dragY != 0f
        }

    private class Pose(val cx: Float, val cy: Float, val rot: Float, val scale: Float)

    private fun currentPose(entry: WheelEntry, cardW: Float): Pose? {
        val base = frozen ?: wheel.itemPose(liftedIndex) ?: return null
        val w = widthPx
        val sx = swipeX
        var cx = base.center.x + sx
        var cy = base.center.y
        var rot = base.rotationDeg + sx / w * TiltDeg
        var s = base.scale
        val t = detail
        if (t != 0f && container.width > 0f) {
            val frame = detailMediaFrame(container, entry.photo.aspectRatio, quarterTurn)
            val fit = (if (quarterTurn) frame.height else frame.width) / cardW
            cx = lerp(cx, frame.center.x + endDx, t)
            cy = lerp(cy, frame.center.y + endDy, t)
            rot = lerp(rot, rotation(), t)
            s = lerp(s, fit * endScale, t)
        }
        return Pose(cx, cy, rot, s)
    }

    fun poseLayer(scope: GraphicsLayerScope, entry: WheelEntry, cardW: Float, cardH: Float) {
        val p = currentPose(entry, cardW)
        if (p == null) {
            scope.alpha = 0f
            return
        }
        scope.translationX = p.cx - cardW / 2f
        scope.translationY = p.cy - cardH / 2f
        scope.rotationZ = p.rot
        scope.scaleX = p.scale
        scope.scaleY = p.scale
        scope.alpha = if (phase == DetailPhase.Open && zoomTouched) 0f else 1f
    }

    /** Corner radius in the card's own pixels: the wheel card's corner blending into the detail's. */
    fun cornerFor(entry: WheelEntry, cardW: Float, wheelCorner: Float): Float {
        val p = currentPose(entry, cardW) ?: return wheelCorner
        val base = frozen ?: wheel.itemPose(liftedIndex)
        val from = wheelCorner * (base?.scale ?: 1f)
        val to = container.width * DetailLayout.CornerRadius
        val visual = lerp(from, to, detail.coerceIn(0f, 1f))
        return visual / p.scale.coerceAtLeast(0.01f)
    }

    val badgeAlpha: Float get() = (1f - detail * 4f).coerceIn(0f, 1f)
}

// ---------------------------------------------------------------------------- composables

/** The lifted card, drawn above the wheel at the pose [CardStage] computes each frame. */
@Composable
internal fun LiftedCard(stage: CardStage, entry: WheelEntry, store: AtelierStore, decor: WheelDecor) {
    if (PhotoWheelDebug.trace) SideEffect { PhotoWheelDebug.overlayComposes++ }
    val box = stage.wheel.itemBoxPx
    val size = cardSize(entry.photo.aspectRatio, box.width, box.height)
    val w = size.width.roundToInt().coerceAtLeast(1)
    val h = size.height.roundToInt().coerceAtLeast(1)
    val thumb = rememberThumb(entry.photo.uri)
    val isCover = store.isDayCover(entry)
    val isStar = store.isFavorite(entry.id) || entry.isBest
    Spacer(
        Modifier
            .layout { m, _ ->
                val p = m.measure(Constraints.fixed(w, h))
                layout(w, h) { p.place(0, 0) }
            }
            .graphicsLayer { stage.poseLayer(this, entry, w.toFloat(), h.toFloat()) }
            .drawBehind {
                drawPhotoCard(
                    bitmap = thumb.bitmap,
                    cornerPx = stage.cornerFor(entry, w.toFloat(), decor.cornerPx),
                    decor = decor,
                    durationText = entry.durationText,
                    isCover = isCover,
                    isStar = isStar,
                    badgeAlpha = stage.badgeAlpha,
                    tint = stage.tint,
                )
            },
    )
}

/**
 * Horizontal swipe on a wheel card. Only the selected card of a wheel at rest takes part; the
 * wheel itself only claims vertical movement, and this gives way as soon as it has.
 *
 * Runs in the Main pass before the wheel (a child sees events first): it claims the pointer once
 * it moved past touch slop more sideways than up or down, and otherwise checks in the Final
 * pass whether the wheel took the event.
 */
internal fun Modifier.cardSwipe(stage: CardStage, ref: CoordsRef): Modifier =
    this
        .onPlaced { ref.coords = it }
        .pointerInput(stage, ref) {
            val slop = viewConfiguration.touchSlop
            val maxVelocity = viewConfiguration.maximumFlingVelocity
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val id = ref.id
                if (!stage.canStartSwipe(id)) return@awaitEachGesture
                val coords0 = ref.coords?.takeIf { it.isAttached } ?: return@awaitEachGesture
                val pointer = down.id
                // Screen pixels: the card may be turned (wheel tilt, landscape), the drag is not.
                val start = coords0.localToRoot(down.position)
                var startX = start.x
                val tracker = VelocityTracker()
                tracker.addPosition(down.uptimeMillis, start)
                var claimed = false
                var ended = false
                var base = 0f
                if (stage.isSettling(id)) {
                    // Catch a card that is springing back: it stops under the finger.
                    base = stage.beginSwipe(id)
                    claimed = true
                    down.consume()
                }
                try {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == pointer } ?: break
                        val coords = ref.coords?.takeIf { it.isAttached } ?: break
                        val pos = coords.localToRoot(change.position)
                        if (change.changedToUpIgnoreConsumed()) {
                            if (claimed) {
                                tracker.addPosition(change.uptimeMillis, pos)
                                val vx = tracker.calculateVelocity().x.coerceIn(-maxVelocity, maxVelocity)
                                change.consume()
                                ended = true
                                stage.endSwipe(vx)
                            }
                            break
                        }
                        tracker.addPosition(change.uptimeMillis, pos)
                        if (claimed) {
                            stage.dragTo(base + pos.x - startX)
                            change.consume()
                            continue
                        }
                        if (change.isConsumed) break
                        val dx = pos.x - start.x
                        val dy = pos.y - start.y
                        if (abs(dx) > slop && abs(dx) > abs(dy)) {
                            claimed = true
                            base = stage.beginSwipe(id)
                            // Follow from the slop point, so the card does not jump.
                            startX += sign(dx) * slop
                            stage.dragTo(base + pos.x - startX)
                            change.consume()
                            continue
                        }
                        // Did the wheel take it (vertical drag) in this event?
                        val fin = awaitPointerEvent(PointerEventPass.Final)
                        val fc = fin.changes.firstOrNull { it.id == pointer } ?: break
                        if (fc.isConsumed || !fc.pressed) break
                    }
                } finally {
                    if (claimed && !ended) stage.cancelSwipe()
                }
            }
        }
