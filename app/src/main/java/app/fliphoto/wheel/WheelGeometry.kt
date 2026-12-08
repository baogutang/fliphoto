package app.fliphoto.wheel

import androidx.compose.runtime.Immutable
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/**
 * Geometry of the two-ring wheel. All lengths are fractions of the wheel's width W, except
 * [centerY] which is a fraction of its height H. Coordinates are portrait wheel-local pixels:
 * x to the right, y down, origin at the wheel's top-left.
 *
 * Item `i` at wheel position `p` (fractional index) has `d = i - p`. On a ring with centre
 * `(cx, cy)`, radius `R` and spacing `s` degrees, its angle is `θ = d·s`, its centre is
 * `(cx + R·cosθ, cy + R·sinθ)` and it is turned by `θ` (clockwise below the focus).
 *
 * Every function here is pure (no Compose, no allocation) so it can run inside
 * `graphicsLayer {}` every frame and be checked by hand.
 */
@Immutable
data class WheelGeometry(
    /** x of the focused item's centre (× W). The ring centre is at `itemFocusX - itemRadius`. */
    val itemFocusX: Float = 0.683f,
    /** Item ring radius (× W). */
    val itemRadius: Float = 1.77f,
    /** Angle between neighbouring items, degrees. */
    val itemSpacingDeg: Float = 19.7f,
    /** x of the focused label's centre (× W). */
    val labelFocusX: Float = 0.25f,
    /** Label ring radius (× W). */
    val labelRadius: Float = 1.74f,
    /** Angle between neighbouring labels, degrees. */
    val labelSpacingDeg: Float = 11.8f,
    /** y of both ring centres (× H). */
    val centerY: Float = 0.5f,
    /** ▶ pointer centre x (× W); y is [centerY]. */
    val pointerX: Float = 0.085f,
    /** Scale of the focused item (|d| = 0); eases to 1 at |d| = 1. */
    val focusedItemScale: Float = 1.08f,
    /** Scale of the focused label (|d| = 0); eases to 1 at |d| = 1. */
    val focusedLabelScale: Float = 1.12f,
    /** Label opacity at |d| = 1, 2, 3 (1.0 at the focus, 0 beyond 4). */
    val labelAlpha1: Float = 0.55f,
    val labelAlpha2: Float = 0.30f,
    val labelAlpha3: Float = 0.14f,
    /**
     * Blur radius of far labels (× W), reached at |d| = 3; starts at |d| = 1.5. API 31+ only.
     * Off by default: the fade already pushes far labels back, and a blur on every far label
     * costs GPU time each frame while the wheel turns (≈0.0045 looks right if wanted).
     */
    val farLabelBlur: Float = 0f,
    /** How many items before and after the focus are composed. */
    val composeRadius: Int = 3,
) {
    private val itemSpacingRad: Float get() = Math.toRadians(itemSpacingDeg.toDouble()).toFloat()
    private val labelSpacingRad: Float get() = Math.toRadians(labelSpacingDeg.toDouble()).toFloat()

    // ---------------------------------------------------------------- item ring

    /** Item rotation in degrees (clockwise positive, as `graphicsLayer.rotationZ`). */
    fun itemAngleDeg(d: Float): Float = d * itemSpacingDeg

    fun itemCenterX(d: Float, w: Float): Float =
        (itemFocusX - itemRadius) * w + itemRadius * w * cos(d * itemSpacingRad)

    fun itemCenterY(d: Float, w: Float, h: Float): Float =
        centerY * h + itemRadius * w * sin(d * itemSpacingRad)

    /** Finger travel (px) that moves the wheel by one item: `R·sin(spacing)` (≈ 0.597 W). */
    fun pitchPx(w: Float): Float = itemRadius * w * sin(itemSpacingRad)

    fun itemScale(d: Float): Float = 1f + (focusedItemScale - 1f) * focusWeight(d)

    // --------------------------------------------------------------- label ring

    fun labelAngleDeg(d: Float): Float = d * labelSpacingDeg

    fun labelCenterX(d: Float, w: Float): Float =
        (labelFocusX - labelRadius) * w + labelRadius * w * cos(d * labelSpacingRad)

    fun labelCenterY(d: Float, w: Float, h: Float): Float =
        centerY * h + labelRadius * w * sin(d * labelSpacingRad)

    fun labelScale(d: Float): Float = 1f + (focusedLabelScale - 1f) * focusWeight(d)

    /** 1.0 at the focus, [labelAlpha1] at |d| = 1, [labelAlpha2] at 2, [labelAlpha3] at 3, 0 at 4. */
    fun labelAlpha(d: Float): Float {
        val a = abs(d)
        return when {
            a <= 1f -> lerp(1f, labelAlpha1, a)
            a <= 2f -> lerp(labelAlpha1, labelAlpha2, a - 1f)
            a <= 3f -> lerp(labelAlpha2, labelAlpha3, a - 2f)
            a <= 4f -> lerp(labelAlpha3, 0f, a - 3f)
            else -> 0f
        }
    }

    /** Blur radius in px for a label at distance d (0 until |d| = 1.5). */
    fun labelBlurPx(d: Float, w: Float): Float {
        val a = abs(d)
        if (a <= 1.5f) return 0f
        return farLabelBlur * w * ((a - 1.5f) / 1.5f).coerceAtMost(1f)
    }

    // ------------------------------------------------------------------ helpers

    /** Smooth 1 → 0 as |d| goes 0 → 1 (smoothstep), 0 beyond. */
    fun focusWeight(d: Float): Float {
        val t = (1f - abs(d)).coerceIn(0f, 1f)
        return t * t * (3f - 2f * t)
    }

    private fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t
}

/** Size of the box every wheel item is laid out in, as fractions of the wheel width W. */
@Immutable
data class WheelItemBox(val width: Float, val height: Float)
