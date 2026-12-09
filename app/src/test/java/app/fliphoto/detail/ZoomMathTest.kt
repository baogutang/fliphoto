package app.fliphoto.detail

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pinch / pan / bounds arithmetic of the detail viewer and the compare panes.
 *
 * Numbers are the user's phone in portrait: a 1440 x 3168 container, a 4:3 landscape photo fitted
 * full width (1440 x 1080, pivot at the container centre).
 */
class ZoomMathTest {
    private val containerW = 1440f
    private val containerH = 3168f
    private val pivotX = 720f
    private val pivotY = 1584f
    private val frameW = 1440f
    private val frameH = 1080f

    /** Where content point [p] (pivot-relative, unscaled) is drawn, in container pixels. */
    private fun screen(p: Float, pivot: Float, offset: Float, scale: Float) = pivot + offset + scale * p

    /** Content point under container position [x]. */
    private fun contentAt(x: Float, pivot: Float, offset: Float, scale: Float) = (x - pivot - offset) / scale

    @Test
    fun pinchKeepsThePointUnderStillFingersInPlace() {
        // Fingers near the top of the photo, where it is still smaller than the screen vertically:
        // the old per-event clamp pulled this axis back to the centre on every step.
        val fx = 300f
        val fy = 1150f
        var scale = 1f
        var ox = 0f
        var oy = 0f
        val px = contentAt(fx, pivotX, ox, scale)
        val py = contentAt(fy, pivotY, oy, scale)
        repeat(40) {
            val next = scale * 1.04f
            ox = ZoomMath.focalOffset(ox, scale, next, fx - pivotX)
            oy = ZoomMath.focalOffset(oy, scale, next, fy - pivotY)
            scale = next
            assertEquals(fx, screen(px, pivotX, ox, scale), 1f)
            assertEquals(fy, screen(py, pivotY, oy, scale), 1f)
        }
        assertTrue(scale > 4.5f)
    }

    @Test
    fun pinchFollowsFingersThatMoveWhileZooming() {
        var scale = 1.3f
        var ox = -40f
        var oy = 25f
        var cx = 500f
        var cy = 1300f
        val px = contentAt(cx, pivotX, ox, scale)
        val py = contentAt(cy, pivotY, oy, scale)
        val steps = listOf(
            Triple(1.05f, 12f, -7f),
            Triple(1.10f, 30f, 4f),
            Triple(0.97f, -18f, 22f),
            Triple(1.20f, 3f, -40f),
            Triple(0.85f, 25f, 9f),
            Triple(1.33f, -60f, 15f),
        )
        for ((zoom, panX, panY) in steps) {
            val next = scale * zoom
            // Zoom about the previous centroid, then move by the pan (what the gesture loop does).
            ox = ZoomMath.focalOffset(ox, scale, next, cx - pivotX, panX)
            oy = ZoomMath.focalOffset(oy, scale, next, cy - pivotY, panY)
            scale = next
            cx += panX
            cy += panY
            assertEquals(cx, screen(px, pivotX, ox, scale), 1f)
            assertEquals(cy, screen(py, pivotY, oy, scale), 1f)
        }
    }

    @Test
    fun pinchOnZoomableStateKeepsTheFocusOnBothAxes() {
        val state = ZoomableState()
        val container = Size(containerW, containerH)
        state.layout(container, detailMediaFrame(container, 4f / 3f))
        val focus = Offset(1100f, 1240f)
        val p = Offset(contentAt(focus.x, pivotX, 0f, 1f), contentAt(focus.y, pivotY, 0f, 1f))
        repeat(25) { state.applyTransform(focus, 1.06f, Offset.Zero, pinch = true) }
        assertEquals(focus.x, screen(p.x, pivotX, state.offsetX, state.scale), 1f)
        assertEquals(focus.y, screen(p.y, pivotY, state.offsetY, state.scale), 1f)
        // Zooming out past 1x is about the fingers too (the release springs it back).
        repeat(20) { state.applyTransform(focus, 0.9f, Offset.Zero, pinch = true) }
        assertEquals(focus.x, screen(p.x, pivotX, state.offsetX, state.scale), 1f)
        assertEquals(focus.y, screen(p.y, pivotY, state.offsetY, state.scale), 1f)
    }

    @Test
    fun boundsKeepALargerPictureCoveringTheScreen() {
        val scale = 2.5f
        val lo = ZoomMath.minOffset(frameW * scale, -pivotX, containerW - pivotX)
        val hi = ZoomMath.maxOffset(frameW * scale, -pivotX, containerW - pivotX)
        assertEquals(-1080f, lo, 0.01f)
        assertEquals(1080f, hi, 0.01f)
        // At either bound an edge of the 3600 px wide picture meets the screen edge.
        assertEquals(0f, pivotX + hi - frameW * scale / 2f, 0.01f)
        assertEquals(containerW, pivotX + lo + frameW * scale / 2f, 0.01f)
    }

    @Test
    fun boundsCentreAPictureSmallerThanTheScreen() {
        // 1080 * 2.5 = 2700 < 3168: vertically it can only sit in the middle.
        val scale = 2.5f
        assertEquals(0f, ZoomMath.minOffset(frameH * scale, -pivotY, containerH - pivotY), 0.01f)
        assertEquals(0f, ZoomMath.maxOffset(frameH * scale, -pivotY, containerH - pivotY), 0.01f)
        // With the pivot off the viewport centre, "centred" is the viewport's centre.
        assertEquals(400f, ZoomMath.minOffset(300f, -100f, 900f), 0.01f)
        assertEquals(400f, ZoomMath.maxOffset(300f, -100f, 900f), 0.01f)
    }

    @Test
    fun releaseClampsToTheBoundsAndAnOverZoomSettlesAboutTheFingers() {
        // Pinched to 6.5x near the right edge, then released: back to 5x about the last focus.
        val focus = 1300f - pivotX
        val ox = 2500f
        val tx = ZoomMath.focalOffset(ox, 6.5f, 5f, focus)
        val lo = ZoomMath.minOffset(frameW * 5f, -pivotX, containerW - pivotX)
        val hi = ZoomMath.maxOffset(frameW * 5f, -pivotX, containerW - pivotX)
        val settled = ZoomMath.clampOffset(tx, lo, hi)
        assertEquals(tx, settled, 0.01f) // in range: the point under the fingers stays put
        val p = contentAt(1300f, pivotX, ox, 6.5f)
        assertEquals(1300f, screen(p, pivotX, settled, 5f), 1f)
        // Out of range: it stops exactly at the bound (the left edge on the screen edge).
        assertEquals(hi, ZoomMath.clampOffset(hi + 300f, lo, hi), 0.01f)
        assertEquals(lo, ZoomMath.clampOffset(lo - 300f, lo, hi), 0.01f)
        assertEquals(0f, pivotX + hi - frameW * 5f / 2f, 0.01f)
    }

    @Test
    fun doubleTapZoomsAboutTheTapWhereThereIsRoom() {
        val tapX = 1000f
        val tx = ZoomMath.focalOffset(0f, 1f, 2.5f, tapX - pivotX)
        val lo = ZoomMath.minOffset(frameW * 2.5f, -pivotX, containerW - pivotX)
        val hi = ZoomMath.maxOffset(frameW * 2.5f, -pivotX, containerW - pivotX)
        val x = ZoomMath.clampOffset(tx, lo, hi)
        val p = contentAt(tapX, pivotX, 0f, 1f)
        assertEquals(tapX, screen(p, pivotX, x, 2.5f), 1f)
    }

    @Test
    fun oneFingerPanIsResistedPastTheBoundAndReversible() {
        val lo = -1080f
        val hi = 1080f
        assertEquals(510f, ZoomMath.resistedMove(500f, 10f, lo, hi), 0.001f)
        // 100 px past the bound shows 35 px.
        assertEquals(hi + 35f, ZoomMath.resistedMove(hi - 0f, 100f, lo, hi), 0.001f)
        // Crossing the bound: 20 px inside at full rate, the other 80 px at 0.35.
        assertEquals(hi + 28f, ZoomMath.resistedMove(hi - 20f, 100f, lo, hi), 0.001f)
        // Back by the same finger travel: back to the same place, no drift.
        var x = 900f
        val moves = listOf(150f, 220f, -90f, 60f, -340f)
        for (d in moves) x = ZoomMath.resistedMove(x, d, lo, hi)
        for (d in moves.reversed()) x = ZoomMath.resistedMove(x, -d, lo, hi)
        assertEquals(900f, x, 0.01f)
        // Nothing to pan (picture smaller than the screen on this axis): every move is resisted.
        assertEquals(35f, ZoomMath.resistedMove(0f, 100f, 0f, 0f), 0.001f)
    }

    @Test
    fun comparePanesUseTheSameMathInPaneFractions() {
        // Pane from -0.5 to 0.5; a photo fitted 0.6 of the pane wide, zoomed 1.4x: still narrower.
        assertEquals(0f, ZoomMath.maxOffset(0.6f * 1.4f, -0.5f, 0.5f), 0.0001f)
        // At 2x it is 1.2 panes wide: it may move 0.1 each way.
        assertEquals(0.1f, ZoomMath.maxOffset(0.6f * 2f, -0.5f, 0.5f), 0.0001f)
        assertEquals(-0.1f, ZoomMath.minOffset(0.6f * 2f, -0.5f, 0.5f), 0.0001f)
        // Focal pinch in fractions: the point under (0.3, -0.2) stays there.
        val p = contentAt(0.3f, 0f, 0f, 1f)
        val x = ZoomMath.focalOffset(0f, 1f, 3f, 0.3f)
        assertEquals(0.3f, screen(p, 0f, x, 3f), 0.0005f)
    }

    @Test
    fun detailFrameFillsTheScreenWithoutCropping() {
        val c = Size(containerW, containerH)
        val landscape = detailMediaFrame(c, 4f / 3f)
        assertEquals(0f, landscape.left, 0.01f)
        assertEquals(containerW, landscape.width, 0.01f)
        assertEquals(1080f, landscape.height, 0.01f)
        assertEquals(pivotY, landscape.center.y, 0.01f)
        val portrait = detailMediaFrame(c, 3f / 4f)
        assertEquals(containerW, portrait.width, 0.01f)
        assertEquals(1920f, portrait.height, 0.01f)
        // Taller than the screen's own shape: full height, centred.
        val tall = detailMediaFrame(c, 9f / 21f)
        assertEquals(containerH, tall.height, 0.01f)
        assertEquals(containerH * 9f / 21f, tall.width, 0.01f)
        assertEquals(pivotX, tall.center.x, 0.01f)
        // Landscape stage: the photo is turned, so the frame has the swapped aspect.
        val turned = detailMediaFrame(c, 4f / 3f, quarterTurn = true)
        assertEquals(containerW, turned.width, 0.01f)
        assertEquals(1920f, turned.height, 0.01f)
    }
}
