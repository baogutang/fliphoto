package app.fliphoto.stats

import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class CleanupHistoryTest {
    @Test
    fun addsEachConfirmedBatchToItsOwnMonth() {
        val january = YearMonth.of(2025, 1)
        val february = YearMonth.of(2025, 2)
        val history = mapOf(january to CleanedMonth(3, 300))
        val batch = mapOf(january to CleanedMonth(2, 120), february to CleanedMonth(1, 230))
        assertEquals(
            mapOf(january to CleanedMonth(5, 420), february to CleanedMonth(1, 230)),
            accumulateHistory(history, batch),
        )
    }

    @Test
    fun confirmationBatchesUseLocalCaptureMonthsIncludingYearBoundaries() {
        val zone = ZoneId.of("Asia/Shanghai")
        val december = Instant.parse("2025-12-31T15:59:59Z").toEpochMilli()
        val january = Instant.parse("2025-12-31T16:00:00Z").toEpochMilli()
        assertEquals(
            mapOf(YearMonth.of(2025, 12) to CleanedMonth(1, 100), YearMonth.of(2026, 1) to CleanedMonth(2, 550)),
            cleanupBatch(listOf(CleanedItem(1, december, 100), CleanedItem(2, january, 150), CleanedItem(3, january, 400)), zone),
        )
    }

    @Test
    fun proportionIncludesAlreadyCleanedItemsInOriginalTotal() {
        assertEquals(0.25f, cleanedFraction(3, 1), 0f)
        assertEquals(1f, cleanedFraction(0, 63), 0f)
        assertEquals(0f, cleanedFraction(0, 0), 0f)
        assertEquals(0f, cleanedFraction(19, 0), 0f)
    }
}
