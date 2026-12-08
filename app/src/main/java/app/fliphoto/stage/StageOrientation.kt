package app.fliphoto.stage

import android.view.OrientationEventListener
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext

/**
 * The Activity is locked to portrait. Screens that support landscape rotate their own
 * content, driven by the accelerometer, so the wheel / book never go through a system
 * rotation (which would tear the scene down and rebuild it).
 *
 * [contentRotation] is the angle (degrees, clockwise positive, as used by
 * `graphicsLayer.rotationZ`) to apply to content so it appears upright to the viewer.
 */
enum class StageOrientation(val contentRotation: Float) {
    Portrait(0f),
    /** Device rotated counter-clockwise (top edge points left). Content turns +90°. */
    LandscapeLeft(90f),
    /** Device rotated clockwise (top edge points right). Content turns -90°. */
    LandscapeRight(-90f);

    val isLandscape: Boolean get() = this != Portrait
}

val LocalStageOrientation = compositionLocalOf { StageOrientation.Portrait }

/**
 * Sensor-driven orientation with hysteresis. Upside-down portrait is ignored.
 * [forced] lets the debug lab and tests pin an orientation without tilting the device.
 */
@Composable
fun rememberStageOrientation(forced: StageOrientation? = null): StageOrientation {
    if (forced != null) return forced
    val context = LocalContext.current
    var orientation by remember { mutableStateOf(StageOrientation.Portrait) }
    DisposableEffect(context) {
        val listener = object : OrientationEventListener(context.applicationContext) {
            override fun onOrientationChanged(degrees: Int) {
                if (degrees == ORIENTATION_UNKNOWN) return
                // degrees: 0 = upright, 90 = device rotated clockwise, 270 = counter-clockwise.
                val next = when (orientation) {
                    StageOrientation.Portrait -> when (degrees) {
                        in 60..120 -> StageOrientation.LandscapeRight
                        in 240..300 -> StageOrientation.LandscapeLeft
                        else -> StageOrientation.Portrait
                    }
                    StageOrientation.LandscapeRight -> when {
                        degrees <= 30 || degrees >= 330 -> StageOrientation.Portrait
                        degrees in 240..300 -> StageOrientation.LandscapeLeft
                        else -> StageOrientation.LandscapeRight
                    }
                    StageOrientation.LandscapeLeft -> when {
                        degrees <= 30 || degrees >= 330 -> StageOrientation.Portrait
                        degrees in 60..120 -> StageOrientation.LandscapeRight
                        else -> StageOrientation.LandscapeLeft
                    }
                }
                if (next != orientation) orientation = next
            }
        }
        if (listener.canDetectOrientation()) listener.enable()
        onDispose { listener.disable() }
    }
    return orientation
}

/**
 * Animated version of [StageOrientation.contentRotation], always taking the short way round.
 * Read `.value` inside `graphicsLayer {}` only.
 */
@Composable
fun animateStageRotation(orientation: StageOrientation): State<Float> {
    val anim = remember { Animatable(orientation.contentRotation) }
    LaunchedEffect(orientation) {
        anim.animateTo(
            orientation.contentRotation,
            spring(dampingRatio = 0.82f, stiffness = 180f),
        )
    }
    return anim.asState()
}
