package app.fliphoto.book

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.stage.Stage
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.first
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * State of an open book: which spread is open and where every leaf is.
 *
 * Pages: 0 is the cover spread, 1..N are the month spreads. Between spread k and k + 1 there is
 * one physical leaf k; its front is the right half of spread k, its back the left half of
 * spread k + 1. A leaf's position p runs from 0 (lying on the right) to 1 (lying on the left).
 *
 * Several leaves can be in the air at once. Per-frame values (leaf positions) are plain fields
 * read by the renderer during draw only; composition only sees [currentPage], which changes once
 * per turn.
 *
 * Save / restore: hoist [rememberBookState] above whatever navigates away (e.g. to the photo
 * wheel), or persist [currentPage] and pass it back as `initialPage`. [Saver] is provided for
 * `rememberSaveable`.
 */
@Stable
class BookState internal constructor(initialPage: Int) {

    /** The page the book is on, or is turning to. Changes once per turn (at release / flipTo). */
    var currentPage: Int by mutableIntStateOf(max(0, initialPage))
        private set

    /** Spreads in the attached book (cover + months). 0 until a [BookScreen] shows this state. */
    var pageCount: Int = 0
        private set

    /** True while any leaf is moving or held. */
    val isFlipping: Boolean get() = active.isNotEmpty() || liftSide != 0

    /** Uptime (ms) of the last frame or touch that moved anything; for idle-time work. */
    @Volatile internal var lastMotionMs = 0L
        private set

    /** True while a landing press is still settling (a few frames after a leaf lands). */
    internal var settling by mutableStateOf(false)
        private set

    /**
     * Set by the integrator while the screen is still moving in (the flight from home): work that
     * waits for an idle book ([awaitIdle]: recording spreads ahead) waits for this too.
     */
    var holdIdle by mutableStateOf(false)

    /**
     * Turns to [page] (0 = cover). Several pages turn as a quick riffle. Suspends until the book
     * has come to rest. If no [BookScreen] is showing this state, jumps there directly.
     */
    suspend fun flipTo(page: Int) {
        val count = pageCount
        if (count <= 0) {
            currentPage = max(0, page)
            return
        }
        val target = page.coerceIn(0, count - 1)
        if (loops == 0) {
            snapTo(target)
            return
        }
        if (abs(target - currentPage) > 1 && active.isEmpty()) {
            // A jump: have the spreads around the destination recorded before the riffle starts,
            // so none is drawn for the first time in the middle of it.
            prepare?.invoke(target)
        }
        if (target != currentPage || active.isNotEmpty()) retarget(target, programmatic = true)
        awaitSettled()
        prepare?.invoke(-1)
    }

    /** Jumps to [page] without animation. */
    fun snapTo(page: Int) {
        val count = pageCount
        val target = if (count > 0) page.coerceIn(0, count - 1) else max(0, page)
        for ((k, leaf) in leaves.withIndex()) leaf.rest(if (k < target) 1f else 0f)
        active = EmptyInts
        liftSide = 0
        liftAngle = 0f
        liftMode = REST
        for (side in 0..1) {
            settleStart[side] = -1L
            press[side] = 0f
            pressV[side] = 0f
            landDim[side] = 0f
        }
        settling = false
        currentPage = target
        tick++
    }

    // =============================================================================================
    // Internal engine
    // =============================================================================================

    /** Bumped whenever any leaf moves; the renderer reads it to subscribe to motion. */
    internal var tick by mutableLongStateOf(0L)

    /** Leaves that are not at rest (held, flying, settling), ascending. Changes per event. */
    internal var active: IntArray by mutableStateOf(EmptyInts)
        private set

    /** Boundary rubber band: 0 none, +1 the last page's right half, −1 the cover's left half. */
    internal var liftSide by mutableIntStateOf(0)
        private set

    /** Current boundary lift, radians above rest. Plain field, read in draw. */
    internal var liftAngle = 0f
        private set

    /**
     * After a leaf lands, the side it landed on (index 0 right, 1 left) is pressed flat by
     * [press] radians for a moment and the landed half keeps [landDim] of grey that fades away.
     * Plain fields, read in draw.
     */
    internal val press = FloatArray(2)
    internal val landDim = FloatArray(2)
    private val pressV = FloatArray(2)
    private val settleStart = longArrayOf(-1L, -1L)
    private val settleLast = longArrayOf(0L, 0L)
    private val landDimAmp = FloatArray(2)

    internal var listener: BookTurnListener? = null

    /** Set by [BookScreen]: readies the spreads around a page (−1 to let go); bounded in time. */
    internal var prepare: (suspend (Int) -> Unit)? = null

    /**
     * The page the book will open to by itself once it has landed (−1: none). Set before the book
     * is first shown; its spreads are recorded during the flight, so the opening follows the
     * landing without a pause.
     */
    var openTarget: Int = -1

    internal fun nearOpenTarget(page: Int): Boolean = openTarget >= 0 && abs(page - openTarget) <= 1

    private var leaves: Array<Leaf> = emptyArray()
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var loops = 0
    private var lastFrame = 0L

    private var liftMode = REST
    private var liftStart = -1L
    private var liftX0 = 0f
    private var liftV0 = 0f
    private var liftV = 0f
    private var liftLanded = false

    private var effBuf = FloatArray(32)

    internal val leafCount: Int get() = leaves.size

    internal fun attach(count: Int) {
        if (count == pageCount && leaves.size == max(0, count - 1)) return
        pageCount = count
        val t = currentPage.coerceIn(0, max(0, count - 1))
        leaves = Array(max(0, count - 1)) { k -> Leaf().also { it.rest(if (k < t) 1f else 0f) } }
        active = EmptyInts
        liftSide = 0
        liftMode = REST
        if (t != currentPage) currentPage = t
    }

    /** Runs the frame loop that drives flights; started by [BookScreen]. */
    internal suspend fun runFrames() {
        loops++
        try {
            while (true) {
                if (!needsFrames()) wake.receive()
                withFrameNanos { step(it) }
            }
        } finally {
            loops--
        }
    }

    internal suspend fun awaitSettled() {
        snapshotFlow { active.isEmpty() && liftSide == 0 }.first { it }
    }

    /** Raw position of leaf [k] (0 right .. 1 left). */
    internal fun rawP(k: Int): Float = leaves[k].p

    /**
     * Positions with the stacking constraint applied (a leaf can never be further left than the
     * one above it). Index i of the result belongs to active[i].
     */
    internal fun effective(): FloatArray {
        val a = active
        if (effBuf.size < a.size) effBuf = FloatArray(a.size * 2)
        var prevK = -2
        var prevEff = 1f
        for (i in a.indices) {
            val k = a[i]
            val above = if (prevK == k - 1) prevEff else if (k == 0) 1f else leaves[k - 1].p
            val e = min(leaves[k].p, above).coerceIn(0f, 1f)
            effBuf[i] = e
            prevK = k
            prevEff = e
        }
        return effBuf
    }

    internal fun isHeld(k: Int): Boolean = leaves[k].mode == DRAG

    internal fun leafMode(k: Int): Int = leaves[k].mode

    /** The side leaf [k] was lifted from (1 left, 0 right); it is grey while away from it. */
    internal fun leafOrigin(k: Int): Int {
        val leaf = leaves[k]
        return when (leaf.mode) {
            DRAG -> leaf.grabTarget
            FLIGHT -> if (leaf.returning) leaf.target else 1 - leaf.target
            else -> leaf.target
        }
    }

    // ---- gestures ---------------------------------------------------------------------------------

    /** Takes hold of leaf [k] wherever it is; it stops at once. */
    internal fun grab(k: Int) {
        if (k !in leaves.indices) return
        val leaf = leaves[k]
        leaf.grabTarget = leaf.target
        leaf.grabFromRest = leaf.mode == REST
        leaf.grabV = if (leaf.mode == FLIGHT) leaf.v else 0f
        // Keep the leaf exactly where it is drawn.
        val idx = active.indexOf(k)
        if (idx >= 0) leaf.p = effective()[idx]
        leaf.mode = DRAG
        leaf.v = 0f
        addActive(k)
        tick++
        wake.trySend(Unit)
    }

    /** True if the held leaf [k] was caught in flight toward side [target] (1 left, 0 right). */
    internal fun caughtFlyingTo(k: Int, target: Int): Boolean {
        val leaf = leaves.getOrNull(k) ?: return false
        return leaf.mode == DRAG && !leaf.grabFromRest && leaf.grabTarget == target
    }

    /** Lets a caught leaf carry on with the flight it was on, as if it had never been touched. */
    internal fun resume(k: Int) {
        val leaf = leaves.getOrNull(k) ?: return
        if (leaf.mode != DRAG) return
        val to = leaf.grabTarget
        leaf.v = leaf.grabV
        leaf.startFlight(to, flightNanos(abs(to - leaf.p), leaf.v * sign01(to)), 0L)
        tick++
        wake.trySend(Unit)
    }

    /** Moves the held leaf [k] to [p]; it cannot pass the leaves next to it. */
    internal fun drag(k: Int, p: Float) {
        val leaf = leaves.getOrNull(k) ?: return
        val upper = if (k == 0) 1f else leaves[k - 1].p
        val lower = if (k == leaves.size - 1) 0f else leaves[k + 1].p
        leaf.p = p.coerceIn(min(lower, upper), upper)
        lastMotionMs = android.os.SystemClock.uptimeMillis()
        tick++
    }

    /**
     * Lets go of leaf [k]. [velocity] is in p per second (positive = toward the left).
     * [fling] is 1 / 0 when the release speed decides the side, −1 to decide by position.
     */
    internal fun release(k: Int, velocity: Float, fling: Int) {
        val leaf = leaves.getOrNull(k) ?: return
        val decision = if (fling >= 0) fling else if (leaf.p > 0.5f) 1 else 0
        val from = currentPage
        val newT = if (decision == 1) max(from, k + 1) else min(from, k)
        leaf.v = velocity.coerceIn(-8f, 8f)
        val committed = decision != leaf.grabTarget
        val riffle = committed && othersFlying(k)
        leaf.startFlight(decision, flightNanos(abs(decision - leaf.p), leaf.v * sign01(decision)), 0L)
        if (committed) {
            leaf.markCommitted(k, decision, riffle)
        } else if (leaf.grabFromRest) {
            // Falls back where it was lifted from: no lift sound, a soft landing.
            leaf.returning = true
            leaf.liftPending = false
        }
        currentPage = newT
        retarget(newT, programmatic = false)
        tick++
        wake.trySend(Unit)
    }

    private fun othersFlying(k: Int): Boolean {
        for (j in active) if (j != k && leaves[j].mode == FLIGHT && !leaves[j].returning) return true
        return false
    }

    internal fun beginLift(side: Int) {
        liftSide = side
        liftMode = DRAG
        liftV = 0f
        tick++
        wake.trySend(Unit)
    }

    internal fun lift(angle: Float) {
        liftAngle = angle.coerceAtLeast(0f)
        lastMotionMs = android.os.SystemClock.uptimeMillis()
        tick++
    }

    internal fun releaseLift(angularVelocity: Float) {
        if (liftSide == 0) return
        liftLanded = false
        liftMode = SPRING
        liftStart = -1L
        liftX0 = liftAngle
        liftV0 = angularVelocity
        wake.trySend(Unit)
    }

    internal fun isLiftSettling(): Boolean = liftMode == SPRING

    internal fun grabLift() {
        if (liftSide != 0) {
            liftMode = DRAG
            tick++
        }
    }

    // ---- motion ------------------------------------------------------------------------------------

    /**
     * A finger just came down: draw a few frames even though nothing moves yet, so the GPU has
     * left its idle clock by the time the page starts to follow the finger.
     */
    internal fun warmUp() {
        warmUntil = System.nanoTime() + WARM_NANOS
        wake.trySend(Unit)
    }

    private var warmUntil = 0L

    private fun needsFrames(): Boolean {
        if (System.nanoTime() < warmUntil) return true
        if (liftMode == SPRING) return true
        if (settleStart[0] >= 0L || settleStart[1] >= 0L) return true
        // Frames keep coming while a page is held still too: an idle GPU clocks down, and the
        // first frames after letting go would then run slow.
        if (liftSide != 0 && liftMode == DRAG) return true
        for (k in active) {
            val m = leaves[k].mode
            if (m == FLIGHT || m == DRAG) return true
        }
        return false
    }

    private fun step(now: Long) {
        lastFrame = now
        lastMotionMs = android.os.SystemClock.uptimeMillis()
        val a = active
        if (liftMode == SPRING || settleStart[0] >= 0L || settleStart[1] >= 0L || a.any { leaves[it].mode == FLIGHT }) {
            BookDiagnostics.noteMotion(now) // release-to-landing (and settle) frames, for the lab
        }
        // Start times: leaves turning the same way land in stacking order.
        for (k in a) leaves[k].assignStart(now, k, forward = true)
        for (i in a.indices.reversed()) leaves[a[i]].assignStart(now, a[i], forward = false)
        var landed = false
        for (k in a) {
            val leaf = leaves[k]
            if (leaf.mode != FLIGHT) continue
            leaf.announce(now, k)
            if (leaf.advanceFlight(now)) {
                landed = true
                land(now, k, leaf)
            }
        }
        if (liftMode == SPRING) advanceLift(now)
        advanceSettle(now, 0)
        advanceSettle(now, 1)
        if (landed) {
            active = a.filter { leaves[it].mode != REST }.toIntArray()
        }
        tick++
    }

    /** Leaf [k] touched down this frame: start the press on that side and tell the listener. */
    private fun land(now: Long, k: Int, leaf: Leaf) {
        val side = leaf.target // 1 left, 0 right
        val speed = leaf.landSpeed
        val strength = if (leaf.returning) RETURN_STRENGTH else landStrength(speed)
        settle(now, side, strength, dim = if (leaf.returning) 0f else LAND_DIM)
        val page = if (side == 1) k + 1 else k
        listener?.onLand(page, speed, strength, leaf.returning, closedCover = k == 0 && side == 0 && !leaf.returning)
    }

    /**
     * Starts (or adds to) the landing press on [side]: a critically damped dip, so landings in
     * quick succession add up without a jump and nothing swings back past rest.
     */
    private fun settle(now: Long, side: Int, strength: Float, dim: Float) {
        if (settleStart[side] < 0L) {
            press[side] = 0f
            pressV[side] = 0f
            settleLast[side] = now
        }
        settleStart[side] = now
        settling = true
        val amp = PRESS_MIN + (PRESS_MAX - PRESS_MIN) * strength
        // An impulse v gives a peak of v / (ω e) after 1/ω.
        pressV[side] = max(pressV[side], 0f) + amp * PRESS_OMEGA * E_F
        landDimAmp[side] = max(dim, landDim[side])
        landDim[side] = landDimAmp[side]
    }

    private fun advanceSettle(now: Long, side: Int) {
        val start = settleStart[side]
        if (start < 0L) return
        val dt = ((now - settleLast[side]) / 1e9f).coerceIn(0f, 0.05f)
        settleLast[side] = now
        val w = PRESS_OMEGA
        val x0 = press[side]
        val v0 = pressV[side]
        val e = exp(-w * dt)
        press[side] = (x0 + (v0 + w * x0) * dt) * e
        pressV[side] = (v0 - w * (v0 + w * x0) * dt) * e
        val t = (now - start) / 1e9f
        val f = (1f - t / LAND_FADE_S).coerceIn(0f, 1f)
        landDim[side] = landDimAmp[side] * f * f
        if (t > PRESS_END_S && abs(press[side]) < 0.0004f) {
            press[side] = 0f
            pressV[side] = 0f
            landDim[side] = 0f
            settleStart[side] = -1L
            if (settleStart[1 - side] < 0L) settling = false
        }
    }

    private fun advanceLift(now: Long) {
        if (liftStart < 0) liftStart = now
        val t = (now - liftStart) / 1e9f
        val (x, v) = spring(liftX0, liftV0, t)
        liftAngle = max(0f, x)
        liftV = v
        if (x <= 0f && !liftLanded) {
            // The lifted boundary page drops back onto its board.
            liftLanded = true
            if (liftX0 > 0.01f) {
                settle(now, if (liftSide == 1) 0 else 1, RETURN_STRENGTH, 0f)
                val page = if (liftSide == 1) pageCount - 1 else 0
                listener?.onLand(page, abs(v) / 2.7f, RETURN_STRENGTH, returned = true, closedCover = false)
            }
        }
        if (abs(x) < 0.0015f && abs(v) < 0.02f || liftLanded && x <= 0f) {
            liftAngle = 0f
            liftMode = REST
            liftSide = 0
        }
    }

    /** Sends every leaf to its side for page [newT]. */
    private fun retarget(newT: Int, programmatic: Boolean) {
        currentPage = newT
        val forward = ArrayList<Int>()
        val backward = ArrayList<Int>()
        for ((k, leaf) in leaves.withIndex()) {
            if (leaf.mode == DRAG) continue
            val desired = if (k < newT) 1 else 0
            if (leaf.mode == REST && leaf.p == desired.toFloat()) continue
            if (leaf.mode != REST && leaf.target == desired) continue
            if (desired == 1) forward += k else backward += k
        }
        backward.reverse()
        val n = forward.size + backward.size
        if (n == 0) return
        val stagger = if (programmatic) min(PROG_STAGGER_MS, 380f / n) else 0f
        val progMs = if (n == 1) PROG_SINGLE_MS else PROG_RIFFLE_MS
        var riffle = othersFlying(-1)
        var i = 0
        for (k in forward + backward) {
            val leaf = leaves[k]
            val desired = if (k < newT) 1 else 0
            val dist = abs(desired - leaf.p)
            val dur = if (programmatic) (progMs * dist.coerceAtLeast(0.35f) * 1_000_000L).toLong()
            else flightNanos(dist, leaf.v * sign01(desired))
            leaf.startFlight(desired, dur, (i * stagger * 1_000_000L).toLong())
            // A leaf pushed along by another one, or sent by flipTo, is a turn of its own.
            leaf.markCommitted(k, desired, riffle)
            riffle = true
            addActive(k)
            i++
        }
        tick++
        wake.trySend(Unit)
    }

    private fun addActive(k: Int) {
        val a = active
        if (k in a) return
        val out = IntArray(a.size + 1)
        var j = 0
        var put = false
        for (x in a) {
            if (!put && k < x) {
                out[j++] = k
                put = true
            }
            out[j++] = x
        }
        if (!put) out[j] = k
        active = out
    }

    private inner class Leaf {
        var p = 0f
        var v = 0f
        var mode = REST
        var target = 0
        var grabTarget = 0
        var grabFromRest = true
        var grabV = 0f

        // flight: cubic Hermite from p0 (slope m0) to target (slope m1, the landing speed)
        var p0 = 0f
        var m0 = 0f
        var m1 = 0f
        var delayNanos = 0L
        var startNanos = -1L
        var durNanos = 1L
        var landSpeed = 0f

        // sounds
        var returning = false
        var liftPending = false
        var liftToPage = 0
        var liftRiffle = false
        var closeAnnounced = false

        fun rest(at: Float) {
            p = at
            v = 0f
            mode = REST
            target = if (at >= 0.5f) 1 else 0
            liftPending = false
        }

        fun startFlight(to: Int, dur: Long, delay: Long) {
            target = to
            mode = FLIGHT
            p0 = p
            delayNanos = delay
            startNanos = -1L
            durNanos = max(1L, dur)
            val dist = to - p0
            val ad = abs(dist)
            if (ad < 1e-5f) {
                m0 = 0f
                m1 = 0f
                return
            }
            val sgn = if (dist > 0f) 1f else -1f
            val durS = durNanos / 1e9f
            // Start slope matches the release speed (0 from rest: the leaf speeds up from still).
            val a = ((if (delay > 0L) 0f else v * durS) * sgn / ad).coerceIn(-0.4f, 2.6f)
            // End slope: the leaf is still moving when it lands (about 40% of its top speed).
            var b = max(LAND_SLOPE, 0.4f * a).coerceAtMost(1.3f)
            val r = a * a + b * b
            if (r > 9f) b *= 3f / kotlin.math.sqrt(r) // keep the curve from overshooting
            m0 = a * dist
            m1 = b * dist
        }

        fun markCommitted(k: Int, to: Int, riffle: Boolean) {
            liftPending = true
            liftToPage = if (to == 1) k + 1 else k
            liftRiffle = riffle
            returning = false
            closeAnnounced = false
        }

        fun assignStart(now: Long, k: Int, forward: Boolean) {
            if (mode != FLIGHT || startNanos >= 0L) return
            if ((target == 1) != forward) return
            startNanos = now + delayNanos
            val ahead = if (target == 1) k - 1 else k + 1
            val o = leaves.getOrNull(ahead) ?: return
            if (o.mode == FLIGHT && o.target == target && o.startNanos >= 0L) {
                val minEnd = o.startNanos + o.durNanos + 16_000_000L
                if (startNanos + durNanos < minEnd) durNanos = minEnd - startNanos
            }
        }

        /** Lift sound once the leaf really moves; the closing thud a little before contact. */
        fun announce(now: Long, k: Int) {
            if (startNanos < 0L || now < startNanos) return
            val remainingMs = ((startNanos + durNanos - now) / 1_000_000L).toInt().coerceAtLeast(0)
            if (liftPending) {
                liftPending = false
                listener?.onLift(k, liftToPage, remainingMs, liftRiffle)
            }
            if (k == 0 && target == 0 && !returning && !closeAnnounced && remainingMs <= CLOSE_LEAD_MS) {
                closeAnnounced = true
                listener?.onCoverClosing()
            }
        }

        fun advanceFlight(now: Long): Boolean {
            if (startNanos < 0L || now < startNanos) return false
            val s = ((now - startNanos).toDouble() / durNanos).toFloat().coerceIn(0f, 1f)
            val p1 = target.toFloat()
            val s2 = s * s
            val s3 = s2 * s
            p = ((2 * s3 - 3 * s2 + 1) * p0 + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * p1 + (s3 - s2) * m1)
                .coerceIn(0f, 1f)
            val dp = (6 * s2 - 6 * s) * p0 + (3 * s2 - 4 * s + 1) * m0 + (-6 * s2 + 6 * s) * p1 + (3 * s2 - 2 * s) * m1
            v = dp / (durNanos / 1e9f)
            if (s >= 1f) {
                landSpeed = abs(m1) / (durNanos / 1e9f)
                rest(p1)
                return true
            }
            return false
        }
    }

    internal companion object {
        const val REST = 0
        const val DRAG = 1
        const val FLIGHT = 2
        const val SPRING = 3
        private val EmptyInts = IntArray(0)

        /** Programmatic turns (tap on a neighbour, autoplay, index jump), per leaf. */
        const val PROG_SINGLE_MS = 320f
        const val PROG_RIFFLE_MS = 260f
        const val PROG_STAGGER_MS = 45f

        private const val WARM_NANOS = 220_000_000L

        /** Landing slope of a flight, in units of its distance (≈ 40% of its top speed). */
        const val LAND_SLOPE = 0.55f

        /** The book-close thud sits this far into its sample; it is started this early. */
        const val CLOSE_LEAD_MS = BookSoundEngine.BookCloseLeadMs

        /** Landing press: 1°..1.5° flatter at its deepest (~30 ms), critically damped, ~120 ms. */
        const val PRESS_MIN = 0.0175f
        const val PRESS_MAX = 0.026f
        const val PRESS_OMEGA = 34f
        const val PRESS_END_S = 0.12f
        private const val E_F = 2.7182817f

        /** Sound / haptic strength of a leaf falling back where it was lifted from. */
        const val RETURN_STRENGTH = 0.25f

        /** Grey a landed half keeps for a moment, fading out. */
        const val LAND_DIM = 0.065f
        const val LAND_FADE_S = 0.10f

        /**
         * Landing speed (p per second) to a 0..1 strength for sound and haptics: a slow release
         * lands at ~0.9 (0.3), a tap turn at ~1.7 (0.68), a fling at 2.4 and more (1).
         */
        fun landStrength(speed: Float): Float = 0.3f + 0.7f * ((speed - 0.9f) / 1.5f).coerceIn(0f, 1f)

        private fun sign01(target: Int): Float = if (target == 1) 1f else -1f

        /**
         * Flight time for the remaining distance [dist] (in leaf positions) and the release speed
         * toward the target [vToward] (p per second), bounded by Stage.FlipMinMs..FlipMaxMs.
         */
        fun flightNanos(dist: Float, vToward: Float): Long {
            val base = Stage.FlipMaxMs * sqrt(dist.coerceIn(0f, 1f))
            val byVelocity = if (vToward > 0.05f) 2.6f * dist / vToward * 1000f else Float.MAX_VALUE
            // Short remaining distances may go quicker than FlipMinMs so a fling never brakes.
            val lo = max(40f, Stage.FlipMinMs * dist.coerceIn(0f, 1f))
            val ms = min(base, byVelocity).coerceIn(lo, Stage.FlipMaxMs.toFloat())
            return (ms * 1_000_000L).toLong()
        }

        /** Settle spring around 0 with the stage constants. Returns (position, velocity). */
        fun spring(x0: Float, v0: Float, t: Float): Pair<Float, Float> {
            val w = sqrt(Stage.SettleStiffness)
            val z = Stage.SettleDamping
            val wd = w * sqrt(1f - z * z)
            val c2 = (v0 + z * w * x0) / wd
            val e = exp(-z * w * t)
            val x = e * (x0 * cos(wd * t) + c2 * sin(wd * t))
            val v = e * (v0 * cos(wd * t) - (z * w * c2 + wd * x0) * sin(wd * t))
            return x to v
        }

        val Saver: Saver<BookState, Any> = listSaver(
            save = { listOf(it.currentPage) },
            restore = { BookState(it[0]) },
        )
    }
}

/**
 * Moments of a turn, called from the frame loop (never during draw), for sound and haptics.
 */
internal interface BookTurnListener {
    /** A committed turn has started moving toward [toPage]; it lands in about [flightMs]. */
    fun onLift(leaf: Int, toPage: Int, flightMs: Int, riffle: Boolean) {}

    /** The cover is shutting: contact in [BookState.CLOSE_LEAD_MS] ms or less. */
    fun onCoverClosing() {}

    /**
     * A leaf touched down this frame. [speed] in leaf positions per second, [strength] 0..1
     * derived from it; [returned] if it fell back to where it was lifted from; [closedCover]
     * if this is the cover shutting.
     */
    fun onLand(page: Int, speed: Float, strength: Float, returned: Boolean, closedCover: Boolean) {}
}

/**
 * Remembers a [BookState] for [bookId] across recompositions and configuration changes.
 * [initialPage] is used the first time only (0 = cover, 1 = first month).
 */
@Composable
fun rememberBookState(bookId: String, initialPage: Int = 0): BookState =
    rememberSaveable(bookId, saver = BookState.Saver) { BookState(initialPage) }
