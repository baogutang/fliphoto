package app.fliphoto.home

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.drawText
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.cover.ClosedBook
import app.fliphoto.cover.prefetchBookCovers
import app.fliphoto.cover.measureCached
import app.fliphoto.cover.sharedTextMeasurer
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.HomeWheelBlobs
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.animateStageRotation
import app.fliphoto.wheel.OrbitalWheel
import app.fliphoto.wheel.WheelGeometry
import app.fliphoto.wheel.WheelItemBox
import app.fliphoto.wheel.WheelTrace
import app.fliphoto.wheel.rememberWheelState
import kotlinx.coroutines.flow.first
import kotlin.math.PI
import kotlin.math.sin

/** Book box on the home wheel: 0.41 W × 0.50 W (cover 0.34 W plus board edges and pages). */
private val HomeBookBox = WheelItemBox(width = 0.41f, height = 0.50f)

/**
 * Home: the book wheel on the paper stage. Books (closed hardcovers) ride a large arc on the
 * right, their labels ride a second arc on the left, the ▶ marks the focus. Three controls only:
 * 全部照片 and 设置 top right, 清理 bottom right.
 *
 * Tap the focused book → [onOpenBook] with its bounds in root coordinates (for the fly-in);
 * long-press it → [onPickCover]; tap another book or label → the wheel turns to it.
 *
 * @param hiddenBookId the integrator hides this book (alpha 0) while it flies elsewhere.
 * @param departure 0..1, read in draw only: the other books and labels slide off to the left (in
 *   the viewer's frame) and fade, the buttons fade (the integrator's "open a book" transition).
 */
@Composable
fun HomeWheelScreen(
    books: List<BookCollection>,
    store: AtelierStore,
    haptics: HapticEngine,
    state: HomeWheelState = rememberHomeWheelState(),
    hiddenBookId: String? = null,
    departure: () -> Float = { 0f },
    onOpenBook: (book: BookCollection, bookBoundsInRoot: Rect) -> Unit,
    onPickCover: (book: BookCollection) -> Unit,
    onOpenTimeline: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenCleanup: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val orientation = LocalStageOrientation.current
    val rotation = animateStageRotation(orientation)
    val density = LocalDensity.current

    // Read without subscribing: the selection changes every detent, the screen must not.
    val initialIndex = remember(books) {
        Snapshot.withoutReadObservation { HomeWheelState.indexFor(books, state.selectedBookId) }
    }
    val wheel = rememberWheelState(initialIndex = initialIndex, itemCount = books.size)
    SideEffect { state.wheel = wheel }

    LaunchedEffect(wheel, books) {
        if (books.isEmpty()) return@LaunchedEffect
        wheel.itemCount = books.size
        snapshotFlow { wheel.isMoving }.first { moving -> !moving }
        if (initialIndex != wheel.nearestIndex) wheel.snapToIndex(initialIndex)
        snapshotFlow { wheel.nearestIndex }.collect { i -> state.selectedBookId = books.getOrNull(i)?.id }
    }

    // Decode every cover once up front (nearest first) so a fast turn never shows a bare cover.
    val context = LocalContext.current
    LaunchedEffect(books) {
        prefetchBookCovers(context, books, store, Snapshot.withoutReadObservation { wheel.nearestIndex })
    }

    val hidden by rememberUpdatedState(hiddenBookId)
    val widthPx = remember { FloatArray(1) }
    val geometry = remember { WheelGeometry() }

    Box(
        modifier
            .fillMaxSize()
            .onSizeChanged { widthPx[0] = it.width.toFloat() },
    ) {
        if ("nobackdrop" !in WheelTrace.off) PaperBackdrop(
            blobs = HomeWheelBlobs,
            // Very light parallax: blobs bob opposite to the turn and are back in place on every detent.
            shift = if ("nodrift" in WheelTrace.off) ({ Offset.Zero }) else ({ Offset(0f, -sin(wheel.position * 2f * PI.toFloat()) * widthPx[0] * 0.022f) }),
        )

        if (books.isEmpty()) {
            Text(
                text = stringResource(R.string.empty_library_short),
                style = Stage.title(17.sp, Stage.Paper.inkSoft),
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .align(Alignment.Center)
                    .graphicsLayer { rotationZ = rotation.value },
            )
        } else {
            OrbitalWheel(
                state = wheel,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val d = departure()
                        if (d > 0f) {
                            val rad = Math.toRadians(rotation.value.toDouble())
                            val dist = 0.55f * size.width * d
                            translationX = -dist * kotlin.math.cos(rad).toFloat()
                            translationY = -dist * kotlin.math.sin(rad).toFloat()
                            alpha = 1f - d
                        }
                    },
                geometry = geometry,
                atmosphere = Stage.Paper,
                itemBox = HomeBookBox,
                orientation = orientation,
                contentCount = books.size,
                key = { books[it].id },
                onDetent = { haptics.wheelDetent() },
                onSelectedTap = { i ->
                    val book = books.getOrNull(i) ?: return@OrbitalWheel
                    val bounds = wheel.itemBoundsInRoot(i) ?: Rect.Zero
                    onOpenBook(book, bounds)
                },
                onSelectedLongPress = { i ->
                    books.getOrNull(i)?.let { book ->
                        haptics.tapClick()
                        onPickCover(book)
                    }
                },
                label = { i, _ ->
                    if (WheelTrace.enabled) SideEffect { WheelTrace.content++ }
                    HomeLabel(books[i].wheelLabel, density)
                },
                item = { i, _ ->
                    if (WheelTrace.enabled) SideEffect { WheelTrace.content++ }
                    val book = books[i]
                    ClosedBook(
                        book = book,
                        store = store,
                        indexHint = i,
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer { alpha = if (hidden == book.id) 0f else 1f },
                    )
                },
            )
        }

        Column(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .graphicsLayer { alpha = 1f - departure() }
                .statusBarsPadding()
                .padding(top = 10.dp, end = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            StageIconButton(
                icon = Icons.Outlined.PhotoLibrary,
                contentDescription = stringResource(R.string.all_photos),
                onClick = onOpenTimeline,
                iconRotation = { rotation.value },
            )
            StageIconButton(
                icon = Icons.Outlined.Settings,
                contentDescription = stringResource(R.string.cleanup_settings),
                onClick = onOpenSettings,
                iconRotation = { rotation.value },
            )
        }

        StagePill(
            text = stringResource(R.string.cleanup_title),
            icon = Icons.Rounded.CleaningServices,
            onClick = onOpenCleanup,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .navigationBarsPadding()
                .padding(end = 14.dp, bottom = 18.dp)
                .graphicsLayer {
                    rotationZ = rotation.value
                    alpha = 1f - departure()
                },
        )
    }
}

/**
 * Year labels in the heavy serif; Chinese labels (今日、收藏、全部…) in bold sans. Drawn from a
 * shared text cache as one node (labels enter the wheel many times a second).
 */
@Composable
private fun HomeLabel(text: String, density: Density) {
    val numeral = text.isNotEmpty() && text.all { it.isDigit() }
    val widthPx = with(density) { LocalConfiguration.current.screenWidthDp.dp.toPx() }
    val style = if (numeral) {
        Stage.numeral(fixedSp(widthPx * 0.092f, density), Stage.Paper.ink)
    } else {
        Stage.title(fixedSp(widthPx * 0.075f, density), Stage.Paper.ink)
    }
    val measurer = sharedTextMeasurer()
    val layout = remember(text, style, measurer) {
        measurer.measureCached(text, style, softWrap = false, constraints = Constraints(maxWidth = (widthPx * 0.55f).toInt()))
    }
    val size = with(density) { DpSize(layout.size.width.toDp(), layout.size.height.toDp()) }
    Spacer(Modifier.size(size).drawBehind { drawText(layout) })
}

/** px → sp that ignores the user's font scale (the wheel is geometry, not body text). */
private fun fixedSp(px: Float, density: Density): TextUnit = (px / (density.density * density.fontScale)).sp
