package app.fliphoto.burst

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.hypot

/**
 * Paths of the book bursting into the month grid. Numbers are a phone in portrait: a 1080 px wide
 * window, the open spread about 1000 × 700 px centred at (540, 1100), grid cells 266 px.
 */
class BurstMathTest {
    private val cx = 540f
    private val cy = 1100f

    /** Day cells of a month (7 × 5, oldest top-left) and grid cells (4 columns, newest first). */
    private fun month(days: Int): Pair<List<BurstPose>, List<BurstPose>> {
        val book = ArrayList<BurstPose>()
        val grid = ArrayList<BurstPose>()
        for (d in 0 until days) {
            val col = (d + 2) % 7
            val row = (d + 2) / 7
            book += BurstPose(cx - 470f + 1000f / 7f * (col + 0.5f), cy - 300f + 120f * (row + 0.5f), 130f, 110f, 0f)
            val g = days - 1 - d
            grid += BurstPose(133f + 268f * (g % 4), 230f + 266f / 2f + 268f * (g / 4), 266f, 266f, 0f)
        }
        return book to grid
    }

    private fun paths(days: Int): List<BurstPath> {
        val (book, grid) = month(days)
        val fit = BurstFit.of(book.indices.map { floatArrayOf(book[it].cx, book[it].cy, grid[it].cx, grid[it].cy) }, cx, cy)
        val reach = book.maxOf { hypot(it.cx - cx - fit.sourceX, it.cy - cy - fit.sourceY) }
        val longest = book.indices.maxOf { hypot(grid[it].cx - book[it].cx, grid[it].cy - book[it].cy) }
        return book.indices.map { BurstPath(book[it], grid[it], cx, cy, fit, 1000f, reach, longest) }
    }

    @Test
    fun pathsStartInTheDayCellAndEndExactlyInTheGridCell() {
        val (book, grid) = month(12)
        val ps = paths(12)
        for (i in ps.indices) {
            val a = ps[i].sample(0f)
            val b = ps[i].sample(1f)
            assertEquals(book[i].cx, a.pose.cx, 0.01f)
            assertEquals(book[i].cy, a.pose.cy, 0.01f)
            assertEquals(book[i].w, a.pose.w, 0.01f)
            assertEquals(1f, a.scale, 0f)
            assertEquals(grid[i].cx, b.pose.cx, 0.01f)
            assertEquals(grid[i].cy, b.pose.cy, 0.01f)
            assertEquals(grid[i].w, b.pose.w, 0.01f)
            assertEquals(grid[i].h, b.pose.h, 0.01f)
            assertEquals(0f, b.pose.angle, 1e-5f)
            assertEquals(1f, b.scale, 0f)
            assertEquals(1f, ps[i].cropBlend(1f), 0f)
            assertEquals(0f, ps[i].perspective(1f), 0f)
        }
    }

    @Test
    fun theLandingComesToRestWithoutABump() {
        // Over the last 2% the photo moves less than a pixel: no visible jump at the hand-off.
        for (p in paths(20)) {
            val a = p.sample(0.98f).pose
            val b = p.sample(1f).pose
            assertTrue(hypot(a.cx - b.cx, a.cy - b.cy) < 1f)
            assertTrue(abs(a.w - b.w) < 0.5f)
        }
    }

    @Test
    fun photosShootOutwardFirst() {
        val (book, _) = month(20)
        val ps = paths(20)
        val fit = BurstFit.of(book.indices.map { floatArrayOf(book[it].cx, book[it].cy, 0f, 0f) }, cx, cy)
        var outward = 0
        for (i in ps.indices) {
            val p = ps[i].sample(0.08f).pose
            val r0 = hypot(book[i].cx - cx - fit.sourceX, book[i].cy - cy - fit.sourceY)
            val r1 = hypot(p.cx - cx - fit.sourceX, p.cy - cy - fit.sourceY)
            if (r1 > r0) outward++
            assertTrue(ps[i].sample(0.2f).scale > 1f)
        }
        assertTrue("$outward of ${ps.size} moved outward", outward >= ps.size - 2)
    }

    @Test
    fun neighboursBarelyOverlapAtTheEnd() {
        // Real timing: lower rows land later (the wave). In the last 100 ms of any photo's flight
        // it overlaps no other photo by more than 15% of a cell.
        for (days in listOf(12, 24, 31)) {
            val (_, grid) = month(days)
            val ps = paths(days)
            val rows = grid.map { ((it.cy - 363f) / 268f).toInt() }
            val last = rows.max().coerceAtLeast(1)
            val flight = rows.map { BurstSchedule.flight(BurstTuning.PHONE_FLIGHT, it / last.toFloat()) }
            val cell = grid[0].w * grid[0].h
            for (i in ps.indices) {
                var t = flight[i] - 0.10f
                while (t <= flight[i] + 1e-4f) {
                    val a = ps[i].sample(t / flight[i])
                    for (j in ps.indices) {
                        if (j == i) continue
                        val b = ps[j].sample(t / flight[j])
                        val o = BurstQuad.overlap(a.pose, a.scale, b.pose, b.scale)
                        assertTrue("$days days t=$t $i/$j overlap ${o / cell}", o <= 0.15f * cell)
                    }
                    t += 0.005f
                }
            }
        }
    }

    @Test
    fun aPhotoWithNoCellOnScreenFliesOutAndAway() {
        val (book, _) = month(5)
        val fit = BurstFit.of(book.map { floatArrayOf(it.cx, it.cy, it.cx, it.cy + 200f) }, cx, cy)
        val p = BurstPath(book[4], null, cx, cy, fit, 1000f, 400f, 400f)
        val end = p.sample(1f).pose
        assertTrue(hypot(end.cx - book[4].cx, end.cy - book[4].cy) > 50f)
        assertEquals(book[4].w, end.w, 0f)
        assertEquals(0f, p.cropBlend(0.5f), 0f)
    }

    @Test
    fun fitTurnsTheCalendarAboutHalfRound() {
        val (book, grid) = month(28)
        val fit = BurstFit.of(book.indices.map { floatArrayOf(book[it].cx, book[it].cy, grid[it].cx, grid[it].cy) }, cx, cy)
        // Oldest top-left in the book, newest top-left in the grid: close to half a turn.
        assertTrue(abs(fit.turn) > 2.2f)
        assertEquals(BurstFit.Identity.turn, BurstFit.of(emptyList(), cx, cy).turn, 0f)
        // A single cell has no spread: the floor keeps the sizes usable.
        val one = BurstFit.of(listOf(floatArrayOf(100f, 100f, 300f, 300f)), cx, cy)
        assertTrue(one.bookW >= 24f && one.gridH >= 24f)
    }

    @Test
    fun easingsRunFromZeroToOne() {
        for (f in listOf<(Float) -> Float>(BurstEase::smooth, BurstEase::easeOut, BurstEase::easeIn, BurstEase::glide)) {
            assertEquals(0f, f(0f), 1e-6f)
            assertEquals(1f, f(1f), 1e-6f)
            assertEquals(0f, f(-3f), 1e-6f)
            assertEquals(1f, f(4f), 1e-6f)
            var last = -1f
            for (k in 0..100) {
                val v = f(k / 100f)
                assertTrue(v >= last - 1e-6f)
                last = v
            }
        }
        // The kick peaks at 1 a third of the way and is gone by its end.
        assertEquals(1f, BurstEase.kick(BurstTuning.KICK_END / 3f), 1e-4f)
        assertEquals(0f, BurstEase.kick(BurstTuning.KICK_END), 0f)
        assertEquals(0f, BurstEase.kick(0f), 0f)
        // Glide starts and ends at rest.
        assertEquals(0f, (BurstEase.glide(0.001f) - BurstEase.glide(0f)) / 0.001f, 0.02f)
        assertEquals(0f, (BurstEase.glide(1f) - BurstEase.glide(0.999f)) / 0.001f, 0.02f)
    }

    @Test
    fun clocksRunForwardBackwardAndTurnRound() {
        val f = BurstClock.Forward(0.1f, 0.4f)
        assertEquals(0f, f.progress(0.05f), 0f)
        assertEquals(0.5f, f.progress(0.3f), 1e-5f)
        assertEquals(1f, f.progress(0.6f), 0f)
        assertTrue(f.isDone(0.5f))
        val b = BurstClock.Backward(0f, 0.4f)
        assertEquals(1f, b.progress(0f), 0f)
        assertEquals(0f, b.progress(0.4f), 0f)
        // Interrupted half way while moving forward: keeps going a little, then returns to 0.
        val turn = BurstClock.reverse(1f, 0.5f, 2.5f, BurstTuning.PHONE_FLIGHT)
        assertEquals(0.5f, turn.progress(1f), 1e-5f)
        assertTrue(turn.progress(1.01f) > 0.5f)
        var t = 1f
        while (!turn.isDone(t)) t += 0.004f
        assertEquals(0f, turn.progress(t), 1e-5f)
        // Its speed at the start matches the 0.7 × rate it was given.
        assertEquals(0.7f * 2.5f, turn.rate(1.0001f), 0.05f)
    }

    @Test
    fun tweensRetargetFromWhereTheyAre() {
        val tw = BurstTween(0f, 1f, 0f, 0.2f, BurstCurve.Linear)
        assertEquals(0.5f, tw.value(0.1f), 1e-5f)
        tw.retarget(0f, 0.1f, 0f, 0.1f, BurstCurve.Smooth)
        assertEquals(0.5f, tw.value(0.1f), 1e-5f)
        assertEquals(0f, tw.value(0.2f), 1e-5f)
        assertEquals(3f, BurstTween.constant(3f).value(9f), 0f)
    }

    @Test
    fun cellsThatDoNotFlyFadeInRowByRow() {
        val top = BurstSchedule.revealStart(0f)
        val bottom = BurstSchedule.revealStart(1f)
        assertEquals(BurstTuning.REVEAL_FROM, top, 1e-6f)
        assertEquals(BurstTuning.REVEAL_TO, bottom + BurstTuning.REVEAL_FADE, 1e-6f)
        assertEquals(0f, BurstSchedule.revealAlpha(top, top), 0f)
        assertEquals(1f, BurstSchedule.revealAlpha(top + BurstTuning.REVEAL_FADE, top), 0f)
        // Collapsing: the bottom row goes first, the top row is gone by HIDE_TO.
        assertEquals(0f, BurstSchedule.hideStart(1f), 0f)
        assertTrue(BurstSchedule.hideStart(0f) > BurstSchedule.hideStart(0.5f))
        assertEquals(1f, BurstSchedule.hideAlpha(0f, BurstSchedule.hideStart(0f)), 0f)
        assertEquals(0f, BurstSchedule.hideAlpha(BurstTuning.HIDE_TO, BurstSchedule.hideStart(0f)), 1e-6f)
        // Lower rows land later, never more than the wave.
        assertEquals(BurstTuning.PHONE_FLIGHT + BurstTuning.WAVE, BurstSchedule.flight(BurstTuning.PHONE_FLIGHT, 1f), 1e-6f)
        assertTrue(BurstSchedule.base(true) > BurstSchedule.base(false))
        // Whole burst stays within the asked lengths (≈ 0.45 s phone, ≈ 0.5 s tablet).
        assertTrue(BurstSchedule.flight(BurstSchedule.base(false), 1f) <= 0.46f)
        assertTrue(BurstSchedule.flight(BurstSchedule.base(true), 1f) <= 0.51f)
    }

    @Test
    fun quadsAndCrops() {
        val q = BurstQuad.corners(BurstPose(100f, 50f, 40f, 20f))
        assertEquals(80f, q[0], 1e-4f)
        assertEquals(40f, q[1], 1e-4f)
        assertEquals(120f, q[4], 1e-4f)
        assertEquals(60f, q[5], 1e-4f)
        val book = BurstPose(100f, 50f, 40f, 20f)
        val skew = floatArrayOf(82f, 41f, 119f, 39f, 121f, 61f, 79f, 59f)
        val kept = BurstQuad.blend(book, 1f, book, skew, 1f)
        for (i in 0 until 8) assertEquals(skew[i], kept[i], 1e-4f)
        val gone = BurstQuad.blend(book, 1f, book, skew, 0f)
        for (i in 0 until 8) assertEquals(q[i], gone[i], 1e-4f)
        val wide = BurstQuad.crop(400f, 200f, 1f)
        assertEquals(100f, wide[0], 1e-4f)
        assertEquals(300f, wide[2], 1e-4f)
        val tall = BurstQuad.crop(200f, 400f, 2f)
        assertEquals(150f, tall[1], 1e-4f)
        assertEquals(250f, tall[3], 1e-4f)
    }
}
