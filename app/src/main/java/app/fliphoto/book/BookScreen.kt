package app.fliphoto.book

import android.os.Build
import android.os.SystemClock
import android.view.View
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBackIosNew
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Slideshow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.data.MonthSpread
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.StageTexture
import app.fliphoto.stage.animateStageRotation
import app.fliphoto.stage.rememberLocalizedFormats
import app.fliphoto.stage.rememberStageTexture
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import app.fliphoto.burst.BurstTuning
import app.fliphoto.picker.prefetchThumb
import app.fliphoto.timeline.savedGridThumbPx
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Calendar
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sign
import kotlin.math.sin

/** Short edge of the spread in landscape, as a fraction of the screen width. */
private const val LANDSCAPE_SHORT_EDGE = 0.80f

/** Seconds between pages when playing. */
private const val AUTOPLAY_MS = 2200L

/** Boundary rubber band: most a first / last page can lift, radians. */
private const val MAX_LIFT = 0.40f

/** Longest a jump waits for the spreads around its destination before it riffles anyway. */
private const val JUMP_PREPARE_MS = 450L

/** The book counts as idle once nothing has moved for this long. */
private const val IDLE_AFTER_MS = 90L

/**
 * The open book: a landscape month calendar spread floating on the paper stage. Swipe sideways
 * to turn pages (the leaf follows the finger, can be held mid-air, reversed, flicked several at
 * a time). Page 0 is the cover; pages 1..N are `book.months` in order.
 *
 * Integration notes:
 *  - Hoist [state] (via [rememberBookState]) above the navigation to come back to the same month.
 *  - [onOpenDay] gets the tapped cell's bounds in root coordinates (for a zoom-in transition).
 *  - [onSpreadPlaced] reports the spread's bounds in root coordinates once laid out and whenever
 *    the orientation changes (for a "book flies in" transition).
 */
@Composable
fun BookScreen(
    book: BookCollection,
    bookIndexHint: Int,
    store: AtelierStore,
    haptics: HapticEngine,
    sounds: BookSoundEngine,
    state: BookState = rememberBookState(book.id),
    onBack: () -> Unit,
    onOpenDay: (month: MonthSpread, day: Int, cellBoundsInRoot: Rect) -> Unit,
    onOpenAllPhotos: () -> Unit,
    onCleanMonth: (month: MonthSpread?) -> Unit,
    onSpreadPlaced: (spreadBoundsInRoot: Rect) -> Unit = {},
    entrance: BookEntrance? = null,
    burstPort: BookBurstPort? = null,
    modifier: Modifier = Modifier,
) {
    BookDiagnostics.screenCompositions++
    val spine = store.coverConfigFor(book.id, bookIndexHint).spineColor
    val formats = rememberLocalizedFormats()
    val isYearBook = book.kind == BookKind.YEAR && book.year != null
    val pages: List<PageModel> = remember(book, spine, isYearBook) {
        buildList {
            add(
                CoverModel(
                    title = book.title,
                    isYear = isYearBook,
                    color = spine.color,
                    deepColor = spine.deepColor,
                ),
            )
            book.months.forEach { add(MonthModel(it)) }
        }
    }
    state.attach(pages.size)
    LaunchedEffect(state) { state.runFrames() }
    // Ask for the panel's top refresh rate while pages move: without a finger on the glass
    // (taps, autoplay, jumps) the phone would otherwise drop to 60 Hz for the animation.
    val view = LocalView.current
    if (Build.VERSION.SDK_INT >= 35) {
        LaunchedEffect(state, view) {
            try {
                snapshotFlow { state.isFlipping || state.settling }.collect { moving ->
                    view.requestedFrameRate =
                        if (moving) View.REQUESTED_FRAME_RATE_CATEGORY_HIGH else View.REQUESTED_FRAME_RATE_CATEGORY_DEFAULT
                }
            } finally {
                view.requestedFrameRate = View.REQUESTED_FRAME_RATE_CATEGORY_DEFAULT
            }
        }
    }
    DisposableEffect(state, sounds, haptics) {
        // Sound and touch, all fired from the frame loop (BookState.step), never from draw:
        // lift when a turn is committed and starts moving, land on the frame a leaf comes to rest.
        state.listener = object : BookTurnListener {
            override fun onLift(leaf: Int, toPage: Int, flightMs: Int, riffle: Boolean) {
                when {
                    leaf == 0 && toPage == 1 -> sounds.playBookOpen()
                    leaf == 0 && toPage == 0 -> Unit // the closing sample is started by onCoverClosing
                    else -> sounds.playPageLift(durationMs = flightMs, gain = if (riffle) 0.55f else 1f)
                }
                BookDiagnostics.events?.invoke("lift leaf=$leaf to=$toPage flightMs=$flightMs riffle=$riffle")
            }

            override fun onCoverClosing() {
                sounds.playBookClose()
                BookDiagnostics.events?.invoke("bookClose")
            }

            override fun onLand(page: Int, speed: Float, strength: Float, returned: Boolean, closedCover: Boolean) {
                if (!closedCover) sounds.playPageLand(strength)
                haptics.pageLand(strength)
                BookDiagnostics.events?.invoke(
                    "land page=$page speed=${"%.2f".format(speed)} strength=${"%.2f".format(strength)} " +
                        "returned=$returned closedCover=$closedCover",
                )
            }
        }
        onDispose { state.listener = null }
    }
    BackHandler(onBack = onBack)

    BoxWithConstraints(modifier.fillMaxSize()) {
        val wPx = constraints.maxWidth.toFloat()
        val hPx = constraints.maxHeight.toFloat()
        val density = LocalDensity.current
        val geom = remember(wPx, hPx) { BookGeometry(wPx, hPx) }
        val measurer = rememberTextMeasurer(cacheSize = 0)
        val paperTex = rememberStageTexture(StageTexture.Paper)
        val clothTex = rememberStageTexture(StageTexture.Cloth)
        val style = remember(geom, density, measurer, paperTex, clothTex, formats) {
            SpreadStyle(geom, density, measurer, paperTex, clothTex, formats)
        }
        LaunchedEffect(style, pages) {
            val t0 = Snapshot.withoutReadObservation { state.currentPage }
            val months = pages.withIndex()
                .filter { it.value is MonthModel }
                .sortedBy { abs(it.index - t0) }
                .map { (it.value as MonthModel).spread }
            withContext(Dispatchers.Default) {
                try {
                    style.prewarm(months)
                } catch (e: Exception) {
                    // Only a head start: anything missing is laid out when first drawn.
                }
            }
        }
        val renderer = remember(geom) { BookRenderer(geom) }
        val registry = remember(book.id) { mutableStateMapOf<Int, SpreadLayers>() }
        val todayKey = remember {
            val c = Calendar.getInstance()
            c.get(Calendar.YEAR) * 10000L + (c.get(Calendar.MONTH) + 1) * 100L + c.get(Calendar.DAY_OF_MONTH)
        }

        // Orientation: the whole book turns and grows; recording quality follows the scale.
        val orientation = LocalStageOrientation.current
        val rotation = animateStageRotation(orientation)
        val landScale = LANDSCAPE_SHORT_EDGE * wPx / geom.visOuterH
        val quality = remember { mutableFloatStateOf(1.12f) }
        LaunchedEffect(orientation, landScale) {
            quality.floatValue = if (orientation.isLandscape) max(1.12f, landScale) else 1.12f
        }
        val xform = remember(geom, landScale) { BookTransform(geom, landScale) }
        xform.rotation = rotation

        // Spreads kept recorded: around the open page (more of them the way the reader is going,
        // so five quick flings in a row find every spread ready) and everything in the air. New
        // spreads are added one per frame, and (unless they are about to show) only while no
        // page is moving, so recording never lands on a frame of a page turn.
        val lastPage = pages.size - 1
        val landscape = orientation.isLandscape
        val context = LocalContext.current
        val jumpTarget = remember(state) { mutableIntStateOf(state.openTarget) }
        val heading = remember(state) { mutableIntStateOf(1) }
        LaunchedEffect(state) {
            var prev = state.currentPage
            snapshotFlow { state.currentPage }.collect { t ->
                if (t != prev) heading.intValue = if (t > prev) 1 else -1
                prev = t
            }
        }
        val wanted = remember(state, lastPage, landscape) {
            derivedStateOf {
                val t = state.currentPage
                val a = state.active
                val ahead = if (landscape) 5 else 6
                val behind = if (landscape) 5 else 2
                var lo = t - if (heading.intValue > 0) behind else ahead
                var hi = t + if (heading.intValue > 0) ahead else behind
                if (a.isNotEmpty()) {
                    lo = min(lo, a.first() - 1)
                    hi = max(hi, a.last() + 2)
                }
                val j = jumpTarget.intValue
                if (j >= 0) {
                    lo = min(lo, j - 1)
                    hi = max(hi, j + 1)
                }
                // The cover spread and its neighbour stay recorded wherever the book is open: every
                // close riffles back to them, and it can then start on the next frame instead of
                // waiting for them to be composed and recorded first.
                val window = lo.coerceAtLeast(0)..hi.coerceAtMost(lastPage)
                if (window.first <= 1) window.toList() else listOf(0, 1).filter { it <= lastPage } + window
            }
        }
        // The first frame records only the spread on show and its neighbours (the screen's first
        // frame is its heaviest); the rest of the window joins one per frame once the book is idle.
        val shown = remember(book.id) {
            mutableStateOf(
                Snapshot.withoutReadObservation {
                    val t = state.currentPage
                    wanted.value.filter { abs(it - t) <= 1 }
                },
            )
        }
        LaunchedEffect(state, wanted) {
            snapshotFlow { wanted.value }.collectLatest { want ->
                val missing = want.filter { it !in shown.value }
                    .sortedBy { if (state.nearOpenTarget(it)) -1 else abs(it - state.currentPage) }
                for (p in missing) {
                    // Only the spreads on show right now may compose mid-turn; the rest wait,
                    // with their thumbnails fetched first so composing and recording follow on
                    // from each other in a few consecutive frames. The spreads the book is about
                    // to open to are the exception: they come in one every other frame of the
                    // flight, so they are ready when it lands.
                    if (state.nearOpenTarget(p)) {
                        prefetchThumbnails(context, pages[p], style, store)
                    } else if (abs(p - state.currentPage) > 1) {
                        awaitIdle(state)
                        prefetchThumbnails(context, pages[p], style, store)
                        awaitIdle(state)
                    }
                    shown.value = (shown.value + p).sorted()
                    withFrameNanos { }
                    withFrameNanos { }
                }
                awaitIdle(state)
                if (shown.value.any { it !in want }) shown.value = shown.value.filter { it in want }
            }
        }
        DisposableEffect(state, registry, lastPage) {
            state.prepare = { target ->
                if (target < 0) state.openTarget = -1
                jumpTarget.intValue = target
                if (target >= 0) {
                    val need = (target - 1..target + 1).filter { it in 0..lastPage }
                    withTimeoutOrNull(JUMP_PREPARE_MS) {
                        snapshotFlow { need.all { registry[it] != null } }.first { it }
                    }
                }
            }
            onDispose { state.prepare = null }
        }
        val initial = remember(book.id) { shown.value.toSet() }
        SpreadRecorders(shown, initial, state, pages, style, store, quality, todayKey, registry)

        PaperBackdrop(
            if (entrance == null) Modifier else Modifier.graphicsLayer {
                compositingStrategy = CompositingStrategy.ModulateAlpha
                alpha = entrance.backdropAlpha()
            },
        )

        // The book itself.
        Spacer(
            Modifier
                .fillMaxSize()
                .then(if (entrance == null) Modifier else Modifier.graphicsLayer { entrance.bookLayer(this) })
                .graphicsLayer {
                    val r = rotation.value
                    val f = xform.fraction(r)
                    rotationZ = r
                    val s = 1f + (landScale - 1f) * f
                    scaleX = s
                    scaleY = s
                    translationX = xform.shiftX(r)
                }
                .drawBehind {
                    BookDiagnostics.bookDraws++
                    with(renderer) {
                        drawBook(state, registry, pages, quality.floatValue, xform.fraction(rotation.value))
                        val lifted = burstPort?.lifted
                        if (!lifted.isNullOrEmpty()) drawLifted(state, pages, style, lifted)
                    }
                },
        )

        // Gestures over the whole stage (buttons sit above and keep their own touches).
        val scope = rememberCoroutineScope()
        var playing by remember { mutableStateOf(false) }
        val rootOffset = remember { RootOffset() }
        val openDay by rememberUpdatedState(onOpenDay)
        val placed by rememberUpdatedState(onSpreadPlaced)
        val flip: (Int) -> Unit = remember(state) { { page -> scope.launch { state.flipTo(page) } } }
        Spacer(
            Modifier
                .fillMaxSize()
                .onGloballyPositioned {
                    rootOffset.value = it.positionInRoot()
                    placed(xform.spreadBoundsInRoot(rootOffset.value, orientation.contentRotation))
                }
                .pointerInput(state, geom, style, pages) {
                    bookGestures(
                        g = geom,
                        state = state,
                        xform = xform,
                        onTouch = {
                            val was = playing
                            playing = false
                            was
                        },
                        onTap = { b ->
                            handleTap(b, geom, style, state, pages, flip) { m, day, flat ->
                                openDay(m, day, xform.flatRectToRoot(flat, rootOffset.value))
                            }
                        },
                    )
                },
        )
        LaunchedEffect(orientation, geom) {
            placed(xform.spreadBoundsInRoot(rootOffset.value, orientation.contentRotation))
        }

        // The burst into the month grid: the spread as it is now, and turning to a month at once.
        if (burstPort != null) {
            DisposableEffect(burstPort, state, pages, style, xform) {
                val snap = {
                    val m = (pages.getOrNull(state.currentPage) as? MonthModel)?.spread
                    // The book screen fills the root from its origin (as the flight assumes too).
                    // Not its measured offset: while covered by the grid it is moved out of the
                    // window, and the collapse asks for its cells before it is placed back.
                    burstSnapshot(m, geom, style, xform, Offset.Zero, store)
                }
                val turn: suspend (Int, Int) -> Boolean = turn@{ year, month ->
                    val page = pages.indexOfFirst { it is MonthModel && it.spread.year == year && it.spread.month == month }
                    if (page < 0) return@turn false
                    if (page != state.currentPage || state.isFlipping) state.snapTo(page)
                    withTimeoutOrNull(160L) { prefetchThumbnails(context, pages[page], style, store) }
                    true
                }
                burstPort.snapshotter = snap
                burstPort.turner = turn
                onDispose {
                    if (burstPort.snapshotter === snap) burstPort.snapshotter = null
                    if (burstPort.turner === turn) burstPort.turner = null
                }
            }
            // Resting on a month, the grid thumbnails of its newest photos (the cells in view when
            // it bursts) are fetched in the background, so they can fly without a decode mid-motion.
            LaunchedEffect(burstPort, state, pages, store) {
                snapshotFlow { state.currentPage }.collectLatest { page ->
                    awaitIdle(state)
                    delay(BURST_PREFETCH_IDLE_MS)
                    val m = (pages.getOrNull(page) as? MonthModel)?.spread ?: return@collectLatest
                    // The grid fills the same window as the book.
                    val width = wPx.toInt()
                    if (width <= 0) return@collectLatest
                    val px = savedGridThumbPx(width, density, store.gridZoomLevel)
                    m.photos.sortedByDescending { it.dateMillis }
                        .take(BurstTuning.MAX_PROXIES)
                        .forEach { prefetchThumb(context, it, px) }
                }
            }
        }

        // Autoplay: one page every 2.2 s until the last page, or until the stage is touched.
        LaunchedEffect(playing) {
            if (!playing) return@LaunchedEffect
            if (state.currentPage >= lastPage) state.flipTo(0)
            delay(260)
            while (isActive && playing) {
                if (state.currentPage >= lastPage) {
                    playing = false
                    break
                }
                val start = SystemClock.uptimeMillis()
                state.flipTo(state.currentPage + 1)
                delay((AUTOPLAY_MS - (SystemClock.uptimeMillis() - start)).coerceAtLeast(300L))
            }
        }

        val chrome: Modifier = if (entrance == null) Modifier else Modifier.graphicsLayer { alpha = entrance.chromeAlpha() }
        BookTitle(
            text = if (isYearBook) stringResource(R.string.my_year, book.title) else book.title,
            wPx = wPx,
            hPx = hPx,
            rotation = rotation,
            xform = xform,
            modifier = chrome,
        )

        Row(
            chrome
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            StageIconButton(
                icon = Icons.Rounded.ArrowBackIosNew,
                contentDescription = stringResource(R.string.cleanup_back),
                onClick = onBack,
                iconRotation = { rotation.value },
            )
            StageIconButton(
                icon = Icons.Rounded.GridView,
                contentDescription = stringResource(R.string.book_expand_grid),
                onClick = {
                    playing = false
                    onOpenAllPhotos()
                },
                iconRotation = { rotation.value },
            )
        }

        Row(
            chrome
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = 26.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(
                icon = if (playing) Icons.Rounded.Pause else Icons.Rounded.Slideshow,
                contentDescription = if (playing) stringResource(R.string.autoflip_stop) else stringResource(R.string.autoflip_start),
                onClick = { playing = !playing },
                iconRotation = { rotation.value },
            )
            // On the cover: the whole book, "清理 2026 年" or "清理《旅行》".
            val wholeLabel = if (isYearBook) {
                stringResource(R.string.clean_year, formats.digits(book.year ?: 0))
            } else {
                stringResource(R.string.clean_book, book.title)
            }
            CleanPill(state, pages, rotation, xform, wholeLabel) { month ->
                playing = false
                onCleanMonth(month)
            }
        }
    }
}

/** The recorders of the spreads in [shown]; recomposes on its own when the window moves. */
@Composable
private fun SpreadRecorders(
    shown: State<List<Int>>,
    initial: Set<Int>,
    state: BookState,
    pages: List<PageModel>,
    style: SpreadStyle,
    store: AtelierStore,
    quality: State<Float>,
    todayKey: Long,
    registry: SnapshotStateMap<Int, SpreadLayers>,
) {
    // One stable slot per page: spreads entering or leaving the window never move the others
    // around (a moved recorder would record again).
    Box(Modifier.size(1.dp)) {
        for (p in pages.indices) {
            key(p) {
                val on by remember(shown) { derivedStateOf { p in shown.value } }
                if (on) {
                    // On screen at start or about to show: record now. Otherwise prepare quietly.
                    val eager = remember {
                        p in initial || abs(p - Snapshot.withoutReadObservation { state.currentPage }) <= 1 ||
                            state.nearOpenTarget(p)
                    }
                    SpreadRecorder(p, pages[p], style, store, quality, todayKey, registry, eager) { awaitIdle(state) }
                }
            }
        }
    }
}

/**
 * Suspends until the book has been still for a moment: no leaf held or moving, no landing still
 * settling. Composing and recording spreads ahead is kept to these frames.
 */
/** How long the book rests on a month before the burst's thumbnails are fetched. */
private const val BURST_PREFETCH_IDLE_MS = 200L

internal suspend fun awaitIdle(state: BookState) {
    while (true) {
        snapshotFlow { state.active.isEmpty() && state.liftSide == 0 && !state.settling && !state.holdIdle }.first { it }
        val still = SystemClock.uptimeMillis() - state.lastMotionMs
        if (still >= IDLE_AFTER_MS) return
        delay(IDLE_AFTER_MS - still)
        if (state.active.isEmpty() && state.liftSide == 0 && !state.settling && !state.holdIdle &&
            SystemClock.uptimeMillis() - state.lastMotionMs >= IDLE_AFTER_MS
        ) return
    }
}

@Composable
private fun CleanPill(
    state: BookState,
    pages: List<PageModel>,
    rotation: State<Float>,
    xform: BookTransform,
    wholeLabel: String,
    onClick: (MonthSpread?) -> Unit,
) {
    // The label follows the page once the book is still: relaying it out mid-turn costs a frame.
    val settled by produceState(Snapshot.withoutReadObservation { state.currentPage }, state) {
        snapshotFlow { state.currentPage }.collectLatest {
            awaitIdle(state)
            value = state.currentPage
        }
    }
    val page = settled.coerceIn(0, pages.size - 1)
    val month = (pages.getOrNull(page) as? MonthModel)?.spread
    val formats = rememberLocalizedFormats()
    val label = if (month == null) wholeLabel
    else stringResource(R.string.clean_month, formats.month(month.month))
    var size by remember { mutableStateOf(IntSize.Zero) }
    Box(
        Modifier
            .onSizeChanged { size = it }
            .graphicsLayer {
                val r = rotation.value
                rotationZ = r
                // Turned upright in landscape, the pill stands taller; keep it on screen.
                translationY = -xform.fraction(r) * (size.width - size.height).coerceAtLeast(0) / 2f
            },
    ) {
        StagePill(text = label, icon = Icons.Rounded.CleaningServices, onClick = { onClick(month) })
    }
}

@Composable
private fun BookTitle(
    text: String,
    wPx: Float,
    hPx: Float,
    rotation: State<Float>,
    xform: BookTransform,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val size = with(density) { (0.056f * wPx).toSp() }
    val style = Stage.title(size, Stage.Paper.ink)
    Box(
        modifier.layout { measurable, constraints ->
            val p = measurable.measure(Constraints(maxWidth = constraints.maxWidth))
            layout(constraints.maxWidth, constraints.maxHeight) {
                val r = rotation.value
                val f = xform.fraction(r)
                val px = 0.5f * wPx
                val py = 0.278f * hPx
                val lx = if (r >= 0f) 0.915f * wPx else 0.085f * wPx
                val ly = 0.5f * hPx
                val cx = px + (lx - px) * f
                val cy = py + (ly - py) * f
                p.placeWithLayer((cx - p.width / 2f).toInt(), (cy - p.height / 2f).toInt()) {
                    rotationZ = r
                }
            }
        },
    ) {
        Text(text = text, style = style, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * Hooks for the integrator's open / close transition (home book → open cover). All three are read
 * inside graphics layers only, so a running transition never recomposes the book.
 *
 * @param bookLayer outer transform and alpha of the book drawing (applied on top of the book's own
 *   orientation transform).
 * @param backdropAlpha alpha of the paper stage behind the book.
 * @param chromeAlpha alpha of the title and the buttons.
 */
@androidx.compose.runtime.Stable
class BookEntrance(
    val bookLayer: androidx.compose.ui.graphics.GraphicsLayerScope.() -> Unit,
    val backdropAlpha: () -> Float,
    val chromeAlpha: () -> Float,
)

/**
 * Root bounds of the open spread of a book screen that fills [widthPx] × [heightPx] from the root's
 * origin, turned to [rotationDeg] (the orientation's content rotation). The same rectangle the
 * screen reports through `onSpreadPlaced`, available before the screen has been composed.
 */
fun bookSpreadBounds(widthPx: Float, heightPx: Float, rotationDeg: Float): Rect {
    val geom = BookGeometry(widthPx, heightPx)
    val landScale = LANDSCAPE_SHORT_EDGE * widthPx / geom.visOuterH
    return BookTransform(geom, landScale).spreadBoundsInRoot(Offset.Zero, rotationDeg)
}

/** Mutable holder so the root offset can be read from gesture callbacks without recomposing. */
private class RootOffset {
    var value: Offset = Offset.Zero
}

/** Screen ↔ book-space mapping for the current orientation animation. */
internal class BookTransform(private val g: BookGeometry, private val landScale: Float) {
    var rotation: State<Float>? = null

    fun fraction(r: Float): Float = (abs(r) / 90f).coerceIn(0f, 1f)

    /** In landscape the book moves away from the side the title goes to. */
    fun shiftX(r: Float): Float = -sign(r) * 0.07f * g.width * fraction(r)

    private fun scaleOf(r: Float): Float = 1f + (landScale - 1f) * fraction(r)

    val currentRotation: Float get() = rotation?.value ?: 0f
    val currentScale: Float get() = scaleOf(currentRotation)

    fun toBook(screen: Offset): Offset {
        val r = currentRotation
        val s = scaleOf(r)
        val dx = screen.x - (g.centerX + shiftX(r))
        val dy = screen.y - g.centerY
        val rad = -r * PI.toFloat() / 180f
        val x = dx * cos(rad) - dy * sin(rad)
        val y = dx * sin(rad) + dy * cos(rad)
        return Offset(x / s, y / s)
    }

    fun toScreen(b: Offset, r: Float = currentRotation): Offset {
        val s = scaleOf(r)
        val rad = r * PI.toFloat() / 180f
        val x = b.x * s
        val y = b.y * s
        return Offset(
            g.centerX + shiftX(r) + x * cos(rad) - y * sin(rad),
            g.centerY + x * sin(rad) + y * cos(rad),
        )
    }

    /** Bounds in root of the open spread, at the final angle [r] of the current orientation. */
    fun spreadBoundsInRoot(root: Offset, r: Float): Rect = boundsOf(
        listOf(
            Offset(-g.visHalfW, -g.visOuterH / 2f),
            Offset(g.visHalfW, -g.visOuterH / 2f),
            Offset(-g.visHalfW, g.visOuterH / 2f),
            Offset(g.visHalfW, g.visOuterH / 2f),
        ),
        root,
        r,
    )

    /** Projects a rect given in flat spread coords of the open spread into root bounds. */
    fun flatRectToRoot(flat: Rect, root: Offset): Rect {
        val pts = ArrayList<Offset>(6)
        val xs = if (flat.left < g.h && flat.right > g.h) listOf(flat.left, g.h, flat.right) else listOf(flat.left, flat.right)
        for (x in xs) for (y in listOf(flat.top, flat.bottom)) {
            val u = x - g.h
            val v = y - g.pageH / 2f
            val alpha = if (u > 0f || (u == 0f && x == flat.left)) g.fold else -g.fold
            pts += Offset(g.projX(u, alpha), g.projY(u, v, alpha))
        }
        return boundsOf(pts, root, currentRotation)
    }

    private fun boundsOf(points: List<Offset>, root: Offset, r: Float): Rect {
        var l = Float.MAX_VALUE
        var t = Float.MAX_VALUE
        var rr = -Float.MAX_VALUE
        var b = -Float.MAX_VALUE
        for (p in points) {
            val s = toScreen(p, r)
            l = min(l, s.x)
            t = min(t, s.y)
            rr = max(rr, s.x)
            b = max(b, s.y)
        }
        return Rect(l + root.x, t + root.y, rr + root.x, b + root.y)
    }
}

// =================================================================================================
// Gestures
// =================================================================================================

private suspend fun PointerInputScope.bookGestures(
    g: BookGeometry,
    state: BookState,
    xform: BookTransform,
    onTouch: () -> Boolean,
    onTap: (Offset) -> Unit,
) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        state.warmUp()
        val stoppedPlay = onTouch()
        val b0 = xform.toBook(down.position)
        val wasMoving = state.isFlipping
        val slop = viewConfiguration.touchSlop / xform.currentScale
        val flingV = 0.30f * g.width

        // Press on a leaf in the air: catch it right where it is.
        var leaf = hitLeaf(g, state, b0)
        val caught = leaf >= 0
        if (caught) state.grab(leaf)
        var liftCaught = false
        if (!caught && state.liftSide != 0 && state.isLiftSettling()) {
            state.grabLift()
            liftCaught = true
        }

        val tracker = VelocityTracker()
        tracker.addPosition(down.uptimeMillis, b0)
        var mode = 0 // 0 undecided, 1 turning a leaf, 2 boundary lift, 3 not ours
        var anchorX = 0f
        var anchorTip = 0f
        var grabU = 0.8f * g.h
        var liftDir = 0
        var liftBase = 0f
        val pointer = down.id

        while (true) {
            val event = awaitPointerEvent()
            val ch = event.changes.firstOrNull { it.id == pointer } ?: break
            val b = xform.toBook(ch.position)
            tracker.addPosition(ch.uptimeMillis, b)
            if (!ch.pressed) break
            if (mode == 0) {
                val dx = b.x - b0.x
                val dy = b.y - b0.y
                if (abs(dx) > slop && abs(dx) > abs(dy)) {
                    // Caught a leaf that was already flying the way the finger now goes: that is
                    // a quick riffle, not a catch. Let it fly on and take the next leaf.
                    if (leaf >= 0 && state.caughtFlyingTo(leaf, if (dx < 0) 1 else 0)) {
                        state.resume(leaf)
                        leaf = -1
                    }
                    if (leaf < 0) {
                        val t = state.currentPage
                        leaf = if (dx < 0) {
                            if (t < state.pageCount - 1 && !liftCaught) t else -1
                        } else {
                            if (t > 0 && !liftCaught) t - 1 else -1
                        }
                        if (leaf >= 0) state.grab(leaf)
                    }
                    if (leaf >= 0) {
                        mode = 1
                        val a0 = g.angleOf(state.rawP(leaf))
                        grabU = grabRadius(g, b0, a0)
                        // Follow from where the finger left the slop circle: no jump at the start,
                        // but a long first move (sparse events) still counts in full.
                        anchorX = b0.x + sign(dx) * slop
                        anchorTip = g.leafX(grabU, a0)
                    } else {
                        mode = 2
                        liftDir = if (liftCaught) state.liftSide else if (dx < 0) 1 else -1
                        if (!liftCaught) state.beginLift(liftDir)
                        liftBase = liftDistance(g, state.liftAngle)
                        anchorX = b0.x + sign(dx) * slop
                    }
                } else if (abs(dy) > slop * 1.5f && abs(dy) > abs(dx)) {
                    mode = 3
                }
            }
            when (mode) {
                1 -> {
                    val a = g.solveLeafAngle(anchorTip + (b.x - anchorX), grabU)
                    state.drag(leaf, g.pOf(a))
                    ch.consume()
                }
                2 -> {
                    val dist = liftBase + if (liftDir == 1) anchorX - b.x else b.x - anchorX
                    state.lift(liftOf(g, dist))
                    ch.consume()
                }
            }
        }

        val v = tracker.calculateVelocity()
        when (mode) {
            1 -> {
                val a = g.angleOf(state.rawP(leaf))
                val slope = g.leafXSlope(grabU, a)
                val vp = if (abs(slope) > 1e-3f) v.x / slope / g.sweep else 0f
                val fling = when {
                    v.x < -flingV -> 1
                    v.x > flingV -> 0
                    else -> -1
                }
                state.release(leaf, vp, fling)
            }
            2 -> state.releaseLift(0f)
            else -> {
                if (caught) state.release(leaf, 0f, -1)
                if (liftCaught) state.releaseLift(0f)
                val quick = SystemClock.uptimeMillis() - down.uptimeMillis < 450L
                if (mode == 0 && !caught && !liftCaught && !wasMoving && !stoppedPlay && quick) onTap(b0)
            }
        }
    }
}

/** Topmost moving leaf under book point [b], or −1. */
private fun hitLeaf(g: BookGeometry, state: BookState, b: Offset): Int {
    val active = state.active
    if (active.isEmpty()) return -1
    val eff = state.effective()
    var best = -1
    var bestKey = Float.MAX_VALUE
    for (i in active.indices) {
        val a = g.angleOf(eff[i])
        val front = a < PI.toFloat() / 2f
        val alpha = if (front) a else a - PI.toFloat()
        val u = g.unprojU(b.x, alpha)
        if (!u.isFinite()) continue
        if (front && (u < 0f || u > g.h)) continue
        if (!front && (u > 0f || u < -g.h)) continue
        if (abs(g.unprojV(b.y, u, alpha)) > g.pageH / 2f) continue
        val key = abs(a - PI.toFloat() / 2f)
        if (key < bestKey) {
            bestKey = key
            best = active[i]
        }
    }
    return best
}

/** Where along the leaf the finger took hold (kept away from the spine so the leaf isn't twitchy). */
private fun grabRadius(g: BookGeometry, b: Offset, a: Float): Float {
    val front = a < PI.toFloat() / 2f
    val u = abs(g.unprojU(b.x, if (front) a else a - PI.toFloat()))
    return if (u.isFinite()) u.coerceIn(0.55f * g.h, g.h) else 0.8f * g.h
}

private fun liftOf(g: BookGeometry, dist: Float): Float =
    if (dist <= 0f) 0f else MAX_LIFT * (1f - exp(-dist / (0.6f * g.h)))

private fun liftDistance(g: BookGeometry, angle: Float): Float =
    if (angle <= 0f) 0f else -0.6f * g.h * ln(1f - (angle / MAX_LIFT).coerceAtMost(0.98f))

/** Tap on the open book: neighbours turn to them, the cover opens, the index jumps, days open. */
private fun handleTap(
    b: Offset,
    g: BookGeometry,
    style: SpreadStyle,
    state: BookState,
    pages: List<PageModel>,
    flip: (Int) -> Unit,
    openDay: (MonthSpread, Int, Rect) -> Unit,
) {
    val t = state.currentPage
    val last = pages.size - 1
    if (abs(b.y) < g.visOuterH / 2f) {
        if (b.x > g.visHalfW && t < last) return flip(t + 1)
        if (b.x < -g.visHalfW && t > 0) return flip(t - 1)
    }
    val right = b.x >= 0f
    val alpha = if (right) g.fold else -g.fold
    val u = g.unprojU(b.x, alpha)
    if (!u.isFinite() || abs(u) > g.h || (right && u < 0f) || (!right && u > 0f)) return
    val v = g.unprojV(b.y, u, alpha)
    if (abs(v) > g.pageH / 2f) return
    val fx = g.h + u
    val fy = g.pageH / 2f + v
    when (val model = pages.getOrNull(t)) {
        is CoverModel -> if (last >= 1) flip(1)
        is MonthModel -> {
            val m = model.spread
            val idx = style.indexAt(m, fx, fy)
            if (idx > 0) {
                val target = pages.indexOfFirst { it is MonthModel && it.spread.year == m.year && it.spread.month == idx }
                if (target >= 0 && target != t) flip(target)
                return
            }
            val day = style.dayAt(m, fx, fy)
            if (day > 0 && m.days[day]?.isNotEmpty() == true) openDay(m, day, style.dayRect(m, day))
        }
        null -> Unit
    }
}
