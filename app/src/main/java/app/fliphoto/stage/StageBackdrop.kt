package app.fliphoto.stage

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.translate

/**
 * One soft light blob. Positions and radius are fractions of the stage width
 * (y is a fraction of the stage height).
 *
 * [drift] scales the backdrop's [PaperBackdrop] `shift` for this blob: 0 keeps it pinned
 * (e.g. the warm glow behind the focused wheel label), 1 follows the shift fully.
 */
@Immutable
data class StageBlob(
    val color: Color,
    val x: Float,
    val y: Float,
    val radius: Float,
    val alpha: Float = 0.9f,
    val drift: Float = 1f,
)

/**
 * The Paper stage: flat #F5F5F5 with a few very soft colour blobs.
 *
 * The gradients are built once per size; [shift] (px) is read during draw only, so tying it
 * to a wheel position costs one re-draw of this layer per frame and no recomposition.
 */
@Composable
fun PaperBackdrop(
    modifier: Modifier = Modifier,
    blobs: List<StageBlob> = DefaultBookBlobs,
    shift: () -> Offset = { Offset.Zero },
) {
    Spacer(
        modifier
            .fillMaxSize()
            .drawWithCache {
                val w = size.width
                val brushes = Array(blobs.size) { i ->
                    val b = blobs[i]
                    Brush.radialGradient(
                        0f to b.color.copy(alpha = b.alpha),
                        0.45f to b.color.copy(alpha = b.alpha * 0.55f),
                        1f to b.color.copy(alpha = 0f),
                        center = Offset.Zero,
                        radius = w * b.radius,
                    )
                }
                onDrawBehind {
                    drawRect(Stage.Paper.bg)
                    val s = shift()
                    for (i in blobs.indices) {
                        val b = blobs[i]
                        val r = w * b.radius
                        translate(w * b.x + s.x * b.drift, size.height * b.y + s.y * b.drift) {
                            drawCircle(brush = brushes[i], radius = r, center = Offset.Zero)
                        }
                    }
                }
            },
    )
}

/** Blob layout used behind the open book (violet behind the title, lemon and pink below). */
val DefaultBookBlobs: List<StageBlob> = listOf(
    StageBlob(Stage.BlobViolet, x = 0.40f, y = 0.275f, radius = 0.26f),
    StageBlob(Stage.BlobLemon, x = 0.58f, y = 0.36f, radius = 0.24f, alpha = 0.8f),
    StageBlob(Stage.BlobViolet, x = 0.56f, y = 0.66f, radius = 0.26f, alpha = 0.55f),
    StageBlob(Stage.BlobLemon, x = 0.40f, y = 0.75f, radius = 0.26f, alpha = 0.85f),
    StageBlob(Stage.BlobPink, x = 0.55f, y = 0.855f, radius = 0.22f),
)

/**
 * Blob layout behind the home book wheel: a warm glow pinned behind the focused label, violet
 * above it, pink and lemon below, all very soft.
 */
val HomeWheelBlobs: List<StageBlob> = listOf(
    StageBlob(Stage.BlobPeach, x = 0.33f, y = 0.53f, radius = 0.33f, alpha = 0.85f, drift = 0f),
    StageBlob(Stage.BlobViolet, x = 0.36f, y = 0.275f, radius = 0.24f, alpha = 0.80f),
    StageBlob(Stage.BlobLemon, x = 0.60f, y = 0.38f, radius = 0.17f, alpha = 0.70f, drift = 0.6f),
    StageBlob(Stage.BlobPink, x = 0.64f, y = 0.635f, radius = 0.20f, alpha = 0.60f, drift = 0.8f),
    StageBlob(Stage.BlobLemon, x = 0.30f, y = 0.755f, radius = 0.23f, alpha = 0.80f),
    StageBlob(Stage.BlobPink, x = 0.58f, y = 0.885f, radius = 0.18f, alpha = 0.45f, drift = 0.6f),
)
