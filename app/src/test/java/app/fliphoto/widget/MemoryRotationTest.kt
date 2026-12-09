package app.fliphoto.widget

import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MemoryRotationTest {
    private data class FakeMedia(val id: Long, val dateMillis: Long, val isVideo: Boolean = false)

    private val zone: ZoneId = ZoneId.of("Asia/Shanghai")

    private fun at(year: Int, month: Int, day: Int, hour: Int = 12): Long =
        LocalDate.of(year, month, day).atTime(hour, 0).atZone(zone).toInstant().toEpochMilli()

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

    @Test
    fun prefersPastYearsOnThisDayStillsSortedById() {
        val today = LocalDate.of(2026, 8, 22)
        val items = listOf(
            FakeMedia(30, at(2024, 8, 22)),
            FakeMedia(10, at(2023, 8, 22)),
            FakeMedia(20, at(2025, 8, 22), isVideo = true),
            FakeMedia(40, at(2026, 8, 22)), // current year is not a past-year memory
            FakeMedia(50, at(2026, 8, 5)),  // this month fallback candidate
        )
        val selection = selectMemoryCandidates(
            items = items,
            today = today,
            zone = zone,
            idOf = FakeMedia::id,
            dateMillisOf = FakeMedia::dateMillis,
            isVideoOf = FakeMedia::isVideo,
        )
        assertFalse(selection.isMonthFallback)
        assertEquals(listOf(10L, 30L), selection.items.map { it.id })
    }

    @Test
    fun fallsBackToThisMonthStillsWhenNoPastYearMemoriesExist() {
        val today = LocalDate.of(2026, 8, 22)
        val items = listOf(
            FakeMedia(8, at(2026, 8, 15)),
            FakeMedia(3, at(2026, 8, 1)),
            FakeMedia(4, at(2026, 8, 20), isVideo = true), // videos excluded
            FakeMedia(5, at(2026, 7, 31)),                 // previous month excluded
            FakeMedia(6, at(2025, 8, 21)),                 // different day in past year excluded
        )
        val selection = selectMemoryCandidates(
            items = items,
            today = today,
            zone = zone,
            idOf = FakeMedia::id,
            dateMillisOf = FakeMedia::dateMillis,
            isVideoOf = FakeMedia::isVideo,
        )
        assertTrue(selection.isMonthFallback)
        assertEquals(listOf(3L, 8L), selection.items.map { it.id })
    }

    @Test
    fun returnsEmptyFallbackWhenNeitherOnThisDayNorThisMonthHasStills() {
        val today = LocalDate.of(2026, 8, 22)
        val items = listOf(
            FakeMedia(1, at(2026, 8, 10), isVideo = true),
            FakeMedia(2, at(2026, 7, 22)),
            FakeMedia(3, at(2025, 8, 21)),
        )
        val selection = selectMemoryCandidates(
            items = items,
            today = today,
            zone = zone,
            idOf = FakeMedia::id,
            dateMillisOf = FakeMedia::dateMillis,
            isVideoOf = FakeMedia::isVideo,
        )
        assertTrue(selection.isMonthFallback)
        assertTrue(selection.items.isEmpty())
        assertEquals(-1, chooseMemoryIndex(selection.items.size, today.toEpochDay(), 1, -1, sameDay = false, advance = false))
    }

    @Test
    fun handlesEmptyInputAndLeapDayWithoutFallbackMismatch() {
        val leapDay = LocalDate.of(2028, 2, 29)
        val empty = selectMemoryCandidates(
            items = emptyList<FakeMedia>(),
            today = leapDay,
            zone = zone,
            idOf = FakeMedia::id,
            dateMillisOf = FakeMedia::dateMillis,
            isVideoOf = FakeMedia::isVideo,
        )
        assertTrue(empty.isMonthFallback)
        assertTrue(empty.items.isEmpty())

        val pastLeap = listOf(FakeMedia(7, at(2024, 2, 29)), FakeMedia(9, at(2028, 2, 10)))
        val matched = selectMemoryCandidates(
            items = pastLeap,
            today = leapDay,
            zone = zone,
            idOf = FakeMedia::id,
            dateMillisOf = FakeMedia::dateMillis,
            isVideoOf = FakeMedia::isVideo,
        )
        assertFalse(matched.isMonthFallback)
        assertEquals(listOf(7L), matched.items.map { it.id })
    }
}
