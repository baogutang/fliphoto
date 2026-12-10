package app.fliphoto.burst

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The arithmetic of the book bursting into the month grid (and the grid collapsing back), kept free
 * of Android and Compose so it can be tested on the JVM. Times are in seconds, positions in px.
 */

/** A flying photo's frame: centre, size along its own axes, rotation in radians. */
data class BurstPose(val cx: Float, val cy: Float, val w: Float, val h: Float, val angle: Float = 0f)

/** Numbers of the choreography (option R: radial kick, arc to the cell, rows landing as a wave). */
object BurstTuning {
    /** Flight of the photos that land first (top row of the grid), phone / tablet. */
    const val PHONE_FLIGHT = 0.37f
    const val TABLET_FLIGHT = 0.42f

    /** Later rows land later, as a wave down the grid, at most this much after the first. */
    const val WAVE = 0.08f

    /** How far a photo shoots out, as a fraction of the spread's width (nearest the centre … farthest). */
    const val KICK_NEAR = 0.12f
    const val KICK_FAR = 0.18f

    /** How much it grows at the peak of the kick. */
    const val POP_NEAR = 0.10f
    const val POP_FAR = 0.18f

    /** Lean of the longest flights into the turn (≈ 4°); short flights stay upright. */
    const val LEAN = 0.066f

    /** The book shell: growth and fade as it bursts, and a faint brightening behind the photos. */
    const val SHELL_GROWTH = 1.05f
    const val SHELL_FADE = 0.12f
    const val FLASH = 0.07f
    const val FLASH_LENGTH = 0.20f

    /** At most this many photos fly; the other cells fade in place. */
    const val MAX_PROXIES = 20

    /**
     * Several photos leaving one day cell: each after the one before by [FAN_STAGGER] (up to
     * [FAN_RANKS] of them), from a point fanned [FAN_NEAR] … [FAN_FAR] of the cell round it.
     */
    const val FAN_STAGGER = 0.010f
    const val FAN_RANKS = 4
    const val FAN_NEAR = 0.10f
    const val FAN_FAR = 0.22f

    /**
     * Cells that do not fly fade in row by row, top to bottom, between [REVEAL_FROM] and
     * [REVEAL_TO]; each one takes [REVEAL_FADE].
     */
    const val REVEAL_FROM = 0.20f
    const val REVEAL_TO = 0.40f
    const val REVEAL_FADE = 0.08f

    /** Collapsing, the cells that do not fly are gone by this (bottom rows first). */
    const val HIDE_TO = 0.20f

    /** "Remove animations" on: the grid fades in or out over this, with a slight scale. */
    const val SOFT_FADE = 0.18f
    const val SOFT_SCALE = 0.98f

    // Phases of one flight, as fractions of its progress. The kick is over by KICK_END, the size
    // reaches the grid cell by GROW_END and the position by TRAVEL_END, so in the last stretch
    // (about the last 100 ms) every photo is at its cell's size and nearly in place: neighbours
    // landing in one row cannot overlap more than a sliver.
    const val KICK_END = 0.70f
    const val GROW_END = 0.80f
    const val TRAVEL_END = 0.88f
    const val TURN_START = 0.04f
    const val TURN_END = 0.78f
    const val LEAN_END = 0.80f

    /** Debug (slow motion for recordings): the burst clock runs this many times slower. */
    @Volatile var slowdown: Float = 1f
}

object BurstEase {
    fun clamp01(x: Float): Float = if (x < 0f) 0f else if (x > 1f) 1f else x

    fun smooth(raw: Float): Float {
        val x = clamp01(raw)
        return x * x * (3f - 2f * x)
    }

    fun easeOut(raw: Float): Float {
        val r = 1f - clamp01(raw)
        return 1f - r * r * r
    }

    fun easeIn(raw: Float): Float {
        val x = clamp01(raw)
        return x * x * x
    }

    /**
     * From rest to rest with the speed peaking a third of the way: the integral of the kick
     * shape. Close to a critically damped spring released toward its target.
     */
    fun glide(raw: Float): Float {
        val x = clamp01(raw)
        val r = 1f - x
        return 1f - r * r * r * (1f + 3f * x)
    }

    /** Fast rise from 0, peak 1 at a third of [end], back to rest at [end]: the burst's shape. */
    fun kick(raw: Float, end: Float = BurstTuning.KICK_END): Float {
        if (raw <= 0f || raw >= end) return 0f
        val x = raw / end
        val r = 1f - x
        return 6.75f * x * r * r
    }
}

/**
 * How the grid cells sit relative to the day cells. Measured in each side's own proportions (the
 * spread is wide and short, the grid's month taller), the grid is about the calendar turned half
 * round: the calendar runs oldest first, the grid newest first. Turning in those proportions keeps
 * the month inside an ellipse of its current size all the way round.
 */
class BurstFit(
    /** Middle of the flying day cells, and of their landing cells, relative to the spread centre. */
    val sourceX: Float,
    val sourceY: Float,
    val targetX: Float,
    val targetY: Float,
    /** Turn of the month (radians, sign gives the way round). */
    val turn: Float,
    /** Spread of the day cells about their middle, and of the grid cells about theirs. */
    val bookW: Float,
    val bookH: Float,
    val gridW: Float,
    val gridH: Float,
) {
    /** The month's size at [open] (0 = the spread's, 1 = the grid's). */
    fun width(open: Float): Float = bookW + (gridW - bookW) * open
    fun height(open: Float): Float = bookH + (gridH - bookH) * open

    companion object {
        val Identity = BurstFit(0f, 0f, 0f, 0f, 0f, 1f, 1f, 1f, 1f)
        private const val FLOOR = 24f

        /** [pairs]: day cell centre (x, y) and grid cell centre (x, y), relative to [centerX], [centerY]. */
        fun of(pairs: List<FloatArray>, centerX: Float, centerY: Float): BurstFit {
            val n = pairs.size
            if (n == 0) return Identity
            var sx = 0.0
            var sy = 0.0
            var mx = 0.0
            var my = 0.0
            for (p in pairs) {
                sx += p[0] - centerX
                sy += p[1] - centerY
                mx += p[2] - centerX
                my += p[3] - centerY
            }
            sx /= n; sy /= n; mx /= n; my /= n
            var bx2 = 0.0
            var by2 = 0.0
            var gx2 = 0.0
            var gy2 = 0.0
            for (p in pairs) {
                val bx = p[0] - centerX - sx
                val by = p[1] - centerY - sy
                val gx = p[2] - centerX - mx
                val gy = p[3] - centerY - my
                bx2 += bx * bx; by2 += by * by; gx2 += gx * gx; gy2 += gy * gy
            }
            val bw = max(sqrt(bx2 / n), FLOOR.toDouble())
            val bh = max(sqrt(by2 / n), FLOOR.toDouble())
            val gw = max(sqrt(gx2 / n), FLOOR.toDouble())
            val gh = max(sqrt(gy2 / n), FLOOR.toDouble())
            var re = 0.0
            var im = 0.0
            for (p in pairs) {
                val ax = (p[0] - centerX - sx) / bw
                val ay = (p[1] - centerY - sy) / bh
                val bx = (p[2] - centerX - mx) / gw
                val by = (p[3] - centerY - my) / gh
                re += bx * ax + by * ay
                im += by * ax - bx * ay
            }
            val turn = if (abs(re) + abs(im) > 1e-6) atan2(im, re) else 0.0
            return BurstFit(
                sx.toFloat(), sy.toFloat(), mx.toFloat(), my.toFloat(), turn.toFloat(),
                bw.toFloat(), bh.toFloat(), gw.toFloat(), gh.toFloat(),
            )
        }
    }
}

/** A pose on the way plus the extra scale of the kick. */
class BurstSample(val pose: BurstPose, val scale: Float)

/**
 * Where a photo is at progress τ: 0 is its day cell, 1 its grid cell, exactly, and every part of
 * the motion comes to rest at both ends, so the book and the grid take over without a bump.
 *
 * Option R: the photo shoots straight out from the middle of the burst (the kick), while it swings
 * round a pivot that drifts from the middle of the flying day cells to the middle of the landing
 * cells, in the month's own proportions ([BurstFit]), so no path crosses the middle.
 * With no [grid] (its cell is off screen) it shoots out and away while fading.
 */
class BurstPath(
    private val book: BurstPose,
    private val grid: BurstPose?,
    private val centerX: Float,
    private val centerY: Float,
    private val fit: BurstFit,
    /** Longer side of the open spread. */
    spread: Float,
    /** Farthest day cell from the middle of the flying ones (for the kick's strength). */
    reach: Float,
    /** Longest flight (for the lean). */
    longest: Float,
) {
    private val offX: Float
    private val offY: Float
    private val startRadius: Float
    private val startAngle: Float
    private val endRadius: Float
    private val swing: Float
    private val kick: Float
    private val pop: Float
    private val lean: Float

    init {
        val dx = book.cx - centerX - fit.sourceX
        val dy = book.cy - centerY - fit.sourceY
        offX = dx
        offY = dy
        val ux = dx / fit.bookW
        val uy = dy / fit.bookH
        startRadius = sqrt(ux * ux + uy * uy)
        startAngle = atan2(uy, ux)
        val ratio = min(1f, sqrt(dx * dx + dy * dy) / max(reach, 1f))
        kick = spread * (BurstTuning.KICK_NEAR + (BurstTuning.KICK_FAR - BurstTuning.KICK_NEAR) * ratio)
        pop = BurstTuning.POP_NEAR + (BurstTuning.POP_FAR - BurstTuning.POP_NEAR) * ratio
        if (grid == null) {
            endRadius = startRadius
            swing = 0f
            lean = 0f
        } else {
            val gx = grid.cx - centerX - fit.targetX
            val gy = grid.cy - centerY - fit.targetY
            val vx = gx / fit.gridW
            val vy = gy / fit.gridH
            endRadius = sqrt(vx * vx + vy * vy)
            // The short way round, except near half a turn, where every photo turns the month's
            // way so that neighbours stay together.
            var raw = atan2(vy, vx) - startAngle
            val pi = PI.toFloat()
            while (raw > pi) raw -= 2f * pi
            while (raw <= -pi) raw += 2f * pi
            val preferred = if (fit.turn >= 0f) 1f else -1f
            if (abs(raw) > 0.6f * pi && raw * preferred < 0f) raw += 2f * pi * preferred
            swing = raw
            val tx = grid.cx - book.cx
            val ty = grid.cy - book.cy
            val travel = sqrt(tx * tx + ty * ty)
            val long = ((travel / max(longest, 1f) - 0.55f) / 0.45f).coerceIn(0f, 1f)
            lean = BurstTuning.LEAN * long * (if (raw >= 0f) 1f else -1f)
        }
    }

    /** Away from the middle of the flying cells, on screen (unit vector). */
    private fun outward(): FloatArray {
        val len = sqrt(offX * offX + offY * offY)
        return if (len < 0.5f) floatArrayOf(0f, -1f) else floatArrayOf(offX / len, offY / len)
    }

    fun sample(raw: Float): BurstSample {
        val t = BurstEase.clamp01(raw)
        val burst = BurstEase.kick(t)
        val away = outward()
        if (grid == null) {
            val push = kick * BurstEase.easeOut(t)
            return BurstSample(
                BurstPose(book.cx + away[0] * push, book.cy + away[1] * push, book.w, book.h, book.angle),
                1f + pop * burst,
            )
        }
        val travel = BurstEase.glide(t / BurstTuning.TRAVEL_END)
        val turn = BurstEase.glide((t - BurstTuning.TURN_START) / (BurstTuning.TURN_END - BurstTuning.TURN_START))
        val grow = BurstEase.easeOut(t / BurstTuning.GROW_END)
        val pivotX = centerX + fit.sourceX + (fit.targetX - fit.sourceX) * travel
        val pivotY = centerY + fit.sourceY + (fit.targetY - fit.sourceY) * travel
        val radius = startRadius + (endRadius - startRadius) * travel
        val angle = startAngle + swing * turn
        val mw = fit.width(travel)
        val mh = fit.height(travel)
        val push = kick * burst
        val cx = pivotX + mw * radius * cos(angle) + away[0] * push
        val cy = pivotY + mh * radius * sin(angle) + away[1] * push
        val w = book.w + (grid.w - book.w) * grow
        val h = book.h + (grid.h - book.h) * grow
        val bank = sin(PI.toFloat() * BurstEase.clamp01(t / BurstTuning.LEAN_END))
        val a = book.angle + (grid.angle - book.angle) * BurstEase.smooth(t / BurstTuning.GROW_END) + lean * bank * bank
        return BurstSample(BurstPose(cx, cy, w, h, a), 1f + pop * burst)
    }

    /** How far the image crop has gone from the day cell's shape to the grid cell's (0..1). */
    fun cropBlend(raw: Float): Float = if (grid == null) 0f else BurstEase.easeOut(raw / BurstTuning.GROW_END)

    /** How much of the day cell's perspective is left on the photo (1 at the book, 0 by GROW_END). */
    fun perspective(raw: Float): Float = 1f - BurstEase.easeOut(raw / BurstTuning.GROW_END)
}

/** How a photo's progress moves with time. */
sealed class BurstClock {
    abstract fun progress(t: Float): Float
    abstract fun rate(t: Float): Float
    abstract fun isDone(t: Float): Boolean

    /** 0 → 1 at a steady rate (the path itself eases). */
    class Forward(private val start: Float, private val duration: Float) : BurstClock() {
        override fun progress(t: Float) = BurstEase.clamp01((t - start) / duration)
        override fun rate(t: Float) = if (t > start && t < start + duration) 1f / duration else 0f
        override fun isDone(t: Float) = t >= start + duration
    }

    /** 1 → 0 at a steady rate: the same path backwards. */
    class Backward(private val start: Float, private val duration: Float) : BurstClock() {
        override fun progress(t: Float) = 1f - BurstEase.clamp01((t - start) / duration)
        override fun rate(t: Float) = if (t > start && t < start + duration) -1f / duration else 0f
        override fun isDone(t: Float) = t >= start + duration
    }

    /** From wherever it is, with its speed, back to 0 (an interrupted burst), as a cubic Hermite. */
    class Turn(private val start: Float, private val from: Float, private val speed: Float, private val duration: Float) : BurstClock() {
        override fun progress(t: Float): Float {
            val x = BurstEase.clamp01((t - start) / duration)
            val h00 = 2 * x * x * x - 3 * x * x + 1
            val h10 = x * x * x - 2 * x * x + x
            return (from * h00 + speed * duration * h10).coerceIn(0f, 1f)
        }

        override fun rate(t: Float): Float {
            val x = (t - start) / duration
            if (x <= 0f || x >= 1f) return 0f
            val d00 = 6 * x * x - 6 * x
            val d10 = 3 * x * x - 4 * x + 1
            return (from * d00 + speed * duration * d10) / duration
        }

        override fun isDone(t: Float) = t >= start + duration
    }

    companion object {
        /**
         * Turning an interrupted burst round: from [progress] at [rate] (per second) back to 0,
         * taking longer the farther it has come. [flight] is this device's base flight time.
         */
        fun reverse(now: Float, progress: Float, rate: Float, flight: Float): Turn {
            val duration = (0.16f + 0.26f * progress) * flight / BurstTuning.TABLET_FLIGHT
            return Turn(now, progress, 0.7f * rate, duration)
        }
    }
}

enum class BurstCurve { Linear, Smooth, EaseOut, EaseIn }

/** A value easing from one number to another over a time window; retargetable from wherever it is. */
class BurstTween(var from: Float, var to: Float, var start: Float, var duration: Float, var curve: BurstCurve) {
    fun value(t: Float): Float {
        if (duration <= 0f) return if (t >= start) to else from
        val x = (t - start) / duration
        val e = when (curve) {
            BurstCurve.Linear -> BurstEase.clamp01(x)
            BurstCurve.Smooth -> BurstEase.smooth(x)
            BurstCurve.EaseOut -> BurstEase.easeOut(x)
            BurstCurve.EaseIn -> BurstEase.easeIn(x)
        }
        return from + (to - from) * e
    }

    fun isDone(t: Float): Boolean = t >= start + duration

    fun retarget(target: Float, now: Float, delay: Float, duration: Float, curve: BurstCurve) {
        from = value(now)
        to = target
        start = now + delay
        this.duration = duration
        this.curve = curve
    }

    companion object {
        fun constant(v: Float) = BurstTween(v, v, 0f, 0f, BurstCurve.Linear)
    }
}

/** Schedules of the cells that do not fly, and of each flight. */
object BurstSchedule {
    /** When a cell [rowFraction] of the way down the grid's window starts to fade in (burst). */
    fun revealStart(rowFraction: Float): Float =
        BurstTuning.REVEAL_FROM +
            BurstEase.clamp01(rowFraction) * (BurstTuning.REVEAL_TO - BurstTuning.REVEAL_FROM - BurstTuning.REVEAL_FADE)

    /** Opacity of a cell that does not fly, [t] seconds into the burst. */
    fun revealAlpha(t: Float, start: Float): Float = BurstEase.smooth((t - start) / BurstTuning.REVEAL_FADE)

    /** Collapsing: when a cell [rowFraction] of the way down starts to fade out (bottom rows first). */
    fun hideStart(rowFraction: Float): Float =
        (1f - BurstEase.clamp01(rowFraction)) * (BurstTuning.HIDE_TO - BurstTuning.REVEAL_FADE)

    /** Opacity of a cell that does not fly, [t] seconds into the collapse. */
    fun hideAlpha(t: Float, start: Float): Float = 1f - BurstEase.smooth((t - start) / BurstTuning.REVEAL_FADE)

    /** Flight time of a photo landing [rowFraction] of the way down the landing rows. */
    fun flight(base: Float, rowFraction: Float): Float = base + BurstTuning.WAVE * BurstEase.clamp01(rowFraction)

    /** Base flight for this device. */
    fun base(tablet: Boolean): Float = if (tablet) BurstTuning.TABLET_FLIGHT else BurstTuning.PHONE_FLIGHT
}

/** Corners and image mapping of a flying photo. */
object BurstQuad {
    /** Corners (TL, TR, BR, BL; x, y interleaved) of [pose] grown by [scale]. */
    fun corners(pose: BurstPose, scale: Float = 1f): FloatArray {
        val hw = pose.w * scale / 2f
        val hh = pose.h * scale / 2f
        val c = cos(pose.angle)
        val s = sin(pose.angle)
        val out = FloatArray(8)
        val xs = floatArrayOf(-hw, hw, hw, -hw)
        val ys = floatArrayOf(-hh, -hh, hh, hh)
        for (i in 0 until 4) {
            out[2 * i] = pose.cx + xs[i] * c - ys[i] * s
            out[2 * i + 1] = pose.cy + xs[i] * s + ys[i] * c
        }
        return out
    }

    /**
     * The drawn quad: the pose's rectangle plus what is left of the day cell's perspective
     * ([bookQuad] minus the book pose's own rectangle), [keep] = 1 at the book, 0 in flight.
     */
    fun blend(pose: BurstPose, scale: Float, book: BurstPose, bookQuad: FloatArray?, keep: Float): FloatArray {
        val out = corners(pose, scale)
        if (bookQuad == null || keep <= 0f) return out
        val rest = corners(book)
        for (i in 0 until 8) out[i] += (bookQuad[i] - rest[i]) * keep
        return out
    }

    /**
     * Centre crop (left, top, right, bottom) of an [iw] × [ih] image to [aspect] (w / h), the
     * way the book and the grid both crop their thumbnails.
     */
    fun crop(iw: Float, ih: Float, aspect: Float): FloatArray {
        if (iw <= 0f || ih <= 0f || aspect <= 0f) return floatArrayOf(0f, 0f, iw, ih)
        val src = iw / ih
        return if (src > aspect) {
            val w = ih * aspect
            floatArrayOf((iw - w) / 2f, 0f, (iw + w) / 2f, ih)
        } else {
            val h = iw / aspect
            floatArrayOf(0f, (ih - h) / 2f, iw, (ih + h) / 2f)
        }
    }

    /** Area of the overlap of two axis-aligned boxes around poses (rotation ignored: conservative for small angles). */
    fun overlap(a: BurstPose, sa: Float, b: BurstPose, sb: Float): Float {
        val ab = bounds(a, sa)
        val bb = bounds(b, sb)
        val w = min(ab[2], bb[2]) - max(ab[0], bb[0])
        val h = min(ab[3], bb[3]) - max(ab[1], bb[1])
        return if (w <= 0f || h <= 0f) 0f else w * h
    }

    /** Axis-aligned bounds (l, t, r, b) of a pose's rotated rectangle. */
    fun bounds(p: BurstPose, scale: Float = 1f): FloatArray {
        val q = corners(p, scale)
        var l = Float.MAX_VALUE
        var t = Float.MAX_VALUE
        var r = -Float.MAX_VALUE
        var b = -Float.MAX_VALUE
        for (i in 0 until 4) {
            l = min(l, q[2 * i]); r = max(r, q[2 * i])
            t = min(t, q[2 * i + 1]); b = max(b, q[2 * i + 1])
        }
        return floatArrayOf(l, t, r, b)
    }
}

/** A photo that flies in a burst: its cell among those in view, and its turn to leave its day cell. */
class BurstPick(
    /** Index into the cells in view handed to [BurstSelect.open]. */
    val index: Int,
    /** 0 for the day's cover (it leaves first, from where the page shows it); 1, 2, … for the others. */
    val rank: Int,
)

/** Which photos fly when the book bursts. */
object BurstSelect {
    /**
     * Chosen from the grid's side: the cells in view after the burst, in reading order, up to [max].
     * [days] holds each cell's day on the open page, or −1 for a cell that cannot fly (its day is not
     * on the page, or no image of it is in memory); [covers] whether the cell is its day's cover.
     * The photos of one day get ranks in reading order after its cover.
     */
    fun open(days: IntArray, covers: BooleanArray, max: Int = BurstTuning.MAX_PROXIES): List<BurstPick> {
        val out = ArrayList<BurstPick>(min(max, days.size))
        val taken = HashMap<Int, Int>()
        for (i in days.indices) {
            if (out.size >= max) break
            val day = days[i]
            if (day < 0) continue
            val rank = if (covers[i]) 0 else (taken[day] ?: 0) + 1
            if (!covers[i]) taken[day] = rank
            out += BurstPick(i, rank)
        }
        return out
    }
}

/** Photos leaving one day cell fan out from it instead of leaving as one stacked tile. */
object BurstFan {
    /** The golden angle: successive photos spread round the cell without lining up. */
    private const val GOLDEN = 2.3999632f

    /**
     * Where the photo of [rank] starts, as a fraction of its day cell (dx along the cell's width, dy
     * along its height): the cover in place, every other one a little way round it, no two alike.
     */
    fun offset(rank: Int): FloatArray {
        if (rank <= 0) return floatArrayOf(0f, 0f)
        val k = rank - 1
        val r = BurstTuning.FAN_NEAR +
            (BurstTuning.FAN_FAR - BurstTuning.FAN_NEAR) * min(k, BurstTuning.FAN_RANKS) / BurstTuning.FAN_RANKS
        val a = -PI.toFloat() / 2f + k * GOLDEN
        return floatArrayOf(r * cos(a), r * sin(a))
    }

    /** How long after its day's cover the photo of [rank] leaves (s). */
    fun delay(rank: Int): Float = BurstTuning.FAN_STAGGER * min(max(rank, 0), BurstTuning.FAN_RANKS)
}

