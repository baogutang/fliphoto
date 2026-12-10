package app.fliphoto.app

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.fliphoto.R
import app.fliphoto.cleanup.CleanupBasketPage
import app.fliphoto.cleanup.CleanupCatalog
import app.fliphoto.cleanup.CleanupCategory
import app.fliphoto.cleanup.CleanupGridPage
import app.fliphoto.cleanup.CleanupGroupsPage
import app.fliphoto.cleanup.CleanupPage
import app.fliphoto.cleanup.CleanupQuestion
import app.fliphoto.cleanup.CleanupSource
import app.fliphoto.cleanup.SuggestedGroup
import app.fliphoto.cleanup.SuggestionBatch
import app.fliphoto.cleanup.burstPhotoGroups
import app.fliphoto.cleanup.burstIds
import app.fliphoto.cleanup.BurstShot
import app.fliphoto.cleanup.gridSections
import app.fliphoto.cleanup.similarPhotoGroups
import app.fliphoto.cleanup.similarSelection
import app.fliphoto.cleanup.suggestGroups
import app.fliphoto.compare.GroupCompareScreen
import app.fliphoto.data.Photo
import app.fliphoto.detail.PhotoDetailScreen
import app.fliphoto.onboarding.EmptyLibraryScreen
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stats.CleanedItem
import app.fliphoto.stats.CleanupRecordPage
import app.fliphoto.stats.cleanedItemKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun PrepareCleanup(app: AppState, loaded: Boolean) {
    val items = app.library.items
    val stack = app.nav.stack
    val categories = stack.any {
        it == Route.Cleanup || it is Route.CleanupGroups || it is Route.CleanupGrid ||
            (it is Route.Wheel && it.scope.category != null)
    }
    val needed = categories || stack.any {
        it == Route.CleanupRecord || (it is Route.Wheel && it.scope.bookId == null && it.scope.month != null)
    }
    LaunchedEffect(loaded, items, needed) {
        if (loaded && app.cleanup?.selections?.get(CleanupCategory.All)?.items !== items) {
            app.cleanup = if (needed) withContext(Dispatchers.Default) { CleanupCatalog.scan(items) } else null
        }
    }
    LaunchedEffect(loaded, items, categories) {
        if (loaded && app.similarSource !== items) {
            if (!categories) {
                app.similarCleanup = null
                app.similarSource = null
                app.similarGroups = null
                app.burstGroups = null
            } else {
                val groups = app.similar.groupsFor(items)
                app.similarCleanup = withContext(Dispatchers.Default) { similarSelection(items, groups) }
                app.similarGroups = withContext(Dispatchers.Default) { similarPhotoGroups(items, groups) }
                // Each burst keeps its best shot by the same sharpness + resolution score.
                val members = withContext(Dispatchers.Default) {
                    val ids = burstIds(items.filterNot { it.isVideo }.map {
                        BurstShot(it.id, it.name, it.takenMillis, it.bucket.ifBlank { it.bucketName })
                    })
                    items.filter { it.id in ids }
                }
                val scores = app.similar.shotScores(members)
                app.burstGroups = withContext(Dispatchers.Default) { burstPhotoGroups(members, scores::get) }
                app.similarSource = items
            }
        }
    }
    // The keep suggestion follows favourites and covers.
    val favorites = app.store.favoriteIds.keys.toSet()
    val covers = app.store.chosenCoverIds()
    val similarGroups = app.similarGroups
    val burstGroups = app.burstGroups
    LaunchedEffect(similarGroups, burstGroups, favorites, covers) {
        app.groupedSimilar = similarGroups?.let { withContext(Dispatchers.Default) { suggestGroups(it, favorites, covers) } }
        app.groupedBursts = burstGroups?.let { withContext(Dispatchers.Default) { suggestGroups(it, favorites, covers) } }
    }
    // Picks of photos that left the library (deleted elsewhere, access withdrawn) are dropped.
    val accessible = app.library.accessibleIds
    LaunchedEffect(loaded, accessible) {
        if (loaded) app.deleteQueue.retainAccessible(accessible)
    }
}

@Composable
internal fun CleanupRoute(app: AppState) {
    val items = app.library.items
    val catalog = app.cleanup?.takeIf { it.selections[CleanupCategory.All]?.items === items }
    val ready = app.similarSource === items
    CleanupPage(
        catalog = catalog,
        similar = app.groupedSimilar.takeIf { ready },
        bursts = app.groupedBursts.takeIf { ready },
        queue = app.deleteQueue,
        store = app.store,
        active = app.nav.top == Route.Cleanup,
        onBack = { if (app.nav.top == Route.Cleanup) app.backFromCleanup() },
        onOpen = { category ->
            when (category) {
                CleanupCategory.All -> app.nav.push(Route.Wheel(WheelScope.All.copy(category = category)))
                CleanupCategory.Similar, CleanupCategory.Bursts -> app.nav.push(Route.CleanupGroups(category))
                else -> app.nav.push(Route.CleanupGrid(category))
            }
        },
        onReview = app::openReview,
    )
}

@Composable
internal fun CleanupGroupsRoute(route: Route.CleanupGroups, app: AppState) {
    val ready = app.similarSource === app.library.items
    val data = (if (route.category == CleanupCategory.Bursts) app.groupedBursts else app.groupedSimilar).takeIf { ready }
    var compared by remember { mutableStateOf<SuggestedGroup?>(null) }
    var preview by remember { mutableStateOf<Photo?>(null) }
    // What "select suggested" picked here; a photo the user decides by hand anywhere on this page
    // (tap, comparison, preview) leaves it.
    var batch by rememberSaveable(stateSaver = SuggestionBatchSaver) { mutableStateOf(SuggestionBatch()) }
    val touched: (Long) -> Unit = { batch = batch.touched(it) }
    val active = app.nav.top == route
    Box(Modifier.fillMaxSize()) {
        CleanupGroupsPage(
            category = route.category,
            data = data,
            queue = app.deleteQueue,
            store = app.store,
            active = active && compared == null && preview == null,
            onBack = { if (app.nav.top == route) app.backFromCleanup() },
            onReview = app::openReview,
            onCompare = { compared = it },
            onPreview = { preview = it },
            batch = batch,
            onBatch = { batch = it },
            onTouched = touched,
        )
        // A group that changed under the comparison (a photo deleted elsewhere or no longer
        // accessible, groups being worked out again) closes it, back to the group page.
        val accessible = app.library.accessibleIds
        val shown = compared?.let { c ->
            val ids = c.photos.map { it.id }
            data?.groups?.firstOrNull { it.group.bestId == c.group.bestId }
                ?.takeIf { g -> g.photos.map { it.id } == ids && ids.all { it in accessible } }
        }
        if (compared != null && shown == null) {
            LaunchedEffect(compared) { compared = null }
        }
        var last by remember { mutableStateOf<SuggestedGroup?>(null) }
        SideEffect { if (shown != null) last = shown }
        AnimatedVisibility(
            visible = shown != null,
            enter = slideInHorizontally(spring(0.9f, 300f)) { it },
            exit = slideOutHorizontally(spring(0.92f, 340f)) { it },
        ) {
            (shown ?: last)?.let { group ->
                val pending = app.deleteQueue.pendingIds
                val source = CleanupSource.of(route.category)
                GroupCompareScreen(
                    photos = group.photos,
                    bestId = group.group.bestId,
                    bestIsSharpest = group.group.bestIsSharpest,
                    title = stringResource(
                        if (route.category == CleanupCategory.Bursts) R.string.cleanup_compare_burst else R.string.cleanup_compare,
                    ),
                    isPending = { it in pending },
                    onToggle = { photo ->
                        touched(photo.id)
                        if (photo.id in app.deleteQueue.pendingIds) app.deleteQueue.unmark(photo.id)
                        else app.deleteQueue.mark(photo, source)
                    },
                    onBack = { compared = null },
                    active = shown != null && active,
                )
            }
        }
        NightWhile(app, active, shown != null || preview != null)
        CleanupPreview(app, preview, CleanupSource.of(route.category), onTouched = touched) { preview = null }
    }
}

@Composable
internal fun CleanupGridRoute(route: Route.CleanupGrid, app: AppState) {
    val items = app.library.items
    val catalog = app.cleanup?.takeIf { it.selections[CleanupCategory.All]?.items === items }
    val selection = catalog?.selections?.get(route.category)
    var sections by remember { mutableStateOf<app.fliphoto.cleanup.GridSections?>(null) }
    LaunchedEffect(selection) {
        sections = selection?.let { withContext(Dispatchers.Default) { gridSections(route.category, it.items) } }
    }
    var preview by remember { mutableStateOf<Photo?>(null) }
    val active = app.nav.top == route
    val favorites = app.store.favoriteIds.keys.toSet()
    Box(Modifier.fillMaxSize()) {
        CleanupGridPage(
            category = route.category,
            data = sections.takeIf { selection != null },
            favorites = favorites,
            queue = app.deleteQueue,
            store = app.store,
            active = active && preview == null,
            onBack = { if (app.nav.top == route) app.backFromCleanup() },
            onReview = app::openReview,
            onPreview = { preview = it },
        )
        NightWhile(app, active, preview != null)
        CleanupPreview(app, preview, CleanupSource.of(route.category)) { preview = null }
    }
}

@Composable
internal fun CleanupBasketRoute(app: AppState) {
    var preview by remember { mutableStateOf<Photo?>(null) }
    val committer = app.committer
    val active = app.nav.top == Route.CleanupBasket
    Box(Modifier.fillMaxSize()) {
        CleanupBasketPage(
            queue = app.deleteQueue,
            running = committer?.running == true,
            batchIndex = committer?.batchIndex ?: 0,
            batchTotal = committer?.batchTotal ?: 0,
            report = committer?.report,
            onBack = { if (app.nav.top == Route.CleanupBasket) app.backFromCleanup() },
            onCommit = app::commitPicks,
            onPreview = { preview = it },
        )
        NightWhile(app, active, preview != null)
        CleanupPreview(app, preview, null) { preview = null }
    }
}

/** Light status bar icons while a night page (comparison, preview) covers the paper page on top. */
@Composable
private fun NightWhile(app: AppState, active: Boolean, night: Boolean) {
    if (active) SideEffect { app.overlayNight = night }
    DisposableEffect(Unit) { onDispose { app.overlayNight = false } }
}

/**
 * The photo detail over a cleanup page (touch and hold on a photo). Its 留着 takes the photo out
 * of the picks, 待删 / 取消待删 puts it in or takes it out ([source]: where; null keeps the one it
 * had); nothing is deleted. [onTouched] hears of each such choice.
 */
@Composable
private fun CleanupPreview(
    app: AppState,
    photo: Photo?,
    source: CleanupSource?,
    onTouched: (Long) -> Unit = {},
    onClosed: () -> Unit,
) {
    val shown = photo?.takeIf { it.id in app.library.accessibleIds } ?: return
    val rise = remember(shown.id) { Animatable(0f) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(rise) { rise.animateTo(1f, spring(dampingRatio = 0.9f, stiffness = 300f)) }
    fun sink() {
        scope.launch {
            rise.animateTo(0f, spring(dampingRatio = 0.95f, stiffness = 360f))
            onClosed()
        }
    }
    val queue = app.deleteQueue
    Box(
        Modifier.fillMaxSize().graphicsLayer {
            translationY = (1f - rise.value) * size.height
        },
    ) {
        PhotoDetailScreen(
            photo = shown,
            store = app.store,
            haptics = app.haptics,
            isMarkedForDelete = shown.id in queue.pendingIds,
            onDismiss = onClosed,
            onKeep = {
                onTouched(shown.id)
                queue.unmark(shown.id)
                sink()
            },
            onDelete = {
                onTouched(shown.id)
                if (shown.id in queue.pendingIds) queue.unmark(shown.id)
                else queue.mark(shown, source ?: queue.sourceOf(shown.id))
                sink()
            },
            pickWording = true,
        )
    }
}

/** "还有 N 项待删": review them, or discard the picks and leave. A tap beside it stays. */
@Composable
internal fun LeaveCleanupQuestion(app: AppState) {
    val leave = app.leaveQuestion ?: return
    val count = app.deleteQueue.pending.size
    if (count == 0) {
        LaunchedEffect(Unit) {
            app.leaveQuestion = null
            leave()
        }
        return
    }
    CleanupQuestion(
        title = pluralStringResource(R.plurals.cleanup_leave_title, count, count),
        message = stringResource(R.string.cleanup_leave_message),
        primary = stringResource(R.string.cleanup_leave_review),
        onPrimary = app::openReview,
        secondary = stringResource(R.string.cleanup_leave_discard),
        onSecondary = {
            app.leaveQuestion = null
            app.deleteQueue.clear()
            leave()
        },
        onDismiss = { app.leaveQuestion = null },
    )
}

@Composable
internal fun CleanupRecordRoute(app: AppState) {
    val items = app.library.items
    val catalog = app.cleanup?.takeIf { it.selections[CleanupCategory.All]?.items === items }
    val activeByMonth = catalog?.months.orEmpty()
    val remaining = remember(catalog) { activeByMonth.mapValues { it.value.size } }
    val history = app.store.cleanupHistory
    val recorded = app.store.cleanupRecordedKeys
    val restoredByMonth = remember(catalog, history, recorded) {
        if (recorded.isEmpty()) emptyMap() else history.keys.associateWith { month ->
            activeByMonth[month].orEmpty().count { photo ->
                cleanedItemKey(CleanedItem(photo.id, photo.dateMillis, photo.sizeBytes)) in recorded
            }
        }
    }
    CleanupRecordPage(
        app.store.totalBytesCleaned,
        history,
        remaining,
        onBack = { app.nav.pop() },
        restoredByMonth = restoredByMonth,
    ) {
        app.nav.push(Route.Wheel(WheelScope(null, it.year, it.monthValue, null)))
    }
}


@Composable
internal fun EmptyCleanupHome(app: AppState) {
    Box(Modifier.fillMaxSize()) {
        EmptyLibraryScreen()
        StageIconButton(
            Icons.Rounded.Settings, stringResource(R.string.cleanup_settings),
            onClick = { app.nav.push(Route.Settings) },
            modifier = Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 10.dp, end = 14.dp),
        )
        StagePill(
            stringResource(R.string.cleanup_title),
            onClick = { app.nav.push(Route.Cleanup) },
            modifier = Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 18.dp),
        )
    }
}

private val SuggestionBatchSaver = Saver<SuggestionBatch, LongArray>(
    save = { it.encode() },
    restore = { SuggestionBatch.decode(it) },
)
