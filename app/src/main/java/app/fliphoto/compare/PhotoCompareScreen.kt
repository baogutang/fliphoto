package app.fliphoto.compare

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.exponentialDecay
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.util.lerp
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.detail.DetailBackStep
import app.fliphoto.detail.ZoomMath
import app.fliphoto.detail.ZoomableState
import app.fliphoto.detail.detailBackStep
import app.fliphoto.picker.UprightPage
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlin.math.abs

internal data class Comparison(
    val first: Photo,
    val second: Photo,
    val sharpness: Map<Long, Float>,
)

private enum class CompareGestureMode { Undecided, Transform, Ignore }

@Stable
internal class CompareTransform {
    var zoom by mutableFloatStateOf(1f)
        private set
    var x by mutableFloatStateOf(0f)
        private set
    var y by mutableFloatStateOf(0f)
        private set

    private val fitW = floatArrayOf(1f, 1f)
    private val fitH = floatArrayOf(1f, 1f)
    private var paneW = 1f
    private var paneH = 1f
    private var job: Job? = null

    val isZoomed: Boolean get() = zoom > 1.01f

    fun layout(slot: Int, widthPx: Float, heightPx: Float, photoAspect: Float) {
        if (widthPx <= 0f || heightPx <= 0f) return
        paneW = widthPx
        paneH = heightPx
        val paneAspect = widthPx / heightPx
        val aspect = photoAspect.takeIf { it > 0f } ?: 0.75f
        if (aspect >= paneAspect) {
            fitW[slot] = 1f
            fitH[slot] = (paneAspect / aspect).coerceIn(0.05f, 1f)
        } else {
            fitW[slot] = (aspect / paneAspect).coerceIn(0.05f, 1f)
            fitH[slot] = 1f
        }
    }

    // Positions are fractions of the pane, measured from its centre (the layer's pivot): the pane
    // runs from -0.5 to 0.5. The larger of the two fitted photos sets the bounds, for both panes.
    private fun limitX(s: Float): Float = ZoomMath.maxOffset(maxOf(fitW[0], fitW[1]) * s, -0.5f, 0.5f)
    private fun limitY(s: Float): Float = ZoomMath.maxOffset(maxOf(fitH[0], fitH[1]) * s, -0.5f, 0.5f)

    fun cancelAnimation() {
        job?.cancel()
        job = null
    }

    fun launchAnimation(scope: CoroutineScope, block: suspend () -> Unit) {
        job?.cancel()
        job = scope.launch { block() }
    }

    /**
     * One gesture step. ([focusX], [focusY]) is the centroid of the previous event, ([panX], [panY])
     * how far it moved. A pinch ([pinch]) keeps the photo point under the fingers exactly under
     * them and is not clamped until the fingers lift ([settle]); a one-finger pan of a zoomed
     * photo is resisted past the bounds. Same rules as [ZoomableState.applyTransform].
     */
    fun applyTransform(panX: Float, panY: Float, focusX: Float, focusY: Float, factor: Float, pinch: Boolean) {
        if (pinch) {
            val old = zoom
            val next = (old * factor).coerceIn(MinPinchScale, MaxPinchScale)
            x = ZoomMath.focalOffset(x, old, next, focusX, panX)
            y = ZoomMath.focalOffset(y, old, next, focusY, panY)
            zoom = next
        } else {
            val lx = limitX(zoom)
            val ly = limitY(zoom)
            x = ZoomMath.resistedMove(x, panX, -lx, lx)
            y = ZoomMath.resistedMove(y, panY, -ly, ly)
        }
    }

    suspend fun toggleZoom(focusX: Float, focusY: Float) {
        val s0 = zoom
        val target = if (s0 > 1.05f) 1f else ZoomableState.DoubleTapScale
        val lx = limitX(target)
        val ly = limitY(target)
        val tx = ZoomMath.clampOffset(ZoomMath.focalOffset(x, s0, target, focusX), -lx, lx)
        val ty = ZoomMath.clampOffset(ZoomMath.focalOffset(y, s0, target, focusY), -ly, ly)
        val x0 = x
        val y0 = y
        animate(0f, 1f, animationSpec = spring(0.88f, 360f)) { f, _ ->
            zoom = lerp(s0, target, f)
            x = lerp(x0, tx, f)
            y = lerp(y0, ty, f)
        }
        zoom = target
        x = tx
        y = ty
    }

    /** Both photos back to their resting size together (back while zoomed in), as a double tap would. */
    suspend fun zoomOut() {
        val s0 = zoom
        val x0 = x
        val y0 = y
        animate(0f, 1f, animationSpec = spring(0.88f, 360f)) { f, _ ->
            zoom = lerp(s0, 1f, f)
            x = lerp(x0, 0f, f)
            y = lerp(y0, 0f, f)
        }
        zoom = 1f
        x = 0f
        y = 0f
    }

    /** Fingers lifted: back in range, keeping momentum; an over- / under-zoom springs back about the last focus. */
    suspend fun settle(vxPx: Float, vyPx: Float, focusX: Float = 0f, focusY: Float = 0f) {
        val s = zoom
        if (s < 1f || s > ZoomableState.MaxScale) {
            val target = s.coerceIn(1f, ZoomableState.MaxScale)
            val lx = limitX(target)
            val ly = limitY(target)
            val tx = ZoomMath.clampOffset(ZoomMath.focalOffset(x, s, target, focusX), -lx, lx)
            val ty = ZoomMath.clampOffset(ZoomMath.focalOffset(y, s, target, focusY), -ly, ly)
            val x0 = x
            val y0 = y
            animate(0f, 1f, animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness)) { f, _ ->
                zoom = lerp(s, target, f)
                x = lerp(x0, tx, f)
                y = lerp(y0, ty, f)
            }
            zoom = target
            x = tx
            y = ty
            return
        }
        val lx = limitX(s)
        val ly = limitY(s)
        val w = paneW.coerceAtLeast(1f)
        val h = paneH.coerceAtLeast(1f)
        coroutineScope {
            launch { settleAxis(x * w, vxPx, -lx * w, lx * w) { x = it / w } }
            launch { settleAxis(y * h, vyPx, -ly * h, ly * h) { y = it / h } }
        }
    }

    private suspend fun settleAxis(start: Float, velocity: Float, lo: Float, hi: Float, set: (Float) -> Unit) {
        if (start < lo || start > hi) {
            val target = start.coerceIn(lo, hi)
            animate(start, target, velocity, spring(Stage.SettleDamping, Stage.SettleStiffness)) { v, _ -> set(v) }
            set(target)
            return
        }
        if (abs(velocity) < 120f || lo == hi) return
        val a = Animatable(start)
        a.updateBounds(lo, hi)
        a.animateDecay(velocity, exponentialDecay(frictionMultiplier = 1.4f)) { set(value) }
    }

    private companion object {
        const val MinPinchScale = 0.75f
        const val MaxPinchScale = 6.5f
    }
}

@Composable
internal fun PhotoCompareScreen(
    pair: Comparison,
    onBack: () -> Unit,
    active: Boolean = true,
    pendingId: Long?,
    onMark: (Photo, Photo) -> Unit,
    onUndo: (Long) -> Unit,
) {
    fun keep(photo: Photo) {
        val other = if (photo.id == pair.first.id) pair.second else pair.first
        onMark(other, photo)
    }
    val orientation = LocalStageOrientation.current
    val scope = rememberCoroutineScope()
    val transform = remember(pair.first.id, pair.second.id) { CompareTransform() }
    // Back (key, gesture or the button on the page): zoomed in, both photos ease back first.
    val back: () -> Unit = {
        when (detailBackStep(infoShown = false, zoomed = transform.isZoomed)) {
            DetailBackStep.ZoomOut -> transform.launchAnimation(scope) { transform.zoomOut() }
            else -> onBack()
        }
    }
    BackHandler(enabled = active, onBack = back)
    val aSharp = pair.sharpness[pair.first.id]
    val bSharp = pair.sharpness[pair.second.id]
    val sharper = when {
        aSharp == null || bSharp == null || aSharp == bSharp -> null
        aSharp > bSharp -> pair.first.id
        else -> pair.second.id
    }
    val larger = when {
        pair.first.sizeBytes > pair.second.sizeBytes -> pair.first.id
        pair.second.sizeBytes > pair.first.sizeBytes -> pair.second.id
        else -> null
    }
    UprightPage(
        orientation,
        Modifier.fillMaxSize().background(Stage.Night.bg)
            .pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } }
            .statusBarsPadding().navigationBarsPadding(),
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), back, atmosphere = Stage.Night)
                Text(stringResource(R.string.cleanup_compare), style = Stage.title(20.sp, Stage.Night.ink))
            }
            // Always composed so the banner never changes the height of the panes below it: while
            // nothing is pending the same row is laid out invisibly, inert and hidden from a11y.
            val bannerShown = pendingId != null
            Row(
                Modifier.fillMaxWidth()
                    .then(if (bannerShown) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier.alpha(0f).clearAndSetSemantics { }),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(R.string.cleanup_compare_kept),
                    Modifier.weight(1f),
                    style = Stage.body(14.sp, Stage.Night.ink),
                )
                StagePill(
                    stringResource(R.string.cleanup_compare_undo),
                    { if (pendingId != null) onUndo(pendingId) },
                    atmosphere = Stage.Night,
                )
            }
            if (orientation.isLandscape) {
                Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    ComparePane(pair.first, 1, transform, scope, pendingId == pair.first.id, Modifier.weight(1f)) {
                        PairFooter(pair.first, sharper, larger, ::keep)
                    }
                    ComparePane(pair.second, 2, transform, scope, pendingId == pair.second.id, Modifier.weight(1f)) {
                        PairFooter(pair.second, sharper, larger, ::keep)
                    }
                }
            } else {
                Column(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ComparePane(pair.first, 1, transform, scope, pendingId == pair.first.id, Modifier.weight(1f)) {
                        PairFooter(pair.first, sharper, larger, ::keep)
                    }
                    ComparePane(pair.second, 2, transform, scope, pendingId == pair.second.id, Modifier.weight(1f)) {
                        PairFooter(pair.second, sharper, larger, ::keep)
                    }
                }
            }
        }
    }
}

/** Size, "sharper / larger" and 留这张 under one photo of a pair. */
@Composable
private fun PairFooter(photo: Photo, sharper: Long?, larger: Long?, onKeep: (Photo) -> Unit) {
    val sizeLabel = rememberLocalizedFormats().size(photo.sizeBytes)
    val details = compareDetails(photo.id, sharper, larger)
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(end = 8.dp)) {
            Text(sizeLabel, style = Stage.body(14.sp, Stage.Night.ink))
            if (details != null) Text(stringResource(details), style = Stage.title(13.sp, Stage.Night.ink))
        }
        StagePill(
            stringResource(R.string.cleanup_compare_keep),
            onClick = { onKeep(photo) },
            atmosphere = Stage.Night,
        )
    }
}

/** "更清晰" / "文件更大" / both for [id], given which of the two is [sharper] and which [larger]. */
internal fun compareDetails(id: Long, sharper: Long?, larger: Long?): Int? = when (id) {
    sharper -> if (sharper == larger) R.string.cleanup_compare_both else R.string.cleanup_compare_sharper
    larger -> R.string.cleanup_compare_larger
    else -> null
}

/**
 * One pane of the comparison: [photo] under the shared [transform] (pinch, pan and double tap
 * move both panes alike), dimmed with a 待删 tag while [pending], [footer] below.
 */
@Composable
internal fun ComparePane(
    photo: Photo,
    number: Int,
    transform: CompareTransform,
    scope: CoroutineScope,
    pending: Boolean,
    modifier: Modifier,
    footer: @Composable () -> Unit,
) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        BoxWithConstraints(
            Modifier.fillMaxWidth().weight(1f).clipToBounds()
                .pointerInput(transform, scope) {
                    val slop = viewConfiguration.touchSlop
                    var lastTapUp = 0L
                    var lastTapPos = Offset.Zero
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = true)
                        transform.cancelAnimation()
                        val tracker = VelocityTracker()
                        tracker.addPosition(down.uptimeMillis, down.position)
                        var mode = CompareGestureMode.Undecided
                        var zoomMotion = 0f
                        var panMotion = Offset.Zero
                        var maxPointers = 1
                        var aborted = false
                        var lastUp = down.uptimeMillis
                        var lastFocus = Offset.Zero
                        var event: PointerEvent
                        do {
                            event = awaitPointerEvent()
                            if (event.changes.any { it.isConsumed }) {
                                aborted = true
                                break
                            }
                            val pressed = event.changes.count { it.pressed }
                            if (pressed > maxPointers) maxPointers = pressed
                            val zoomChange = event.calculateZoom()
                            val pan = event.calculatePan()
                            val centroid = event.calculateCentroid(useCurrent = true)
                            val first = event.changes.first()
                            lastUp = first.uptimeMillis
                            if (centroid.isSpecified) tracker.addPosition(first.uptimeMillis, centroid)

                            if (mode == CompareGestureMode.Undecided) {
                                zoomMotion += abs(1f - zoomChange)
                                panMotion += pan
                                val cs = event.calculateCentroidSize(useCurrent = false)
                                if (zoomMotion * cs > slop || panMotion.getDistance() > slop) {
                                    mode = if (maxPointers >= 2 || transform.isZoomed) {
                                        CompareGestureMode.Transform
                                    } else {
                                        CompareGestureMode.Ignore
                                    }
                                } else {
                                    continue
                                }
                            } else if (pressed >= 2 && mode != CompareGestureMode.Transform) {
                                mode = CompareGestureMode.Transform
                            }
                            if (mode == CompareGestureMode.Ignore) continue

                            // Zoom about the previous centroid, then move by the pan: the photo point
                            // under the fingers stays under them (in both panes, which share the transform).
                            val focus = event.calculateCentroid(useCurrent = false)
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            val h = size.height.toFloat().coerceAtLeast(1f)
                            if (focus.isSpecified && (zoomChange != 1f || pan != Offset.Zero)) {
                                transform.applyTransform(
                                    pan.x / w,
                                    pan.y / h,
                                    focus.x / w - 0.5f,
                                    focus.y / h - 0.5f,
                                    zoomChange,
                                    pinch = pressed >= 2,
                                )
                            }
                            if (centroid.isSpecified) lastFocus = Offset(centroid.x / w - 0.5f, centroid.y / h - 0.5f)
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        } while (event.changes.any { it.pressed })

                        if (aborted) {
                            if (mode == CompareGestureMode.Transform) {
                                transform.launchAnimation(scope) { transform.settle(0f, 0f, lastFocus.x, lastFocus.y) }
                            }
                            return@awaitEachGesture
                        }

                        when (mode) {
                            CompareGestureMode.Undecided -> {
                                if (maxPointers == 1 && lastUp - down.uptimeMillis < 300L) {
                                    if (lastTapUp > 0L && down.uptimeMillis - lastTapUp < 320L &&
                                        (down.position - lastTapPos).getDistance() < slop * 10f
                                    ) {
                                        lastTapUp = 0L
                                        val w = size.width.toFloat().coerceAtLeast(1f)
                                        val h = size.height.toFloat().coerceAtLeast(1f)
                                        val fx = down.position.x / w - 0.5f
                                        val fy = down.position.y / h - 0.5f
                                        transform.launchAnimation(scope) { transform.toggleZoom(fx, fy) }
                                    } else {
                                        lastTapUp = lastUp
                                        lastTapPos = down.position
                                    }
                                }
                            }
                            CompareGestureMode.Transform -> {
                                val v = tracker.calculateVelocity()
                                transform.launchAnimation(scope) { transform.settle(v.x, v.y, lastFocus.x, lastFocus.y) }
                            }
                            CompareGestureMode.Ignore -> Unit
                        }
                    }
                },
        ) {
            val context = LocalContext.current
            val density = LocalDensity.current
            val widthPx = with(density) { maxWidth.toPx() }
            val heightPx = with(density) { maxHeight.toPx() }
            transform.layout(number - 1, widthPx, heightPx, photo.aspectRatio)
            val edge = with(density) { (maxOf(maxWidth, maxHeight).roundToPx() * 2).coerceIn(1, 2048) }
            val request = remember(context, photo.uri, edge) {
                ImageRequest.Builder(context).data(photo.uri).size(edge).build()
            }
            AsyncImage(
                model = request,
                contentDescription = stringResource(R.string.cleanup_compare_photo, number),
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().graphicsLayer {
                    alpha = if (pending) 0.45f else 1f
                    scaleX = transform.zoom
                    scaleY = transform.zoom
                    translationX = transform.x * size.width
                    translationY = transform.y * size.height
                },
            )
            if (pending) {
                Text(
                    stringResource(R.string.cleanup_compare_pending),
                    modifier = Modifier.align(Alignment.TopEnd).padding(8.dp)
                        .background(Stage.Delete, RoundedCornerShape(50))
                        .padding(horizontal = 12.dp, vertical = 5.dp),
                    style = Stage.title(13.sp, Stage.Night.bg),
                )
            }
        }
        footer()
    }
}
