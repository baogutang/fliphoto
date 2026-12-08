package app.fliphoto.compare

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.picker.UprightPage
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import coil.compose.AsyncImage
import coil.request.ImageRequest

internal data class Comparison(
    val first: Photo,
    val second: Photo,
    val sharpness: Map<Long, Float>,
)

@Stable
private class CompareTransform {
    var zoom by mutableFloatStateOf(1f)
        private set
    var x by mutableFloatStateOf(0f)
        private set
    var y by mutableFloatStateOf(0f)
        private set

    fun update(panX: Float, panY: Float, focusX: Float, focusY: Float, factor: Float) {
        val next = (zoom * factor).coerceIn(1f, 5f)
        val ratio = next / zoom
        val limit = (next - 1f) / 2f
        x = (x * ratio + focusX * (1f - ratio) + panX).coerceIn(-limit, limit)
        y = (y * ratio + focusY * (1f - ratio) + panY).coerceIn(-limit, limit)
        zoom = next
    }
}

@Composable
internal fun PhotoCompareScreen(
    pair: Comparison,
    onBack: () -> Unit,
    active: Boolean = true,
    onKeep: (Photo) -> Unit,
) {
    BackHandler(enabled = active, onBack = onBack)
    val orientation = LocalStageOrientation.current
    val transform = remember(pair.first.id, pair.second.id) { CompareTransform() }
    val aSharp = pair.sharpness[pair.first.id]
    val bSharp = pair.sharpness[pair.second.id]
    val sharper = when {
        aSharp == null || bSharp == null || aSharp == bSharp -> null
        aSharp > bSharp -> pair.first.id
        else -> pair.second.id
    }
    val larger = when {
        pair.first.sizeBytes > pair.second.sizeBytes -> pair.first.id
        pair.second.sizeBytes > pair.first.sizeBytes -> pair.second.id
        else -> null
    }
    UprightPage(
        orientation,
        Modifier.fillMaxSize().background(Stage.Night.bg)
            .pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } }
            .statusBarsPadding().navigationBarsPadding(),
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), onBack, atmosphere = Stage.Night)
                Text(stringResource(R.string.cleanup_compare), style = Stage.title(20.sp, Stage.Night.ink))
            }
            if (orientation.isLandscape) {
                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    ComparePane(pair.first, 1, sharper, larger, transform, onKeep, Modifier.weight(1f))
                    ComparePane(pair.second, 2, sharper, larger, transform, onKeep, Modifier.weight(1f))
                }
            } else {
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ComparePane(pair.first, 1, sharper, larger, transform, onKeep, Modifier.weight(1f))
                    ComparePane(pair.second, 2, sharper, larger, transform, onKeep, Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun ComparePane(
    photo: Photo,
    number: Int,
    sharper: Long?,
    larger: Long?,
    transform: CompareTransform,
    onKeep: (Photo) -> Unit,
    modifier: Modifier,
) {
    val sizeLabel = rememberLocalizedFormats().size(photo.sizeBytes)
    val details = when (photo.id) {
        sharper -> if (sharper == larger) R.string.cleanup_compare_both else R.string.cleanup_compare_sharper
        larger -> R.string.cleanup_compare_larger
        else -> null
    }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        BoxWithConstraints(
            Modifier.fillMaxWidth().weight(1f).clipToBounds()
                .pointerInput(transform) {
                    detectTransformGestures { centroid, pan, zoom, _ ->
                        val w = size.width.toFloat().coerceAtLeast(1f)
                        val h = size.height.toFloat().coerceAtLeast(1f)
                        transform.update(pan.x / w, pan.y / h, centroid.x / w - 0.5f, centroid.y / h - 0.5f, zoom)
                    }
                },
        ) {
            val context = LocalContext.current
            val density = androidx.compose.ui.platform.LocalDensity.current
            val edge = with(density) { (maxOf(maxWidth, maxHeight).roundToPx() * 2).coerceIn(1, 2048) }
            val request = remember(context, photo.uri, edge) {
                ImageRequest.Builder(context).data(photo.uri).size(edge).build()
            }
            AsyncImage(
                model = request,
                contentDescription = stringResource(R.string.cleanup_compare_photo, number),
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().graphicsLayer {
                    scaleX = transform.zoom
                    scaleY = transform.zoom
                    translationX = transform.x * size.width
                    translationY = transform.y * size.height
                },
            )
        }
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f).padding(end = 8.dp)) {
                Text(sizeLabel, style = Stage.body(14.sp, Stage.Night.ink))
                if (details != null) Text(stringResource(details), style = Stage.title(13.sp, Stage.Night.ink))
            }
            StagePill(
                stringResource(R.string.cleanup_compare_keep),
                onClick = { onKeep(photo) },
                atmosphere = Stage.Night,
            )
        }
    }
}
