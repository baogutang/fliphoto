package app.fliphoto.picker

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.fliphoto.data.Photo

/**
 * Plain photo grid used wherever a photo has to be picked: one tap picks (cover), or taps toggle
 * (new book). [selectedIds] marks the picked ones. Stable keys, thumbnails at cell size.
 */
@Composable
fun PhotoPickGrid(
    photos: List<Photo>,
    selectedIds: Set<Long>,
    onTap: (Photo) -> Unit,
    modifier: Modifier = Modifier,
    columns: Int = 4,
    gap: Dp = 3.dp,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    showMarks: Boolean = true,
) {
    BoxWithConstraints(modifier) {
        val density = LocalDensity.current
        val cellPx = remember(maxWidth, columns, gap, density) {
            with(density) { ((maxWidth - gap * (columns - 1)) / columns).roundToPx() }.coerceIn(96, 680)
        }
        val state = rememberLazyGridState()
        LazyVerticalGrid(
            columns = GridCells.Fixed(columns),
            state = state,
            modifier = Modifier.fillMaxSize(),
            contentPadding = contentPadding,
            horizontalArrangement = Arrangement.spacedBy(gap),
            verticalArrangement = Arrangement.spacedBy(gap),
        ) {
            items(photos, key = { it.id }, contentType = { 0 }) { photo ->
                val on = photo.id in selectedIds
                val click = remember(photo) { { onTap(photo) } }
                Box(
                    Modifier
                        .aspectRatio(1f)
                        .clip(RoundedCornerShape(4.dp))
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            role = Role.Button,
                            onClick = click,
                        ),
                ) {
                    PhotoThumb(photo, cellPx, Modifier.fillMaxSize())
                    if (on) Box(Modifier.fillMaxSize().background(Color(0x33000000)))
                    if (showMarks) {
                        SelectMark(on, Modifier.align(Alignment.TopEnd).padding(6.dp), size = 22.dp)
                    }
                }
            }
        }
    }
}
