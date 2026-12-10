package app.fliphoto.timeline

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The computed layout must match what the lazy grid lays out (spacing, uneven pixels, lines). */
class GridGeometryTest {
    // Three months of 5, 0 and 9 photos; 1080 px wide, 4 columns, 5 px gaps, 168 px headings.
    private val g = GridGeometry(intArrayOf(5, 0, 9), 4, 1080, 5, 168)

    @Test
    fun cellsSplitTheWidthLikeTheGrid() {
        // 1080 - 15 = 1065 = 4 * 266 + 1: the first column takes the extra pixel.
        assertEquals(266, g.slot)
        assertEquals(267, g.cellWidth(0))
        assertEquals(266, g.cellWidth(1))
        assertEquals(0, g.cellLeft(0))
        assertEquals(272, g.cellLeft(1))
        assertEquals(543, g.cellLeft(2))
        assertEquals(1080, g.cellLeft(3) + g.cellWidth(3))
        assertEquals(266, g.cellH)
    }

    @Test
    fun linesStackWithGapsBetweenThem() {
        // Month 0: heading (index 0), cells 1..5 on two lines. Month 1: heading only (6).
        // Month 2: heading (7), cells 8..16 on three lines.
        assertEquals(0, g.top(0))
        assertEquals(173, g.top(1))
        assertEquals(173, g.top(4))
        assertEquals(173 + 271, g.top(5))
        assertEquals(173 + 2 * 271, g.top(6))
        assertEquals(g.top(6) + 173, g.top(7))
        assertEquals(g.top(7) + 173, g.top(8))
        assertEquals(g.top(8) + 2 * 271, g.top(16))
        assertEquals(17, g.count)
        assertEquals(g.top(16) + 266, g.contentHeight)
        assertTrue(g.isHeader(6))
        assertFalse(g.isHeader(5))
        assertEquals(1080, g.widthOf(7))
        assertEquals(168, g.heightOf(7))
        assertEquals(g.cellLeft(1), g.left(6 + 1 + 1 + 1))
    }

    @Test
    fun pointsFindTheirEntry() {
        assertEquals(0, g.indexAt(500f, 10f))
        assertEquals(1, g.indexAt(10f, 200f))
        assertEquals(4, g.indexAt(1000f, 200f))
        assertEquals(5, g.indexAt(10f, 500f))
        // Past the last photo of a short line: the last photo.
        assertEquals(5, g.indexAt(1000f, 500f))
        assertEquals(16, g.indexAt(10f, g.contentHeight + 500f))
        assertEquals(10, g.indexAt(600f, g.top(8) + 10f))
    }

    @Test
    fun scrollPositionsRoundTrip() {
        for (s in listOf(0, 1, 172, 173, 300, 444, 700, 900, 1200, g.contentHeight - 1)) {
            val p = g.position(s)
            assertEquals("scroll $s", s, g.scrollOf(p[0], p[1]))
            assertTrue(p[1] >= 0)
        }
        assertArrayEquals(intArrayOf(1, 0), g.position(173))
        assertArrayEquals(intArrayOf(0, 172), g.position(172))
        assertEquals(g.contentHeight + 100 + 50 - 2000, g.maxScroll(2000, 100, 50))
        assertEquals(0, GridGeometry(intArrayOf(1), 4, 1080, 5, 168).maxScroll(2000, 100, 50))
    }

    @Test
    fun emptyGridIsHarmless() {
        val e = GridGeometry(IntArray(0), 3, 900, 2, 100)
        assertEquals(0, e.count)
        assertEquals(0, e.contentHeight)
        assertArrayEquals(intArrayOf(0, 0), e.position(50))
        assertEquals(0, e.indexAt(5f, 5f))
    }
}
