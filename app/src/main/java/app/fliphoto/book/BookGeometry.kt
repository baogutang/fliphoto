package app.fliphoto.book

import androidx.compose.runtime.Immutable
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Path
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sign
import kotlin.math.sin

/** Each half page leans toward the reader by this much at rest (the spine sinks a little). */
internal const val FOLD_DEG = 13f

/** Eye distance from the page plane, in flat half-page widths. Larger = flatter perspective. */
internal const val CAMERA_FACTOR = 5f

/**
 * All book measurements for one screen size, in px of the *portrait* frame.
 *
 * Coordinates:
 *  - **Book space**: origin at the spread centre (the middle of the spine), x right, y down.
 *  - **Content (u, v)** of a half page: u is the distance from the spine along the page
 *    (right half 0..h, left half -h..0), v is vertical from the spread centre.
 *  - **Flat spread** (what the painter draws): x 0..[spreadW], y 0..[pageH]; the spine is at x = h.
 *
 * A half page with content angle α is projected with a pinhole camera that sits [d] in front
 * of the spine, looking at the spread centre:
 *   x' = u·cosα / w,  y' = v / w,  w = 1 − u·sinα / d.
 * The right half rests at α = fold, the left half at α = −fold; a turning leaf with leaf angle
 * A ∈ [fold, π − fold] shows its front (right content) with α = A and its back (left content of
 * the next spread) with α = A − π.
 */
@Immutable
internal class BookGeometry(val width: Float, val height: Float) {
    val fold: Float = Math.toRadians(FOLD_DEG.toDouble()).toFloat()
    val sinFold: Float = sin(fold)
    val cosFold: Float = cos(fold)

    /** How much bigger the outer edge looks than the spine at rest. */
    val outerScale: Float = CAMERA_FACTOR / (CAMERA_FACTOR - sinFold)

    /** Visible half width (spine to outer edge) at rest: the spread is 0.84W wide. */
    val visHalfW: Float = 0.42f * width

    /** Visible height at the outer edge; the spine is [pageH] (about 0.615W). */
    val visOuterH: Float = 0.645f * width

    /** Flat half-page width. */
    val h: Float = visHalfW / (cosFold * outerScale)

    /** Flat page height (= visible height at the spine). */
    val pageH: Float = visOuterH / outerScale
    val spreadW: Float = 2f * h
    val d: Float = CAMERA_FACTOR * h

    /** Spread centre in the portrait frame. */
    val centerX: Float = width / 2f
    val centerY: Float = height / 2f

    /** Outer corner radius on the flat page. */
    val cornerR: Float = 0.0385f * width

    /** How much of a neighbouring month shows beyond the outer edge. */
    val peekReveal: Float = 0.07f * width

    /** Leaf angle sweep from resting right to resting left. */
    val sweep: Float = (PI - 2.0 * fold).toFloat()

    fun angleOf(p: Float): Float = fold + p * sweep
    fun pOf(angle: Float): Float = (angle - fold) / sweep

    // ---- projection -------------------------------------------------------------------------

    fun projW(u: Float, alpha: Float): Float = 1f - u * sin(alpha) / d
    fun projX(u: Float, alpha: Float): Float = u * cos(alpha) / projW(u, alpha)
    fun projY(u: Float, v: Float, alpha: Float): Float = v / projW(u, alpha)

    /** Inverse of [projX] for a page with content angle [alpha]. */
    fun unprojU(x: Float, alpha: Float): Float = x / (cos(alpha) + x * sin(alpha) / d)
    fun unprojV(y: Float, u: Float, alpha: Float): Float = y * projW(u, alpha)

    /** Projected x of the point [u] along a leaf at leaf angle [a] (front side). */
    fun leafX(u: Float, a: Float): Float = u * cos(a) * d / (d - u * sin(a))

    /** dX/dA of [leafX]; always negative on the leaf range for u ≤ h. */
    fun leafXSlope(u: Float, a: Float): Float {
        val den = d - u * sin(a)
        return u * d * (u - d * sin(a)) / (den * den)
    }

    /** Leaf angle that puts the point [u] of the leaf at projected x = [x]. */
    fun solveLeafAngle(x: Float, u: Float): Float {
        var lo = fold
        var hi = (PI - fold).toFloat()
        if (x >= leafX(u, lo)) return lo
        if (x <= leafX(u, hi)) return hi
        repeat(26) {
            val mid = (lo + hi) * 0.5f
            if (leafX(u, mid) > x) lo = mid else hi = mid
        }
        return (lo + hi) * 0.5f
    }

    // ---- stacks of neighbouring months --------------------------------------------------------

    /**
     * Scale of a page that sits [slot] places away from the open spread (0 = open, ±1 = the
     * peeking neighbour, ±2 = hidden behind it). [deep] (0..1) opens up deeper stacks in landscape.
     */
    fun slotScale(slot: Float, deep: Float): Float {
        val a = abs(slot)
        val near = min(a, 1f)
        val far = (a - 1f).coerceIn(0f, 3f)
        return 1f - 0.085f * near - (0.05f - 0.035f * deep) * far
    }

    /** Horizontal shift of a page at [slot] so its outer edge reveals [peekReveal]. */
    fun slotDx(slot: Float, deep: Float): Float {
        if (slot == 0f) return 0f
        val a = abs(slot)
        val reveal = peekReveal * min(a, 1f) + 0.032f * width * deep * (a - 1f).coerceIn(0f, 3f)
        return sign(slot) * (visHalfW * (1f - slotScale(slot, deep)) + reveal)
    }

    // ---- shapes ---------------------------------------------------------------------------------

    /** Right half page in content coords: square at the spine, rounded outside. */
    val rightShape: Path = Path().apply {
        addRoundRect(
            RoundRect(
                rect = Rect(0f, -pageH / 2f, h, pageH / 2f),
                topLeft = CornerRadius.Zero,
                topRight = CornerRadius(cornerR),
                bottomRight = CornerRadius(cornerR),
                bottomLeft = CornerRadius.Zero,
            ),
        )
    }

    /** Left half page in content coords. */
    val leftShape: Path = Path().apply {
        addRoundRect(
            RoundRect(
                rect = Rect(-h, -pageH / 2f, 0f, pageH / 2f),
                topLeft = CornerRadius(cornerR),
                topRight = CornerRadius.Zero,
                bottomRight = CornerRadius.Zero,
                bottomLeft = CornerRadius(cornerR),
            ),
        )
    }

    /** Whole flat spread (painter coords), all four corners rounded. */
    val spreadShape: Path = Path().apply {
        addRoundRect(RoundRect(Rect(0f, 0f, spreadW, pageH), CornerRadius(cornerR)))
    }
}
