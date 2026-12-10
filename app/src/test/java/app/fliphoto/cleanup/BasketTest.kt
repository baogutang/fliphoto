package app.fliphoto.cleanup

import org.junit.Assert.assertEquals
import org.junit.Test

class BasketTest {
    private data class Pick(val id: Long, val size: Long, val source: CleanupSource)

    @Test
    fun totalsCountEveryItemAndIgnoreUnknownSizes() {
        assertEquals(BasketTotals(0, 0), basketTotals(emptyList()))
        assertEquals(BasketTotals(3, 3_000_000), basketTotals(listOf(1_000_000, 2_000_000, 0)))
        assertEquals(BasketTotals(2, 5), basketTotals(listOf(5, -1)))
    }

    @Test
    fun sectionsFollowTheFixedSourceOrderAndKeepMarkingOrder() {
        val picks = listOf(
            Pick(1, 10, CleanupSource.OneByOne),
            Pick(2, 10, CleanupSource.Screenshots),
            Pick(3, 10, CleanupSource.Similar),
            Pick(4, 10, CleanupSource.OneByOne),
            Pick(5, 10, CleanupSource.LargeFiles),
            Pick(6, 10, CleanupSource.Similar),
        )
        val sections = basketSections(picks) { it.source }
        assertEquals(
            listOf(CleanupSource.Similar, CleanupSource.Screenshots, CleanupSource.LargeFiles, CleanupSource.OneByOne),
            sections.map { it.first },
        )
        assertEquals(listOf(3L, 6L), sections[0].second.map { it.id })
        assertEquals(listOf(1L, 4L), sections[3].second.map { it.id })
        assertEquals(picks.size, sections.sumOf { it.second.size })
    }

    @Test
    fun sourcesMapFromCategories() {
        assertEquals(CleanupSource.OneByOne, CleanupSource.of(CleanupCategory.All))
        assertEquals(CleanupSource.Bursts, CleanupSource.of(CleanupCategory.Bursts))
        assertEquals(CleanupSource.LongVideos, CleanupSource.of(CleanupCategory.LongVideos))
    }

    @Test
    fun batchesHoldAtMostTwoThousand() {
        assertEquals(0, trashBatchCount(0))
        assertEquals(1, trashBatchCount(1))
        assertEquals(1, trashBatchCount(2000))
        assertEquals(2, trashBatchCount(2001))
        assertEquals(6, trashBatchCount(10_500))
    }
}
