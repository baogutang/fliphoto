package app.fliphoto.app

import android.animation.ValueAnimator
import android.app.Activity
import androidx.activity.OnBackPressedDispatcher
import androidx.activity.OnBackPressedDispatcherOwner
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.clearAndSetSemantics
import app.fliphoto.stage.LocalizedFormats
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.launch
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.PhotoRepository
import app.fliphoto.home.rememberHomeWheelState
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.MediaLibrary
import app.fliphoto.media.rememberSimilarIndex
import app.fliphoto.media.rememberDeleteCommitter
import app.fliphoto.onboarding.PermissionScreen
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.StageOrientation
import app.fliphoto.stage.rememberStageOrientation
import app.fliphoto.detail.VideoPlayerPool
import app.fliphoto.timeline.TimelineModel
import app.fliphoto.widget.MemoriesWidget
import app.fliphoto.widget.MemoryLaunch
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * The whole app: permission gate, then the screens on a back stack with their transitions.
 * The Activity stays in portrait; screens that support landscape turn their own content
 * ([LocalStageOrientation]). [forcedOrientation] pins it instead of following the sensor
 * (debug lab: `fp launch app orient left`).
 */
@Composable
fun FliPhotoApp(forcedOrientation: StageOrientation? = null, memoryLaunch: MemoryLaunch? = null) {
    val context = LocalContext.current
    val orientation = rememberStageOrientation(forcedOrientation)
    CompositionLocalProvider(LocalStageOrientation provides orientation) {
        val store = remember { AtelierStore(context) }
        val haptics = remember { HapticEngine(context) }
        val sounds = remember { BookSoundEngine(context) }
        LaunchedEffect(store.soundEnabled, store.hapticsEnabled) {
            sounds.enabled = store.soundEnabled
            haptics.enabled = store.hapticsEnabled
        }
        DisposableEffect(sounds) { onDispose { sounds.release() } }

        var access by remember { mutableStateOf(hasMediaAccess(context)) }
        var deniedOnce by rememberSaveable { mutableStateOf(false) }
        val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            access = hasMediaAccess(context)
            MemoriesWidget.refreshInstalled(context)
            if (!access) deniedOnce = true
        }
        val formats = rememberLocalizedFormats()
        LifecycleResumeEffect(formats) {
            access = hasMediaAccess(context)
            MemoriesWidget.refreshInstalled(context)
            onPauseOrDispose { }
        }

        if (!access) {
            SystemBarIcons(night = false)
            PermissionScreen(
                onRequest = { if (deniedOnce) openAppSettings(context) else launcher.launch(mediaPermissions()) },
                deniedOnce = deniedOnce,
            )
        } else {
            AppContent(store, haptics, sounds, memoryLaunch)
        }
    }
}

@Composable
private fun AppContent(store: AtelierStore, haptics: HapticEngine, sounds: BookSoundEngine, memoryLaunch: MemoryLaunch?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val library = remember { MediaLibrary(context, scope) }
    DisposableEffect(library) { onDispose { library.close() } }
    var wasPartial by remember(library) { mutableStateOf(hasPartialMediaAccess(context)) }
    LifecycleResumeEffect(library) {
        val partial = hasPartialMediaAccess(context)
        val needsReload = library.reloadCount == 0 || partial || wasPartial
        wasPartial = partial
        val reload = if (needsReload && hasMediaAccess(context)) {
            scope.launch { library.reload() }
        } else null
        onPauseOrDispose { reload?.cancel() }
    }

    val deleteQueue = remember { DeleteQueue() }
    val similar = rememberSimilarIndex(context)
    val home = rememberHomeWheelState()
    val nav = rememberSaveable(
        saver = listSaver(save = { it.encode() }, restore = { Nav(Nav.decode(it), scope) }),
    ) { Nav(listOf(Route.Home), scope) }
    val app = remember { AppState(context, scope, store, haptics, sounds, library, deleteQueue, similar, home, nav) }
    val orientation = LocalStageOrientation.current
    SideEffect { app.orientation = orientation }

    // The shelf follows the library, the favourites and the custom books; built off the main thread.
    val loaded = library.reloadCount > 0
    val items = library.items
    val accessibleIds = library.accessibleIds
    LaunchedEffect(loaded, accessibleIds) {
        if (loaded) {
            app.timelineQueue.retainAccessible(accessibleIds)
        }
    }
    val favorites = store.favoriteIds.keys.toSet()
    val custom = store.customBooks.toList()
    var savedMemoryDay by rememberSaveable { mutableStateOf<Long?>(null) }
    var savedMemoryFallback by rememberSaveable { mutableStateOf(false) }
    var handledMemory by remember { mutableStateOf<MemoryLaunch?>(null) }
    val formats = rememberLocalizedFormats()
    val pendingMemory = memoryLaunch?.takeUnless { it === handledMemory }
    val widgetBookOpen = nav.stack.any { it is Route.Book && it.initialPage > 0 } ||
        (nav.transit?.over as? Route.Book)?.initialPage?.let { it > 0 } == true
    val memoryDay = pendingMemory?.date?.toEpochDay() ?: savedMemoryDay.takeIf { widgetBookOpen }
    val memoryFallback = pendingMemory?.monthFallback ?: (widgetBookOpen && savedMemoryFallback)
    LaunchedEffect(loaded, items, favorites, custom, memoryDay, memoryFallback, memoryLaunch, formats) {
        if (!loaded) return@LaunchedEffect
        val memoryDate = memoryDay?.let(LocalDate::ofEpochDay)
        val now = memoryDate?.atStartOfDay(ZoneId.systemDefault())?.toInstant()?.toEpochMilli()
            ?: System.currentTimeMillis()
        val next = withContext(Dispatchers.Default) {
            PhotoRepository.buildBookShelf(context, items, favorites, custom, now, memoryFallback)
        }
        app.shelf = next
        if (pendingMemory != null) {
            handledMemory = pendingMemory
            savedMemoryDay = memoryDay
            savedMemoryFallback = memoryFallback
            app.cancelAutoOpen()
            app.flight.end()
            app.curtain.gateOpen = false
            val target = pendingMemory.bookId
            val book = next.firstOrNull { it.id == (target ?: PhotoRepository.OnThisDayBookId) }
            if (book != null && target != null) {
                // A book from a widget: at the page it asked for, or where the shelf would open it.
                val page = if (pendingMemory.bookPage < 0) AppState.autoOpenPage(book) else pendingMemory.bookPage
                nav.resetTo(Route.Book(book.id, page.coerceIn(0, book.months.size)))
            } else if (book != null) {
                val index = book.months.indexOfFirst { month -> month.photos.any { it.id == pendingMemory.photoId } }
                nav.resetTo(Route.Book(book.id, (index + 1).coerceAtLeast(1)))
            } else {
                nav.resetTo()
            }
        }
        // Ready before the timeline is first opened (its first frame would build it otherwise).
        withContext(Dispatchers.Default) { TimelineModel.of(items) }
    }

    PrepareCleanup(app, loaded)

    // The root receives system confirmation results throughout the wheel transition.
    app.committer = rememberDeleteCommitter(deleteQueue, library, store)
    app.timelineCommitter = rememberDeleteCommitter(app.timelineQueue, library, store)

    nav.runner = remember(app, formats) { { t -> runTransit(app, t, formats) } }

    // A warm video player, built in the background once the shelf is up, so opening a video in
    // the detail view does not build one on the frame the card lands.
    LaunchedEffect(app.shelf != null) {
        if (app.shelf == null) return@LaunchedEffect
        delay(1500)
        VideoPlayerPool.prewarm(context)
    }

    SystemBarsFollow(app)

    // Lowest priority: only when the screen on top has no back handling of its own (home during a
    // transition, the choosers). Turns an opening around, ignores a back press during a closing.
    BackHandler(enabled = nav.transit != null || nav.stack.size > 1) { nav.pop() }

    RouteHost(app)
    LeaveCleanupQuestion(app)
}

// ---------------------------------------------------------------------- transitions

private suspend fun runTransit(app: AppState, t: Transit, formats: LocalizedFormats) {
    when (t.motion) {
        Motion.Push -> if (t.opening) {
            t.push.animateTo(1f, spring(dampingRatio = 0.9f, stiffness = 300f))
        } else {
            t.push.animateTo(0f, spring(dampingRatio = 0.92f, stiffness = 340f))
        }
        Motion.Curtain -> if (t.opening) {
            val route = t.over as Route.Wheel
            app.curtain.text = wheelData(app, route.scope, formats)?.text
            app.curtain.open {
                val data = wheelData(app, route.scope, formats) ?: return@open
                prefetchWheelStart(app.context, data.items, data.startId)
            }
        } else {
            app.curtain.close()
        }
        Motion.Flight -> if (t.opening) openBook(app, t) else closeBook(app, t)
        Motion.Burst -> runBurst(app, t)
    }
}

/**
 * The book bursting into its month grid ([Transit.opening]) or the grid collapsing into the book.
 * A back press during the burst cancels this and runs it again with the transit closing: the burst
 * then turns round where it is ([BookBurstMotion.reverse]).
 */
private suspend fun runBurst(app: AppState, t: Transit) {
    val burst = app.burst
    val route = t.over as Route.BookGrid
    val bookPort = app.bookBurstPort(route.bookId)
    val gridPort = app.gridBurstPort(route)
    val tablet = app.context.resources.configuration.smallestScreenWidthDp >= 600
    val reduced = !ValueAnimator.areAnimatorsEnabled()
    if (t.opening) {
        if (!burst.running) burst.armOpen(bookPort.snapshot(), bookPort, gridPort)
        // The grid lays out on its second frame; the book holds still until then.
        val grid = withTimeoutOrNull(BURST_WAIT_MS) {
            snapshotFlow { gridPort.snapshot() }.filterNotNull().first()
        }
        val book = bookPort.snapshot()
        val flying = !reduced && grid != null && book?.month != null && burst.startOpen(book, grid, app.context, tablet)
        if (!flying) {
            if (PerfTrace.ENABLED) PerfTrace.note("burst open fades: reduced=$reduced grid=${grid != null} month=${book?.month != null}")
            burst.startSoftOpen()
        }
        burst.runFrames("open")
        burst.reset()
    } else if (burst.running && burst.opening) {
        burst.reverse()
        burst.runFrames("reverse")
        burst.reset()
    } else {
        if (!burst.running) burst.armClose(bookPort, gridPort)
        val grid = gridPort.snapshot()
        // Scrolled to another month: the book turns to it first, so the photos fly to their days.
        val top = grid?.topMonth()
        var onMonth = top != null
        if (top != null) {
            val month = bookPort.snapshot()?.month
            if (month == null || month.year != top.first || month.month != top.second) {
                onMonth = bookPort.turnTo(top.first, top.second)
                awaitFrames(1)
            }
        }
        val book = bookPort.snapshot()
        val flying = !reduced && onMonth && grid != null && book != null &&
            burst.startClose(book, grid, app.context, tablet)
        if (!flying) {
            if (PerfTrace.ENABLED) PerfTrace.note("burst close fades: reduced=$reduced month=$onMonth grid=${grid != null} book=${book != null}")
            burst.startSoftClose()
        }
        burst.runFrames("close")
        burst.reset()
    }
}

/** Longest the burst waits for the grid's first layout before it falls back to a fade. */
private const val BURST_WAIT_MS = 160L

private suspend fun awaitFrames(n: Int) = repeat(n) { withFrameNanos { } }

/**
 * The book leaves the wheel on the first frame after the tap: where the open spread will land is
 * known from the screen size alone, so nothing waits for the book screen. That screen composes a
 * couple of frames later (its first frame is the heavy one), while the closed book is just setting
 * off and long before the open cover fades in over it.
 */
private suspend fun openBook(app: AppState, t: Transit) {
    val flight = app.flight
    val id = (t.over as Route.Book).bookId
    val book = app.book(id)
    val pose = app.home.bookPoseInRoot(app.shelf.orEmpty(), id)
    val spread = app.spreadBounds()
    if (book == null || pose == null || spread == null) {
        t.overReady = true
        flight.progress.snapTo(1f)
        return
    }
    flight.progress.snapTo(0f)
    app.rememberHomePose(id, pose)
    flight.begin(book, app.bookIndex(id), pose, spread, app.orientation)
    coroutineScope {
        launch {
            awaitFrames(3)
            t.overReady = true
        }
        flight.fly(1f) { app.haptics.bookThud() }
    }
    flight.end()
    app.startAutoOpen(book)
}

private suspend fun closeBook(app: AppState, t: Transit) {
    val flight = app.flight
    val id = (t.over as Route.Book).bookId
    app.cancelAutoOpen()
    if (flight.book == null && flight.progress.value > 0.5f) {
        // Back from the open book: close it on the page engine first, then fly home.
        t.underShown = false
        val state = app.bookStates[id]
        if (state != null && state.currentPage != 0) {
            if (PerfTrace.ENABLED) {
                coroutineScope {
                    val watch = launch { snapshotFlow { state.tick }.drop(1).first(); PerfTrace.moved("close riffle") }
                    state.flipTo(0)
                    watch.cancel()
                }
            } else {
                state.flipTo(0)
            }
        }
        t.underShown = true
        awaitFrames(1)
        val book = app.book(id)
        val pose = app.homePoseAtRest(id)
        val spread = app.spreadBounds()
        if (book == null || pose == null || spread == null) {
            flight.progress.snapTo(0f)
            return
        }
        flight.begin(book, app.bookIndex(id), pose, spread, app.orientation)
        awaitFrames(1)
    }
    flight.fly(0f)
    flight.end()
}

// ---------------------------------------------------------------------- host

private enum class Role { Top, Over, Under, Hidden }

/**
 * Composes every screen on the stack (so coming back finds them exactly as they were) but places
 * only the ones that show: the top one, or the two of a running transition. A screen that is not
 * on top hears no back presses.
 */
@Composable
private fun RouteHost(app: AppState) {
    val nav = app.nav
    val t = nav.transit
    val stack = nav.stack.toList()
    val composed = if (t != null && t.over !in stack) stack + t.over else stack
    val top = stack.last()
    val realOwner = LocalOnBackPressedDispatcherOwner.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val inertOwner = remember(lifecycleOwner) {
        object : OnBackPressedDispatcherOwner {
            override val onBackPressedDispatcher = OnBackPressedDispatcher()
            override val lifecycle: Lifecycle get() = lifecycleOwner.lifecycle
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .onSizeChanged { app.rootSize = it }
            .then(if (PerfTrace.ENABLED) Modifier.pointerInput(Unit) { traceTaps() } else Modifier),
    ) {
        for (route in composed) {
            key(route.key) {
                val role = when {
                    t == null -> if (route == top) Role.Top else Role.Hidden
                    route == t.over -> Role.Over
                    route == t.under -> Role.Under
                    else -> Role.Hidden
                }
                val owner = if (route == top && realOwner != null) realOwner else inertOwner
                RouteFrame(role, t) {
                    CompositionLocalProvider(LocalOnBackPressedDispatcherOwner provides owner) {
                        RouteContent(route, app)
                    }
                }
            }
        }
        BookFlightProxy(app.flight, app.store)
        BookBurstLayer(app.burst)
        if (t != null) InputBlocker()
        // While the book bursts, its button (and the grid's collapse button) turn it round.
        if (t != null && t.motion == Motion.Burst && t.opening) BurstReverseTargets { nav.pop() }
    }
}

/**
 * One screen of the stack. A screen that does not show is still placed, invisible and out of the
 * window: taking it out of the drawing would make the render thread drop its display lists and
 * cached layers (the home wheel keeps every book in one), and the frame that shows it again would
 * have to rebuild them all (20–30 ms on the GPU). Out of the window it gets no touches; its
 * semantics are cleared so accessibility and UI dumps see only the screens that show.
 */
@Composable
private fun RouteFrame(role: Role, t: Transit?, content: @Composable () -> Unit) {
    val mayHide = role == Role.Hidden || role == Role.Under
    val hiddenNow = role == Role.Hidden || (role == Role.Under && t?.underShown == false)
    Box(
        Modifier
            .fillMaxSize()
            .then(if (hiddenNow) Modifier.clearAndSetSemantics { } else Modifier)
            .layout { measurable, constraints ->
                val p = measurable.measure(constraints)
                layout(p.width, p.height) {
                    val shown = when (role) {
                        Role.Top, Role.Over -> true
                        Role.Under -> t?.underShown != false
                        Role.Hidden -> false
                    }
                    if (!shown) {
                        if (mayHide) {
                            p.placeWithLayer(0, 0) {
                                alpha = 0f
                                translationX = 4f * size.width
                            }
                        }
                    } else if (t != null && t.motion == Motion.Push && (role == Role.Over || role == Role.Under)) {
                        p.placeWithLayer(0, 0) {
                            val v = t.push.value
                            if (v > 0.002f && v < 0.998f) PerfTrace.moved("push")
                            translationX = if (role == Role.Over) (1f - v) * size.width else -0.22f * v * size.width
                        }
                    } else {
                        p.placeWithLayer(0, 0) { }
                    }
                }
            },
    ) {
        content()
    }
}

/** Perf trace only: notes when a finger leaves the screen; consumes nothing. */
private suspend fun androidx.compose.ui.input.pointer.PointerInputScope.traceTaps() {
    awaitPointerEventScope {
        while (true) {
            val e = awaitPointerEvent(PointerEventPass.Initial)
            if (e.type == androidx.compose.ui.input.pointer.PointerEventType.Release) {
                e.changes.firstOrNull()?.let { PerfTrace.up(it.uptimeMillis) }
            }
        }
    }
}

/** Swallows touches while a transition runs. */
@Composable
private fun InputBlocker() {
    Spacer(
        Modifier
            .fillMaxSize()
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial).consume()
                    while (true) {
                        val e = awaitPointerEvent(PointerEventPass.Initial)
                        e.changes.forEach { it.consume() }
                        if (e.changes.none { it.pressed }) break
                    }
                }
            },
    )
}

// ---------------------------------------------------------------------- system bars

/** Dark status / navigation bar icons on the paper stage, light ones on the night stage. */
@Composable
private fun SystemBarsFollow(app: AppState) {
    val night by remember(app) {
        derivedStateOf {
            val t = app.nav.transit
            when {
                app.detailNight || app.overlayNight -> true
                t != null && t.motion == Motion.Curtain -> app.curtain.cover.value > 0.5f
                else -> app.nav.stack.last() is Route.Wheel
            }
        }
    }
    SystemBarIcons(night)
}

@Composable
private fun SystemBarIcons(night: Boolean) {
    val view = LocalView.current
    LaunchedEffect(night, view) {
        val window = (view.context as? Activity)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !night
            isAppearanceLightNavigationBars = !night
        }
    }
}
