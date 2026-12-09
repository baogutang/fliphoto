package app.fliphoto.widget

import app.fliphoto.data.CustomBookRecord
import app.fliphoto.data.PhotoRepository
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetLogicTest {
    private val zone: ZoneId = ZoneId.of("Asia/Shanghai")

    private fun at(year: Int, month: Int, day: Int): Long =
        LocalDate.of(year, month, day).atTime(12, 0).atZone(zone).toInstant().toEpochMilli()

    // ------------------------------------------------------------------ pixel budget

    @Test
    fun pixelBudgetKeepsSmallBitmapsAndShrinksLargeOnesInProportion() {
        assertEquals(600 to 300, fitPixelBudget(600, 300, 480_000))
        val (w, h) = fitPixelBudget(1200, 600, 480_000)
        assertTrue(w.toLong() * h <= 480_000)
        assertTrue(w.toLong() * h > 470_000)
        assertEquals(2.0, w.toDouble() / h, 0.01)
        assertEquals(1 to 1, fitPixelBudget(0, -5, 480_000))
    }

    @Test
    fun budgetPerBitmapStaysUnderTheSystemLimitForAllBitmapsOfAnUpdate() {
        val phone = 1080L * 2400L
        assertEquals(480_000, budgetPerBitmap(phone, 2))
        val six = budgetPerBitmap(phone, 6)
        assertTrue(six <= 480_000)
        // All bitmaps together stay under 6 bytes a screen pixel (1.5 screens of ARGB).
        val small = 720L * 1280L
        val each = budgetPerBitmap(small, 6)
        assertTrue(each * 6L * 4L <= small * 6L)
        assertEquals(40_000, budgetPerBitmap(100L * 100L, 6))
        assertEquals(480_000, budgetPerBitmap(0L, 6))
    }

    // ------------------------------------------------------------------ calendar

    @Test
    fun calendarGridIsMondayFirstWithTheRightNumberOfRows() {
        val dec = CalendarGrid(2026, 12) // 1 Dec 2026 is a Tuesday
        assertEquals(1, dec.firstColumn)
        assertEquals(31, dec.days)
        assertEquals(5, dec.rows)
        assertEquals(0, dec.dayAt(0, 0))
        assertEquals(1, dec.dayAt(0, 1))
        assertEquals(31, dec.dayAt(4, 3))
        assertEquals(0, dec.dayAt(4, 4))
        assertEquals(4, dec.row(29))
        assertEquals(6, dec.column(6))

        val feb = CalendarGrid(2027, 2) // starts on a Monday, 28 days: four full rows
        assertEquals(0, feb.firstColumn)
        assertEquals(4, feb.rows)

        val mar = CalendarGrid(2026, 3) // starts on a Sunday, 31 days: six rows
        assertEquals(6, mar.firstColumn)
        assertEquals(6, mar.rows)
        assertEquals(31, mar.dayAt(5, 1))
    }

    @Test
    fun calendarTurnsMonthsAndComesBackToThisMonth() {
        val now = YearMonth.of(2026, 12)
        assertEquals(YearMonth.of(2027, 1), calendarTarget(now, now, CalendarRenderer.ActionNext))
        assertEquals(YearMonth.of(2026, 11), calendarTarget(now, now, CalendarRenderer.ActionPrev))
        assertEquals(now, calendarTarget(YearMonth.of(2024, 3), now, CalendarRenderer.ActionToday))
        assertEquals(YearMonth.of(2024, 3), calendarTarget(YearMonth.of(2024, 3), now, null))
        assertEquals(YearMonth.of(1900, 1), calendarTarget(YearMonth.of(1900, 1), now, CalendarRenderer.ActionPrev))
    }

    // ------------------------------------------------------------------ memories ladder

    private data class M(val id: Long, val date: Long, val video: Boolean = false)

    private fun ladder(items: List<M>, today: LocalDate) =
        memoryLadder(items, today, zone, idOf = M::id, dateMillisOf = M::date, isVideoOf = M::video)

    @Test
    fun ladderPrefersTheSameDayAndTakesTurnsByYear() {
        val today = LocalDate.of(2026, 12, 9)
        val items = listOf(
            M(1, at(2024, 12, 9)), M(2, at(2024, 12, 9)), M(3, at(2021, 12, 9)),
            M(4, at(2025, 12, 9)), M(5, at(2023, 12, 10)), M(6, at(2020, 12, 9), video = true),
            M(7, at(2026, 12, 1)),
        )
        val result = ladder(items, today)
        assertEquals(MemoryTier.SameDay, result.tier)
        // Newest year first, one from each year in turn, ids in order inside a year; videos left out.
        assertEquals(listOf(4L, 1L, 3L, 2L), result.items.map { it.id })
    }

    @Test
    fun ladderFallsBackStepByStepAndIsNeverEmptyWhileThereAreStills() {
        val today = LocalDate.of(2026, 12, 9)
        assertEquals(MemoryTier.SameWeek, ladder(listOf(M(1, at(2024, 12, 12)), M(2, at(2024, 12, 20))), today).tier)
        assertEquals(listOf(1L), ladder(listOf(M(1, at(2024, 12, 12)), M(2, at(2024, 12, 20))), today).items.map { it.id })
        assertEquals(MemoryTier.SameMonth, ladder(listOf(M(2, at(2024, 12, 20)), M(3, at(2026, 12, 2))), today).tier)
        assertEquals(MemoryTier.ThisMonth, ladder(listOf(M(3, at(2026, 12, 2)), M(4, at(2026, 6, 2))), today).tier)
        val recent = ladder(listOf(M(4, at(2026, 6, 2)), M(5, at(2025, 2, 2)), M(6, at(2027, 1, 1))), today)
        assertEquals(MemoryTier.Recent, recent.tier)
        assertEquals(listOf(4L, 5L), recent.items.map { it.id })
        assertTrue(ladder(listOf(M(7, at(2026, 6, 2), video = true)), today).items.isEmpty())
    }

    @Test
    fun anniversaryDistanceWorksAcrossTheTurnOfTheYear() {
        val today = LocalDate.of(2026, 1, 1)
        assertEquals(1L, anniversaryDistance(LocalDate.of(2024, 12, 31), today))
        assertEquals(0L, anniversaryDistance(LocalDate.of(2025, 1, 1), today))
        assertEquals(3L, anniversaryDistance(LocalDate.of(2023, 1, 4), today))
    }

    // ------------------------------------------------------------------ cache

    @Test
    fun cachedCandidatesAreReusedOnlyForTheSameLibraryAndDay() {
        val key = LibraryKey("v1", 42L, MediaAccess.Full)
        val stamp = cacheStamp(key, 100L)
        assertTrue(cacheValid(stamp, key, 100L))
        assertFalse(cacheValid(stamp, key, 101L))
        assertFalse(cacheValid(stamp, key.copy(generation = 43L), 100L))
        assertFalse(cacheValid(stamp, key.copy(version = "v2"), 100L))
        assertFalse(cacheValid(null, key, 100L))
        // "Selected photos only" can change without the counter moving: never reused.
        val partial = key.copy(access = MediaAccess.Partial)
        assertFalse(cacheValid(cacheStamp(partial, 100L), partial, 100L))
        val unknown = key.copy(generation = -1L)
        assertFalse(cacheValid(cacheStamp(unknown, 100L), unknown, 100L))
    }

    // ------------------------------------------------------------------ shelf

    @Test
    fun shelfPutsOwnBooksFirstThenFavouritesThenYearsNewestFirst() {
        val shelf = orderShelf(
            custom = listOf("custom:2" to 5, "custom:1" to 0, "custom:3" to 12),
            favorites = 7,
            years = listOf(2023 to 100, 2026 to 40, 2024 to 0, 2025 to 9),
        )
        assertEquals(listOf("custom:2", "custom:3", "special:favorites", "year:2026", "year:2025", "year:2023"), shelf.map { it.id })
        assertEquals(ShelfKind.Year, shelf.last().kind)
        assertEquals(2023, shelf.last().year)
        assertTrue(orderShelf(emptyList(), 0, emptyList()).isEmpty())
    }

    @Test
    fun shelfPagesWrapAndKeepTheirBooks() {
        assertEquals(1, shelfPages(0, 3))
        assertEquals(1, shelfPages(3, 3))
        assertEquals(3, shelfPages(7, 3))
        assertEquals(0..2, shelfPage(7, 3, 0))
        assertEquals(6..6, shelfPage(7, 3, 2))
        assertEquals(0..2, shelfPage(7, 3, 3))
        assertEquals(6..6, shelfPage(7, 3, -1))
        assertTrue(shelfPage(0, 3, 0).isEmpty())
        // Every book is on exactly one page.
        val all = (0 until shelfPages(11, 4)).flatMap { shelfPage(11, 4, it).toList() }
        assertEquals((0 until 11).toList(), all)
    }

    @Test
    fun shelfLayoutFitsTheWidgetSize() {
        assertTrue(shelfLayout(170f, 170f).single)
        assertEquals(ShelfLayout(1, 3), shelfLayout(340f, 170f))
        assertEquals(ShelfLayout(1, 2), shelfLayout(250f, 170f))
        assertEquals(ShelfLayout(1, 4), shelfLayout(412f, 170f))
        assertEquals(ShelfLayout(2, 3), shelfLayout(340f, 260f))
        assertEquals(6, shelfLayout(340f, 260f).slots)
    }

    @Test
    fun shelfPositionsMatchTheAppsShelfForSpineColours() {
        val today = LocalDate.of(2026, 12, 9)
        val index = PhotoRepository.DateIndex(
            ids = longArrayOf(1, 2, 3, 4, 5),
            dates = longArrayOf(at(2026, 3, 1), at(2025, 12, 9), at(2025, 5, 1), at(2023, 1, 1), at(2026, 12, 1)),
            videos = BooleanArray(5),
        )
        val settings = WidgetSettings(
            covers = emptyMap(), dayCovers = emptyMap(), monthNotes = emptyMap(),
            customBooks = listOf(
                CustomBookRecord("custom:a", "A", listOf(9L)),
                CustomBookRecord("custom:b", "B", listOf(2L, 3L, 99L)),
            ),
            favorites = setOf(1L, 77L),
        )
        val facts = LibraryFacts.of(index, settings, today, zone)
        assertEquals(listOf(2026 to 2, 2025 to 2, 2023 to 1), facts.years)
        assertEquals(listOf("custom:b"), facts.custom.map { it.record.id })
        assertEquals(listOf(2L, 3L), facts.custom.single().ids)
        assertEquals(listOf(1L), facts.favorites)
        assertTrue(facts.hasOnThisDay)
        // App shelf: custom:b, On This Day, 2026, 2025, 2023, favourites.
        assertEquals(0, facts.shelfIndexOfCustom("custom:b"))
        assertEquals(2, facts.shelfIndexOfYear(2026))
        assertEquals(4, facts.shelfIndexOfYear(2023))
        assertEquals(5, facts.shelfIndexOfFavorites)
    }

    @Test
    fun bookThicknessFollowsThePhotoCount() {
        assertEquals(0.22f, thicknessOf(1), 0.001f)
        assertEquals(1f, thicknessOf(5000), 0.001f)
        assertTrue(thicknessOf(150) in 0.4f..0.6f)
    }

    // ------------------------------------------------------------------ flips

    @Test
    fun theMovingPageIsAlwaysOnTop() {
        // A flipper draws child 1 over child 0. A page that folds away must cover the one it uncovers…
        assertEquals(TurnOrder(old = 1, new = 0), turnOrder(leavingMoves = true))
        // …and a page that comes down must cover the one it lands on.
        assertEquals(TurnOrder(old = 0, new = 1), turnOrder(leavingMoves = false))
    }
}
