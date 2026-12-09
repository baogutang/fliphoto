package app.fliphoto.picker

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.cover.CoverFace
import app.fliphoto.cover.CoverShape
import app.fliphoto.cover.coverPhoto
import app.fliphoto.cover.coverTitle
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.data.Photo
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.DefaultBookBlobs
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import androidx.compose.ui.unit.Dp
import kotlin.math.ceil
import kotlin.math.min

/** Candidate covers shown besides the pinned one (the pinned one is the first cell). */
private const val OtherCandidates = 4
/** Width / height of one cover cell. */
private const val CellAspect = 0.73f

/**
 * Cover picker: a whole page on the paper stage. Back top left, "换一批" and "确认" top right.
 * Two columns of covers drawn with [CoverFace] (the first is the current one), a dark "自定义"
 * cell at the end that opens every photo of the book, and the eight spine colours underneath.
 * "确认" writes the choice to [store] and calls [onDone]; back leaves without saving.
 */
@Composable
fun CoverPickerScreen(
    book: BookCollection,
    bookIndexHint: Int,
    store: AtelierStore,
    haptics: HapticEngine,
    onDone: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val orientation = LocalStageOrientation.current
    val startConfig = remember(book.id) { store.coverConfigFor(book.id, bookIndexHint) }
    val startPhoto = remember(book) { book.coverPhoto(startConfig) }

    // pinned: the photo in the first cell; selected: the one that will become the cover.
    var pinned by remember(book.id) { mutableStateOf(startPhoto) }
    var selected by remember(book.id) { mutableStateOf(startPhoto) }
    var spine by remember(book.id) { mutableStateOf(startConfig.spineColor) }
    var customPicked by remember(book.id) { mutableStateOf(false) }
    var coverPicked by remember(book.id) { mutableStateOf(false) }
    var batch by remember(book.id) { mutableIntStateOf(0) }
    val shown = remember(book.id) { HashSet<Long>() }
    var showAll by remember(book.id) { mutableStateOf(false) }

    val favorites = store.favoriteIds.keys
    // First batch is computed with the first composition and reused on rotation.
    val others = remember(book.id, batch) {
        pickCoverCandidates(book, favorites.toSet(), pinned, shown, OtherCandidates, seed = batch)
            .also { list -> list.forEach { shown += it.id } }
    }
    val title = remember(book, startConfig.customTitle) { book.coverTitle(startConfig) }

    fun confirm() {
        val photoId = if (coverPicked) selected.id.takeUnless { it == book.defaultCover.id }
        else startConfig.customPhotoId
        store.saveCoverConfig(book.id, startConfig.copy(spineColor = spine, customPhotoId = photoId))
        haptics.tapClick()
        onDone()
    }

    BackHandler(enabled = showAll) { showAll = false }
    BackHandler(enabled = !showAll, onBack = onDone)

    Box(modifier.fillMaxSize()) {
        PaperBackdrop(blobs = DefaultBookBlobs)
        Box(Modifier.fillMaxSize().systemBarsPadding()) {
            UprightPage(orientation, Modifier.fillMaxSize()) {
                Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
                    Row(
                        Modifier.fillMaxWidth().padding(top = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), onClick = onDone)
                        Spacer(Modifier.weight(1f))
                        StageIconButton(
                            Icons.Rounded.Refresh, stringResource(R.string.cover_refresh),
                            onClick = {
                                haptics.tapClick()
                                pinned = selected
                                batch++
                            },
                        )
                        Spacer(Modifier.size(8.dp))
                        StageIconButton(Icons.Rounded.Check, stringResource(R.string.confirm), onClick = ::confirm)
                    }
                    Text(
                        text = stringResource(R.string.cover_choose),
                        style = Stage.title(18.sp, Stage.Paper.inkSoft),
                        modifier = Modifier.align(Alignment.CenterHorizontally).padding(top = 4.dp, bottom = 12.dp),
                    )
                    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        CoverGrid(
                            book = book,
                            title = title,
                            spine = spine,
                            cells = remember(pinned, others) { listOf(pinned) + others },
                            selectedId = selected.id,
                            customPicked = customPicked,
                            onSelect = {
                                selected = it
                                coverPicked = true
                                customPicked = false
                                haptics.tapClick()
                            },
                            onCustom = { haptics.tapClick(); showAll = true },
                        )
                    }
                    SpineColorRow(
                        selected = spine,
                        onSelect = { spine = it; haptics.tapClick() },
                        modifier = Modifier.padding(vertical = 10.dp),
                    )
                }
            }
        }

        // All photos of the book: one tap picks.
        AnimatedVisibility(
            visible = showAll,
            enter = slideInVertically(tween(340)) { it },
            exit = slideOutVertically(tween(280)) { it },
        ) {
            AllPhotosPage(
                book = book,
                selectedId = selected.id,
                onBack = { showAll = false },
                onPick = { p ->
                    pinned = p
                    selected = p
                    coverPicked = true
                    customPicked = true
                    showAll = false
                    haptics.tapClick()
                },
            )
        }
    }
}

@Composable
private fun CoverGrid(
    book: BookCollection,
    title: String,
    spine: app.fliphoto.data.BookSpineColor,
    cells: List<Photo>,
    selectedId: Long,
    customPicked: Boolean,
    onSelect: (Photo) -> Unit,
    onCustom: () -> Unit,
) {
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val gap = 14.dp
        val total = cells.size + 1
        val cols = if (maxWidth > maxHeight) 3 else 2
        val rows = ceil(total / cols.toFloat()).toInt()
        val byWidth: Dp = (maxWidth - gap * (cols - 1)) / cols
        val byHeight: Dp = (maxHeight - gap * (rows - 1)) / rows * CellAspect
        val cellW = min(byWidth.value, byHeight.value).dp
        val cellH = cellW / CellAspect
        Column(verticalArrangement = Arrangement.spacedBy(gap), horizontalAlignment = Alignment.CenterHorizontally) {
            for (r in 0 until rows) {
                Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                    for (c in 0 until cols) {
                        val i = r * cols + c
                        if (i >= total) {
                            Spacer(Modifier.size(cellW, cellH))
                            continue
                        }
                        if (i < cells.size) {
                            val photo = cells[i]
                            CoverCell(book, photo, title, spine, photo.id == selectedId, Modifier.size(cellW, cellH)) {
                                onSelect(photo)
                            }
                        } else {
                            CustomCell(customPicked, Modifier.size(cellW, cellH), onCustom)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CoverCell(
    book: BookCollection,
    photo: Photo,
    title: String,
    spine: app.fliphoto.data.BookSpineColor,
    selected: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    Box(
        modifier.clickable(
            interactionSource = remember { MutableInteractionSource() },
            indication = null,
            role = Role.RadioButton,
            onClick = onClick,
        ),
    ) {
        CoverFace(book = book, photo = photo, spine = spine, title = title, modifier = Modifier.fillMaxSize())
        // Only the chosen cover carries a mark, and it sits on the photo: a ring in the top corner
        // of every cover covered the last digit of the year.
        if (selected) {
            SelectMark(
                selected = true,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(12.dp)
                    .border(2.dp, Color.White, CircleShape),
                size = 30.dp,
            )
        }
    }
}

@Composable
private fun CustomCell(picked: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Box(
        modifier
            .clip(CoverShape)
            .background(Stage.Keep)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
                onClick = onClick,
            ),
    ) {
        Icon(
            Icons.Rounded.Add, contentDescription = null, tint = Color(0xFF8E8E93),
            modifier = Modifier.align(Alignment.Center).size(44.dp),
        )
        Box(
            Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 18.dp)
                .clip(androidx.compose.foundation.shape.CircleShape)
                .background(Color(0xFF1B1B1C))
                .padding(horizontal = 14.dp, vertical = 7.dp),
        ) {
            Text(if (picked) stringResource(R.string.cover_custom_selected) else stringResource(R.string.cover_custom), style = Stage.title(13.sp, Color(0xFFEDEDED)))
        }
    }
}

/** Every still photo of the book in a 4-column grid; one tap picks it as the cover. */
@Composable
private fun AllPhotosPage(
    book: BookCollection,
    selectedId: Long,
    onBack: () -> Unit,
    onPick: (Photo) -> Unit,
) {
    val orientation = LocalStageOrientation.current
    val photos = remember(book) { book.photos.filter { !it.isVideo } }
    val ids = remember(selectedId) { setOf(selectedId) }
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize().background(Stage.Paper.bg).systemBarsPadding()) {
        UprightPage(orientation, Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), onClick = onBack)
                    Spacer(Modifier.size(12.dp))
                    Text(stringResource(R.string.cover_pick_photo), style = Stage.title(20.sp, Stage.Paper.ink))
                }
                Spacer(Modifier.height(10.dp))
                PhotoPickGrid(
                    photos = photos,
                    selectedIds = ids,
                    onTap = onPick,
                    columns = if (orientation.isLandscape) 6 else 4,
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    showMarks = false,
                )
            }
        }
    }
}
