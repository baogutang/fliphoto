package app.fliphoto.picker

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import app.fliphoto.stage.StageOrientation

/**
 * Turns a whole page upright when the phone is held sideways.
 *
 * The activity is locked to portrait, so the page is laid out as a wide landscape page (width and
 * height swapped) and then rotated onto the screen. Put system-bar padding outside this box:
 * the bars stay where the hardware puts them.
 */
@Composable
fun UprightPage(
    orientation: StageOrientation,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val w = constraints.maxWidth
        val h = constraints.maxHeight
        val land = orientation.isLandscape
        val childConstraints = if (land) Constraints.fixed(h, w) else Constraints.fixed(w, h)
        val placeables = measurables.map { it.measure(childConstraints) }
        layout(w, h) {
            for (p in placeables) {
                p.placeWithLayer((w - p.width) / 2, (h - p.height) / 2) {
                    rotationZ = orientation.contentRotation
                }
            }
        }
    }
}
