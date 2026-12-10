package app.fliphoto.timeline

import android.view.KeyEvent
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
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.app.PerfTrace
import app.fliphoto.app.traceMeasure
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.picker.PhotoThumb
import app.fliphoto.picker.ThumbLoads
import app.fliphoto.picker.prefetchThumb
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlin.math.roundToInt

/** Composition counters for the lab (a fling must not recompose the screen or the handle). */
object TimelineDebug {
    @Volatile var screenComposes = 0
    @Volatile var scrollerComposes = 0
    @Volatile var cellComposes = 0
}

/** Hardware keys for the grid on top (zoom keys, Ctrl + = / −); set by the activity's key dispatch. */
object GridKeys {
    var handler: ((KeyEvent) -> Boolean)? = null
}

private val BarHeight = 64.dp

/** How long the grid rests before it asks for thumbnails ahead. */
private const val PREFETCH_IDLE_MS = 150L
private val HeaderHeight = 64.dp
private val CompactHeaderHeight = 30.dp

/** Sizes cells ask their thumbnails at: a few steps, so zooming reuses what is in memory. */
internal val gridThumbSteps = intArrayOf(128, 192, 288, 432, 680)

private fun thumbSize(cellPx: Int): Int = gridThumbSteps.firstOrNull { it >= cellPx * 0.95f } ?: gridThumbSteps.last()

/**
 * The size the grid asks its thumbnails at on a [widthPx] wide screen at the remembered zoom level
 * [saved] (the same arithmetic as the grid's own layout), so others can fetch them ahead.
 */
internal fun savedGridThumbPx(widthPx: Int, density: Density, saved: Int): Int {
    val widthDp = with(density) { widthPx.toDp().value }
    val levels = GridZoom.levels(widthDp)
    if (levels.isEmpty()) return gridThumbSteps.first()
    val level = levels[GridZoom.positionOf(levels, widthDp, saved).coerceIn(0, levels.lastIndex)]
    val cellDp = GridZoom.cellDp(widthDp, level.columns)
    val gap = with(density) { GridZoom.gapDp(cellDp).dp.roundToPx() }
    return thumbSize(maxOf(0, widthPx - gap * (level.columns - 1)) / level.columns)
}

/**
 * All photos by month: square cells, a month heading ("2026 年 8 月") that stays pinned under the
 * back button while its month scrolls, video length in the corner of videos, and a draggable handle
 * on the right edge with a bubble that names the month under it.
 *
 * Two fingers change how many photos fit in a row, in levels ([GridZoom]); the level is kept in
 * [store]. [focus] (year, month) opens the grid at that month's heading. [burst] connects the grid
 * to the book bursting into it (and collapsing back).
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
    store: AtelierStore? = null,
    focus: Pair<Int, Int>? = null,
    burst: GridBurstPort? = null,
    backIcon: ImageVector = Icons.Rounded.ChevronLeft,
    backLabel: String = stringResource(R.string.cleanup_back),
    keysActive: Boolean = true,
) {
    SideEffect { TimelineDebug.screenComposes++ }
    val traceStart = if (PerfTrace.ENABLED) System.nanoTime() else 0L
    BackHandler(onBack = onBack)
    val model = remember(photos) {
        val t0 = System.nanoTime()
        TimelineModel.of(photos).also { if (PerfTrace.ENABLED) PerfTrace.note("timeline model ${it.entries.size} entries ${PerfTrace.since(t0)} ms") }
    }
    // The grid comes in on the second frame: the first one (the frame the page starts to slide in)
    // stays light, the visible cells are composed in the next.
    var gridIn by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        withFrameNanos { }
        gridIn = true
    }
    val focusIndex = remember(model) {
        val g = focus?.let { (y, m) -> (0 until model.groupCount).firstOrNull { model.groupYear[it] == y && model.groupMonth[it] == m } }
        g?.let { model.headerIndex[it] } ?: 0
    }
    val gridState = rememberLazyGridState(initialFirstVisibleItemIndex = focusIndex)
    val open by rememberUpdatedState(onOpenPhoto)
    val density = LocalDensity.current
    val context = LocalContext.current
    val statusTop = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val barDp = statusTop + BarHeight
    val barPx = with(density) { barDp.toPx() }
    val scope = rememberCoroutineScope()
    val zoom = remember(gridState) {
        GridZoomController(scope, gridState, -1) { level -> store?.saveGridZoomLevel(level) }
    }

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

    Box(
        modifier
            .fillMaxSize()
            .drawBehind { drawRect(Stage.Paper.bg, alpha = burst?.backdropAlpha?.invoke() ?: 1f) },
    ) {
        if (model.entries.isEmpty()) {
            Text(
                stringResource(R.string.empty_library),
                style = Stage.title(17.sp, Stage.Paper.inkSoft),
                modifier = Modifier.align(Alignment.Center),
            )
        } else {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val widthPx = constraints.maxWidth
                val widthDp = with(density) { widthPx.toDp().value }
                val levels = remember(widthDp) { GridZoom.levels(widthDp) }
                val groupSizes = remember(model) { IntArray(model.groupCount) { model.headerForGroup(it)?.count ?: 0 } }
                val geometries = remember(levels, groupSizes, widthPx, density) {
                    levels.map { level ->
                        val cellDp = GridZoom.cellDp(widthDp, level.columns)
                        val gap = with(density) { GridZoom.gapDp(cellDp).dp.roundToPx() }
                        val header = with(density) { (if (level.index == GridZoom.COMPACT_LEVEL) CompactHeaderHeight else HeaderHeight).roundToPx() }
                        GridGeometry(groupSizes, level.columns, widthPx, gap, header)
                    }
                }
                val saved = store?.gridZoomLevel ?: GridZoom.DEFAULT
                remember(levels) { zoom.fit(GridZoom.positionOf(levels, widthDp, saved)) }
                if (zoom.position !in levels.indices) zoom.fit(GridZoom.positionOf(levels, widthDp, saved))
                val position = zoom.position.coerceIn(0, levels.lastIndex)
                val level = levels[position]
                val geometry = geometries[position]
                val padTop = with(density) { barDp.roundToPx() }
                val padBottom = with(density) { (navBottom + 24.dp).roundToPx() }
                zoom.levels = levels
                zoom.geometries = geometries
                zoom.padTop = padTop
                zoom.padBottom = padBottom
                zoom.viewport = IntSize(widthPx, constraints.maxHeight)
                val cellDp = with(density) { geometry.slot.toDp().value }
                val marks = GridZoom.showsMarks(cellDp)
                val compact = level.index == GridZoom.COMPACT_LEVEL
                val thumbPx = thumbSize(geometry.slot)
                val gapDp = with(density) { geometry.gap.toDp() }
                val origin = remember { FloatArray(2) }

                // Published for the burst: where every entry is right now.
                if (burst != null) {
                    SideEffect {
                        burst.layout = layout@{
                            if (!gridIn || gridState.layoutInfo.totalItemsCount == 0) return@layout null
                            val g = zoom.geometries.getOrNull(zoom.position) ?: return@layout null
                            GridLayoutSnapshot(
                                model = model,
                                geometry = g,
                                scroll = g.scrollOf(gridState.firstVisibleItemIndex, gridState.firstVisibleItemScrollOffset),
                                padTop = padTop,
                                viewportHeight = constraints.maxHeight,
                                originX = origin[0],
                                originY = origin[1],
                                thumbSize = thumbSize(g.slot),
                                transform = zoom.transform,
                            )
                        }
                    }
                }

                // At rest, thumbnails the grid will want next, small and in the background: at the
                // densest level (a year a screen) the next screens; at any other level what the
                // next denser one would show around the middle, so zooming out finds them in memory
                // (nothing new is decoded while the fingers move).
                val denser = geometries.getOrNull(position + 1)
                val aheadPx = denser?.let { thumbSize(it.slot) } ?: thumbPx
                LaunchedEffect(model, position, aheadPx, gridState) {
                    snapshotFlow { gridState.firstVisibleItemIndex }.collectLatest { first ->
                        snapshotFlow { zoom.active || ThumbLoads.paused }.first { !it }
                        delay(PREFETCH_IDLE_MS)
                        val visible = gridState.layoutInfo.visibleItemsInfo.size
                        val range = if (denser == null) {
                            (first + visible) until (first + 3 * visible)
                        } else {
                            val ratio = denser.columns.toFloat() / geometry.columns
                            val reach = (visible * ratio * ratio).toInt()
                            val middle = first + visible / 2
                            (middle - reach / 2) until (middle + reach / 2)
                        }
                        for (i in range.first.coerceAtLeast(0) until range.last.coerceAtMost(model.entries.size - 1) + 1) {
                            (model.entries[i] as? TimelineEntry.Cell)?.let { prefetchThumb(context, it.photo, aheadPx) }
                        }
                    }
                }

                val zoomIn = stringResource(R.string.grid_zoom_in)
                val zoomOut = stringResource(R.string.grid_zoom_out)
                Box(
                    Modifier
                        .fillMaxSize()
                        .onGloballyPositioned {
                            val p = it.positionInRoot()
                            origin[0] = p.x
                            origin[1] = p.y
                        }
                        .pointerInput(zoom) { with(zoom) { pinchGestures { true } } }
                        .pointerInput(zoom) { with(zoom) { wheelZoom { true } } }
                        .semantics {
                            customActions = listOf(
                                CustomAccessibilityAction(zoomIn) { zoom.canZoomIn.also { if (it) zoom.step(-1) } },
                                CustomAccessibilityAction(zoomOut) { zoom.canZoomOut.also { if (it) zoom.step(1) } },
                            )
                        },
                ) {
                    if (gridIn) {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(level.columns),
                            state = gridState,
                            modifier = Modifier
                                .fillMaxSize()
                                .graphicsLayer {
                                    zoom.applyGrid(this)
                                    val s = burst?.contentScale?.invoke() ?: 1f
                                    if (s != 1f) {
                                        transformOrigin = TransformOrigin(0.5f, 0.4f)
                                        scaleX *= s
                                        scaleY *= s
                                    }
                                }
                                .traceMeasure("timeline grid"),
                            contentPadding = PaddingValues(top = barDp, bottom = navBottom + 24.dp),
                            horizontalArrangement = Arrangement.spacedBy(gapDp),
                            verticalArrangement = Arrangement.spacedBy(gapDp),
                        ) {
                            itemsIndexed(
                                items = model.entries,
                                key = { _, e -> e.key },
                                span = { _, e -> GridItemSpan(if (e is TimelineEntry.Header) maxLineSpan else 1) },
                                contentType = { _, e -> if (e is TimelineEntry.Header) 0 else 1 },
                            ) { _, entry ->
                                val key = entry.key
                                val layer = Modifier.graphicsLayer {
                                    zoom.applyItem(this, key)
                                    val a = burst?.cellAlpha?.invoke(key) ?: 1f
                                    if (a < 1f) alpha *= a
                                }
                                when (entry) {
                                    is TimelineEntry.Header -> Box(
                                        layer
                                            .exactHeight(geometry.headerH)
                                            .padding(start = if (compact) 12.dp else 16.dp, end = 16.dp, bottom = if (compact) 4.dp else 10.dp)
                                            // While this month is pinned in the bar, the sliver of the
                                            // real heading peeking out under the bar is hidden (read in draw only).
                                            .graphicsLayer {
                                                val header = pinned
                                                alpha = if (header != null && header.year == entry.year && header.month == entry.month) 0f else 1f
                                            },
                                        contentAlignment = Alignment.BottomStart,
                                    ) {
                                        if (compact) CompactMonthTitle(entry.year, entry.month) else MonthTitle(entry.year, entry.month)
                                    }
                                    is TimelineEntry.Cell -> PhotoCell(
                                        photo = entry.photo,
                                        thumbPx = thumbPx,
                                        heightPx = geometry.cellH,
                                        marks = marks,
                                        seed = burst?.seed,
                                        modifier = layer,
                                    ) { open(it) }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Bar: back button and the pinned month. Opaque, so cells slide under it.
        val chrome = Modifier.graphicsLayer { alpha = burst?.chromeAlpha?.invoke() ?: 1f }
        Row(
            chrome
                .fillMaxWidth()
                .background(Stage.Paper.bg)
                .statusBarsPadding()
                .height(BarHeight)
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(backIcon, backLabel, onClick = onBack)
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
                modifier = chrome.align(Alignment.TopEnd),
            )
        }
    }

    // Zoom keys while this grid is the screen in front.
    if (keysActive) {
        DisposableEffect(zoom) {
            val handler: (KeyEvent) -> Boolean = handler@{ e ->
                if (e.action != KeyEvent.ACTION_DOWN) return@handler false
                val dir = when (e.keyCode) {
                    KeyEvent.KEYCODE_ZOOM_IN -> -1
                    KeyEvent.KEYCODE_ZOOM_OUT -> 1
                    KeyEvent.KEYCODE_EQUALS, KeyEvent.KEYCODE_PLUS, KeyEvent.KEYCODE_NUMPAD_ADD -> if (e.isCtrlPressed) -1 else 0
                    KeyEvent.KEYCODE_MINUS, KeyEvent.KEYCODE_NUMPAD_SUBTRACT -> if (e.isCtrlPressed) 1 else 0
                    else -> 0
                }
                if (dir == 0) return@handler false
                zoom.step(dir)
                true
            }
            GridKeys.handler = handler
            onDispose { if (GridKeys.handler === handler) GridKeys.handler = null }
        }
    }
    if (PerfTrace.ENABLED) PerfTrace.note("timeline compose ${PerfTrace.since(traceStart)} ms")
}

/** Exactly [px] tall, whatever the content asks (the grid's layout is computed from it). */
private fun Modifier.exactHeight(px: Int): Modifier = layout { measurable, constraints ->
    val p = measurable.measure(constraints.copy(minHeight = px, maxHeight = px))
    layout(p.width, px) { p.place(0, 0) }
}

@Composable
private fun PhotoCell(
    photo: Photo,
    thumbPx: Int,
    heightPx: Int,
    marks: Boolean,
    seed: ((Long) -> ImageBitmap?)?,
    modifier: Modifier,
    onOpen: (Photo) -> Unit,
) {
    SideEffect { TimelineDebug.cellComposes++ }
    Box(
        modifier
            .exactHeight(heightPx)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
            ) { onOpen(photo) },
    ) {
        PhotoThumb(photo, thumbPx, Modifier.fillMaxSize(), seed = seed?.invoke(photo.id), otherSizes = gridThumbSteps)
        if (marks && photo.isVideo) {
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

/** The densest level: the month as one small line, so a year fits on a screen. */
@Composable
private fun CompactMonthTitle(year: Int, month: Int) {
    val formats = rememberLocalizedFormats()
    val text = remember(year, month, formats) {
        val label = formats.monthYear(year, month, short = true)
        val yearLabel = formats.digits(year)
        // Everything but the year in the month's colour ("Dec 2026", "2026年12月").
        buildAnnotatedString {
            append(label)
            val tint = SpanStyle(color = Stage.monthColor(month))
            val y = label.indexOf(yearLabel)
            if (y < 0) {
                addStyle(tint, 0, label.length)
            } else {
                if (y > 0) addStyle(tint, 0, y)
                if (y + yearLabel.length < label.length) addStyle(tint, y + yearLabel.length, label.length)
            }
        }
    }
    Text(
        text = text,
        style = Stage.title(12.sp, Stage.Paper.ink).copy(lineHeight = 16.sp),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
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
