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
        assertEquals(mapOf(7L to KeepReason.Suggested), s.keep)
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

    @Test
    fun undoingSuggestionsTakesBackOnlyWhatTheButtonPicked() {
        // 1 was picked by hand before; the button adds 2, 3 and 4.
        var pending = setOf(1L)
        val (batch, picks) = SuggestionBatch().adopt(listOf(1, 2, 3, 4), pending)
        assertEquals(listOf(2L, 3L, 4L), picks)
        pending = pending + picks
        assertTrue(batch.undoable(pending))
        assertEquals(setOf(2L, 3L, 4L), batch.undo(pending).toSet())
    }

    @Test
    fun photosTouchedByHandKeepTheUsersChoice() {
        var pending = emptySet<Long>()
        var (batch, picks) = SuggestionBatch().adopt(listOf(2, 3, 4), pending)
        pending = pending + picks
        // The user unpicks 3, unpicks then re-picks 4, and picks 9 (not suggested) by hand.
        batch = batch.touched(3); pending = pending - 3
        batch = batch.touched(4); pending = pending - 4
        batch = batch.touched(4); pending = pending + 4
        batch = batch.touched(9); pending = pending + 9
        val undone = batch.undo(pending)
        assertEquals(listOf(2L), undone)
        pending = pending - undone.toSet()
        assertEquals(setOf(4L, 9L), pending)
    }

    @Test
    fun nothingToUndoOnceEveryButtonPickIsGone() {
        val (batch, _) = SuggestionBatch().adopt(listOf(5, 6), emptySet())
        // Both were taken out elsewhere (e.g. on the review page).
        assertTrue(batch.undo(emptySet()).isEmpty())
        assertTrue(!batch.undoable(emptySet()))
        assertEquals(batch, SuggestionBatch.decode(batch.encode()))
    }

    @Test
    fun groupPageShowsThreeColumnsOnAPhoneAndMoreOnWiderScreens() {
        val gap = 4f
        assertEquals(3, groupColumns(379f, gap)) // phone upright
        assertEquals(3, groupColumns(320f, gap)) // small phone: never fewer than three
        assertEquals(6, groupColumns(800f, gap)) // tablet upright
        for (width in listOf(500f, 700f, 900f, 1200f)) {
            val columns = groupColumns(width, gap)
            val cell = (width - gap * (columns - 1)) / columns
            assertTrue("cell $cell at $width", cell in 100f..150f)
        }
        assertEquals(1f, thumbScale(80f), 0.001f)
        assertEquals(1.3f, thumbScale(200f), 0.001f)
    }

    @Test
    fun selectSuggestedSkipsWhatIsAFavouriteOrCoverAtTheTap() {
        // Suggested before 3 was made a favourite and 4 a cover.
        val picks = pickSuggested(listOf(1, 2, 3, 4, 5), listOf(2, 3, 4, 5), emptySet(), favorites = setOf(3), covers = setOf(4))
        assertEquals(listOf(2L, 5L), picks)
        // Already picked photos are not picked again.
        assertEquals(listOf(5L), pickSuggested(listOf(1, 2, 5), listOf(2, 5), setOf(2), emptySet(), emptySet()))
    }

    @Test
    fun selectSuggestedAlwaysLeavesOnePhotoInTheGroup() {
        // The keeper (1) was picked by hand: the picks would empty the group, so one is spared.
        val sharpness = mapOf(2L to 4f, 3L to 9f, 4L to 1f)
        val picks = pickSuggested(listOf(1, 2, 3, 4), listOf(2, 3, 4), setOf(1), emptySet(), emptySet(), sharpness::get)
        assertEquals(listOf(2L, 4L), picks)
        // Without any score the first is spared.
        assertEquals(listOf(3L), pickSuggested(listOf(1, 2, 3), listOf(2, 3), setOf(1), emptySet(), emptySet()))
        // A group that still keeps something is picked as suggested.
        assertEquals(listOf(2L, 3L), pickSuggested(listOf(1, 2, 3), listOf(2, 3), emptySet(), emptySet(), emptySet()))
        // A lone suggested photo whose group is otherwise picked stays.
        assertTrue(pickSuggested(listOf(1, 2), listOf(2), setOf(1), emptySet(), emptySet()).isEmpty())
    }

    @Test
    fun aKeeperChosenWithoutSharpnessIsNotCalledSharpest() {
        val s = suggestGroup(listOf(1, 2, 3), bestId = 2, emptySet(), emptySet(), bestReason = KeepReason.Suggested)
        assertEquals(mapOf(2L to KeepReason.Suggested), s.keep)
        val fallback = suggestGroup(listOf(1, 2), bestId = null, emptySet(), emptySet())
        assertEquals(mapOf(1L to KeepReason.Suggested), fallback.keep)
    }
}
