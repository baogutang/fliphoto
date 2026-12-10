package app.fliphoto.cleanup

import app.fliphoto.data.BookKind
import app.fliphoto.stats.CleanedMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneOffset

class CleanupScopeTest {
    private data class Item(val id: Long, val date: Long)

    private val utc = ZoneOffset.UTC
    private fun at(y: Int, m: Int, d: Int, hour: Int = 12): Long =
        LocalDate.of(y, m, d).atTime(hour, 0).toInstant(utc).toEpochMilli()

    private fun inScope(items: List<Item>, scope: CleanupScope, members: Set<Long>? = null) =
        photosInScope(items, scope, members, { it.id }, { it.date }, utc).map { it.id }

    @Test
    fun scopesSurviveTheBackStackAndRejectNonsense() {
        val scopes = listOf(
            CleanupScope.All,
            CleanupScope(null, 2026, null),
            CleanupScope(null, 2026, 1),
            CleanupScope("custom:17", null, null),
            CleanupScope("custom:17", 2025, 12),
        )
        for (s in scopes) assertEquals(s, CleanupScope.decode(s.encode()))
        assertNull(CleanupScope.decode("-~2026~13"))
        assertNull(CleanupScope.decode("-~-~3"))
        assertNull(CleanupScope.decode("-~x~-"))
        assertNull(CleanupScope.decode("a~b"))
    }

    @Test
    fun yearBooksCleanTheirCalendarOtherBooksTheirOwnPhotos() {
        assertEquals(CleanupScope(null, 2026, 1), CleanupScope.forBook("year:2026", BookKind.YEAR, 2026, 2026, 1))
        assertEquals(CleanupScope(null, 2026, null), CleanupScope.forBook("year:2026", BookKind.YEAR, 2026, null, null))
        assertEquals(CleanupScope("custom:1", 2025, 7), CleanupScope.forBook("custom:1", BookKind.CUSTOM, null, 2025, 7))
        assertEquals(CleanupScope("custom:1", null, null), CleanupScope.forBook("custom:1", BookKind.CUSTOM, null, null, null))
        assertEquals(CleanupScope("special:favorites", null, null), CleanupScope.forBook("special:favorites", BookKind.FAVORITES, null, null, null))
        // Year books and the library share their one-by-one progress; other books keep their own.
        assertEquals(LibraryProgressKey, CleanupScope(null, 2026, 1).progressKey)
        assertEquals("custom:1", CleanupScope("custom:1", 2025, 7).progressKey)
    }

    @Test
    fun aScopeHoldsOnlyItsMonthYearOrBook() {
        val items = listOf(
            Item(1, at(2026, 1, 1, hour = 0)),
            Item(2, at(2026, 1, 31, hour = 23)),
            Item(3, at(2026, 2, 1, hour = 0)),
            Item(4, at(2025, 1, 15)),
            Item(5, at(2026, 6, 15)),
        )
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), inScope(items, CleanupScope.All))
        assertEquals(listOf(1L, 2L), inScope(items, CleanupScope(null, 2026, 1)))
        assertEquals(listOf(1L, 2L, 3L, 5L), inScope(items, CleanupScope(null, 2026, null)))
        assertEquals(listOf(2L, 4L), inScope(items, CleanupScope("b", null, null), members = setOf(2L, 4L)))
        assertEquals(listOf(2L), inScope(items, CleanupScope("b", 2026, 1), members = setOf(2L, 4L)))
        // A book that cannot be resolved holds nothing (never the whole library).
        assertEquals(emptyList<Long>(), inScope(items, CleanupScope("b", null, null), members = null))
    }

    @Test
    fun groupsAreCutToTheScopeAndKeepTheirBestWhereTheyCan() {
        val scores = mapOf(1L to 0.2f, 2L to 0.9f, 3L to 0.5f)
        assertEquals(listOf(1L, 2L) to 2L, scopedGroup(listOf(1, 2, 3), 2, { it != 3L }, scores::get))
        // The best left the scope: the best of the rest.
        assertEquals(listOf(1L, 3L) to 3L, scopedGroup(listOf(1, 2, 3), 2, { it != 2L }, scores::get))
        // Nothing scored: the first.
        assertEquals(listOf(1L, 3L) to 1L, scopedGroup(listOf(1, 2, 3), 2, { it != 2L }, { null }))
        // One photo left is no group.
        assertNull(scopedGroup(listOf(1, 2, 3), 2, { it == 1L }, scores::get))
    }

    @Test
    fun withinAMonthTheQuickPickTakesTheWholeMonthElsewhereThirtyDays() {
        val now = at(2026, 3, 20)
        val items = listOf(Item(1, at(2026, 3, 19)), Item(2, at(2026, 3, 2)), Item(3, at(2026, 1, 5)), Item(4, at(2026, 3, 10)))
        // The March page holds March only: all of it, a day old or not, favourites skipped.
        val march = items.filter { it.id != 3L }
        val month = screenshotQuickPicks(march, CleanupScope(null, 2026, 3), now, setOf(4L), { it.id }, { it.date })
        assertEquals(listOf(1L, 2L), month.map { it.id })
        val year = screenshotQuickPicks(items, CleanupScope(null, 2026, null), now, setOf(4L), { it.id }, { it.date })
        assertEquals(listOf(3L), year.map { it.id })
        val all = screenshotQuickPicks(items, CleanupScope.All, now, emptySet(), { it.id }, { it.date })
        assertEquals(listOf(3L), all.map { it.id })
    }

    @Test
    fun progressCountsWhatWasDecidedAndStartsOnTheNewestOpenPhoto() {
        val items = listOf(Item(1, 100), Item(2, 400), Item(3, 300), Item(4, 200))
        val p = scopeProgress(items, seen = setOf(2L, 9L), pending = setOf(3L), idOf = { it.id })
        assertEquals(ScopeProgress(total = 4, seen = 1, open = 2), p)
        assertEquals(4L, firstUnseen(items, setOf(2L), setOf(3L), { it.id }, { it.date })?.id)
        assertNull(firstUnseen(items, setOf(1L, 2L, 4L), setOf(3L), { it.id }, { it.date }))
    }

    @Test
    fun trashedCountsComeFromTheMonthlyRecordOnlyForCalendarScopes() {
        val history = mapOf(
            YearMonth.of(2026, 1) to CleanedMonth(64, 1000),
            YearMonth.of(2026, 2) to CleanedMonth(6, 10),
            YearMonth.of(2025, 1) to CleanedMonth(9, 10),
        )
        assertEquals(64L, trashedIn(CleanupScope(null, 2026, 1), history))
        assertEquals(70L, trashedIn(CleanupScope(null, 2026, null), history))
        assertEquals(0L, trashedIn(CleanupScope(null, 2024, 5), history))
        assertNull(trashedIn(CleanupScope("custom:1", 2026, 1), history))
        assertNull(trashedIn(CleanupScope.All, history))
    }

    @Test
    fun theLedgerKeepsDecisionsPerBookAndMonthAndForgetsWhatLeft() {
        val jan = YearMonth.of(2026, 1)
        val feb = YearMonth.of(2026, 2)
        var l = SeenLedger()
            .record(LibraryProgressKey, jan, 1)
            .record(LibraryProgressKey, feb, 2)
            .record("custom:1", jan, 3)
        assertSame(l, l.record(LibraryProgressKey, jan, 1))
        assertEquals(setOf(1L, 2L), l.seen(LibraryProgressKey))
        assertEquals(setOf(3L), l.seen("custom:1"))
        assertEquals(emptySet<Long>(), l.seen("custom"))
        l = l.forget(LibraryProgressKey, jan, 1)
        assertEquals(setOf(2L), l.seen(LibraryProgressKey))
        assertTrue(SeenLedger.slot(LibraryProgressKey, jan) !in l.entries)
        val kept = l.retain(setOf(3L))
        assertEquals(emptySet<Long>(), kept.seen(LibraryProgressKey))
        assertEquals(setOf(3L), kept.seen("custom:1"))
        assertSame(kept, kept.retain(setOf(3L, 4L)))
        val ids = setOf(0L, 35L, 1_000_000_007L)
        assertEquals(ids, SeenLedger.decodeIds(SeenLedger.encodeIds(ids)))
        assertEquals(emptySet<Long>(), SeenLedger.decodeIds(null))
    }
}
