package app.fliphoto.photowheel

import android.os.SystemClock
import android.util.Log
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.compare.Comparison
import app.fliphoto.compare.PhotoCompareScreen
import app.fliphoto.data.AtelierStore
import app.fliphoto.detail.DetailActionBar
import app.fliphoto.detail.DetailBackStep
import app.fliphoto.detail.DetailInfoCard
import app.fliphoto.detail.DetailLayout
import app.fliphoto.detail.DetailPicture
import app.fliphoto.detail.DetailScrims
import app.fliphoto.detail.DetailTopInfo
import app.fliphoto.detail.ZoomableMedia
import app.fliphoto.detail.ZoomableState
import app.fliphoto.detail.chromeFadeAlpha
import app.fliphoto.detail.detailBackStep
import app.fliphoto.detail.detailRestLongEdge
import app.fliphoto.detail.infoCardPlacement
import app.fliphoto.detail.rememberZoomableState
import app.fliphoto.detail.sharePhoto
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.SimilarIndex
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.animateStageRotation
import app.fliphoto.stage.rememberLocalizedFormats
import app.fliphoto.wheel.OrbitalWheel
import app.fliphoto.wheel.WheelGeometry
import app.fliphoto.wheel.WheelItemBox
import app.fliphoto.wheel.WheelState
import app.fliphoto.wheel.rememberWheelState
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

/** Debug counters and switches (the lab turns them on). */
object PhotoWheelDebug {
    /** Count compositions and log them when the wheel comes to rest (tag `FpWheel`). */
    @JvmField var trace: Boolean = false
    /** Do not compute similar groups (performance runs on repeated data). */
    @JvmField var skipSimilar: Boolean = false
    @JvmField var screenComposes: Int = 0
    @JvmField var overlayComposes: Int = 0
    @JvmField var deletes: Int = 0
    @JvmField var similarGroups: Int = -1
}

/** Portrait: a 9:16 photo comes out about 0.30 W × 0.535 W, a 4:3 one 0.48 W wide. */
private val PortraitBox = WheelItemBox(width = 0.48f, height = 0.535f)

/**
 * Landscape (the content is turned a quarter): the box is in the viewer's frame. Its width runs
 * along the wheel, so it stays under the item pitch; its height runs across, where there is room,
 * so upright photos get much bigger and landscape ones a little.
 */
private val LandscapeBox = WheelItemBox(width = 0.50f, height = 0.56f)

/**
 * Portrait: the selected card is drawn 1.14× its box (the wheel default is 1.08×), about 5.6% more
 * per side, 12% more area; the neighbours, the ring and the finger travel per photo stay as they
 * are. It stops there: the ring's pitch (0.597 W) already tucks a 3:4 neighbour's corner 17 px
 * under the selected card at 1.08× and 40 px at 1.14×, and a landscape card's right edge reaches
 * 0.957 W, about 60 px short of the screen edge where the swipe-to-delete glow and trash mark live.
 */
private val PortraitGeometry = WheelGeometry(focusedItemScale = 1.14f)

/** Landscape keeps the default 1.08×: an upright card's long side already reaches 0.985 W there. */
private val LandscapeGeometry = WheelGeometry()

/**
 * The photo wheel: browse a range of photos on the big wheel and clean it up in place.
 *
 * Cards on the item ring, dates on the label ring, ▶ at the focus. On the selected card a right
 * drag deletes (marks it in [deleteQueue]; the photo leaves the wheel), a left drag means "keep,
 * next", a tap opens the detail view. The queue shows as a pill at the bottom (undo / move to
 * recently deleted). Three controls: back, sort, the queue pill.
 *
 * @param onCommitDeletes the integrator shows the system "move to recently deleted" confirmation
 *   for everything in [deleteQueue]. Called from the queue pill, and on the way out (back, or the
 *   range has been emptied) when the queue is not empty. Calls back when confirmation finishes.
 */
@Composable
fun PhotoWheelScreen(
    request: PhotoWheelRequest,
    store: AtelierStore,
    haptics: HapticEngine,
    sounds: BookSoundEngine,
    deleteQueue: DeleteQueue,
    similar: SimilarIndex,
    onBack: () -> Unit,
    onCommitDeletes: (onFinished: () -> Unit) -> Unit,
    modifier: Modifier = Modifier,
    accessibleIds: Set<Long>? = null,
) {
    if (PhotoWheelDebug.trace) SideEffect { PhotoWheelDebug.screenComposes++ }
    val context = LocalContext.current
    val orientation = LocalStageOrientation.current
    val rotation = animateStageRotation(orientation)
    val scope = rememberCoroutineScope()

    val formats = rememberLocalizedFormats()
    val model = remember(deleteQueue, formats) { PhotoWheelModel(formats) }
    var initialLoad by remember(model) { mutableStateOf(true) }
    var requestedOrder by remember { mutableStateOf(PhotoWheelOrder.Recommended) }
    // Not observed here: every list edit sets the wheel's count itself, and a delete must not
    // recompose the whole screen.
    val entryCount = Snapshot.withoutReadObservation { model.entries.size }
    val wheel = rememberWheelState(itemCount = entryCount)
    val zoom = rememberZoomableState()
    val stage = remember(model, wheel) { CardStage(scope, wheel, model, deleteQueue, haptics, sounds, zoom) }
    val decor = rememberWheelDecor()
    SideEffect {
        stage.rotation = { rotation.value }
        stage.quarterTurn = orientation.isLandscape
    }

    val currentOnBack by rememberUpdatedState(onBack)
    val currentOnCommit by rememberUpdatedState(onCommitDeletes)
    var comparison by remember { mutableStateOf<Comparison?>(null) }
    fun isAccessible(id: Long): Boolean = accessibleIds?.contains(id) != false

    LaunchedEffect(accessibleIds) {
        if (stage.lifted?.id?.let(::isAccessible) == false) stage.discardInaccessibleCard()
        if (comparison?.let { !isAccessible(it.first.id) || !isAccessible(it.second.id) } == true) {
            comparison = null
        }
    }
    var left by remember { mutableStateOf(false) }
    fun navigateBack() {
        if (left) return
        left = true
        currentOnBack()
    }

    fun leave() {
        if (left) return
        if (deleteQueue.isEmpty) navigateBack() else currentOnCommit(::navigateBack)
    }

    // ------------------------------------------------------------ list upkeep

    /** Applies a list change and keeps the same photo selected (or the one after it). */
    fun editKeepingSelection(animate: Boolean = false, preferred: Long? = null, edit: () -> Unit) {
        val before = model.entries
        val at = wheel.nearestIndex
        val selected = preferred ?: before.getOrNull(at)?.id
        val position = wheel.position
        edit()
        val after = model.entries
        wheel.itemCount = after.size
        if (after.isEmpty()) return
        var k = model.indexOf(selected)
        if (k < 0) {
            // The selected photo went away: the next one in the old order that is still here.
            k = (at until before.size).firstNotNullOfOrNull { j -> model.indexOf(before[j].id).takeIf { it >= 0 } }
                ?: if (before.isEmpty()) 0 else after.lastIndex
        }
        val offsets = if (animate && before != after) {
            val previous = before.mapIndexed { i, entry -> entry.id to (wheel.displayIndex(i) - position) }.toMap()
            FloatArray(after.size) { i ->
                val old = previous[after[i].id] ?: (i - k).toFloat()
                if (i == k) 0f else (old - (i - k)).coerceIn(-6f, 6f)
            }
        } else null
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            if (offsets != null) stage.muteListEditDetents()
            wheel.snapToIndex(k)
            if (offsets != null) wheel.animateShift(offsets)
        }
    }

    suspend fun awaitIdle() {
        snapshotFlow { !wheel.isMoving && stage.isIdle && comparison == null }.first { it }
    }

    // Photos marked elsewhere (or before) stay off the wheel. Unmarking elsewhere does not bring
    // them back while this screen is open; the wheel's own undo does.
    LaunchedEffect(model) {
        snapshotFlow { deleteQueue.pendingIds }.collect { ids ->
            if ((ids - model.hidden).isEmpty()) return@collect
            awaitIdle()
            val add = deleteQueue.pendingIds - model.hidden
            if (add.isNotEmpty()) editKeepingSelection { model.hideAll(add) }
        }
    }

    var groups by remember(request.items, request.similarGroups) { mutableStateOf(request.similarGroups) }
    LaunchedEffect(request.items, request.similarGroups) {
        if (!PhotoWheelDebug.skipSimilar && request.similarGroups == null) groups = similar.groupsFor(request.items)
    }
    LaunchedEffect(model, request.items, groups, requestedOrder) {
        val prepared = model.prepare(request.items, deleteQueue.pendingIds, groups, requestedOrder)
        awaitIdle()
        val first = initialLoad
        editKeepingSelection(
            animate = !first && model.source === request.items,
            preferred = request.startPhotoId.takeIf { first },
        ) {
            model.applyPrepared(prepared, deleteQueue.pendingIds)
        }
        if (first) {
            initialLoad = false
            prefetchAround(context, model, wheel.nearestIndex, 8)
        }
        PhotoWheelDebug.similarGroups = model.groupCount
        if (PhotoWheelDebug.trace) Log.i("FpWheel", "similar groups=${model.groupCount}")
    }

    if (PhotoWheelDebug.trace) {
        LaunchedEffect(wheel) {
            snapshotFlow { wheel.isMoving }.drop(1).collect { moving ->
                if (!moving) {
                    Log.i(
                        "FpWheel",
                        "rest index=${wheel.nearestIndex} of ${model.entries.size} screenCompositions=${PhotoWheelDebug.screenComposes} " +
                            "overlayCompositions=${PhotoWheelDebug.overlayComposes}",
                    )
                    PhotoWheelDebug.screenComposes = 0
                    PhotoWheelDebug.overlayComposes = 0
                }
            }
        }
    }

    // ------------------------------------------------------------ chrome state

    var pillExpanded by remember { mutableStateOf(false) }
    LaunchedEffect(deleteQueue) {
        snapshotFlow { deleteQueue.isEmpty }.collect { if (it) pillExpanded = false }
    }
    val pillRect = remember { arrayOf(Rect.Zero) }
    val rootOrigin = remember { arrayOf(Offset.Zero) }

    // Back from the open detail, peeled from the top: the details card, then the zoom, then the
    // detail itself. Shared by the back key / gesture and the back pill. False: no detail is open.
    fun detailBack(): Boolean {
        if (stage.phase == DetailPhase.None) return false
        if (stage.phase == DetailPhase.Closing) return true
        val zoomed = stage.phase == DetailPhase.Open && stage.zoom.isZoomed
        when (detailBackStep(stage.infoShown, zoomed)) {
            DetailBackStep.HideInfo -> stage.infoShown = false
            DetailBackStep.ZoomOut -> stage.zoom.launchAnimation(scope) { stage.zoom.zoomOut() }
            DetailBackStep.Close -> stage.closeDetail()
        }
        return true
    }

    BackHandler(enabled = comparison == null) {
        when {
            detailBack() -> Unit
            stage.infoShown -> stage.infoShown = false
            pillExpanded -> pillExpanded = false
            else -> leave()
        }
    }

    val empty by remember(model) { derivedStateOf { model.entries.isEmpty() } }
    // Auto-submit after the user clears the wheel. Re-entry with an entirely marked range
    // keeps the queue available for undo.
    val cleared by remember(model) { derivedStateOf { model.entries.isEmpty() && model.source.isNotEmpty() } }
    var hadVisiblePhotos by remember(model) { mutableStateOf(false) }
    SideEffect { if (!empty) hadVisiblePhotos = true }
    if (cleared && hadVisiblePhotos && model.hidden.isNotEmpty()) {
        LaunchedEffect(Unit) {
            delay(1000)
            leave()
        }
    }

    val quarter = orientation.isLandscape
    Box(
        modifier
            .fillMaxSize()
            .drawBehind { drawRect(Stage.Night.bg) }
            .onSizeChanged { stage.container = Size(it.width.toFloat(), it.height.toFloat()) }
            .onGloballyPositioned { rootOrigin[0] = it.positionInRoot() }
            .pointerInput(Unit) {
                // A touch anywhere but on the open queue pill folds it back.
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    if (pillExpanded && !pillRect[0].contains(down.position + rootOrigin[0])) pillExpanded = false
                }
            },
    ) {
        // Everything that belongs to the wheel: blurred and faded behind the detail view.
        WheelStageLayer(stage) {
            SwipeGlow(stage)
            if (!empty) {
                PhotoOrbit(
                    wheel = wheel,
                    model = model,
                    stage = stage,
                    store = store,
                    decor = decor,
                    landscape = quarter,
                    accessibleIds = accessibleIds,
                    onDetent = { i ->
                        if (SystemClock.uptimeMillis() >= stage.muteDetentsUntil) haptics.wheelDetent()
                        prefetchAround(context, model, i, 6)
                    },
                )
            } else if (!initialLoad) {
                Text(
                    text = if (cleared && hadVisiblePhotos) stringResource(R.string.cleanup_done) else stringResource(R.string.photos_empty),
                    style = Stage.title(17.sp, Stage.Night.inkSoft),
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .graphicsLayer { rotationZ = rotation.value },
                )
            }

            // Back (top left) and sort (top right).
            StagePill(
                text = request.scopeTitle,
                icon = Icons.Rounded.ChevronLeft,
                onClick = { if (!detailBack()) leave() },
                atmosphere = Stage.Night,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .statusBarsPadding()
                    .padding(start = 14.dp, top = 10.dp)
                    .widthIn(max = (LocalConfiguration.current.screenWidthDp - 94).coerceAtLeast(48).dp)
                    .turnInPlace(quarter) { rotation.value },
            )
            WheelSortControl(requestedOrder, quarter, rotation = { rotation.value }) { order ->
                if (stage.isIdle && model.entries.isNotEmpty()) {
                    haptics.tapClick()
                    requestedOrder = order
                }
            }

            // Compare and queue pills at the bottom: clear of the wheel's centre label ("N 张相似").
            BottomWheelControls(
                quarter = quarter,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(start = 14.dp, end = 14.dp, bottom = 18.dp),
            ) {
                CompareControl(
                    wheel = wheel,
                    model = model,
                    stage = stage,
                    quarter = quarter,
                    rotation = { rotation.value },
                    modifier = Modifier,
                    onCompare = {
                        pillExpanded = false
                        haptics.tapClick()
                        comparison = it
                    },
                )
                PendingPill(
                    queue = deleteQueue,
                    expanded = { pillExpanded },
                    onToggle = {
                        haptics.tapClick()
                        pillExpanded = !pillExpanded
                    },
                    onUndo = {
                        haptics.tapClick()
                        stage.undoLast()
                    },
                    onCommit = {
                        pillExpanded = false
                        currentOnCommit {}
                    },
                    quarter = quarter,
                    rotation = { rotation.value },
                    modifier = Modifier.onGloballyPositioned { pillRect[0] = it.boundsInRoot() },
                )
            }
        }

        LiftedLayers(stage, store, decor, haptics, rotation = { rotation.value }, quarter = quarter, accessibleIds = accessibleIds)
        val pair = comparison?.takeIf { isAccessible(it.first.id) && isAccessible(it.second.id) }
        var lastPair by remember { mutableStateOf<Comparison?>(null) }
        SideEffect {
            if (pair != null) lastPair = pair
            else if (lastPair?.let { !isAccessible(it.first.id) || !isAccessible(it.second.id) } == true) lastPair = null
        }
        AnimatedVisibility(
            visible = pair != null,
            enter = slideInHorizontally(spring(0.9f, 300f)) { it },
            exit = slideOutHorizontally(spring(0.92f, 340f)) { it },
        ) {
            (pair ?: lastPair)?.takeIf { isAccessible(it.first.id) && isAccessible(it.second.id) }?.let { shown ->
                PhotoCompareScreen(
                    shown,
                    onBack = { comparison = null },
                    active = pair != null,
                    pendingId = when {
                        shown.first.id in deleteQueue.pendingIds -> shown.first.id
                        shown.second.id in deleteQueue.pendingIds -> shown.second.id
                        else -> null
                    },
                    onMark = { remove, keep ->
                        if (comparison != null && isAccessible(remove.id) &&
                            (remove.id !in deleteQueue.pendingIds || keep.id in deleteQueue.pendingIds)
                        ) {
                            editKeepingSelection(animate = true, preferred = keep.id) {
                                deleteQueue.unmark(keep.id)
                                model.unhide(keep.id)
                                if (remove.id !in deleteQueue.pendingIds) stage.markFromComparison(remove)
                            }
                        }
                    },
                    onUndo = { id ->
                        if (comparison != null) {
                            editKeepingSelection(animate = true) {
                                deleteQueue.unmark(id)
                                model.unhide(id)
                            }
                        }
                    },
                )
            }
        }
    }
}

/**
 * Everything above the wheel that comes and goes with the lifted card: the card itself, the
 * swipe marks and the detail view. Its own scope, so a lift or a release recomposes only this.
 */
@Composable
private fun LiftedLayers(
    stage: CardStage,
    store: AtelierStore,
    decor: WheelDecor,
    haptics: HapticEngine,
    rotation: () -> Float,
    quarter: Boolean,
    accessibleIds: Set<Long>?,
) {
    val lifted = stage.lifted
    if (lifted != null && accessibleIds?.contains(lifted.id) == false) return
    if (lifted != null) LiftedCard(stage, lifted, store, decor)

    SwipeMarks(stage, rotation)

    if (lifted != null && stage.phase != DetailPhase.None) {
        DetailLayer(stage, lifted, store, haptics, stage.zoom, rotation = rotation, quarter = quarter)
    }
}

/**
 * Places the bottom pills ([CompareControl] and [PendingPill]) without adding gaps for hidden
 * (0×0) entries: stacked vertically in portrait, side by side in landscape.
 */
@Composable
private fun BottomWheelControls(
    quarter: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val placeables = measurables.map { it.measure(loose) }
        val visible = placeables.filter { it.width > 0 && it.height > 0 }
        if (visible.isEmpty()) return@Layout layout(0, 0) {}
        val gap = 10.dp.roundToPx()
        if (!quarter) {
            val w = visible.maxOf { it.width }
            val h = visible.sumOf { it.height } + gap * (visible.size - 1)
            layout(w, h) {
                var y = 0
                for (p in visible) {
                    p.place((w - p.width) / 2, y)
                    y += p.height + gap
                }
            }
        } else {
            val w = visible.sumOf { it.width } + gap * (visible.size - 1)
            val h = visible.maxOf { it.height }
            layout(w, h) {
                var x = 0
                for (p in visible) {
                    p.place(x, h - p.height)
                    x += p.width + gap
                }
            }
        }
    }
}

@Composable
private fun CompareControl(
    wheel: WheelState,
    model: PhotoWheelModel,
    stage: CardStage,
    quarter: Boolean,
    rotation: () -> Float,
    modifier: Modifier,
    onCompare: (Comparison) -> Unit,
) {
    val available by remember(wheel, model, stage) {
        derivedStateOf {
            stage.isIdle && !wheel.isMoving && (model.entries.getOrNull(wheel.nearestIndex)?.similarCount ?: 0) >= 2
        }
    }
    if (available) {
        StagePill(
            stringResource(R.string.cleanup_compare_action),
            onClick = {
                val id = model.entries.getOrNull(wheel.nearestIndex)?.id
                id?.let(model::comparisonOf)?.let { (first, second, group) ->
                    onCompare(Comparison(first, second, group.sharpnessById))
                }
            },
            atmosphere = Stage.Night,
            modifier = modifier.turnInPlace(quarter, rotation),
        )
    }
}

// ---------------------------------------------------------------------------- wheel

@Composable
private fun PhotoOrbit(
    wheel: WheelState,
    model: PhotoWheelModel,
    stage: CardStage,
    store: AtelierStore,
    decor: WheelDecor,
    landscape: Boolean,
    accessibleIds: Set<Long>?,
    onDetent: (Int) -> Unit,
) {
    fun accessibleEntry(index: Int): WheelEntry? =
        model.entries.getOrNull(index)?.takeIf { accessibleIds?.contains(it.id) != false }

    OrbitalWheel(
        state = wheel,
        modifier = Modifier.fillMaxSize(),
        atmosphere = Stage.Night,
        geometry = if (landscape) LandscapeGeometry else PortraitGeometry,
        itemBox = if (landscape) LandscapeBox else PortraitBox,
        // Keyed by photo: after a delete every card still in the window keeps its slot and its
        // rendered layer (the engine moves slots with their keys), so only the card entering the
        // window is drawn anew. Reading the entries here also re-runs the slot assignment on edits.
        key = { i -> model.entries.getOrNull(i)?.id ?: i },
        onDetent = onDetent,
        onSelectedTap = { i -> if (accessibleEntry(i) != null) stage.onSelectedTap(i) },
        label = { i, _ -> accessibleEntry(i)?.let { WheelLabelItem(it, decor, stage) } },
        item = { i, _ -> accessibleEntry(i)?.let { WheelCardItem(it, store, decor, stage) } },
    )
}

/** Thumbnails just outside the composed window, so the next cards are ready when they enter. */
private fun prefetchAround(context: android.content.Context, model: PhotoWheelModel, center: Int, reach: Int) {
    val list = model.entries
    for (k in center - reach..center + reach) {
        if (abs(k - center) <= 2 && reach < 8) continue
        val e = list.getOrNull(k) ?: continue
        PhotoThumbs.request(context, e.photo.uri)
    }
}

/**
 * The wheel and its chrome as one layer: during the detail transition it fades out; while the
 * open picture is dragged down it peeks back. (It used to blur as well: a full-screen blur cost
 * the GPU 6–8 ms a frame and pushed the transition past the frame budget, so it was dropped.)
 */
@Composable
private fun WheelStageLayer(stage: CardStage, content: @Composable BoxScope.() -> Unit) {
    Box(
        Modifier
            .fillMaxSize()
            .graphicsLayer {
                alpha = stage.stageAlpha
                val t = stage.detail
                if (t > 0.002f && t < 0.998f) app.fliphoto.app.PerfTrace.moved("detail")
            },
        content = content,
    )
}

/** Red light rising from the right edge while a card is pulled toward it. */
@Composable
private fun SwipeGlow(stage: CardStage) {
    Spacer(
        Modifier
            .fillMaxSize()
            .drawBehind {
                val g = stage.glow
                if (g <= 0.001f) return@drawBehind
                val w = size.width
                val reach = w * (0.16f + 0.30f * g)
                drawRect(
                    brush = Brush.horizontalGradient(
                        0f to Color.Transparent,
                        0.55f to GlowRed.copy(alpha = 0.35f * g),
                        1f to GlowRed.copy(alpha = 0.80f * g),
                        startX = w - reach,
                        endX = w,
                    ),
                    topLeft = Offset(w - reach, 0f),
                    size = Size(reach, size.height),
                )
            },
    )
}

private val GlowRed = Color(0xFF8E1A14)

/** Trash (right drag) and check (left drag) marks at the right edge, upright in landscape. */
@Composable
private fun SwipeMarks(stage: CardStage, rotation: () -> Float) {
    // Arming changes only these layers, never the composition.
    val trashScale = remember { Animatable(1f) }
    val checkScale = remember { Animatable(1f) }
    LaunchedEffect(stage) {
        launch {
            snapshotFlow { stage.armed }.collectLatest { trashScale.animateTo(if (it) 1.32f else 1f, spring(0.5f, 520f)) }
        }
        snapshotFlow { stage.keepArmed }.collectLatest { checkScale.animateTo(if (it) 1.25f else 1f, spring(0.5f, 520f)) }
    }
    Box(Modifier.fillMaxSize()) {
        Icon(
            imageVector = Icons.Outlined.Delete,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier
                .markAt(0.915f, 0.5f, 0.072f)
                .graphicsLayer {
                    alpha = stage.trashAlpha
                    scaleX = trashScale.value
                    scaleY = trashScale.value
                    rotationZ = rotation()
                },
        )
        Icon(
            imageVector = Icons.Rounded.Check,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier
                .markAt(0.915f, 0.5f, 0.072f)
                .graphicsLayer {
                    alpha = stage.checkAlpha
                    scaleX = checkScale.value
                    scaleY = checkScale.value
                    rotationZ = rotation()
                },
        )
    }
}

/** Square of [sizeW] × W centred at ([fx] × W, [fy] × H) of the parent. */
private fun Modifier.markAt(fx: Float, fy: Float, sizeW: Float): Modifier = layout { m, c ->
    val s = (c.maxWidth * sizeW).roundToInt()
    val p = m.measure(Constraints.fixed(s, s))
    layout(c.maxWidth, c.maxHeight) {
        p.place((c.maxWidth * fx - s / 2f).roundToInt(), (c.maxHeight * fy - s / 2f).roundToInt())
    }
}

/**
 * Lays the child out at its natural size and turns it a quarter in place when [quarter]; the
 * reported bounds swap with it, so it stays inside its padding. [angle] is the animated turn.
 */
internal fun Modifier.turnInPlace(quarter: Boolean, angle: () -> Float): Modifier = layout { m, c ->
    val p = m.measure(Constraints(maxWidth = c.maxWidth.coerceAtLeast(c.maxHeight), maxHeight = c.maxWidth.coerceAtLeast(c.maxHeight)))
    val w = if (quarter) p.height else p.width
    val h = if (quarter) p.width else p.height
    layout(w, h) {
        p.placeWithLayer((w - p.width) / 2, (h - p.height) / 2) { rotationZ = angle() }
    }
}

// ---------------------------------------------------------------------------- chrome

/**
 * "待删 3 项 · 将腾出 12 MB" while the queue is not empty; a tap opens it into 撤销上一项 and the red
 * 移到最近删除. The count gives a small bump whenever it grows.
 */
@Composable
private fun PendingPill(
    queue: DeleteQueue,
    expanded: () -> Boolean,
    onToggle: () -> Unit,
    onUndo: () -> Unit,
    onCommit: () -> Unit,
    quarter: Boolean,
    rotation: () -> Float,
    modifier: Modifier,
) {
    val count = queue.pending.size
    val shown = count > 0
    // While it fades out it keeps showing the last numbers.
    val formats = rememberLocalizedFormats()
    val lastShown = remember(formats) { arrayOf("") }
    if (shown) lastShown[0] = pluralStringResource(
        R.plurals.cleanup_pending, count, count, formats.size(queue.pendingBytes),
    )
    val text = lastShown[0]
    val bump = remember { Animatable(1f) }
    val lastCount = remember { intArrayOf(count) }
    LaunchedEffect(count) {
        val grew = count > lastCount[0]
        lastCount[0] = count
        if (grew && count > 1) {
            bump.animateTo(1.12f, spring(0.6f, 1400f))
            bump.animateTo(1f, spring(0.45f, 600f))
        }
    }
    // Always composed (the first delete must not pay for composing it); off screen and out of
    // reach of touches while the queue is empty.
    val vis = remember { Animatable(if (shown) 1f else 0f) }
    LaunchedEffect(shown) {
        if (shown) vis.animateTo(1f, spring(0.7f, 500f)) else vis.animateTo(0f, tween(160))
    }
    val guard: (() -> Unit) -> () -> Unit = { action -> { if (!queue.isEmpty) action() } }
    Box(
        modifier
            .layout { m, c ->
                val p = m.measure(c)
                if (shown || vis.value > 0.01f) {
                    layout(p.width, p.height) { p.place(0, 0) }
                } else {
                    layout(0, 0) {}
                }
            }
            .turnInPlace(quarter, rotation)
            .graphicsLayer {
                val v = vis.value
                alpha = v.coerceIn(0f, 1f)
                val s = (0.8f + 0.2f * v) * bump.value
                scaleX = s
                scaleY = s
            },
    ) {
        AnimatedContent(
            targetState = expanded(),
            transitionSpec = {
                (fadeIn(tween(160)) + scaleIn(spring(0.8f, 600f), initialScale = 0.92f))
                    .togetherWith(fadeOut(tween(110)))
            },
            label = "pendingPill",
        ) { open ->
            if (!open) {
                StagePill(
                    text = text,
                    onClick = guard(onToggle),
                    atmosphere = Stage.Night,
                    icon = Icons.Outlined.Delete,
                )
            } else {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(text = text, style = Stage.body(13.sp, Stage.Night.ink), textAlign = TextAlign.Center)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        StagePill(
                            text = stringResource(R.string.cleanup_undo_last),
                            modifier = Modifier.weight(1f, fill = false),
                            onClick = guard(onUndo),
                            atmosphere = Stage.Night,
                            icon = Icons.AutoMirrored.Outlined.Undo,
                        )
                        StagePill(
                            text = stringResource(R.string.cleanup_move),
                            modifier = Modifier.weight(2f, fill = false),
                            onClick = guard(onCommit),
                            atmosphere = Stage.Night,
                            icon = Icons.Outlined.Delete,
                            fill = Stage.Delete,
                            ink = Color.White,
                        )
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------- detail

/**
 * The detail view over the faded wheel: [ZoomableMedia] once the card has arrived in its frame,
 * date / cover on top, favourite / share / 留着 / 删除 at the bottom (task C's parts).
 */
@Composable
private fun DetailLayer(
    stage: CardStage,
    entry: WheelEntry,
    store: AtelierStore,
    haptics: HapticEngine,
    zoom: ZoomableState,
    rotation: () -> Float,
    quarter: Boolean,
) {
    val context = LocalContext.current
    val phase = stage.phase
    val photo = entry.photo
    if (!photo.isVideo) {
        // The sharp picture starts decoding as the card is tapped, so it is (nearly) ready when the
        // card lands; the detail picks up the same decode.
        DisposableEffect(photo.id) {
            val load = DetailPicture.acquire(context, photo, detailRestLongEdge(stage.container, photo.aspectRatio, quarter))
            onDispose { DetailPicture.release(load) }
        }
    }
    if (phase == DetailPhase.Opening) {
        // Nothing underneath reacts while the card is on its way up (back reverses it).
        Box(
            Modifier
                .fillMaxSize()
                .pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } },
        )
    }
    val chromeVis = animateFloatAsState(
        targetValue = if (stage.chromeHidden) 0f else 1f,
        animationSpec = tween(if (stage.chromeHidden) DetailLayout.ChromeFadeOutMs else DetailLayout.ChromeFadeInMs),
        label = "wheelDetailChrome",
    )
    // Keeps the date line and the bars readable where they float over the picture.
    val scrims: @Composable () -> Unit = { DetailScrims(alpha = { stage.chrome * chromeVis.value * chromeFadeAlpha(zoom) }) }
    if (phase == DetailPhase.Open) {
        ZoomableMedia(
            photo = photo,
            state = zoom,
            rotation = rotation,
            quarterTurn = quarter,
            dismissEnabled = !stage.infoShown,
            showVideoControls = !stage.chromeHidden,
            onDismiss = { stage.closeDetail() },
            onSwipe = { up -> stage.infoShown = up },
            onTap = { if (stage.infoShown) stage.infoShown = false else stage.chromeHidden = !stage.chromeHidden },
            // The card's own thumbnail: what the card showed on its way up.
            preview = PhotoThumbs.peek(photo.uri),
            overPicture = scrims,
        )
    } else {
        // Opening / closing: the picture is the flying card underneath.
        scrims()
    }
    val isCover = store.isDayCover(entry)
    val chromeAlpha = Modifier.graphicsLayer {
        val z = zoom
        val zoomFade = ((z.scale - 1f) / 0.25f).coerceIn(0f, 1f)
        alpha = stage.chrome * (1f - z.dismissProgress) * (1f - zoomFade)
    }
    // Out of composition (so out of the way of touches) while a tap has hidden it.
    AnimatedVisibility(
        visible = !stage.chromeHidden,
        enter = fadeIn(tween(DetailLayout.ChromeFadeInMs)),
        exit = fadeOut(tween(DetailLayout.ChromeFadeOutMs)),
    ) {
        Box(Modifier.fillMaxSize()) {
            DetailTopInfo(
                photo = photo,
                isCover = isCover,
                onToggleCover = {
                    if (stage.phase == DetailPhase.Open) {
                        if (store.dayCoverPhotoId(entry.year, entry.month, entry.day) == entry.id) {
                            store.clearDayCoverPhoto(entry.year, entry.month, entry.day)
                        } else {
                            store.setDayCoverPhoto(entry.year, entry.month, entry.day, entry.id)
                        }
                        haptics.tapClick()
                    }
                },
                onInfoClick = { if (stage.phase == DetailPhase.Open) stage.infoShown = !stage.infoShown },
                rotation = rotation,
                modifier = Modifier
                    .centeredAt(DetailLayout.TitleCenterY, null)
                    .then(chromeAlpha),
            )
            DetailActionBar(
                isFavorite = store.isFavorite(entry.id),
                markedForDelete = false,
                onFavorite = {
                    if (stage.phase == DetailPhase.Open) {
                        store.toggleFavorite(entry.id)
                        haptics.tapClick()
                    }
                },
                onShare = { if (stage.phase == DetailPhase.Open) sharePhoto(context, photo) },
                onKeep = {
                    if (stage.phase == DetailPhase.Open) {
                        haptics.tapClick()
                        stage.keepFromDetail()
                    }
                },
                onDelete = { stage.deleteFromDetail() },
                rotation = rotation,
                modifier = Modifier
                    .centeredAt(DetailLayout.ActionBarCenterY, 1f - 2f * DetailLayout.SideInset)
                    .then(chromeAlpha),
            )
        }
    }
    val infoAlpha by animateFloatAsState(
        targetValue = if (stage.infoShown) 1f else 0f,
        animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness),
        label = "wheelDetailInfo",
    )
    if (stage.infoShown || infoAlpha > 0.01f) {
        DetailInfoCard(
            photo = photo,
            rotation = rotation,
            modifier = Modifier
                .infoCardPlacement(photo, quarterTurn = quarter)
                .graphicsLayer {
                    alpha = infoAlpha * (1f - zoom.dismissProgress)
                    translationY = (1f - infoAlpha) * 40f
                },
        )
    }
}

/**
 * Centres the element horizontally with its vertical centre at [yFraction] of the parent height;
 * [widthFraction] fixes its width (null: natural width). Same placement as the detail screen.
 */
private fun Modifier.centeredAt(yFraction: Float, widthFraction: Float?): Modifier = layout { m, c ->
    val cc = if (widthFraction != null) {
        val w = (c.maxWidth * widthFraction).roundToInt()
        Constraints(minWidth = w, maxWidth = w, minHeight = 0, maxHeight = c.maxHeight)
    } else {
        Constraints(maxWidth = c.maxWidth, maxHeight = c.maxHeight)
    }
    val p = m.measure(cc)
    layout(c.maxWidth, c.maxHeight) {
        p.place((c.maxWidth - p.width) / 2, (c.maxHeight * yFraction - p.height / 2f).roundToInt())
    }
}
