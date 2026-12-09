package app.fliphoto.detail

import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * Back on a detail page: the details card, then the zoom, then the page; and the zoom-out it
 * asks for ends exactly at rest without drifting sideways on the way.
 */
class DetailBackTest {
    @Test
    fun detailsCardGoesFirst() {
        assertEquals(DetailBackStep.HideInfo, detailBackStep(infoShown = true, zoomed = false))
        assertEquals(DetailBackStep.HideInfo, detailBackStep(infoShown = true, zoomed = true))
    }

    @Test
    fun zoomedInZoomsOutInsteadOfClosing() {
        assertEquals(DetailBackStep.ZoomOut, detailBackStep(infoShown = false, zoomed = true))
    }

    @Test
    fun atRestBackCloses() {
        assertEquals(DetailBackStep.Close, detailBackStep(infoShown = false, zoomed = false))
    }

    /** Advances 1/60 s per frame and lets the test look at the state after each one. */
    private class StepClock(private val afterFrame: () -> Unit) : MonotonicFrameClock {
        private var now = 0L
        override suspend fun <R> withFrameNanos(onFrame: (frameTimeNanos: Long) -> R): R {
            now += 16_666_667L
            val r = onFrame(now)
            afterFrame()
            return r
        }
    }

    @Test
    fun zoomOutEndsAtRestAndThenBackCloses() {
        // The user's phone in portrait, a 4:3 landscape photo fitted full width.
        val state = ZoomableState()
        state.layout(Size(1440f, 3168f), Rect(0f, 1044f, 1440f, 2124f))
        state.applyTransform(focus = Offset(1000f, 1300f), zoomChange = 3f, pan = Offset.Zero, pinch = true)
        state.applyTransform(focus = Offset(900f, 1400f), zoomChange = 1f, pan = Offset(-120f, 60f), pinch = false)
        assertTrue(state.isZoomed)
        assertEquals(DetailBackStep.ZoomOut, detailBackStep(infoShown = false, zoomed = state.isZoomed))

        // Scale and pan ease together: one screen point (pivot-relative) stays where it is all the way.
        val s0 = state.scale
        val fixedX = state.offsetX / (1f - s0)
        val fixedY = state.offsetY / (1f - s0)
        var frames = 0
        var worst = 0f
        val clock = StepClock {
            frames++
            worst = maxOf(
                worst,
                abs(state.offsetX + state.scale * fixedX - fixedX),
                abs(state.offsetY + state.scale * fixedY - fixedY),
            )
        }
        runBlocking(clock) { state.zoomOut() }

        assertTrue("animated over several frames, not cut", frames > 5)
        assertTrue("fixed point drifted by $worst px", worst < 0.5f)
        assertEquals(1f, state.scale, 0f)
        assertEquals(0f, state.offsetX, 0f)
        assertEquals(0f, state.offsetY, 0f)
        assertFalse(state.isZoomed)
        assertEquals(DetailBackStep.Close, detailBackStep(infoShown = false, zoomed = state.isZoomed))
    }
}
