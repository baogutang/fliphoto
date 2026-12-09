package app.fliphoto.cleanup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class KeepSuggestionTest {
    @Test
    fun keepsTheBestShotWhenNothingElseApplies() {
        val s = suggestGroup(listOf(1, 2, 3), bestId = 2, favorites = emptySet(), covers = emptySet())
        assertEquals(mapOf(2L to KeepReason.Best), s.keep)
        assertEquals(listOf(1L, 3L), s.delete)
    }

    @Test
    fun keepsEveryFavouriteAndCoverInsteadOfTheBest() {
        val s = suggestGroup(listOf(1, 2, 3, 4), bestId = 4, favorites = setOf(1, 3), covers = setOf(2))
        assertEquals(mapOf(1L to KeepReason.Favorite, 2L to KeepReason.Cover, 3L to KeepReason.Favorite), s.keep)
        assertEquals(listOf(4L), s.delete)
    }

    @Test
    fun aFavouriteCoverCountsAsFavourite() {
        val s = suggestGroup(listOf(5, 6), bestId = 6, favorites = setOf(5), covers = setOf(5))
        assertEquals(mapOf(5L to KeepReason.Favorite), s.keep)
        assertEquals(listOf(6L), s.delete)
    }

    @Test
    fun alwaysKeepsAtLeastOne() {
        // No best known (or not in the group): the first photo stays.
        val s = suggestGroup(listOf(7, 8), bestId = 99, favorites = setOf(100), covers = emptySet())
        assertEquals(mapOf(7L to KeepReason.Best), s.keep)
        assertEquals(listOf(8L), s.delete)
        val single = suggestGroup(listOf(9), bestId = null, favorites = emptySet(), covers = emptySet())
        assertEquals(setOf(9L), single.keep.keys)
        assertTrue(single.delete.isEmpty())
        assertTrue(suggestGroup(emptyList(), 1, emptySet(), emptySet()).keep.isEmpty())
    }

    @Test
    fun everyPhotoIsEitherKeptOrSuggested() {
        val ids = (1L..12L).toList()
        val s = suggestGroup(ids, bestId = 6, favorites = setOf(2, 11), covers = setOf(11, 4))
        assertEquals(ids.toSet(), s.keep.keys + s.delete)
        assertTrue(s.keep.keys.none { it in s.delete })
    }

    @Test
    fun bestPickUsesTheHighestScoreAndFallsBackToTheFirst() {
        val scores = mapOf(1L to 3f, 2L to 9f, 3L to 9f)
        assertEquals(2L, pickBest(listOf(1, 2, 3), scores::get))
        assertEquals(1L, pickBest(listOf(1, 4), mapOf(1L to 0f)::get))
        assertEquals(5L, pickBest(listOf(5, 6), { null }))
        assertEquals(null, pickBest(emptyList(), { 1f }))
    }

    @Test
    fun shotScoreAddsUpToEighteenForResolution() {
        assertEquals(10f, shotScore(10f, 0f), 0.001f)
        assertEquals(19f, shotScore(10f, 12f), 0.001f)
        assertEquals(28f, shotScore(10f, 48f), 0.001f)
    }
}
