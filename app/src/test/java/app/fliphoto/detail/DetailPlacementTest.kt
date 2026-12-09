package app.fliphoto.detail

import androidx.compose.ui.geometry.Size
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where the first sharp decode aims, and where the details card goes next to a video bar.
 * Numbers are the user's phone in portrait (1440 x 3168, 3.5 px per dp).
 */
class DetailPlacementTest {
    private val screen = Size(1440f, 3168f)
    private val barH = 48f * 3.5f
    private val gap = 6f * 3.5f
    private val cardGap = 10f * 3.5f

    // ------------------------------------------------------------ decode size

    @Test
    fun restEdgeIsTheFramesLongSide() {
        // 4:3 landscape: full width. 3:4 portrait: 1440 wide, 1920 tall. 9:16: limited by height.
        assertEquals(1440, detailRestLongEdge(screen, 4f / 3f, quarterTurn = false))
        assertEquals(1920, detailRestLongEdge(screen, 3f / 4f, quarterTurn = false))
        assertEquals(2560, detailRestLongEdge(screen, 9f / 16f, quarterTurn = false))
        // Turned a quarter (landscape): a 4:3 photo fills the height direction instead.
        assertEquals(1920, detailRestLongEdge(screen, 4f / 3f, quarterTurn = true))
        assertEquals(0, detailRestLongEdge(Size.Zero, 4f / 3f, quarterTurn = false))
    }

    @Test
    fun sampleSizeKeepsAtLeastTheShownSize() {
        // 50 MP (8160 long) shown 1920 long: 1/4 gives 2040 >= 1920; 1/5 would be too small.
        assertEquals(4, detailSampleSize(8160, 1920))
        // 12 MP (4000) shown 1440 long: half size, 2000 px.
        assertEquals(2, detailSampleSize(4000, 1440))
        // Already smaller than the screen: full size.
        assertEquals(1, detailSampleSize(1200, 1920))
        for ((src, target) in listOf(8160 to 1920, 4000 to 1440, 6000 to 2560, 12000 to 3168)) {
            val s = detailSampleSize(src, target)
            assertTrue("$src/$s < $target", src / s >= target)
        }
    }

    @Test
    fun sampleSizeNeverFinerThanTheFullDecode() {
        // 16384 px panorama: the full decode is capped at 4096, so at least 1/4 even for a big target.
        assertEquals(4, detailSampleSize(16384, 8000))
        assertEquals(5, detailSampleSize(16384, 3168))
        // Unknown target: straight to the full-size decode's sample.
        assertEquals(2, detailSampleSize(8160, 0))
        assertEquals(1, detailSampleSize(4000, 0))
    }

    @Test
    fun previewMustBeTheWholePhotoTheRightWayRound() {
        assertTrue(previewFits(640, 480, 4f / 3f))
        assertTrue(previewFits(640, 481, 4f / 3f))
        assertFalse("turned", previewFits(480, 640, 4f / 3f))
        assertFalse("square crop", previewFits(360, 360, 4f / 3f))
        assertTrue("aspect unknown", previewFits(360, 360, 0f))
        assertFalse(previewFits(0, 0, 1f))
    }

    // ------------------------------------------------------------ details card vs video bar

    private fun cardBottom(centerY: Float, cardH: Float) = centerY + cardH / 2f

    @Test
    fun photosKeepTheCardWhereItWas() {
        assertEquals(0.80f * 3168f, infoCardCenterY(3168f, 455f, barTop = null, barH = barH, gap = cardGap), 0.01f)
    }

    @Test
    fun wideVideoBarIsFarAboveTheCard() {
        // 16:9 video: 810 tall, bar just under it (top about 2010); the card stays at 0.80.
        val top = videoBarTop(screen, 16f / 9f, barH, gap)
        assertEquals(1584f + 405f + gap, top, 0.5f)
        assertEquals(0.80f * 3168f, infoCardCenterY(3168f, 455f, top, barH, cardGap), 0.01f)
        assertTrue("card below the bar", 0.80f * 3168f - 455f / 2f > top + barH)
    }

    @Test
    fun tallVideoRaisesTheCardAboveItsBar() {
        for (aspect in listOf(9f / 16f, 3f / 4f, 1f)) {
            val top = videoBarTop(screen, aspect, barH, gap)
            val cardH = 455f
            val cy = infoCardCenterY(3168f, cardH, top, barH, cardGap)
            assertTrue("aspect $aspect: card bottom ${cardBottom(cy, cardH)} over bar top $top", cardBottom(cy, cardH) <= top - cardGap + 0.01f)
            // Still in the lower part of the screen, well clear of the date line (0.135).
            assertTrue(cy > 0.6f * 3168f)
        }
        // 9:16: the bar sits at its lowest (centre 0.85), so the card is raised to just above it.
        val top = videoBarTop(screen, 9f / 16f, barH, gap)
        assertEquals(0.85f * 3168f - barH / 2f, top, 0.5f)
    }
}
