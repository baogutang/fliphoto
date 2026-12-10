package app.fliphoto.photowheel

import android.os.SystemClock
import android.util.Log
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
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
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.cleanup.PassingTip
import app.fliphoto.cleanup.ReviewBar
import app.fliphoto.cleanup.countTouches
import app.fliphoto.compare.Comparison
import app.fliphoto.compare.PhotoCompareScreen
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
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
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.animateStageRotation
import app.fliphoto.stage.rememberLocalizedFormats
import app.fliphoto.wheel.OrbitalWheel
import app.fliphoto.wheel.WheelGeometry
import app.fliphoto.wheel.WheelItemBox
import app.fliphoto.wheel.WheelState
import app.fliphoto.wheel.rememberWheelState
import kotlinx.coroutines.CoroutineStart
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
 * The photo wheel: browse a range of photos on the big wheel and, in [WheelMode.Clean], clean it
 * up in place.
 *
 * Cards on the item ring, dates on the label ring, ▶ at the focus; a tap on the selected card
 * opens the detail view. Cleaning: on the selected card a right drag picks it for deletion (marks
 * it in [deleteQueue]; the photo leaves the wheel), a left drag means "keep, next"; 留着 / 待删
 * buttons at the bottom do what the two swipes do; below them the review bar (with "undo last" for
 * this wheel's own marks) leads to the review page, and nothing is sent to the system from here.
 * Viewing ([WheelMode.View], a day of the calendar): none of that, only the review bar while
 * anything is picked; the detail's 删除 deletes that one photo through the system confirmation
 * ([onDeleteNow]).
 *
 * @param onReview opens the review page (the only place that moves picks to Recently Deleted).
 * @param active this is the screen on top (one-time tips show only then).
 * @param onDecided / [onUndone]: each 留着 / 待删 made here, and each one taken back.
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
    onReview: () -> Unit,
    modifier: Modifier = Modifier,
    accessibleIds: Set<Long>? = null,
    active: Boolean = true,
    mode: WheelMode = WheelMode.Clean,
    onDecided: (Photo) -> Unit = {},
    onUndone: (Photo) -> Unit = {},
    onDeleteNow: (Photo) -> Unit = {},
) {
    if (PhotoWheelDebug.trace) SideEffect { PhotoWheelDebug.screenComposes++ }
    val context = LocalContext.current
    val orientation = LocalStageOrientation.current
    val rotation = animateStageRotation(orientation)
    val scope = rememberCoroutineScope()

    val formats = rememberLocalizedFormats()
    val model = remember(deleteQueue, formats) { PhotoWheelModel(formats) }
    var initialLoad by remember(model) { mutableStateOf(true) }
    var requestedOrder by remember { mutableStateOf(mode.defaultOrder) }
    // Not observed here: every list edit sets the wheel's count itself, and a delete must not
    // recompose the whole screen.
    val entryCount = Snapshot.withoutReadObservation { model.entries.size }
    val wheel = rememberWheelState(itemCount = entryCount)
    val zoom = rememberZoomableState()
    val stage = remember(model, wheel) {
        CardStage(scope, wheel, model, deleteQueue, haptics, sounds, zoom).also { it.decisions = mode.decides }
    }
    val decor = rememberWheelDecor()
    val currentOnDecided by rememberUpdatedState(onDecided)
    val currentOnUndone by rememberUpdatedState(onUndone)
    SideEffect {
        stage.rotation = { rotation.value }
        stage.quarterTurn = orientation.isLandscape
        stage.decisions = mode.decides
        stage.onDecided = { currentOnDecided(it) }
        stage.onUndone = { currentOnUndone(it) }
    }

    val currentOnBack by rememberUpdatedState(onBack)
    val currentOnReview by rememberUpdatedState(onReview)
    var comparison by remember { mutableStateOf<Comparison?>(null) }
    fun isAccessible(id: Long): Boolean = accessibleIds?.contains(id) != false

    LaunchedEffect(accessibleIds) {
        if (stage.lifted?.id?.let(::isAccessible) == false) stage.discardInaccessibleCard()
        if (comparison?.let { !isAccessible(it.first.id) || !isAccessible(it.second.id) } == true) {
            comparison = null
        }
    }
    // Leaving with picks asks first (review or discard): that is the integrator's [onBack].
    fun leave() = currentOnBack()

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

    // Photos marked elsewhere (or before) stay off the wheel; photos taken back elsewhere (the
    // review page) come back. Photos moved to Recently Deleted stay off.
    LaunchedEffect(model) {
        fun back(ids: Set<Long>): Set<Long> {
            val gone = deleteQueue.settledIds
            return model.hidden.filterTo(HashSet()) { it !in ids && it !in gone }
        }
        snapshotFlow { deleteQueue.pendingIds }.collect { ids ->
            if ((ids - model.hidden).isEmpty() && back(ids).isEmpty()) return@collect
            awaitIdle()
            val now = deleteQueue.pendingIds
            val add = now - model.hidden
            val restore = back(now)
            if (add.isNotEmpty() || restore.isNotEmpty()) {
                editKeepingSelection {
                    model.hideAll(add)
                    model.unhideAll(restore)
                }
            }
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
            else -> leave()
        }
    }

    val empty by remember(model) { derivedStateOf { model.entries.isEmpty() } }
    // Everything here has been marked: the wheel says so and waits (nothing is sent anywhere).
    val cleared by remember(model) { derivedStateOf { model.entries.isEmpty() && model.source.isNotEmpty() } }
    var hadVisiblePhotos by remember(model) { mutableStateOf(false) }
    SideEffect { if (!empty) hadVisiblePhotos = true }

    val quarter = orientation.isLandscape
    Box(
        modifier
            .fillMaxSize()
            .drawBehind { drawRect(Stage.Night.bg) }
            .onSizeChanged { stage.container = Size(it.width.toFloat(), it.height.toFloat()) }
            .countTouches(),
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
            WheelSortControl(requestedOrder, mode.orders, quarter, rotation = { rotation.value }) { order ->
                if (stage.isIdle && model.entries.isNotEmpty()) {
                    haptics.tapClick()
                    requestedOrder = order
                }
            }

            // Compare, 留着 / 待删 and the review bar at the bottom, clear of the wheel's centre
            // label ("N 张相似"); the one-time tips float above them.
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(start = 14.dp, end = 14.dp, bottom = 18.dp),
            ) {
                BottomWheelControls(quarter = quarter) {
                    // Comparing ends in picking one of two: a cleanup tool, like the buttons.
                    if (mode.decides) {
                        CompareControl(
                            wheel = wheel,
                            model = model,
                            stage = stage,
                            quarter = quarter,
                            rotation = { rotation.value },
                            modifier = Modifier,
                            onCompare = {
                                haptics.tapClick()
                                comparison = it
                            },
                        )
                    }
                    if (!empty && !initialLoad && mode.decides) {
                        DecisionButtons(stage, quarter, rotation = { rotation.value })
                    }
                    ReviewBar(
                        queue = deleteQueue,
                        store = store,
                        active = active,
                        onReview = {
                            haptics.tapClick()
                            currentOnReview()
                        },
                        modifier = Modifier.turnInPlace(quarter) { rotation.value },
                        atmosphere = Stage.Night,
                        showTip = false,
                        leading = {
                            if (stage.undoable != null) {
                                StageIconButton(
                                    Icons.AutoMirrored.Outlined.Undo,
                                    stringResource(R.string.cleanup_undo_last),
                                    onClick = {
                                        haptics.tapClick()
                                        stage.undoLast()
                                    },
                                    atmosphere = Stage.Night,
                                    size = 48.dp,
                                )
                            }
                        },
                    )
                }
                // The two one-time tips float above the controls and take no room, so nothing moves
                // when they come or go. Cleaning only.
                if (!empty && !initialLoad && mode.decides) {
                    val tipTurn = Modifier.turnInPlace(quarter) { rotation.value }
                    PassingTip(
                        show = active && !store.wheelTipSeen,
                        onShown = store::setWheelTipSeen,
                        text = stringResource(R.string.cleanup_wheel_tip),
                        ink = Stage.Night.ink,
                        fill = Stage.Night.chromeFill,
                        modifier = Modifier.align(Alignment.TopCenter),
                        turn = tipTurn,
                    )
                    PassingTip(
                        show = active && !deleteQueue.isEmpty && !store.markTipSeen,
                        onShown = store::setMarkTipSeen,
                        text = stringResource(R.string.cleanup_mark_tip),
                        ink = Stage.Night.bg,
                        fill = Color.White,
                        modifier = Modifier.align(Alignment.TopCenter),
                        turn = tipTurn,
                    )
                }
            }
        }

        val currentOnDeleteNow by rememberUpdatedState(onDeleteNow)
        LiftedLayers(
            stage, store, decor, haptics, rotation = { rotation.value }, quarter = quarter, accessibleIds = accessibleIds,
            onDeleteNow = { currentOnDeleteNow(it) },
        )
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
    onDeleteNow: (Photo) -> Unit,
) {
    val lifted = stage.lifted
    if (lifted != null && accessibleIds?.contains(lifted.id) == false) return
    if (lifted != null) LiftedCard(stage, lifted, store, decor)

    SwipeMarks(stage, rotation)

    if (lifted != null && stage.phase != DetailPhase.None) {
        DetailLayer(stage, lifted, store, haptics, stage.zoom, rotation = rotation, quarter = quarter, onDeleteNow = onDeleteNow)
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

/** 留着 and 待删: the left and the right swipe as buttons. */
@Composable
private fun DecisionButtons(stage: CardStage, quarter: Boolean, rotation: () -> Float) {
    Row(
        modifier = Modifier.turnInPlace(quarter, rotation),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StagePill(
            text = stringResource(R.string.keep),
            onClick = { stage.keepSelected() },
            atmosphere = Stage.Night,
            icon = Icons.Rounded.Check,
            minWidth = 128.dp,
            height = 48.dp,
        )
        StagePill(
            text = stringResource(R.string.cleanup_mark_button),
            onClick = { stage.deleteSelected() },
            atmosphere = Stage.Night,
            icon = Icons.Outlined.Delete,
            fill = Stage.Delete,
            ink = Color.White,
            minWidth = 128.dp,
            height = 48.dp,
        )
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
    onDeleteNow: (Photo) -> Unit,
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
                // Viewing: no "留着" (nothing to keep it from).
                onKeep = if (stage.decisions) {
                    {
                        if (stage.phase == DetailPhase.Open) {
                            haptics.tapClick()
                            stage.keepFromDetail()
                        }
                    }
                } else {
                    null
                },
                // Cleaning: picks it, like a right swipe. Viewing: deletes this one photo now,
                // through the system confirmation.
                onDelete = {
                    if (stage.decisions) {
                        stage.deleteFromDetail()
                    } else if (stage.phase == DetailPhase.Open) {
                        haptics.tapClick()
                        onDeleteNow(photo)
                    }
                },
                rotation = rotation,
                pickWording = stage.decisions,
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
