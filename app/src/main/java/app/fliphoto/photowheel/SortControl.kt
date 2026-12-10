package app.fliphoto.photowheel

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.SwapVert
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import androidx.compose.ui.window.PopupPositionProvider
import app.fliphoto.R
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton

@Composable
internal fun BoxScope.WheelSortControl(
    order: PhotoWheelOrder,
    choices: List<PhotoWheelOrder>,
    quarter: Boolean,
    rotation: () -> Float,
    onSelect: (PhotoWheelOrder) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(end = 14.dp, top = 10.dp)) {
        StageIconButton(
            icon = Icons.Rounded.SwapVert,
            contentDescription = stringResource(R.string.cleanup_sort),
            onClick = { open = !open },
            atmosphere = Stage.Night,
            iconRotation = rotation,
        )
        if (open) {
            // The popup is anchored directly below the control. In landscape its displayed bounds
            // swap with the menu, so the window still contains the rotated menu's touch targets.
            Popup(
                popupPositionProvider = SortMenuPosition,
                onDismissRequest = { open = false },
                properties = PopupProperties(focusable = true),
            ) {
                Column(
                    Modifier.turnInPlace(quarter, rotation)
                        .widthIn(min = 160.dp, max = 250.dp)
                        .width(IntrinsicSize.Max)
                        .background(Stage.Night.chromeFill, RoundedCornerShape(18.dp))
                        .selectableGroup().padding(vertical = 4.dp),
                ) {
                    for (choice in choices) {
                        val selected = order == choice
                        val label = when (choice) {
                            PhotoWheelOrder.Date -> R.string.cleanup_sort_date
                            PhotoWheelOrder.Size -> R.string.cleanup_sort_size
                            PhotoWheelOrder.Recommended -> R.string.cleanup_sort_recommended
                        }
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(
                                selected = selected, interactionSource = null, indication = null,
                                role = Role.RadioButton,
                                onClick = {
                                    open = false
                                    if (!selected) onSelect(choice)
                                },
                            ).padding(horizontal = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) {
                                if (selected) Icon(Icons.Rounded.Check, null, tint = Stage.Night.ink)
                            }
                            Text(stringResource(label), style = Stage.title(15.sp, Stage.Night.ink))
                        }
                    }
                }
            }
        }
    }
}


private object SortMenuPosition : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: IntRect,
        windowSize: IntSize,
        layoutDirection: LayoutDirection,
        popupContentSize: IntSize,
    ): IntOffset {
        val width = popupContentSize.width
        val height = popupContentSize.height
        val start = if (layoutDirection == LayoutDirection.Ltr) anchorBounds.right - width else anchorBounds.left
        return IntOffset(
            start.coerceIn(0, (windowSize.width - width).coerceAtLeast(0)),
            anchorBounds.bottom.coerceIn(0, (windowSize.height - height).coerceAtLeast(0)),
        )
    }
}
