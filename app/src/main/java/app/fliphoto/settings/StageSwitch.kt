package app.fliphoto.settings

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.fliphoto.stage.Stage

/** On/off switch in the stage palette: grey track, green when on, white knob that springs across. */
@Composable
fun StageSwitch(checked: Boolean, onCheckedChange: (Boolean) -> Unit, label: String, modifier: Modifier = Modifier) {
    val t = animateFloatAsState(
        targetValue = if (checked) 1f else 0f,
        animationSpec = spring(dampingRatio = 0.75f, stiffness = 520f),
        label = "switch",
    )
    Box(
        modifier = modifier
            .size(width = 56.dp, height = 48.dp)
            .semantics { contentDescription = label }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Switch,
            ) { onCheckedChange(!checked) },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(width = 52.dp, height = 32.dp)
                .drawBehind {
                    val p = t.value
                    drawRoundRect(
                        color = lerp(Color(0xFFD6D6D9), Stage.Selected, p.coerceIn(0f, 1f)),
                        cornerRadius = CornerRadius(size.height / 2f),
                    )
                    val r = size.height / 2f - 3.dp.toPx()
                    val x = (size.height / 2f) + (size.width - size.height) * p
                    drawCircle(Color(0x22000000), radius = r + 1.dp.toPx(), center = Offset(x, size.height / 2f + 1.dp.toPx()))
                    drawCircle(Color.White, radius = r, center = Offset(x, size.height / 2f))
                },
        )
    }
}
