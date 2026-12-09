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

    @Test
    fun restoredAndRedeletedPhotoIsNotCountedTwice() {
        val zone = ZoneId.of("Asia/Shanghai")
        val ts = Instant.parse("2025-08-12T08:00:00Z").toEpochMilli()
        val august = YearMonth.of(2025, 8)
        val photoA = CleanedItem(id = 42L, dateMillis = ts, sizeBytes = 2_400_000L)
        val photoB = CleanedItem(id = 43L, dateMillis = ts, sizeBytes = 1_100_000L)

        val first = recordCleanedItems(CleanupHistoryState(), listOf(photoA), zone)
        assertEquals(1, first.addedCount)
        assertEquals(2_400_000L, first.addedBytes)
        assertEquals(mapOf(august to CleanedMonth(1, 2_400_000L)), first.state.months)

        // Same photo restored from Recently Deleted and deleted again alongside a new photo.
        val second = recordCleanedItems(first.state, listOf(photoA, photoB, photoB), zone)
        assertEquals(1, second.addedCount)
        assertEquals(1_100_000L, second.addedBytes)
        assertEquals(mapOf(august to CleanedMonth(2, 3_500_000L)), second.state.months)

        // Deleting only already-counted photos produces a no-op delta.
        val third = recordCleanedItems(second.state, listOf(photoA, photoB), zone)
        assertEquals(0, third.addedCount)
        assertEquals(0L, third.addedBytes)
        assertEquals(second.state, third.state)
    }

    @Test
    fun preservesLegacyHistoryWithoutRecordedKeysAndCountsDistinctFileSize() {
        val zone = ZoneId.of("Asia/Shanghai")
        val ts = Instant.parse("2025-05-03T10:00:00Z").toEpochMilli()
        val may = YearMonth.of(2025, 5)
        // Legacy v1 state: existing monthly counts, no recordedKeys yet.
        val legacy = CleanupHistoryState(months = mapOf(may to CleanedMonth(4, 8_000_000L)), recordedKeys = emptySet())

        val item = CleanedItem(id = 99L, dateMillis = ts, sizeBytes = 1_500_000L)
        val afterFirst = recordCleanedItems(legacy, listOf(item), zone)
        assertEquals(mapOf(may to CleanedMonth(5, 9_500_000L)), afterFirst.state.months)
        assertEquals(1_500_000L, afterFirst.addedBytes)

        // Same MediaStore id with a different file size (e.g. edited or reused id) counts separately.
        val resized = item.copy(sizeBytes = 1_800_000L)
        val afterResized = recordCleanedItems(afterFirst.state, listOf(resized), zone)
        assertEquals(mapOf(may to CleanedMonth(6, 11_300_000L)), afterResized.state.months)
        assertEquals(1_800_000L, afterResized.addedBytes)
    }
}
