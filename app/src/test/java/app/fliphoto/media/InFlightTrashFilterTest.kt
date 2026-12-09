package app.fliphoto.media

import org.junit.Assert.assertEquals
import org.junit.Test

class InFlightTrashFilterTest {
    @Test
    fun readStartedBeforeConfirmationDoesNotBringTrashedItemsBack() {
        val filter = InFlightTrashFilter()
        filter.beginRead()
        filter.onCommitted(setOf(1L))
        filter.onCommitted(setOf(3L))

        assertEquals(listOf(2L), filter.filter(listOf(1L, 2L, 3L)) { it })
        filter.endRead()
    }

    @Test
    fun nextReadUsesMediaStoreResultEvenIfAnItemWasRestored() {
        val filter = InFlightTrashFilter()
        filter.beginRead()
        filter.onCommitted(setOf(1L))
        assertEquals(listOf(2L), filter.filter(listOf(1L, 2L)) { it })
        filter.endRead()

        filter.beginRead()
        assertEquals(listOf(1L, 2L), filter.filter(listOf(1L, 2L)) { it })
        filter.endRead()
    }

    @Test
    fun confirmationBeforeAReadAndCanceledReadsDoNotLeaveFiltersBehind() {
        val filter = InFlightTrashFilter()
        filter.onCommitted(setOf(1L))
        filter.beginRead()
        assertEquals(listOf(1L, 2L), filter.filter(listOf(1L, 2L)) { it })
        filter.onCommitted(setOf(2L))
        filter.endRead()

        filter.beginRead()
        assertEquals(listOf(1L, 2L), filter.filter(listOf(1L, 2L)) { it })
        filter.endRead()
    }
}
