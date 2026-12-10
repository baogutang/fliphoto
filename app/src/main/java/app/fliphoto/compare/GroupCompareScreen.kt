package app.fliphoto.compare

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.detail.DetailBackStep
import app.fliphoto.detail.detailBackStep
import app.fliphoto.picker.UprightPage
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.rememberLocalizedFormats

/**
 * A whole group side by side, two photos at a time: each pane steps through the group on its own
 * (‹ ›, never onto the photo the other pane shows), zoom and pan stay in step across both panes
 * and across steps, and each photo can be switched between 留着 and 待删 right here.
 */
@Composable
internal fun GroupCompareScreen(
    photos: List<Photo>,
    bestId: Long,
    title: String,
    bestIsSharpest: Boolean,
    isPending: (Long) -> Boolean,
    onToggle: (Photo) -> Unit,
    onBack: () -> Unit,
    active: Boolean = true,
) {
    val orientation = LocalStageOrientation.current
    val scope = rememberCoroutineScope()
    val transform = remember(photos) { CompareTransform() }
    val start = remember(photos, bestId) { photos.indexOfFirst { it.id == bestId }.coerceAtLeast(0) }
    var first by remember(photos) { mutableIntStateOf(start) }
    var second by remember(photos) { mutableIntStateOf(if (start == 0) 1.coerceAtMost(photos.lastIndex) else 0) }
    val back: () -> Unit = {
        when (detailBackStep(infoShown = false, zoomed = transform.isZoomed)) {
            DetailBackStep.ZoomOut -> transform.launchAnimation(scope) { transform.zoomOut() }
            else -> onBack()
        }
    }
    BackHandler(enabled = active, onBack = back)
    if (photos.size < 2) return
    val a = photos[first.coerceIn(0, photos.lastIndex)]
    val b = photos[second.coerceIn(0, photos.lastIndex)]
    val larger = when {
        a.sizeBytes > b.sizeBytes -> a.id
        b.sizeBytes > a.sizeBytes -> b.id
        else -> null
    }
    fun step(from: Int, other: Int, by: Int): Int {
        var i = from
        repeat(photos.size) {
            i = (i + by + photos.size) % photos.size
            if (i != other) return i
        }
        return from
    }
    UprightPage(
        orientation,
        Modifier.fillMaxSize().background(Stage.Night.bg)
            .pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } }
            .statusBarsPadding().navigationBarsPadding(),
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), back, atmosphere = Stage.Night)
                Text(title, style = Stage.title(20.sp, Stage.Night.ink))
            }
            val pane: @Composable (Photo, Int, Int, (Int) -> Unit, Modifier) -> Unit = { photo, slot, index, move, modifier ->
                ComparePane(photo, slot, transform, scope, isPending(photo.id), modifier) {
                    GroupFooter(
                        photo = photo,
                        position = index + 1,
                        total = photos.size,
                        bestTag = when {
                            photo.id != bestId -> null
                            bestIsSharpest -> R.string.cleanup_compare_best
                            else -> R.string.cleanup_compare_suggested
                        },
                        larger = photo.id == larger,
                        canStep = photos.size > 2,
                        pending = isPending(photo.id),
                        onStep = move,
                        onToggle = { onToggle(photo) },
                    )
                }
            }
            if (orientation.isLandscape) {
                Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    pane(a, 1, first, { first = step(first, second, it) }, Modifier.weight(1f))
                    pane(b, 2, second, { second = step(second, first, it) }, Modifier.weight(1f))
                }
            } else {
                Column(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    pane(a, 1, first, { first = step(first, second, it) }, Modifier.weight(1f))
                    pane(b, 2, second, { second = step(second, first, it) }, Modifier.weight(1f))
                }
            }
        }
    }
}

/** ‹ 2 / 5 › with the photo's size and tags, and the 留着 | 待删 switch. */
@Composable
private fun GroupFooter(
    photo: Photo,
    position: Int,
    total: Int,
    @StringRes bestTag: Int?,
    larger: Boolean,
    canStep: Boolean,
    pending: Boolean,
    onStep: (Int) -> Unit,
    onToggle: () -> Unit,
) {
    val formats = rememberLocalizedFormats()
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        StageIconButton(
            Icons.AutoMirrored.Rounded.KeyboardArrowLeft, stringResource(R.string.cleanup_compare_previous),
            onClick = { if (canStep) onStep(-1) }, atmosphere = Stage.Night, size = 40.dp,
            modifier = Modifier.alpha(if (canStep) 1f else 0.3f),
        )
        Column(Modifier.weight(1f).padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                formats.digits(position) + " / " + formats.digits(total) + " · " + formats.size(photo.sizeBytes),
                style = Stage.body(13.sp, Stage.Night.ink), textAlign = TextAlign.Center, maxLines = 1,
            )
            val tags = listOfNotNull(
                bestTag?.let { stringResource(it) },
                if (larger) stringResource(R.string.cleanup_compare_larger) else null,
            )
            if (tags.isNotEmpty()) {
                Text(tags.joinToString(" · "), style = Stage.title(12.sp, Stage.Night.ink), textAlign = TextAlign.Center, maxLines = 1)
            }
        }
        StageIconButton(
            Icons.AutoMirrored.Rounded.KeyboardArrowRight, stringResource(R.string.cleanup_compare_next),
            onClick = { if (canStep) onStep(1) }, atmosphere = Stage.Night, size = 40.dp,
            modifier = Modifier.alpha(if (canStep) 1f else 0.3f),
        )
        Row(
            Modifier.padding(start = 6.dp).clip(CircleShape).background(Stage.Night.chromeFill),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Segment(stringResource(R.string.keep), selected = !pending, fill = Color.White, ink = Stage.Night.bg) { if (pending) onToggle() }
            Segment(stringResource(R.string.cleanup_badge_pending), selected = pending, fill = Stage.Delete, ink = Color.White) { if (!pending) onToggle() }
        }
    }
}

@Composable
private fun Segment(text: String, selected: Boolean, fill: Color, ink: Color, onClick: () -> Unit) {
    Text(
        text,
        style = Stage.title(14.sp, if (selected) ink else Stage.Night.inkSoft),
        textAlign = TextAlign.Center,
        modifier = Modifier
            .semantics { this.selected = selected }
            .clickable(interactionSource = null, indication = null, role = Role.RadioButton, onClick = onClick)
            .heightIn(min = 44.dp)
            .widthIn(min = 52.dp)
            .clip(CircleShape)
            .background(if (selected) fill else Color.Transparent)
            .wrapContentHeight()
            .padding(horizontal = 12.dp),
    )
}
