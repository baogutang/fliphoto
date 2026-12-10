package app.fliphoto.cleanup

import app.fliphoto.media.SimilarGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CleanupPickRulesTest {
    private data class Item(val id: Long, val date: Long, val score: Int = 0)

    private val day = 86_400_000L
    private val now = 1_000 * day

    @Test
    fun oldScreenshotsAreStrictlyOlderThanThirtyDaysAndNeverFavourites() {
        val items = listOf(
            Item(1, now - 31 * day),
            Item(2, now - 30 * day), // exactly 30 days: not older
            Item(3, now - 29 * day),
            Item(4, now - 400 * day),
            Item(5, now - 90 * day), // favourite
            Item(6, 0), // no date
        )
        val old = oldScreenshots(items, now, favorites = setOf(5L), idOf = { it.id }, dateOf = { it.date })
        assertEquals(listOf(1L, 4L), old.map { it.id })
    }

    @Test
    fun recommendedOrderKeepsSimilarGroupsTogetherLedByTheBest() {
        val group = SimilarGroup(listOf(10, 11, 12), bestId = 11)
        val items = listOf(
            Item(10, 50, score = 8),
            Item(20, 60, score = 4),
            Item(11, 40, score = 0),
            Item(30, 70, score = 0),
            Item(12, 30, score = 8),
            Item(40, 80, score = 2),
        )
        val ordered = recommendedOrder(
            items, { it.id }, { id -> group.takeIf { id in it.ids } }, { it.score },
            compareByDescending<Item> { it.date },
        ).map { it.id }
        assertEquals(listOf(11L, 10L, 12L, 20L, 40L, 30L), ordered)
    }

    @Test
    fun recommendedOrderTreatsALoneGroupMemberAsASinglePhoto() {
        val group = SimilarGroup(listOf(1, 2), bestId = 1)
        val items = listOf(Item(2, 10, score = 8), Item(3, 20, score = 4))
        val ordered = recommendedOrder(
            items, { it.id }, { id -> group.takeIf { id in it.ids } }, { it.score },
            compareByDescending<Item> { it.date },
        ).map { it.id }
        assertEquals(listOf(2L, 3L), ordered)
    }

    @Test
    fun recommendedOrderPutsEveryGroupInOneRun() {
        val a = SimilarGroup(listOf(1, 2, 3), bestId = 3)
        val b = SimilarGroup(listOf(4, 5), bestId = 4)
        val groups = listOf(a, b)
        val items = (1L..9L).map { Item(it, date = 100 - it * 7 % 13, score = if (it in 1..5) 8 else (it % 3).toInt()) }
        val ordered = recommendedOrder(
            items, { it.id }, { id -> groups.firstOrNull { id in it.ids } }, { it.score },
            compareByDescending<Item> { it.date },
        ).map { it.id }
        assertEquals(items.map { it.id }.toSet(), ordered.toSet())
        for (g in groups) {
            val at = g.ids.map { ordered.indexOf(it) }.sorted()
            assertEquals(at.last() - at.first(), g.ids.size - 1)
            assertEquals(g.bestId, ordered[at.first()])
        }
    }

    @Test
    fun burstGroupsSplitSeparateBursts() {
        fun shot(id: Long, ms: Long) = BurstShot(id, "IMG_20261208_120000_BURST00$id.jpg", ms, "DCIM/Camera")
        val groups = burstGroups(listOf(shot(1, 1_000), shot(2, 1_200), shot(3, 9_000), shot(4, 9_300), shot(5, 9_500)))
        assertEquals(setOf(listOf(1L, 2L), listOf(3L, 4L, 5L)), groups.toSet())
        assertEquals(setOf(1L, 2L, 3L, 4L, 5L), burstIds(listOf(shot(1, 1_000), shot(2, 1_200), shot(3, 9_000), shot(4, 9_300), shot(5, 9_500))))
    }

    @Test
    fun holdAndDragPicksTheRangeAndRestoresWhatItLeaves() {
        val originally = setOf(6, 9)
        val first = dragPickStates(anchor = 5, current = 8, visited = 5..5, select = true) { it in originally }
        assertEquals((5..8).associateWith { true }, first)
        // Back to 6: 7 and 8 return to how they were (8 was not picked, 7 not picked).
        val back = dragPickStates(anchor = 5, current = 6, visited = 5..8, select = true) { it in originally }
        assertEquals(mapOf(5 to true, 6 to true, 7 to false, 8 to false), back)
        // Past the anchor the other way: everything up to 8 restored, 3..5 picked.
        val other = dragPickStates(anchor = 5, current = 3, visited = 5..8, select = false) { it in originally }
        assertEquals(mapOf(3 to false, 4 to false, 5 to false, 6 to true, 7 to false, 8 to false), other)
        assertTrue(dragPickStates(2, 2, 2..2, true) { false } == mapOf(2 to true))
    }
}
