package app.fliphoto.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MemoryRotationTest {
    @Test
    fun holdsForTheDayAndWrapsOnManualRefresh() {
        assertEquals(2, chooseMemoryIndex(3, 16, 50, 2, sameDay = true, advance = false))
        assertEquals(0, chooseMemoryIndex(3, 16, 50, 2, sameDay = true, advance = true))
    }

    @Test
    fun rotatesOnNewDayWhenPossibleAndHandlesEmptyLibrary() {
        val index = chooseMemoryIndex(5, 16, 50, 1, sameDay = false, advance = false)
        assertTrue(index in 0..4 && index != 1)
        assertEquals(0, chooseMemoryIndex(1, 16, 50, 0, sameDay = false, advance = false))
        assertEquals(-1, chooseMemoryIndex(0, 16, 50, -1, sameDay = false, advance = false))
    }
}
