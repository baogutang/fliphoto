package app.fliphoto.lab

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import app.fliphoto.R
import app.fliphoto.cleanup.CleanupCatalog
import app.fliphoto.cleanup.CleanupCategory
import app.fliphoto.cleanup.CleanupPage
import app.fliphoto.cleanup.SimilarSelection
import app.fliphoto.cleanup.similarPhotoGroups
import app.fliphoto.cleanup.similarSelection
import app.fliphoto.cleanup.suggestGroups
import app.fliphoto.compare.Comparison
import app.fliphoto.compare.PhotoCompareScreen
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.rememberSimilarIndex
import app.fliphoto.photowheel.PhotoWheelRequest
import app.fliphoto.photowheel.PhotoWheelScreen
import app.fliphoto.stats.CleanedMonth
import app.fliphoto.stats.CleanupRecordPage
import app.fliphoto.stats.TrashInfoPage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The cleanup screens use an in-memory queue in the Lab. */
@Composable
internal fun LabCleanup(env: LabEnv, page: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val similar = rememberSimilarIndex(context)
    val queue = remember { DeleteQueue() }

    if (page == "trashInfo") {
        TrashInfoPage(onBack)
        return
    }
    if (page == "widgetMemories") {
        LabWidgets(env)
        return
    }
    if (page == "compare") {
        val stills = remember(env.photos) { env.photos.filterNot { it.isVideo }.take(2) }
        if (stills.size == 2) {
            PhotoCompareScreen(
                Comparison(stills[0], stills[1], mapOf(stills[0].id to 1f, stills[1].id to 2f)),
                onBack = onBack,
                pendingId = queue.pending.lastOrNull()?.id,
                onMark = { remove, keep ->
                    queue.unmark(keep.id)
                    queue.mark(remove)
                },
                onUndo = queue::unmark,
            )
        } else {
            LabPlaceholder(stringResource(R.string.cleanup_empty_similar))
        }
        return
    }

    var catalog by remember { mutableStateOf<CleanupCatalog?>(null) }
    var selection by remember { mutableStateOf<SimilarSelection?>(null) }
    var wheel by remember { mutableStateOf<PhotoWheelRequest?>(null) }
    LaunchedEffect(env.photos, page) {
        catalog = withContext(Dispatchers.Default) { CleanupCatalog.scan(env.photos) }
        if (page == "cleanup") {
            val groups = similar.groupsFor(env.photos)
            selection = withContext(Dispatchers.Default) { similarSelection(env.photos, groups) }
        }
    }

    val request = wheel
    if (request != null) {
        PhotoWheelScreen(request, env.store, env.haptics, env.sounds, queue, similar,
            onBack = { wheel = null }, onReview = {})
    } else if (page == "cleanupRecord") {
        val months = catalog?.months.orEmpty()
        val remaining = remember(months) { months.mapValues { it.value.size } }
        val history = remember(remaining, env.args) {
            if (env.args["empty"] == "1") emptyMap() else {
                remaining.keys.sortedDescending().take(18).mapIndexed { index, month ->
                    month to CleanedMonth((index + 1L) * 5L, (index + 1L) * 5_000_000L)
                }.toMap()
            }
        }
        CleanupRecordPage(history.values.sumOf { it.bytes }, history, remaining, onBack) { month ->
            wheel = PhotoWheelRequest(months[month].orEmpty(), null,
                app.fliphoto.stage.LocalizedFormats(context).monthYear(month.year, month.monthValue))
        }
    } else {
        val grouped = remember(selection) {
            selection?.let { suggestGroups(similarPhotoGroups(env.photos, it.groups), emptySet(), emptySet()) }
        }
        CleanupPage(catalog, grouped, null, queue, env.store, active = true, onBack, onOpen = { category ->
            val data = if (category == CleanupCategory.Similar) selection?.selection else catalog?.selections?.get(category)
            if (data != null) {
                val groups = selection?.groups?.takeIf { category == CleanupCategory.Similar || category == CleanupCategory.All }
                wheel = PhotoWheelRequest(data.items, null, context.getString(category.title), groups)
            }
        }, onReview = {})
    }
}
