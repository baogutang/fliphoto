package app.fliphoto.cleanup

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.media.DeleteQueue
import app.fliphoto.stage.LocalizedFormats
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats

private const val GroupColumns = 4

/**
 * Page A: similar photos or bursts, one block per group with all its photos on screen.
 *
 * Every group shows what the keep rule suggests (corner badges) but nothing is picked on entry:
 * the top button picks the suggestion of the whole page (then undoes it), a tap on a photo picks
 * or unpicks just that one. A group with nothing left to keep turns its header red.
 */
@Composable
internal fun CleanupGroupsPage(
    category: CleanupCategory,
    data: GroupedCleanup?,
    queue: DeleteQueue,
    store: AtelierStore,
    active: Boolean,
    onBack: () -> Unit,
    onReview: () -> Unit,
    onCompare: (SuggestedGroup) -> Unit,
    onPreview: (Photo) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    val source = CleanupSource.of(category)
    val pending = queue.pendingIds
    val pageIds = remember(data) { data?.groups.orEmpty().flatMapTo(HashSet()) { g -> g.photos.map { it.id } } }
    val anyPicked = remember(pending, pageIds) { pending.any { it in pageIds } }
    // The suggestion counts as taken after the button, while anything here is picked, or when all of it is picked.
    var pressed by rememberSaveable(category) { mutableStateOf(false) }
    val suggested = data?.suggested.orEmpty()
    val open = remember(suggested, pending) { suggested.filter { it.id !in pending } }
    val openBytes = remember(open) { basketTotals(open.map { it.sizeBytes }).bytes }
    val adopted = (pressed && anyPicked) || (suggested.isNotEmpty() && open.isEmpty())
    CleanupPaperPage(
        title = stringResource(category.title),
        onBack = onBack,
        overlay = {
            ReviewBar(
                queue, store, active, onReview,
                Modifier.align(Alignment.BottomCenter).padding(bottom = 18.dp, start = 16.dp, end = 16.dp),
            )
        },
    ) {
        if (data == null) {
            PageHint(stringResource(R.string.cleanup_scanning))
            return@CleanupPaperPage
        }
        if (data.groups.isEmpty()) {
            PageHint(stringResource(category.empty))
            return@CleanupPaperPage
        }
        PageHint(stringResource(R.string.cleanup_groups_tip))
        val showUndo = adopted || (open.isEmpty() && anyPicked)
        Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 6.dp), contentAlignment = Alignment.CenterStart) {
            if (showUndo) {
                StagePill(
                    stringResource(R.string.cleanup_unselect_page),
                    onClick = {
                        queue.unmarkAll(pageIds)
                        pressed = false
                    },
                    minWidth = FullWidth,
                )
            } else {
                StagePill(
                    pluralStringResource(R.plurals.cleanup_select_suggested, open.size, open.size, formats.size(openBytes)),
                    onClick = {
                        if (open.isNotEmpty()) {
                            queue.markAll(open, source)
                            pressed = true
                        }
                    },
                    modifier = Modifier.alpha(if (open.isEmpty()) 0.45f else 1f),
                    fill = Stage.Keep,
                    ink = Color.White,
                    minWidth = FullWidth,
                )
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            val gap = 4.dp
            val density = LocalDensity.current
            val cellPx = remember(maxWidth, density) {
                with(density) { ((maxWidth - gap * (GroupColumns - 1)) / GroupColumns).roundToPx() }.coerceIn(96, 680)
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 120.dp)) {
                items(data.groups, key = { it.group.bestId }, contentType = { 0 }) { group ->
                    GroupBlock(
                        category, group, pending, adopted, formats, cellPx, gap,
                        onToggle = { photo -> if (photo.id in queue.pendingIds) queue.unmark(photo.id) else queue.mark(photo, source) },
                        onCompare = { onCompare(group) },
                        onPreview = onPreview,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GroupBlock(
    category: CleanupCategory,
    group: SuggestedGroup,
    pending: Set<Long>,
    adopted: Boolean,
    formats: LocalizedFormats,
    cellPx: Int,
    gap: androidx.compose.ui.unit.Dp,
    onToggle: (Photo) -> Unit,
    onCompare: () -> Unit,
    onPreview: (Photo) -> Unit,
) {
    val photos = group.photos
    val deleted = photos.count { it.id in pending }
    val kept = photos.size - deleted
    val head = pluralStringResource(
        if (category == CleanupCategory.Bursts) R.plurals.cleanup_group_head_burst else R.plurals.cleanup_group_head_similar,
        photos.size, photos.size,
    )
    val split = stringResource(R.string.cleanup_group_split, formats.count(kept), formats.count(deleted))
    val noneKept = kept == 0
    Column(Modifier.fillMaxWidth().padding(bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(start = 4.dp)) {
                Text("$head · $split", style = Stage.title(17.sp, if (noneKept) Stage.Delete else Stage.Paper.ink))
                if (noneKept) Text(stringResource(R.string.cleanup_group_none_kept), style = Stage.body(13.sp, Stage.Delete))
            }
            StagePill(stringResource(R.string.cleanup_compare_zoom), onCompare, height = 36.dp)
        }
        for (row in photos.chunked(GroupColumns)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                for (photo in row) {
                    val isPending = photo.id in pending
                    val reason = group.suggestion.keep[photo.id]
                    val badge = when {
                        isPending -> ThumbBadge.Pending
                        reason != null -> ThumbBadge.Keep(reason)
                        !adopted -> ThumbBadge.Suggested
                        else -> null
                    }
                    val label = photoLabel(photo, formats, badge)
                    PickThumb(
                        photo, cellPx, isPending,
                        modifier = Modifier.weight(1f).aspectRatio(1f)
                            .semantics(mergeDescendants = true) {
                                contentDescription = label
                                selected = isPending
                            }
                            .combinedClickable(
                                interactionSource = null,
                                indication = null,
                                role = Role.Checkbox,
                                onLongClickLabel = null,
                                onLongClick = { onPreview(photo) },
                                onClick = { onToggle(photo) },
                            ),
                        badge = badge,
                    )
                }
                repeat(GroupColumns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
internal fun photoLabel(photo: Photo, formats: LocalizedFormats, badge: ThumbBadge?): String {
    val date = formats.date(photo.dateMillis)
    val state = when (badge) {
        is ThumbBadge.Keep -> stringResource(badge.reason.badge)
        ThumbBadge.Pending -> stringResource(R.string.cleanup_badge_pending)
        ThumbBadge.Suggested -> stringResource(R.string.cleanup_badge_suggested)
        null -> null
    }
    return listOfNotNull(date, formats.size(photo.sizeBytes), state).joinToString(" · ")
}
