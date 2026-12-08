package app.fliphoto.stage

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * The only two chrome controls in the app: a round icon button and a pill.
 * Hit target is at least 48dp. Press feedback is a quick scale, no ripple.
 *
 * [iconRotation] lets landscape screens keep the button where it is and turn only the glyph.
 */
@Composable
fun StageIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    atmosphere: Stage.Atmosphere = Stage.Paper,
    size: Dp = 44.dp,
    iconRotation: () -> Float = { 0f },
    tint: Color = atmosphere.chromeInk,
    fill: Color = atmosphere.chromeFill,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 600f),
        label = "chromePress",
    )
    Box(
        modifier = modifier
            .defaultMinSize(48.dp, 48.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .clickable(
                interactionSource = interaction,
                indication = null,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(size)
                .shadow(
                    elevation = if (atmosphere.isDark) 0.dp else 10.dp,
                    shape = CircleShape,
                    ambientColor = atmosphere.chromeShadow,
                    spotColor = atmosphere.chromeShadow,
                )
                .clip(CircleShape)
                .background(fill),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                tint = tint,
                modifier = Modifier
                    .size(size * 0.5f)
                    .graphicsLayer { rotationZ = iconRotation() },
            )
        }
    }
}

@Composable
fun StagePill(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    atmosphere: Stage.Atmosphere = Stage.Paper,
    icon: ImageVector? = null,
    fill: Color = atmosphere.chromeFill,
    ink: Color = atmosphere.chromeInk,
    height: Dp = 44.dp,
    minWidth: Dp = Dp.Unspecified,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.95f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 600f),
        label = "pillPress",
    )
    Box(
        modifier = modifier
            .defaultMinSize(minHeight = 48.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .clickable(
                interactionSource = interaction,
                indication = null,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .defaultMinSize(minWidth = minWidth, minHeight = height)
                .shadow(
                    elevation = if (atmosphere.isDark) 0.dp else 10.dp,
                    shape = CircleShape,
                    ambientColor = atmosphere.chromeShadow,
                    spotColor = atmosphere.chromeShadow,
                )
                .clip(CircleShape)
                .background(fill)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        ) {
            if (icon != null) {
                Icon(icon, contentDescription = null, tint = ink, modifier = Modifier.size(18.dp))
            }
            Text(
                text = text,
                style = Stage.title(15.sp, ink),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(vertical = 4.dp),
            )
        }
    }
}
