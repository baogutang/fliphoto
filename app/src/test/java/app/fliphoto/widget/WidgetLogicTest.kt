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

    // ------------------------------------------------------------------ bitmap memory

    @Test
    fun widgetBitmapsKeepTheirRealSizeWhileTheyFitUnderTheSystemLimit() {
        // The user's phone, 1440 × 3168: a 4×2 widget is 1230 × 575 px.
        val phone = 1440L * 3168L
        assertEquals(1230 to 575, fitWidgetBitmaps(1230, 575, 1f, phone))
        assertEquals(1230 to 575, fitWidgetBitmaps(1230, 575, 2f, phone))
        // Calendar at 4×2 while turning (old + new page, each light + dark): still full size.
        assertEquals(1230 to 575, fitWidgetBitmaps(1230, 575, 4f, phone))
        // 4×4 while turning is too much: scaled down, aspect kept, under the share of the limit.
        val (w, h) = fitWidgetBitmaps(1230, 1230, 4f, phone)
        assertTrue(w < 1230)
        assertEquals(w, h)
        assertTrue(w.toLong() * h * 4L * 4L <= widgetBitmapLimit(phone) * WidgetLimitShare)
        assertTrue(w > 900)
    }

    @Test
    fun widgetBitmapsTogetherStayUnderTheShareOfTheLimitOnASmallScreen() {
        val small = 720L * 1280L
        for (n in listOf(1f, 2f, 4f)) {
            val (w, h) = fitWidgetBitmaps(1000, 500, n, small)
            assertTrue(w.toLong() * h * 4L * n <= widgetBitmapLimit(small) * WidgetLimitShare + 1)
            assertEquals(2.0, w.toDouble() / h, 0.02)
        }
        assertEquals(1 to 1, fitWidgetBitmaps(0, -5, 2f, small))
        assertEquals(300 to 200, fitWidgetBitmaps(300, 200, 2f, 0L))
    }

    // ------------------------------------------------------------------ photos

    @Test
    fun coverCropFillsTheBoxAndKeepsTheMiddleOfLandscapePhotos() {
        // A 3:2 landscape photo into a 2:1 box: full width, a centred band.
        val c = coverCropOf(1536, 1024, 1230f, 575f)
        assertEquals(0f, c.left, 0.01f)
        assertEquals(1536f, c.width, 0.01f)
        assertEquals(1536f * 575f / 1230f, c.height, 0.5f)
        assertEquals((1024f - c.height) / 2f, c.top, 0.5f)
        // Into a square: full height, a centred column.
        val sq = coverCropOf(1536, 1024, 575f, 575f)
        assertEquals(1024f, sq.height, 0.01f)
        assertEquals(1024f, sq.width, 0.01f)
        assertEquals(256f, sq.left, 0.01f)
        assertEquals(0f, sq.top, 0.01f)
    }

    @Test
    fun portraitPhotosInAWideBoxAreCroppedTowardTheTop() {
        // 2:3 portrait into 2:1: the band sits at 30 % of the spare height, not in the middle,
        // where faces and horizons usually are.
        val c = coverCropOf(1024, 1536, 1230f, 575f)
        assertEquals(1024f, c.width, 0.01f)
        val spare = 1536f - c.height
        assertEquals(spare * PortraitFocusY, c.top, 0.5f)
        assertTrue(c.top < spare / 2f)
        assertEquals(c.top + c.height, c.bottom, 0.01f)
        // A portrait photo that is narrower than the box needs no vertical crop at all.
        val tall = coverCropOf(1024, 1536, 100f, 300f)
        assertEquals(1536f, tall.height, 0.01f)
        assertEquals(0f, tall.top, 0.01f)
        // Nothing to fill: the whole photo.
        assertEquals(Crop(0f, 0f, 400f, 300f), coverCropOf(400, 300, 0f, 10f))
    }

    @Test
    fun theWideWidgetPrefersLandscapePhotosAndKeepsTheirOrder() {
        assertTrue(suitsWide(1536, 1024))
        assertTrue(suitsWide(1000, 1000))
        assertFalse(suitsWide(1024, 1536))
        assertFalse(suitsWide(0, 0))
        val shapes = listOf(1L to (1024 to 1536), 2L to (1536 to 1024), 3L to (800 to 1200), 4L to (4000 to 3000), 5L to (0 to 0))
        val order = wideFirst(shapes) { (_, s) -> suitsWide(s.first, s.second) }.map { it.first }
        assertEquals(listOf(2L, 4L, 1L, 3L, 5L), order)
        assertEquals(emptyList<Long>(), wideFirst(emptyList<Long>()) { true })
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
        assertTrue(shelfLayout(340f, 90f).single)
        // 4×2 (a Pixel's 340 × 170 dp, the user's phone 351 × 164 dp): four books.
        assertEquals(ShelfLayout(1, 4), shelfLayout(340f, 170f))
        assertEquals(ShelfLayout(1, 4), shelfLayout(351f, 164f))
        assertEquals(ShelfLayout(1, 3), shelfLayout(250f, 170f))
        assertEquals(ShelfLayout(1, 2), shelfLayout(200f, 170f))
        assertEquals(ShelfLayout(2, 4), shelfLayout(340f, 260f))
        assertEquals(8, shelfLayout(340f, 260f).slots)
    }

    @Test
    fun shelfRowsHoldTheBooksOfAPage() {
        assertEquals(listOf(4), shelfRowCounts(ShelfLayout(1, 4), 4))
        assertEquals(listOf(3), shelfRowCounts(ShelfLayout(1, 4), 3))
        assertEquals(listOf(4, 2), shelfRowCounts(ShelfLayout(2, 4), 6))
        assertEquals(listOf(4), shelfRowCounts(ShelfLayout(2, 4), 4))
        assertEquals(listOf(1), shelfRowCounts(ShelfLayout(1, 1), 5))
        // A page with nothing on it still shows its one (quiet) book.
        assertEquals(listOf(1), shelfRowCounts(ShelfLayout(1, 4), 0))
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

    // ------------------------------------------------------------------ flips

    @Test
    fun theMovingPageIsAlwaysOnTop() {
        // A flipper draws child 1 over child 0. A page that folds away must cover the one it uncovers…
        assertEquals(TurnOrder(old = 1, new = 0), turnOrder(leavingMoves = true))
        // …and a page that comes down must cover the one it lands on.
        assertEquals(TurnOrder(old = 0, new = 1), turnOrder(leavingMoves = false))
    }
}
