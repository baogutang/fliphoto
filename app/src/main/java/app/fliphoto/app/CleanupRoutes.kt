package app.fliphoto.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.fliphoto.R
import app.fliphoto.cleanup.CleanupCatalog
import app.fliphoto.cleanup.CleanupCategory
import app.fliphoto.cleanup.CleanupPage
import app.fliphoto.cleanup.similarSelection
import app.fliphoto.onboarding.EmptyLibraryScreen
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stats.CleanedItem
import app.fliphoto.stats.CleanupRecordPage
import app.fliphoto.stats.cleanedItemKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun PrepareCleanup(app: AppState, loaded: Boolean) {
    val items = app.library.items
    val stack = app.nav.stack
    val categories = stack.any {
        it == Route.Cleanup || (it is Route.Wheel && it.scope.category != null)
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
            } else {
                val groups = app.similar.groupsFor(items)
                app.similarCleanup = withContext(Dispatchers.Default) { similarSelection(items, groups) }
                app.similarSource = items
            }
        }
    }
}

@Composable
internal fun CleanupRoute(app: AppState) {
    val items = app.library.items
    val catalog = app.cleanup?.takeIf { it.selections[CleanupCategory.All]?.items === items }
    val similar = app.similarCleanup?.takeIf { app.similarSource === items }
    CleanupPage(catalog, similar, onBack = { app.nav.pop() }) {
        app.nav.push(Route.Wheel(WheelScope.All.copy(category = it)))
    }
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
