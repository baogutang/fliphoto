package app.fliphoto.cleanup

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.media.CommitReport
import app.fliphoto.media.DeleteQueue
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats

private const val BasketColumns = 4

/**
 * Page C, the only place that sends anything to the system: every pending item, by where it was
 * picked. A tap takes a photo out (it stays on the page, dimmed out of the picks, until the page
 * is left, so a second tap puts it back). The main button moves the picks to Recently Deleted in
 * batches; "clear all" asks first.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun CleanupBasketPage(
    queue: DeleteQueue,
    running: Boolean,
    batchIndex: Int,
    batchTotal: Int,
    report: CommitReport?,
    onBack: () -> Unit,
    onCommit: () -> Unit,
    onPreview: (Photo) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    val pending = queue.pendingIds
    // What the page lists: everything pending on entry plus anything picked since; items moved to
    // Recently Deleted (or gone from the library) leave it.
    val entered = remember { queue.pending }
    val settled = queue.settledIds
    val listed = remember(entered, queue.pending, settled) {
        val seen = HashSet<Long>()
        (entered + queue.pending).filter { it.id !in settled && seen.add(it.id) }
    }
    // A photo taken out and put back keeps the section it was picked in.
    val sourceById = remember { HashMap<Long, CleanupSource>() }
    for (p in queue.pending) sourceById.getOrPut(p.id) { queue.sourceOf(p.id) }
    val sections = remember(listed) { basketSections(listed) { sourceById[it.id] ?: CleanupSource.OneByOne } }
    var asking by remember { mutableStateOf(false) }
    val count = queue.pending.size
    val bytes = queue.pendingBytes

    Box(Modifier.fillMaxSize()) {
        CleanupPaperPage(stringResource(R.string.cleanup_review_title), onBack) {
            Text(
                stringResource(R.string.cleanup_review_explain),
                style = Stage.body(14.sp, Stage.Paper.ink),
                modifier = Modifier.fillMaxWidth()
                    .background(Stage.Paper.chromeFill, RoundedCornerShape(16.dp))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            )
            if (listed.isEmpty()) {
                Column(Modifier.fillMaxWidth().weight(1f).padding(top = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    ReportText(report, formats)
                    Text(stringResource(R.string.cleanup_review_empty), style = Stage.title(20.sp, Stage.Paper.ink), modifier = Modifier.padding(top = 18.dp))
                    Text(stringResource(R.string.cleanup_review_empty_hint), style = Stage.body(14.sp, Stage.Paper.inkSoft))
                }
                return@CleanupPaperPage
            }
            PageHint(stringResource(R.string.cleanup_review_tap_hint), Modifier.padding(top = 10.dp))
            BoxWithConstraints(Modifier.fillMaxWidth().weight(1f).padding(top = 6.dp)) {
                val gap = 4.dp
                val density = LocalDensity.current
                val cellPx = remember(maxWidth, density) {
                    with(density) { ((maxWidth - gap * (BasketColumns - 1)) / BasketColumns).roundToPx() }.coerceIn(96, 680)
                }
                LazyVerticalGrid(
                    columns = GridCells.Fixed(BasketColumns),
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(gap),
                    verticalArrangement = Arrangement.spacedBy(gap),
                ) {
                    for ((source, photos) in sections) {
                        item(key = "s${source.name}", span = { GridItemSpan(maxLineSpan) }, contentType = 1) {
                            val inSection = photos.count { it.id in pending }
                            Text(
                                stringResource(source.label) + " · " +
                                    pluralStringResource(R.plurals.cleanup_item_count, inSection, inSection),
                                style = Stage.title(17.sp, Stage.Paper.ink),
                                modifier = Modifier.padding(start = 4.dp, top = 14.dp, bottom = 4.dp),
                            )
                        }
                        items(photos, key = { it.id }, contentType = { 0 }) { photo ->
                            val isPending = photo.id in pending
                            val label = listOfNotNull(
                                formats.date(photo.dateMillis), formats.size(photo.sizeBytes),
                                stringResource(if (isPending) R.string.cleanup_badge_pending else R.string.cleanup_review_taken_out),
                            ).joinToString(" · ")
                            Box(
                                Modifier.aspectRatio(1f)
                                    .alpha(if (isPending) 1f else 0.5f)
                                    .semantics(mergeDescendants = true) {
                                        contentDescription = label
                                        selected = isPending
                                    }
                                    .combinedClickable(
                                        interactionSource = null,
                                        indication = null,
                                        enabled = !running,
                                        role = Role.Checkbox,
                                        onLongClick = { onPreview(photo) },
                                        onClick = {
                                            if (photo.id in queue.pendingIds) queue.unmark(photo.id)
                                            else queue.mark(photo, sourceById[photo.id] ?: CleanupSource.OneByOne)
                                        },
                                    ),
                            ) {
                                PickThumb(
                                    photo, cellPx, isPending, Modifier.fillMaxSize(),
                                    caption = if (isPending) null else stringResource(R.string.cleanup_review_taken_out),
                                    dimPicked = false,
                                )
                            }
                        }
                    }
                }
            }
            Column(
                Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                when {
                    running -> Text(
                        if (batchTotal > 1) stringResource(R.string.cleanup_review_batch, batchIndex.coerceAtLeast(1), batchTotal)
                        else stringResource(R.string.cleanup_review_waiting),
                        style = Stage.body(14.sp, Stage.Paper.ink),
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                    report != null -> ReportText(report, formats)
                }
                if (count == 0) {
                    // Everything here was moved or taken out: nothing left to confirm.
                    Text(stringResource(R.string.cleanup_review_empty), style = Stage.title(17.sp, Stage.Paper.ink))
                    Text(stringResource(R.string.cleanup_review_empty_hint), style = Stage.body(14.sp, Stage.Paper.inkSoft))
                    return@Column
                }
                StagePill(
                    pluralStringResource(R.plurals.cleanup_review_move, count, count, formats.size(bytes)),
                    onClick = { if (count > 0 && !running) onCommit() },
                    modifier = Modifier.fillMaxWidth().alpha(if (count > 0 && !running) 1f else 0.45f),
                    icon = Icons.Outlined.Delete,
                    fill = Stage.Delete,
                    ink = Color.White,
                    height = 52.dp,
                    minWidth = FullWidth,
                )
                Text(
                    stringResource(R.string.cleanup_review_clear),
                    style = Stage.title(15.sp, Stage.Paper.ink),
                    modifier = Modifier
                        .alpha(if (count > 0 && !running) 1f else 0.45f)
                        .clickable(interactionSource = null, indication = null, role = Role.Button) {
                            if (count > 0 && !running) asking = true
                        }
                        .heightIn(min = 48.dp)
                        .wrapContentHeight()
                        .padding(horizontal = 16.dp),
                )
            }
        }
        if (asking) {
            CleanupQuestion(
                title = pluralStringResource(R.plurals.cleanup_review_clear_title, count, count),
                message = stringResource(R.string.cleanup_review_clear_message),
                primary = stringResource(R.string.cleanup_review_clear_confirm),
                onPrimary = {
                    queue.clear()
                    asking = false
                },
                secondary = stringResource(R.string.cleanup_cancel),
                onSecondary = { asking = false },
                onDismiss = { asking = false },
            )
        }
    }
}

/** What the last commit did: moved and freed, and what is still pending. */
@Composable
private fun ReportText(report: CommitReport?, formats: app.fliphoto.stage.LocalizedFormats) {
    report ?: return
    val lines = buildList {
        if (report.moved > 0) add(pluralStringResource(R.plurals.cleanup_review_done, report.moved, report.moved, formats.size(report.movedBytes)))
        if (report.left > 0) add(pluralStringResource(R.plurals.cleanup_review_left, report.left, report.left))
    }
    if (lines.isEmpty()) return
    Text(
        lines.joinToString("\n"),
        style = Stage.body(14.sp, Stage.Paper.ink),
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }.padding(horizontal = 4.dp),
    )
}
