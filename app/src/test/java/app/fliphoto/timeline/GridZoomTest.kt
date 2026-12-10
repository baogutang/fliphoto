package app.fliphoto.timeline

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.exp

class GridZoomTest {

    @Test
    fun levelsOnAPhoneInPortrait() {
        // 1080 px at 420 dpi: 411 dp wide.
        val levels = GridZoom.levels(411f)
        assertEquals(listOf(1, 2, 3, 4, 5, 9), levels.map { it.columns })
        assertEquals(listOf(0, 1, 2, 3, 4, 5), levels.map { it.index })
    }

    @Test
    fun defaultLevelKeepsTheOldFourColumnsOnPhones() {
        for (w in listOf(360f, 392f, 411f, 430f)) {
            assertEquals("width $w", 4, GridZoom.columnsAt(w, GridZoom.DEFAULT))
        }
    }

    @Test
    fun levelsOnALargeTabletInLandscape() {
        // 13" tablet, 1366 dp wide.
        assertEquals(listOf(4, 6, 9, 12, 18, 30), GridZoom.levels(1366f).map { it.columns })
    }

    @Test
    fun repeatedColumnCountsAreOneLevel() {
        // A narrow window: the first levels all come out as one column.
        val levels = GridZoom.levels(150f)
        assertEquals(listOf(1, 2, 3), levels.map { it.columns })
        assertEquals(listOf(0, 3, 5), levels.map { it.index })
        // Every count appears once and the counts only grow.
        for (w in 100..1500 step 7) {
            val cols = GridZoom.levels(w.toFloat()).map { it.columns }
            assertEquals(cols.distinct(), cols)
            assertEquals(cols.sorted(), cols)
            assertTrue(cols.first() >= 1)
        }
    }

    @Test
    fun aRememberedLevelMapsToItsColumnsOnThisScreen() {
        val narrow = GridZoom.levels(150f)
        // L4 (76 dp) on a 150 dp grid is 2 columns, which is not a level here: the nearest is used.
        assertEquals(1, GridZoom.positionOf(narrow, 150f, 3))
        val phone = GridZoom.levels(411f)
        assertEquals(3, GridZoom.positionOf(phone, 411f, GridZoom.DEFAULT))
        assertEquals(0, GridZoom.positionOf(phone, 411f, -4))
        assertEquals(5, GridZoom.positionOf(phone, 411f, 99))
    }

    @Test
    fun smallCellsLoseTheirMarksAndGaps() {
        assertEquals(2f, GridZoom.gapDp(80f), 0f)
        assertEquals(1f, GridZoom.gapDp(45f), 0f)
        assertTrue(GridZoom.showsMarks(GridZoom.cellDp(411f, 5)))
        assertTrue(!GridZoom.showsMarks(GridZoom.cellDp(411f, 9)))
        // Cells and gaps fill the width exactly.
        val c = GridZoom.cellSize(1080f, 4, 5f)
        assertEquals(1080f, 4 * c + 3 * 5f, 1e-3f)
    }

    private val phoneCells = floatArrayOf(1080f, 537f, 357f, 266f, 212f, 119f)

    @Test
    fun aPinchShowsTheLevelWithTheLargestCellsNotBiggerThanTheFingersAsk() {
        // At rest: the level itself.
        assertEquals(3, GridZoom.floorLevel(phoneCells, 266f))
        // Spreading: stays on L3, drawn larger, until the cells reach L2's size.
        assertEquals(3, GridZoom.floorLevel(phoneCells, 300f))
        assertEquals(2, GridZoom.floorLevel(phoneCells, 357f))
        // Pinching in: at once the denser level, drawn larger than its own size (no empty strip).
        assertEquals(4, GridZoom.floorLevel(phoneCells, 265f))
        // One quick pinch can cross several.
        assertEquals(0, GridZoom.floorLevel(phoneCells, 2000f))
        assertEquals(5, GridZoom.floorLevel(phoneCells, 60f))
    }

    @Test
    fun letGoSettlesOnTheNearestLevelOrWhereTheSpeedCarriesIt() {
        // Still: the nearest level.
        assertEquals(3, GridZoom.settleLevel(phoneCells, 280f, 0f))
        assertEquals(2, GridZoom.settleLevel(phoneCells, 340f, 0f))
        // Spreading the fingers fast just after a switch point: carried one level further.
        assertEquals(2, GridZoom.settleLevel(phoneCells, 300f, 3f))
        // Pinching in fast: toward smaller cells.
        assertEquals(4, GridZoom.settleLevel(phoneCells, 250f, -3f))
        // Never more than one level past the nearest, however fast.
        assertEquals(2, GridZoom.settleLevel(phoneCells, 280f, 80f))
        assertEquals(4, GridZoom.settleLevel(phoneCells, 266f, -80f))
        // At the ends it stays at the end.
        assertEquals(0, GridZoom.settleLevel(phoneCells, 1200f, 5f))
        assertEquals(5, GridZoom.settleLevel(phoneCells, 100f, -5f))
    }

    @Test
    fun rubberBandGivesLessAndLessPastTheEnds() {
        val min = 119f
        val max = 1080f
        assertEquals(500f, GridZoom.rubber(500f, min, max), 0f)
        var last = max
        for (k in 1..40) {
            val v = max * (1f + 0.1f * k)
            val r = GridZoom.rubber(v, min, max)
            assertTrue(r > last)
            assertTrue(r < max * exp(GridZoom.RUBBER))
            last = r
        }
        // Continuous at the end: just past the end it moves with the finger.
        val just = GridZoom.rubber(max * 1.001f, min, max)
        assertEquals(max * 1.001f, just, 0.05f)
        val below = GridZoom.rubber(min * 0.5f, min, max)
        assertTrue(below < min && below > min / exp(GridZoom.RUBBER))
    }

    @Test
    fun pinchKeepsThePointUnderTheFingers() {
        var z = ZoomTransform.Identity
        // Content point under (300, 900) at the start.
        val lx = z.layoutX(300f)
        val ly = z.layoutY(900f)
        // The fingers spread and drift.
        var cx = 300f
        var cy = 900f
        repeat(30) { i ->
            val nx = cx + 3f
            val ny = cy - 2f
            z = z.pinch(1f + 0.01f * (i % 4), cx, cy, nx, ny)
            cx = nx
            cy = ny
        }
        assertEquals(cx, z.screenX(lx), 1e-2f)
        assertEquals(cy, z.screenY(ly), 1e-2f)
    }

    @Test
    fun switchingLayoutsMorphsTheAnchorPhotoFromWhereItWas() {
        // Four columns of 266 px pinched to 1.2x about (700, 1200); the anchor cell sits at layout
        // (812, 1000). The new layout (three columns of 357 px) is drawn at 266 * 1.2 / 357.
        val before = ZoomTransform.Identity.about(1.2f, 700f, 1200f)
        val from = floatArrayOf(before.screenX(812f), before.screenY(1000f), 266f * 1.2f, 266f * 1.2f)
        val after = ZoomTransform(266f * 1.2f / 357f, -40f, -90f)
        val m = ZoomAnchor.morph(from, 359f, 700f, 357f, 357f, after)
        // At the start of the morph it is drawn exactly where it was, at the same size.
        assertEquals(from[0], after.screenX(359f + m[0]), 1e-2f)
        assertEquals(from[1], after.screenY(700f + m[1]), 1e-2f)
        assertEquals(1f, m[2], 1e-4f)
        assertEquals(1f, m[3], 1e-4f)
    }

    @Test
    fun morphOfABoxAlreadyInPlaceIsNothing() {
        val z = ZoomTransform(0.9f, 40f, -12f)
        val m = ZoomAnchor.morph(floatArrayOf(z.screenX(10f), z.screenY(20f), 90f * 0.9f, 45f * 0.9f), 10f, 20f, 90f, 45f, z)
        assertEquals(0f, m[0], 1e-4f)
        assertEquals(0f, m[1], 1e-4f)
        assertEquals(1f, m[2], 1e-4f)
        assertEquals(1f, m[3], 1e-4f)
    }

    @Test
    fun aMoveThatWouldUncoverTheWindowGoesIntoTheScroll() {
        val h = 2400f
        // Drawn 1.3x: the grid covers its window while ty is in [-720, 0].
        val r = ZoomAnchor.coverRange(h, 1.3f)
        assertEquals(-720f, r[0], 1e-3f)
        assertEquals(0f, r[1], 0f)
        // 100 px too low: the list scrolls back 100 / 1.3 and the move is back in range.
        val a = ZoomAnchor.absorb(100f, 1.3f, h, 5000f, 90000f)
        assertEquals(5000f - 100f / 1.3f, a[0], 1e-2f)
        assertEquals(0f, a[1], 1e-3f)
        // At the very top of the list it cannot: the rest stays in the move.
        val top = ZoomAnchor.absorb(100f, 1.3f, h, 30f, 90000f)
        assertEquals(0f, top[0], 0f)
        assertEquals(100f - 30f * 1.3f, top[1], 1e-3f)
        // In range, or smaller than the window (rubber band): nothing to do.
        assertEquals(-300f, ZoomAnchor.absorb(-300f, 1.3f, h, 10f, 100f)[1], 0f)
        assertEquals(50f, ZoomAnchor.absorb(50f, 0.9f, h, 10f, 100f)[1], 0f)
    }
}
