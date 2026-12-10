package app.fliphoto.app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoStories
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import app.fliphoto.R
import app.fliphoto.book.BookEntrance
import app.fliphoto.book.BookScreen
import app.fliphoto.book.rememberBookState
import app.fliphoto.cleanup.CleanupCategory
import app.fliphoto.cleanup.CleanupScope
import app.fliphoto.cleanup.LibraryProgressKey
import app.fliphoto.cleanup.firstUnseen
import app.fliphoto.cleanup.photosInScope
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.data.Photo
import app.fliphoto.detail.PhotoDetailScreen
import app.fliphoto.home.HomeWheelScreen
import app.fliphoto.media.SimilarGroup
import app.fliphoto.photowheel.PhotoWheelRequest
import app.fliphoto.photowheel.PhotoWheelScreen
import app.fliphoto.picker.CoverPickerScreen
import app.fliphoto.settings.SettingsScreen
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.LocalizedFormats
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.animateStageRotation
import app.fliphoto.stage.rememberLocalizedFormats
import app.fliphoto.stats.TrashInfoPage
import app.fliphoto.studio.YearbookStudioScreen
import app.fliphoto.timeline.GridBurstPort
import app.fliphoto.timeline.TimelineScreen
import java.time.YearMonth
import kotlinx.coroutines.launch

@Composable
internal fun RouteContent(route: Route, app: AppState) {
    when (route) {
        Route.Home -> HomeRoute(app)
        is Route.Book -> BookRoute(route, app)
        is Route.Wheel -> WheelRoute(route, app)
        Route.Timeline -> TimelineRoute(app)
        is Route.BookGrid -> BookGridRoute(route, app)
        Route.Settings -> SettingsRoute(app)
        is Route.Cleanup -> CleanupRoute(route, app)
        is Route.CleanupGroups -> CleanupGroupsRoute(route, app)
        is Route.CleanupGrid -> CleanupGridRoute(route, app)
        Route.CleanupBasket -> CleanupBasketRoute(app)
        Route.CleanupRecord -> CleanupRecordRoute(app)
        Route.TrashInfo -> TrashInfoPage { app.nav.pop() }
        is Route.Picker -> PickerRoute(route, app)
        Route.YearbookChoose -> YearbookChooser(app)
        is Route.Yearbook -> YearbookRoute(route, app)
    }
}

/** Waiting for data that a screen needs: the plain stage, nothing else. */
@Composable
private fun Waiting() = PaperBackdrop()

/** The data behind a screen went away (all its photos deleted elsewhere): back to home. */
@Composable
private fun Gone(app: AppState) {
    PaperBackdrop()
    LaunchedEffect(Unit) { app.nav.resetTo() }
}

// ---------------------------------------------------------------------- home

@Composable
private fun HomeRoute(app: AppState) {
    val shelf = app.shelf ?: return Waiting()
    if (shelf.isEmpty()) return EmptyCleanupHome(app)
    val flight = app.flight
    val nav = app.nav
    HomeWheelScreen(
        books = shelf,
        store = app.store,
        haptics = app.haptics,
        state = app.home,
        hiddenBookId = flight.hiddenBookId,
        departure = { if (nav.transit == null && nav.stack.size == 1) 0f else flight.departure() },
        onOpenBook = { book, _ -> nav.push(Route.Book(book.id)) },
        onPickCover = { book -> nav.push(Route.Picker(book.id)) },
        onOpenTimeline = { nav.push(Route.Timeline) },
        onOpenSettings = { nav.push(Route.Settings) },
        onOpenCleanup = { nav.push(Route.Cleanup()) },
    )
}

// ---------------------------------------------------------------------- book

@Composable
private fun BookRoute(route: Route.Book, app: AppState) {
    val shelf = app.shelf ?: return Waiting()
    val index = shelf.indexOfFirst { it.id == route.bookId }
    if (index < 0) return Gone(app)
    val book = shelf[index]
    val nav = app.nav
    // Held back for the first frames of the opening flight (see openBook).
    val opening = nav.transit
    if (opening != null && opening.over == route && !opening.overReady) return
    val state = rememberBookState(book.id, initialPage = route.initialPage.coerceIn(0, book.months.size))
    // Opening by flight: the page it will open to is known now, so it can be readied in flight.
    remember(state) {
        if (opening != null && opening.over == route && opening.opening && opening.motion == Motion.Flight) {
            state.openTarget = AppState.autoOpenPage(book)
        }
    }
    DisposableEffect(book.id, state) {
        app.bookStates[book.id] = state
        onDispose { if (app.bookStates[book.id] === state) app.bookStates.remove(book.id) }
    }
    // Spreads recorded ahead wait until the book has landed.
    LaunchedEffect(state) {
        snapshotFlow { app.flight.book != null }.collect { state.holdIdle = it }
    }
    // Shown without its opening flight (restored after the process was gone): fully open.
    LaunchedEffect(Unit) {
        val t = nav.transit
        if (t == null || t.over != route) app.flight.progress.snapTo(1f)
    }
    // The flight in from the wheel, and the burst into the month grid and back.
    val burstPort = remember(book.id) { app.bookBurstPort(book.id) }
    val entrance = remember(app, burstPort) {
        val flight = app.flight
        val burst = app.burst
        BookEntrance(
            bookLayer = {
                flight.applyBook(this)
                burst.applyShell(this, burstPort)
            },
            backdropAlpha = { flight.entrance.backdropAlpha() },
            chromeAlpha = { flight.entrance.chromeAlpha() * burst.shellAlpha(burstPort) },
        )
    }
    Box(
        Modifier
            .fillMaxSize()
            .traceMeasure("book screen")
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    app.onBookTouched()
                }
            },
    ) {
        BookScreen(
            book = book,
            bookIndexHint = index,
            store = app.store,
            haptics = app.haptics,
            sounds = app.sounds,
            state = state,
            onBack = { nav.pop() },
            onOpenDay = { month, day, _ ->
                nav.push(Route.Wheel(WheelScope(book.id, month.year, month.month, day)))
            },
            onOpenAllPhotos = { app.burstOpen(book, state.currentPage) },
            // A month of the book, or the whole book: the kinds of cleanup in it.
            onCleanMonth = { month ->
                nav.push(Route.Cleanup(CleanupScope.forBook(book.id, book.kind, book.year, month?.year, month?.month)))
            },
            entrance = entrance,
            burstPort = burstPort,
        )
    }
}

// ---------------------------------------------------------------------- photo wheel

/** What a wheel scope resolves to on the current shelf. */
internal data class WheelData(
    val items: List<Photo>,
    val startId: Long?,
    val title: String,
    val text: CurtainText,
    val groups: List<SimilarGroup>? = null,
)

private val SoftWhite = Color(0xB3FFFFFF)

internal fun wheelData(app: AppState, scope: WheelScope, formats: LocalizedFormats): WheelData? {
    val context = app.context
    val res = context.resources
    scope.cleanupScope?.takeUnless { it.isAll }?.let { return scopedWheelData(app, scope, it, formats) }
    val category = scope.category
    if (category != null) {
        val similar = app.similarCleanup
        val data = if (category == CleanupCategory.Similar) similar?.selection else app.cleanup?.selections?.get(category)
        data ?: return null
        val title = context.getString(category.title)
        val groups = when (category) {
            CleanupCategory.Similar -> similar?.groups
            CleanupCategory.All -> similar?.groups?.takeIf { app.similarSource === data.items }
            else -> null
        }
        val count = res.getQuantityString(R.plurals.cleanup_item_count, data.items.size, data.items.size)
        return WheelData(data.items, null, title, CurtainText(title, false, count, SoftWhite), groups)
    }
    if (scope.bookId == null && scope.year != null && scope.month != null && scope.month in 1..12) {
        val catalog = app.cleanup ?: return null
        val month = scope.month
        val items = catalog.months[YearMonth.of(scope.year, month)].orEmpty()
        val title = formats.monthYear(scope.year, month)
        return WheelData(items, null, title, CurtainText(formats.digits(scope.year), true, title, Stage.monthColor(month)))
    }
    if (scope.bookId == null) {
        val all = app.library.items
        val count = res.getQuantityString(R.plurals.cleanup_item_count, all.size, all.size)
        return WheelData(all, null, context.getString(R.string.cleanup_all), CurtainText(context.getString(R.string.all_photos), false, count, SoftWhite))
    }
    val book: BookCollection = app.book(scope.bookId) ?: return null
    // The shelf rebuilds in the background. Use live membership for books the user can edit.
    val members = app.bookMembers(book.id).orEmpty()
    fun currentMembers(photos: List<Photo>): List<Photo> = when (book.kind) {
        BookKind.FAVORITES, BookKind.CUSTOM -> photos.filter { it.id in members }
        else -> photos
    }
    if (scope.month != null) {
        val m = book.months.firstOrNull { it.month == scope.month && (scope.year == null || it.year == scope.year) }
            ?: return null
        val monthName = formats.month(m.month)
        // The wheel runs newest first: the day's first card is its newest photo.
        val start = scope.day?.let { d -> m.days[d]?.maxByOrNull { it.dateMillis }?.id }
        val line = if (scope.day != null) formats.monthDay(m.month, scope.day) else monthName
        return WheelData(
            items = currentMembers(m.photos),
            startId = start,
            title = monthName,
            text = CurtainText(formats.digits(m.year), true, line, Stage.monthColor(m.month)),
        )
    }
    val year = book.year
    return WheelData(
        items = currentMembers(book.photos),
        startId = null,
        title = book.title,
        text = if (year != null) {
            CurtainText(book.title, true, context.getString(R.string.all_year), SoftWhite)
        } else {
            CurtainText(book.title, false, res.getQuantityString(R.plurals.cleanup_item_count, book.photos.size, book.photos.size), SoftWhite)
        },
    )
}

/**
 * The one-by-one wheel of a month, a year or a book: its photos (picked ones stay off the wheel),
 * starting on the newest one not decided yet ([firstUnseen]) unless asked to start from the top.
 */
private fun scopedWheelData(app: AppState, wheel: WheelScope, scope: CleanupScope, formats: LocalizedFormats): WheelData? {
    val res = app.context.resources
    val members = scope.bookId?.let { app.bookMembers(it) ?: return null }
    val items = photosInScope(app.library.items, scope, members, { it.id }, { it.dateMillis })
    // Read once, not followed: the progress moves with every decision on the wheel.
    val start = if (wheel.fromStart) null else Snapshot.withoutReadObservation {
        firstUnseen(items, app.progress.ledger.seen(scope.progressKey), app.deleteQueue.pendingIds, { it.id }, { it.dateMillis })?.id
    }
    val year = scope.year
    val month = scope.month
    val book = scope.bookId?.let(app::book)
    return when {
        year != null && month != null -> WheelData(
            items, start, formats.month(month),
            CurtainText(formats.digits(year), true, formats.month(month), Stage.monthColor(month)),
        )
        year != null -> WheelData(
            items, start, formats.digits(year),
            CurtainText(formats.digits(year), true, app.context.getString(R.string.all_year), SoftWhite),
        )
        book != null -> WheelData(
            items, start, book.title,
            CurtainText(book.title, false, res.getQuantityString(R.plurals.cleanup_item_count, items.size, items.size), SoftWhite),
        )
        else -> null
    }
}

@Composable
private fun WheelRoute(route: Route.Wheel, app: AppState) {
    val nav = app.nav
    val curtain = app.curtain
    val items = app.library.items
    val shelf = app.shelf
    val catalog = app.cleanup
    val similar = app.similarCleanup
    val formats = rememberLocalizedFormats()
    val accessibleIds = app.library.accessibleIds
    val favorites = app.store.favoriteIds.toMap()
    val customBooks = app.store.customBooks.toList()
    val data = remember(route.scope, items, shelf, catalog, similar, formats, favorites, customBooks) {
        wheelData(app, route.scope, formats)?.let { data ->
            if (data.items === items) data else data.copy(items = data.items.filter { it.id in accessibleIds })
        }
    }
    val rotation = animateStageRotation(LocalStageOrientation.current)
    // Shown without its opening (restored after the process was gone): curtain up, wheel in.
    LaunchedEffect(Unit) {
        val t = nav.transit
        if (t == null || t.over != route) {
            curtain.cover.snapTo(1f)
            curtain.reveal.snapTo(1f)
            curtain.textAlpha.snapTo(0f)
            curtain.gateOpen = true
        }
    }
    Box(Modifier.fillMaxSize()) {
        CurtainLayer(curtain, rotation)
        if (curtain.gateOpen) {
            if (data == null) {
                if (shelf != null && route.scope.bookId != null) LaunchedEffect(Unit) { nav.pop() }
                return@Box
            }
            val request = remember(data.items, data.startId, data.title, data.groups) {
                PhotoWheelRequest(data.items, data.startId, data.title, data.groups)
            }
            val mode = route.scope.mode
            // Decisions on a cleanup wheel count toward its book's (or the library's) progress.
            val progressKey = if (mode.decides) route.scope.cleanupScope?.progressKey ?: LibraryProgressKey else null
            Box(Modifier.fillMaxSize().graphicsLayer { alpha = curtain.wheelAlpha() }) {
                PhotoWheelScreen(
                    request = request,
                    store = app.store,
                    haptics = app.haptics,
                    sounds = app.sounds,
                    deleteQueue = app.deleteQueue,
                    similar = app.similar,
                    // Viewing picks nothing, so leaving it never asks about picks.
                    onBack = { if (nav.top == route) if (mode.decides) app.backFromCleanup() else nav.pop() },
                    onReview = app::openReview,
                    accessibleIds = accessibleIds,
                    active = nav.top == route,
                    mode = mode,
                    onDecided = { photo -> progressKey?.let { app.progress.record(it, photo) } },
                    onUndone = { photo -> progressKey?.let { app.progress.forget(it, photo) } },
                    onDeleteNow = { photo -> app.deleteFromTimeline(photo) {} },
                )
            }
        }
    }
}

// ---------------------------------------------------------------------- timeline (+ detail)

@Composable
private fun TimelineRoute(app: AppState) {
    PhotoGrid(app, Route.Timeline, app.library.items, onBack = { app.nav.pop() })
}

/**
 * A book spread out as its month grid. A year book opens onto the whole library, any other book
 * shows only its own photos (the current members of a book the user edits).
 */
@Composable
private fun BookGridRoute(route: Route.BookGrid, app: AppState) {
    val shelf = app.shelf ?: return Waiting()
    val book = shelf.firstOrNull { it.id == route.bookId } ?: return Gone(app)
    val items = app.library.items
    // Read here so the grid follows changes to favourites and edited books.
    val favorites = app.store.favoriteIds.keys.toSet()
    val custom = app.store.customBooks.toList()
    val photos = remember(items, book, favorites, custom) {
        if (book.kind == BookKind.YEAR && book.year != null) {
            items
        } else {
            val members = app.bookMembers(book.id).orEmpty()
            items.filter { it.id in members }
        }
    }
    val port = remember(route) { app.gridBurstPort(route) }
    DisposableEffect(route) {
        onDispose {
            // Gone without its collapse (the stack was reset): nothing stays hidden or lifted.
            app.burst.detach(port)
            app.forgetGridBurstPort(route)
        }
    }
    PhotoGrid(
        app = app,
        route = route,
        photos = photos,
        onBack = { app.burstClose(route) },
        focus = route.year to route.month,
        burst = port,
        backIcon = Icons.Rounded.AutoStories,
        backLabel = stringResource(R.string.book_collapse_grid),
    )
}

/** The month grid with the photo detail rising over it. */
@Composable
private fun PhotoGrid(
    app: AppState,
    route: Route,
    photos: List<Photo>,
    onBack: () -> Unit,
    focus: Pair<Int, Int>? = null,
    burst: GridBurstPort? = null,
    backIcon: ImageVector = Icons.Rounded.ChevronLeft,
    backLabel: String = stringResource(R.string.cleanup_back),
) {
    var opened by remember { mutableStateOf<Photo?>(null) }
    val accessible = opened?.takeIf { it.id in app.library.accessibleIds }
    SideEffect {
        app.detailNight = accessible != null
        if (accessible == null && opened != null) opened = null
    }
    DisposableEffect(Unit) { onDispose { app.detailNight = false } }
    Box(Modifier.fillMaxSize()) {
        TimelineScreen(
            photos = photos,
            onBack = onBack,
            onOpenPhoto = { opened = it },
            store = app.store,
            focus = focus,
            burst = burst,
            backIcon = backIcon,
            backLabel = backLabel,
            keysActive = app.nav.top == route && accessible == null,
        )
        accessible?.let { photo ->
            DetailOverlay(
                photo = photo,
                app = app,
                onClosed = { opened = null },
            )
        }
    }
}

/** The detail rises from the bottom; it closes itself (drag down / back) with its own motion. */
@Composable
private fun DetailOverlay(photo: Photo, app: AppState, onClosed: () -> Unit) {
    val rise = remember(photo.id) { Animatable(0f) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(rise) { rise.animateTo(1f, spring(dampingRatio = 0.9f, stiffness = 300f)) }
    fun sink() {
        scope.launch {
            rise.animateTo(0f, spring(dampingRatio = 0.95f, stiffness = 360f))
            onClosed()
        }
    }
    Box(
        Modifier.fillMaxSize().graphicsLayer {
            val r = rise.value
            if (r > 0.002f && r < 0.998f) PerfTrace.moved("timeline-detail")
            translationY = (1f - r) * size.height
        },
    ) {
        PhotoDetailScreen(
            photo = photo,
            store = app.store,
            haptics = app.haptics,
            isMarkedForDelete = false,
            onDismiss = onClosed,
            // Only looking: no "留着", 删除 deletes this one photo through the system dialog.
            onKeep = null,
            onDelete = {
                app.deleteFromTimeline(photo, ::sink)
            },
        )
    }
}

// ---------------------------------------------------------------------- settings & co.

@Composable
private fun SettingsRoute(app: AppState) {
    val items = app.library.items
    val counts = remember(items) {
        val videos = items.count { it.isVideo }
        (items.size - videos) to videos
    }
    SettingsScreen(
        store = app.store,
        libraryCount = counts,
        onBack = { app.nav.pop() },
        onOpenYearbook = { app.nav.push(Route.YearbookChoose) },
        photos = items,
        onOpenCleanupRecord = { app.nav.push(Route.CleanupRecord) },
        onOpenTrashInfo = { app.nav.push(Route.TrashInfo) },
    )
}

@Composable
private fun PickerRoute(route: Route.Picker, app: AppState) {
    val shelf = app.shelf ?: return Waiting()
    val index = shelf.indexOfFirst { it.id == route.bookId }
    if (index < 0) return Gone(app)
    CoverPickerScreen(
        book = shelf[index],
        bookIndexHint = index,
        store = app.store,
        haptics = app.haptics,
        onDone = { app.nav.pop() },
    )
}

@Composable
private fun YearbookRoute(route: Route.Yearbook, app: AppState) {
    val shelf = app.shelf ?: return Waiting()
    val book = shelf.firstOrNull { it.id == route.bookId } ?: return Gone(app)
    YearbookStudioScreen(book = book, haptics = app.haptics, onBack = { app.nav.pop() })
}
