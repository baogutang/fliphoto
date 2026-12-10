package app.fliphoto.cleanup

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.media.DeleteQueue
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import androidx.compose.runtime.withFrameNanos

/**
 * Page B: screenshots (by month), long videos and large files (largest first) as a grid where
 * nothing is picked on entry. A tap picks or unpicks; touch and hold shows the photo; hold, then
 * drag, picks (or unpicks) everything between. Screenshots also offer "older than 30 days" (within
 * one month [scope]: the whole month) and a whole month at a time; neither picks favourites.
 */
@Composable
internal fun CleanupGridPage(
    category: CleanupCategory,
    data: GridSections?,
    scope: CleanupScope = CleanupScope.All,
    title: String = stringResource(category.title),
    favorites: Set<Long>,
    queue: DeleteQueue,
    store: AtelierStore,
    active: Boolean,
    onBack: () -> Unit,
    onReview: () -> Unit,
    onPreview: (Photo) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    val source = CleanupSource.of(category)
    val screenshots = category == CleanupCategory.Screenshots
    val pending = queue.pendingIds
    val now = remember { System.currentTimeMillis() }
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
        if (data.photos.isEmpty()) {
            PageHint(stringResource(category.empty))
            return@CleanupPaperPage
        }
        val tip = stringResource(R.string.cleanup_grid_tip)
        PageHint(if (screenshots) tip else stringResource(R.string.cleanup_grid_largest_first, tip))
        if (screenshots) {
            // Within one month: the whole month; elsewhere: older than 30 days.
            val month = scope.isMonth
            val old = remember(data, favorites, scope) {
                screenshotQuickPicks(data.photos, scope, now, favorites, { it.id }, { it.dateMillis })
            }
            val allPicked = old.isNotEmpty() && old.all { it.id in pending }
            Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp)) {
                when {
                    old.isEmpty() -> StagePill(
                        stringResource(if (month) R.string.cleanup_no_month_screenshots else R.string.cleanup_no_old_screenshots), {},
                        Modifier.alpha(0.45f), minWidth = FullWidth,
                    )
                    allPicked -> StagePill(
                        stringResource(if (month) R.string.cleanup_unselect_month_screenshots else R.string.cleanup_unselect_old_screenshots),
                        { queue.unmarkAll(old.mapTo(HashSet()) { it.id }) },
                        minWidth = FullWidth,
                    )
                    else -> StagePill(
                        if (month) stringResource(R.string.cleanup_select_month_screenshots)
                        else pluralStringResource(R.plurals.cleanup_select_old_screenshots, old.size, old.size),
                        { queue.markAll(old, source) },
                        fill = Stage.Keep, ink = Color.White, minWidth = FullWidth,
                    )
                }
            }
        }
        val columns = if (screenshots) 4 else 3
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f).padding(top = 8.dp)) {
            val gap = 4.dp
            val density = LocalDensity.current
            val cellPx = remember(maxWidth, density, columns) {
                with(density) { ((maxWidth - gap * (columns - 1)) / columns).roundToPx() }.coerceIn(96, 680)
            }
            val state = rememberLazyGridState()
            val indexById = remember(data) { HashMap<Long, Int>(data.photos.size * 2).also { m -> data.photos.forEachIndexed { i, p -> m[p.id] = i } } }
            val scope = rememberCoroutineScope()
            val haptic = LocalHapticFeedback.current
            val toggle: (Photo) -> Unit = { photo ->
                if (photo.id in queue.pendingIds) queue.unmark(photo.id) else queue.mark(photo, source)
            }
            val currentPreview = rememberUpdatedState(onPreview)
            val currentFavorites = rememberUpdatedState(favorites)
            LazyVerticalGrid(
                columns = GridCells.Fixed(columns),
                state = state,
                modifier = Modifier.fillMaxSize().dragPick(
                    state, scope, data.photos, indexById,
                    isPicked = { it in queue.pendingIds },
                    skip = { it in currentFavorites.value },
                    onTap = toggle,
                    onLongPress = { haptic.performHapticFeedback(HapticFeedbackType.LongPress) },
                    onPreview = { currentPreview.value(it) },
                    apply = { pick, unpick ->
                        if (pick.isNotEmpty()) queue.markAll(pick, source)
                        if (unpick.isNotEmpty()) queue.unmarkAll(unpick.mapTo(HashSet()) { it.id })
                    },
                ),
                contentPadding = PaddingValues(bottom = 120.dp),
                horizontalArrangement = Arrangement.spacedBy(gap),
                verticalArrangement = Arrangement.spacedBy(gap),
            ) {
                for (section in data.sections) {
                    val month = section.month
                    if (month != null) {
                        item(key = "m$month", span = { GridItemSpan(maxLineSpan) }, contentType = 1) {
                            val pickable = section.photos.filter { it.id !in favorites }
                            val monthPicked = pickable.isNotEmpty() && pickable.all { it.id in pending }
                            Row(
                                Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp, start = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(formats.monthYear(month.year, month.monthValue), style = Stage.title(18.sp, Stage.Paper.ink))
                                    Text(
                                        pluralStringResource(R.plurals.cleanup_item_count, section.photos.size, section.photos.size),
                                        style = Stage.body(13.sp, Stage.Paper.inkSoft),
                                    )
                                }
                                if (pickable.isNotEmpty()) {
                                    StagePill(
                                        stringResource(if (monthPicked) R.string.cleanup_month_unselect else R.string.cleanup_month_select),
                                        {
                                            if (monthPicked) queue.unmarkAll(section.photos.mapTo(HashSet()) { it.id })
                                            else queue.markAll(pickable, source)
                                        },
                                        height = 36.dp,
                                    )
                                }
                            }
                        }
                    }
                    items(section.photos, key = { it.id }, contentType = { 0 }) { photo ->
                        val isPending = photo.id in pending
                        val caption = if (screenshots) null else buildString {
                            if (photo.isVideo) append(formats.duration(photo.durationMs / 1000L)).append(" · ")
                            append(formats.size(photo.sizeBytes))
                        }
                        val label = listOfNotNull(
                            formats.date(photo.dateMillis), caption,
                            if (isPending) stringResource(R.string.cleanup_badge_pending) else null,
                        ).joinToString(" · ")
                        PickThumb(
                            photo, cellPx, isPending,
                            modifier = Modifier.aspectRatio(1f).semantics(mergeDescendants = true) {
                                contentDescription = label
                                selected = isPending
                                onClick { toggle(photo); true }
                                onLongClick { onPreview(photo); true }
                            },
                            caption = caption,
                            favorite = photo.id in favorites,
                        )
                    }
                }
            }
        }
    }
}

/**
 * The grid's own touch handling: tap = [onTap]; touch and hold = [onPreview] on release, unless
 * the finger then moved to other photos, in which case everything between the first and the
 * current photo takes the opposite of the first photo's state ([apply]) and photos the finger
 * left again go back to how they were; photos [skip] says no to (favourites) are never picked
 * this way. Near the top or bottom edge the grid scrolls on its own.
 */
private fun Modifier.dragPick(
    state: LazyGridState,
    scope: CoroutineScope,
    photos: List<Photo>,
    indexById: Map<Long, Int>,
    isPicked: (Long) -> Boolean,
    skip: (Long) -> Boolean,
    onTap: (Photo) -> Unit,
    onLongPress: () -> Unit,
    onPreview: (Photo) -> Unit,
    apply: (pick: List<Photo>, unpick: List<Photo>) -> Unit,
): Modifier = pointerInput(photos, indexById) {
    fun indexAt(position: Offset): Int? {
        val info = state.layoutInfo.visibleItemsInfo.firstOrNull { item ->
            val x = position.x - item.offset.x
            val y = position.y - item.offset.y
            x >= 0 && y >= 0 && x < item.size.width && y < item.size.height
        } ?: return null
        return (info.key as? Long)?.let(indexById::get)
    }
    val edge = 72.dp.toPx()
    val longPress = viewConfiguration.longPressTimeoutMillis
    val slop = viewConfiguration.touchSlop
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        val start = indexAt(down.position) ?: return@awaitEachGesture
        // 1 = lifted (a tap), 2 = moved or taken by the scroll, null = held (a long press).
        val outcome = withTimeoutOrNull(longPress) {
            var result = 0
            while (result == 0) {
                val event = awaitPointerEvent()
                val change = event.changes.firstOrNull { it.id == down.id }
                result = when {
                    change == null -> 2
                    !change.pressed -> if (change.isConsumed) 2 else 1
                    change.isConsumed || (change.position - down.position).getDistance() > slop -> 2
                    else -> 0
                }
            }
            result
        }
        if (outcome == 2) return@awaitEachGesture
        if (outcome == 1) {
            photos.getOrNull(start)?.let(onTap)
            return@awaitEachGesture
        }
        onLongPress()
        val select = !isPicked(photos[start].id)
        val original = HashMap<Int, Boolean>()
        var visited = start..start
        var current = start
        var dragged = false
        var finger = down.position
        fun reach(index: Int) {
            if (index == current) return
            current = index
            dragged = true
            val targets = dragPickStates(start, index, visited, select) { i ->
                original.getOrPut(i) { isPicked(photos[i].id) }
            }
            visited = minOf(visited.first, index)..maxOf(visited.last, index)
            val pick = ArrayList<Photo>()
            val unpick = ArrayList<Photo>()
            for ((i, want) in targets) {
                val photo = photos[i]
                original.getOrPut(i) { isPicked(photo.id) }
                // Dragging never picks a favourite (a tap still can); it can take one out.
                if (want && skip(photo.id)) continue
                if (want != isPicked(photo.id)) (if (want) pick else unpick) += photo
            }
            apply(pick, unpick)
        }
        var speed = 0f
        val auto: Job = scope.launch {
            while (isActive) {
                withFrameNanos { }
                if (speed != 0f) {
                    state.scrollBy(speed)
                    indexAt(finger)?.let(::reach)
                }
            }
        }
        try {
            while (true) {
                // The initial pass: the grid underneath must not scroll with this finger.
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                change.consume()
                if (!change.pressed) break
                finger = change.position
                speed = when {
                    finger.y < edge -> -((edge - finger.y) / edge).coerceIn(0f, 1f) * 28f
                    finger.y > size.height - edge -> ((finger.y - (size.height - edge)) / edge).coerceIn(0f, 1f) * 28f
                    else -> 0f
                }
                indexAt(finger)?.let(::reach)
            }
        } finally {
            auto.cancel()
        }
        if (!dragged) photos.getOrNull(start)?.let(onPreview)
    }
}

/**
 * Desired picked state of each photo index a hold-and-drag has touched: everything between
 * [anchor] and [current] gets [select]; indexes [visited] earlier but now outside that range go
 * back to [originallyPicked].
 */
internal fun dragPickStates(
    anchor: Int,
    current: Int,
    visited: IntRange,
    select: Boolean,
    originallyPicked: (Int) -> Boolean,
): Map<Int, Boolean> {
    val range = minOf(anchor, current)..maxOf(anchor, current)
    val all = minOf(visited.first, range.first)..maxOf(visited.last, range.last)
    return all.associateWith { if (it in range) select else originallyPicked(it) }
}
