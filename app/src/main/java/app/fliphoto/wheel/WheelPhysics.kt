package app.fliphoto.wheel

import kotlin.math.abs
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sign
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Wheel motion, in item units (1.0 = one item) and seconds. Pure Kotlin, no Compose.
 *
 * Positions here are "raw": inside `[0, maxIndex]` raw equals what is shown; beyond the ends
 * the shown position is [WheelPhysics.rubber] of the raw one, so a drag or a spring past the
 * end feels like pressing into something soft.
 */
internal interface WheelCurve {
    /** Value at [t] seconds after the start. */
    fun value(t: Float): Float
    fun velocity(t: Float): Float
    fun isFinished(t: Float): Boolean
    /** Exact resting value. */
    val end: Float
}

/**
 * Snapping fling: `x(t) = x0 + D·(1 − (1 − t/T)³)` with `T = 3·|D| / |v0|`.
 * Starts exactly at the release velocity, decelerates smoothly and lands on `x0 + D` with zero
 * velocity at a finite time. The shape is close to Android's spline fling (same distance and
 * duration within a few percent), stretched so that it stops on a whole item.
 */
internal class LandingCurve(private val x0: Float, private val dist: Float, v0: Float) : WheelCurve {
    val duration: Float = (3f * abs(dist) / abs(v0)).coerceIn(0.05f, 4f)
    override val end: Float = x0 + dist

    override fun value(t: Float): Float {
        val u = (t / duration).coerceIn(0f, 1f)
        val r = 1f - u
        return x0 + dist * (1f - r * r * r)
    }

    override fun velocity(t: Float): Float {
        val u = (t / duration).coerceIn(0f, 1f)
        val r = 1f - u
        return 3f * dist * r * r / duration
    }

    override fun isFinished(t: Float): Boolean = t >= duration

    /** Time at which the curve passes [x] (must lie between start and end). */
    fun timeAt(x: Float): Float {
        val f = ((x - x0) / dist).coerceIn(0f, 1f)
        return (1f - cbrt(1f - f)) * duration
    }
}

/** Damped spring (mass 1) from [x0] with [v0] towards [target]. 0 < [zeta] ≤ 1. */
internal class SpringCurve(
    x0: Float,
    private val v0: Float,
    private val target: Float,
    private val omega: Float,
    private val zeta: Float,
) : WheelCurve {
    private val e0 = x0 - target
    private val underdamped = zeta < 0.999f
    private val wd = if (underdamped) omega * sqrt(1f - zeta * zeta) else 0f
    private val b = if (underdamped) (v0 + zeta * omega * e0) / wd else v0 + omega * e0
    override val end: Float = target

    private fun err(t: Float): Float = if (underdamped) {
        exp(-zeta * omega * t) * (e0 * cos(wd * t) + b * sin(wd * t))
    } else {
        exp(-omega * t) * (e0 + b * t)
    }

    override fun value(t: Float): Float = target + err(t)

    override fun velocity(t: Float): Float = if (underdamped) {
        val k = exp(-zeta * omega * t)
        val c = cos(wd * t)
        val s = sin(wd * t)
        k * (-zeta * omega * (e0 * c + b * s) + (-e0 * wd * s + b * wd * c))
    } else {
        exp(-omega * t) * (b - omega * (e0 + b * t))
    }

    override fun isFinished(t: Float): Boolean =
        t > 0.02f && abs(err(t)) < 0.0006f && abs(velocity(t)) < 0.02f || t > 3f
}

/** [first] until [switchAt] seconds, then [second] (whose own clock starts at the switch). */
internal class ChainedCurve(
    private val first: WheelCurve,
    private val switchAt: Float,
    private val second: WheelCurve,
) : WheelCurve {
    override val end: Float get() = second.end
    override fun value(t: Float): Float = if (t < switchAt) first.value(t) else second.value(t - switchAt)
    override fun velocity(t: Float): Float = if (t < switchAt) first.velocity(t) else second.velocity(t - switchAt)
    override fun isFinished(t: Float): Boolean = t >= switchAt && second.isFinished(t - switchAt)
}

internal object WheelPhysics {

    /** Rubber band: initial resistance (shown / dragged) past either end. */
    const val RubberSlope = 0.35f
    /** Rubber band: the shown overscroll never exceeds this many items. */
    private const val RubberLimit = 2f

    /** Shown overscroll for a raw overscroll [over] ≥ 0. Slope [RubberSlope] at 0, saturates at [RubberLimit]. */
    fun rubber(over: Float): Float = RubberLimit * (1f - 1f / (over * RubberSlope / RubberLimit + 1f))

    /** Inverse of [rubber]. */
    fun unrubber(shown: Float): Float {
        val s = shown.coerceIn(0f, RubberLimit * 0.999f)
        return (RubberLimit / RubberSlope) * (1f / (1f - s / RubberLimit) - 1f)
    }

    /** Raw → shown position for a wheel whose valid range is `[0, maxIndex]`. */
    fun display(raw: Float, maxIndex: Float): Float = when {
        raw < 0f -> -rubber(-raw)
        raw > maxIndex -> maxIndex + rubber(raw - maxIndex)
        else -> raw
    }

    /** Shown → raw position (inverse of [display]). */
    fun undisplay(shown: Float, maxIndex: Float): Float = when {
        shown < 0f -> -unrubber(-shown)
        shown > maxIndex -> maxIndex + unrubber(shown - maxIndex)
        else -> shown
    }

    /** Spring used to come to rest on a detent. */
    fun settle(x0: Float, v0: Float, target: Float, stiffness: Float, damping: Float): WheelCurve =
        SpringCurve(x0, v0, target, sqrt(stiffness), damping.coerceIn(0.05f, 1f))

    /**
     * Plans the motion after the finger lifts.
     *
     * @param x0 raw position at release
     * @param v0 velocity at release, items per second (positive = towards higher indices)
     * @param natural distance (items, signed like the fling) a free fling would travel
     * @param maxIndex last valid index (0 for one item)
     */
    fun planFling(
        x0: Float,
        v0: Float,
        natural: Float,
        maxIndex: Float,
        stiffness: Float,
        damping: Float,
    ): WheelCurve {
        // Released past an end: go back unless flung clearly back into range.
        if (x0 < 0f || x0 > maxIndex) {
            val bound = x0.coerceIn(0f, maxIndex)
            val inward = sign(bound - x0)
            if (sign(v0) != inward || abs(v0) < 1.5f) return settle(x0, v0, bound, stiffness, damping)
        }

        val naturalEnd = x0 + natural
        val target = naturalEnd.roundToInt().toFloat()
        val clamped = target.coerceIn(0f, maxIndex)

        if (target == clamped) {
            val dist = target - x0
            // Short hops and anything pointing against the fling settle on the spring.
            return if (abs(dist) >= 1.5f && sign(dist) == sign(v0) && abs(v0) > 0.5f) {
                LandingCurve(x0, dist, v0)
            } else {
                settle(x0, v0, target, stiffness, damping)
            }
        }

        // The free fling would run past an end. Fly the natural curve until the end, then let
        // the spring (shown through the rubber band) absorb what is left.
        val toBound = clamped - x0
        if (abs(toBound) < 0.5f || sign(toBound) != sign(v0) || abs(v0) <= 0.5f) {
            return settle(x0, v0, clamped, stiffness, damping)
        }
        val flight = LandingCurve(x0, natural, v0)
        val tHit = flight.timeAt(clamped)
        val vHit = flight.velocity(tHit)
        return ChainedCurve(flight, tHit, settle(clamped, vHit, clamped, stiffness, 1f))
    }
}
