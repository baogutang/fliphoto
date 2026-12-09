package app.fliphoto.timeline

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.app.PerfTrace
import app.fliphoto.app.traceMeasure
import app.fliphoto.data.Photo
import app.fliphoto.picker.PhotoThumb
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.channels.Channel
import kotlin.math.roundToInt

/** Composition counters for the lab (a fling must not recompose the screen or the handle). */
object TimelineDebug {
    @Volatile var screenComposes = 0
    @Volatile var scrollerComposes = 0
    @Volatile var cellComposes = 0
}

private val BarHeight = 64.dp
private val CellGap = 2.dp
private const val Columns = 4

/**
 * All photos by month: four square columns, a month heading ("2026 年 8 月") that stays pinned
 * under the back button while its month scrolls, video length in the corner of videos, and a
 * draggable handle on the right edge with a bubble that names the month under it.
 *
 * One lazy grid with stable keys (photo id) and two content types. The month a flat index belongs
 * to is a table lookup ([TimelineModel.groupOf]); nothing in a cell searches the list.
 */
@Composable
fun TimelineScreen(
    photos: List<Photo>,
    onBack: () -> Unit,
    onOpenPhoto: (photo: Photo) -> Unit,
    modifier: Modifier = Modifier,
) {
    SideEffect { TimelineDebug.screenComposes++ }
    val traceStart = if (PerfTrace.ENABLED) System.nanoTime() else 0L
    BackHandler(onBack = onBack)
    val model = remember(photos) {
        val t0 = System.nanoTime()
        TimelineModel.of(photos).also { if (PerfTrace.ENABLED) PerfTrace.note("timeline model ${it.entries.size} entries ${PerfTrace.since(t0)} ms") }
    }
    // The grid comes in on the second frame: the first one (the frame the page starts to slide in)
    // stays light, the ~40 visible cells are composed in the next.
    var gridIn by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        withFrameNanos { }
        gridIn = true
    }
    val gridState = rememberLazyGridState()
    val open by rememberUpdatedState(onOpenPhoto)
    val density = LocalDensity.current
    val statusTop = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val barDp = statusTop + BarHeight
    val barPx = with(density) { barDp.toPx() }

    // The month pinned in the bar: the group of the last item that starts above the bar's lower
    // edge. At rest (first heading still below the bar) there is none, so the heading is not shown twice.
    val pinned by remember(model, barPx) {
        derivedStateOf {
            // Item offsets count from the start of the content, i.e. below the content padding
            // (which is exactly the bar), so "starts above the bar's lower edge" is offset < 0.
            val info = gridState.layoutInfo
            info.visibleItemsInfo.lastOrNull { it.offset.y + info.beforeContentPadding < barPx - 1f }
                ?.let { model.groupForKey(it.key) }
                ?.let(model::headerForGroup)
        }
    }

    Box(modifier.fillMaxSize().background(Stage.Paper.bg)) {
        if (model.entries.isEmpty()) {
            Text(
                stringResource(R.string.empty_library),
                style = Stage.title(17.sp, Stage.Paper.inkSoft),
                modifier = Modifier.align(Alignment.Center),
            )
        } else if (gridIn) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val cellPx = remember(maxWidth, density) {
                    with(density) { ((maxWidth - CellGap * (Columns - 1)) / Columns).roundToPx() }.coerceIn(96, 680)
                }
                LazyVerticalGrid(
                    columns = GridCells.Fixed(Columns),
                    state = gridState,
                    modifier = Modifier.fillMaxSize().traceMeasure("timeline grid"),
                    contentPadding = PaddingValues(top = barDp, bottom = navBottom + 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(CellGap),
                    verticalArrangement = Arrangement.spacedBy(CellGap),
                ) {
                    items(
                        items = model.entries,
                        key = { it.key },
                        span = { e -> GridItemSpan(if (e is TimelineEntry.Header) maxLineSpan else 1) },
                        contentType = { if (it is TimelineEntry.Header) 0 else 1 },
                    ) { entry ->
                        when (entry) {
                            is TimelineEntry.Header -> Box(
                                Modifier
                                    .padding(start = 16.dp, end = 16.dp, top = 22.dp, bottom = 10.dp)
                                    // While this month is pinned in the bar, the sliver of the
                                    // real heading peeking out under the bar is hidden (read in draw only).
                                    .graphicsLayer {
                                        val header = pinned
                                        alpha = if (header != null && header.year == entry.year && header.month == entry.month) 0f else 1f
                                    },
                            ) {
                                MonthTitle(entry.year, entry.month)
                            }
                            is TimelineEntry.Cell -> PhotoCell(entry.photo, cellPx) { open(it) }
                        }
                    }
                }
            }
        }

        // Bar: back button and the pinned month. Opaque, so cells slide under it.
        Row(
            Modifier
                .fillMaxWidth()
                .background(Stage.Paper.bg)
                .statusBarsPadding()
                .height(BarHeight)
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), onClick = onBack)
            pinned?.let { header ->
                Box(Modifier.padding(start = 12.dp)) { MonthTitle(header.year, header.month) }
            }
        }

        if (model.entries.isNotEmpty()) {
            FastScroller(
                state = gridState,
                model = model,
                topInset = barDp,
                bottomInset = navBottom + 12.dp,
                modifier = Modifier.align(Alignment.TopEnd),
            )
        }
    }
    if (PerfTrace.ENABLED) PerfTrace.note("timeline compose ${PerfTrace.since(traceStart)} ms")
}

@Composable
private fun PhotoCell(photo: Photo, cellPx: Int, onOpen: (Photo) -> Unit) {
    SideEffect { TimelineDebug.cellComposes++ }
    Box(
        Modifier
            .aspectRatio(1f)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
            ) { onOpen(photo) },
    ) {
        PhotoThumb(photo, cellPx, Modifier.fillMaxSize())
        if (photo.isVideo) {
            Box(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(5.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color(0x99000000))
                    .padding(horizontal = 7.dp, vertical = 2.dp),
            ) {
                val formats = rememberLocalizedFormats()
                val duration = remember(formats, photo.durationMs) { formats.duration(photo.durationMs / 1000L) }
                Text(duration, style = Stage.body(11.sp, Color.White), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** "2026 年 8 月": the numbers in the heavy serif (the month in its month colour), the rest in bold sans. */
@Composable
private fun MonthTitle(year: Int, month: Int, modifier: Modifier = Modifier, ink: Color = Stage.Paper.ink) {
    val formats = rememberLocalizedFormats()
    val text = remember(year, month, ink, formats) {
        val label = formats.monthYear(year, month)
        val yearLabel = formats.digits(year)
        val monthLabel = if (formats.chinese) formats.digits(month) else formats.month(month)
        buildAnnotatedString {
            append(label)
            val numeral = SpanStyle(fontFamily = Stage.NumeralFamily, fontWeight = FontWeight.Black, fontSize = 26.sp)
            val yearStart = label.indexOf(yearLabel)
            if (yearStart >= 0) addStyle(numeral.copy(color = ink), yearStart, yearStart + yearLabel.length)
            val monthStart = label.lastIndexOf(monthLabel)
            if (monthStart >= 0) addStyle(numeral.copy(color = Stage.monthColor(month)), monthStart, monthStart + monthLabel.length)
        }
    }
    Text(
        text = text,
        style = Stage.title(16.sp, ink).copy(lineHeight = 32.sp),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier,
    )
}

/**
 * Handle on the right edge. Only the handle itself takes touches (a full-height strip would make
 * the right edge of the last column dead). The handle follows the list from a table lookup in
 * `graphicsLayer`, so scrolling does not recompose it; dragging it jumps through a conflated
 * channel to one `scrollToItem` collector.
 */
@Composable
private fun FastScroller(
    state: LazyGridState,
    model: TimelineModel,
    topInset: androidx.compose.ui.unit.Dp,
    bottomInset: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier,
) {
    SideEffect { TimelineDebug.scrollerComposes++ }
    val density = LocalDensity.current
    val handleH = with(density) { 64.dp.toPx() }
    var trackH by remember { mutableFloatStateOf(0f) }
    var dragging by remember { mutableStateOf(false) }
    var dragFrac by remember { mutableFloatStateOf(0f) }
    var bubbleGroup by remember { mutableIntStateOf(0) }
    val jump = remember(model) { Channel<Int>(Channel.CONFLATED) }
    val total = model.entries.size

    LaunchedEffect(state, jump) {
        for (i in jump) {
            if (i in model.entries.indices) state.scrollToItem(i)
        }
    }

    val formats = rememberLocalizedFormats()
    val bubbleLabels = remember(model, formats) {
        List(model.groupCount) { group ->
            model.headerForGroup(group)?.let { formats.monthYear(it.year, it.month, short = true) }
        }
    }

    fun listProgress(): Float {
        val visible = state.layoutInfo.visibleItemsInfo.size
        val maxFirst = (total - visible).coerceAtLeast(1)
        return (state.firstVisibleItemIndex.toFloat() / maxFirst).coerceIn(0f, 1f)
    }

    Box(
        modifier
            .padding(top = topInset, bottom = bottomInset)
            .fillMaxHeight()
            .width(120.dp)
            .onSizeChanged { trackH = it.height.toFloat() },
    ) {
        val label = bubbleLabels.getOrNull(bubbleGroup)
        if (dragging && label != null) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .graphicsLayer {
                        translationY = dragFrac * (trackH - handleH).coerceAtLeast(0f) + handleH / 2f - 20.dp.toPx()
                        translationX = -44.dp.toPx()
                    }
                    .clip(RoundedCornerShape(50))
                    .background(Color(0xE61F1F21))
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            ) {
                Text(label, style = Stage.title(14.sp, Color.White), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Box(
            Modifier
                .align(Alignment.TopEnd)
                .width(48.dp)
                .height(64.dp)
                // Moves in the layout phase (no recomposition) so the touch strip and the gesture
                // exclusion below follow it.
                .offset {
                    val frac = if (dragging) dragFrac else listProgress()
                    IntOffset(0, (frac * (trackH - handleH).coerceAtLeast(0f)).roundToInt())
                }
                // The right edge belongs to the system back gesture; ask for this strip back.
                .systemGestureExclusion()
                .pointerInput(model) {
                    detectVerticalDragGestures(
                        onDragStart = {
                            dragFrac = listProgress()
                            dragging = true
                        },
                        onDragEnd = { dragging = false },
                        onDragCancel = { dragging = false },
                    ) { change, dy ->
                        change.consume()
                        val span = (trackH - handleH).coerceAtLeast(1f)
                        dragFrac = (dragFrac + dy / span).coerceIn(0f, 1f)
                        if (total > 0) {
                            val idx = (dragFrac * (total - 1)).roundToInt().coerceIn(0, total - 1)
                            bubbleGroup = model.groupOf.getOrNull(idx) ?: -1
                            jump.trySend(idx)
                        }
                    }
                },
            contentAlignment = Alignment.CenterEnd,
        ) {
            Box(
                Modifier
                    .padding(end = 4.dp)
                    .width(5.dp)
                    .height(44.dp)
                    .clip(CircleShape)
                    .background(Color(0x66000000)),
            )
        }
    }
}
