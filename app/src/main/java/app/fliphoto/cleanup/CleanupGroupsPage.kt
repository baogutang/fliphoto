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
import androidx.compose.runtime.remember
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


/**
 * Page A: similar photos or bursts, one block per group with all its photos on screen.
 *
 * Every group shows what the keep rule suggests (corner badges) but nothing is picked on entry:
 * the top button picks the suggestion of the whole page, and undoing it takes back only what it
 * picked ([batch]); a tap on a photo picks or unpicks just that one, and that choice is the
 * user's from then on ([onTouched]). A group with nothing left to keep turns its header red.
 */
@Composable
internal fun CleanupGroupsPage(
    category: CleanupCategory,
    data: GroupedCleanup?,
    title: String = stringResource(category.title),
    queue: DeleteQueue,
    store: AtelierStore,
    active: Boolean,
    onBack: () -> Unit,
    onReview: () -> Unit,
    onCompare: (SuggestedGroup) -> Unit,
    onPreview: (Photo) -> Unit,
    batch: SuggestionBatch,
    onBatch: (SuggestionBatch) -> Unit,
    onTouched: (Long) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    val source = CleanupSource.of(category)
    val pending = queue.pendingIds
    val suggested = data?.suggested.orEmpty()
    val open = remember(suggested, pending) { suggested.filter { it.id !in pending } }
    // What the button would pick now: checked against the favourites and covers of this moment,
    // since the suggestion is worked out in the background and can lag a fresh favourite.
    val favorites = store.favoriteIds.keys.toSet()
    val covers = store.chosenCoverIds()
    val picksNow = remember(data, pending, favorites, covers) { suggestedPicks(data, pending, favorites, covers) }
    val picksBytes = remember(picksNow) { basketTotals(picksNow.map { it.sizeBytes }).bytes }
    val undoable = remember(batch, pending) { batch.undoable(pending) }
    // The suggestion counts as taken while the button's picks stand, or once all of it is picked.
    val adopted = undoable || (suggested.isNotEmpty() && open.isEmpty())
    CleanupPaperPage(
        title = title,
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
        Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 6.dp), contentAlignment = Alignment.CenterStart) {
            if (undoable) {
                StagePill(
                    stringResource(R.string.cleanup_unselect_page),
                    onClick = {
                        queue.unmarkAll(batch.undo(queue.pendingIds).toHashSet())
                        onBatch(SuggestionBatch())
                    },
                    minWidth = FullWidth,
                )
            } else if (picksNow.isEmpty()) {
                StagePill(
                    stringResource(R.string.cleanup_suggested_all_picked), {},
                    modifier = Modifier.alpha(0.45f),
                    minWidth = FullWidth,
                )
            } else {
                StagePill(
                    pluralStringResource(R.plurals.cleanup_select_suggested, picksNow.size, picksNow.size, formats.size(picksBytes)),
                    onClick = {
                        // Read again at the tap: nothing a favourite or a cover right now is picked.
                        val fresh = suggestedPicks(data, queue.pendingIds, store.favoriteIds.keys.toSet(), store.chosenCoverIds())
                        val (next, picks) = batch.adopt(fresh.map { it.id }, queue.pendingIds)
                        val picked = picks.toHashSet()
                        queue.markAll(fresh.filter { it.id in picked }, source)
                        onBatch(next)
                    },
                    fill = Stage.Keep,
                    ink = Color.White,
                    minWidth = FullWidth,
                )
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            val gap = 4.dp
            val density = LocalDensity.current
            // Three a row on a phone held upright; wider screens add columns, not bigger photos.
            val columns = groupColumns(maxWidth.value, gap.value)
            val cell = (maxWidth - gap * (columns - 1)) / columns
            val cellPx = remember(cell, density) { with(density) { cell.roundToPx() }.coerceIn(96, 680) }
            val scale = thumbScale(cell.value)
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 120.dp)) {
                items(data.groups, key = { it.group.bestId }, contentType = { 0 }) { group ->
                    GroupBlock(
                        category, group, pending, adopted, formats, cellPx, gap, columns, scale,
                        onToggle = { photo ->
                            onTouched(photo.id)
                            if (photo.id in queue.pendingIds) queue.unmark(photo.id) else queue.mark(photo, source)
                        },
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
    columns: Int,
    scale: Float,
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
        for (row in photos.chunked(columns)) {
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
                        scale = scale,
                    )
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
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

/** Everything "select suggested" would pick on the page now ([pickSuggested] per group), in page order. */
private fun suggestedPicks(data: GroupedCleanup?, pending: Set<Long>, favorites: Set<Long>, covers: Set<Long>): List<Photo> {
    if (data == null) return emptyList()
    val out = ArrayList<Photo>()
    for (g in data.groups) {
        val ids = pickSuggested(
            g.photos.map { it.id }, g.suggestion.delete, pending, favorites, covers,
            preference = g.group.sharpness::get,
        ).toHashSet()
        if (ids.isNotEmpty()) g.photos.filterTo(out) { it.id in ids }
    }
    return out
}
