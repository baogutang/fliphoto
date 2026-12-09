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

    @Test
    fun theMonthsCoverIsAWideNonScreenshotPhotoPickedByTheUserElseTheEarliest() {
        fun c(day: Int, w: Int, h: Int, screenshot: Boolean = false, picked: Boolean = false) = CoverChoice(day, w, h, screenshot, picked)
        // Landscape before portrait, even later in the month.
        assertEquals(12, monthCoverDay(listOf(c(3, 1024, 1536), c(12, 1536, 1024), c(20, 1536, 1024))))
        // Near square counts as wide; among wide ones a photo the user picked comes first.
        assertEquals(20, monthCoverDay(listOf(c(3, 1000, 1080), c(12, 1536, 1024), c(20, 1536, 1024, picked = true))))
        assertEquals(3, monthCoverDay(listOf(c(3, 1000, 1080), c(12, 1536, 1024))))
        // A portrait the user picked does not beat a landscape.
        assertEquals(9, monthCoverDay(listOf(c(2, 1024, 1536, picked = true), c(9, 1536, 1024))))
        // Screenshots only when there is nothing else; unknown sizes count as portrait.
        assertEquals(15, monthCoverDay(listOf(c(1, 1920, 1080, screenshot = true, picked = true), c(15, 0, 0))))
        assertEquals(1, monthCoverDay(listOf(c(1, 1080, 1920, screenshot = true))))
        assertEquals(null, monthCoverDay(emptyList()))
    }

    @Test
    fun monthColoursReadOnBothPapersAndChangeOnlyWhereTheyMust() {
        for (m in 1..12) {
            val light = WidgetInk(false).month(m)
            val dark = WidgetInk(true).month(m)
            assertTrue("month $m light", contrastRatio(light, WidgetInk.PaperLight) >= 3.0)
            assertTrue("month $m dark", contrastRatio(dark, WidgetInk.PaperDark) >= 4.5)
            // Small type (weekend dates, the link) in a deeper shade where it needs one.
            val type = WidgetInk(false).monthType(m)
            assertTrue("month $m type", contrastRatio(type, WidgetInk.PaperLight) >= 4.5)
            assertTrue("month $m type", luminance(type) <= luminance(light))
            assertEquals(dark, WidgetInk(true).monthType(m))
        }
        // January's red already reads on the light paper and is kept as it is.
        assertEquals(0xFFD9534F.toInt(), monthInk(0xFFD9534F.toInt(), dark = false))
        // February's ochre is too light for the warm white paper and is darkened.
        val feb = monthInk(0xFFD3A24D.toInt(), dark = false)
        assertTrue(feb != 0xFFD3A24D.toInt() && luminance(feb) < luminance(0xFFD3A24D.toInt()))
        assertEquals(0xFF808080.toInt(), mixRgb(0xFF000000.toInt(), 0xFFFFFFFF.toInt(), 0.5f))
    }

    @Test
    fun onThePhonesFourByTwoTheDatesAreLargeEnoughAndTheCoverFillsATallColumn() {
        val dp = 3.5f
        val figures = 0.71f // Playfair Display's lining figures, for a size of 1
        val g = CalendarGeometry(1183, 553, dp, CalendarColumnShare)
        // Five weeks: at least 12 dp; six weeks: at least 10.5 dp; the figures under 45 % of a week.
        for ((rows, least) in listOf(5 to 12f, 6 to 10.5f)) {
            val size = calendarDateSize(g.rowH(rows), g.colW, dp, figures)
            assertTrue("$rows weeks: ${size / dp} dp", size >= least * dp)
            assertTrue(size * figures <= g.rowH(rows) * 0.45f + 0.01f)
        }
        // The column: 24 %, wider (up to 28 %) where the link needs it beside the arrow's 40 dp.
        assertEquals(CalendarColumnShare, calendarColumnShare(1183, dp, 30f * dp), 0f)
        val wide = calendarColumnShare(1183, dp, 44f * dp)
        assertEquals((40f + 2f + 44f + 4f) * dp / 1183f, wide, 0.0001f)
        assertEquals(CalendarColumnShareMax, calendarColumnShare(1183, dp, 80f * dp), 0f)
        // The cover takes the room down to the foot, up to 3 : 5; none under 0.6 of its width.
        assertEquals(90f, calendarCoverHeight(70f, 90f)!!, 0f)
        assertEquals(70f * 5f / 3f, calendarCoverHeight(70f, 400f)!!, 0.001f)
        assertEquals(null, calendarCoverHeight(70f, 41f))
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

    // The user's phone: 4×2 is 1183 × 553 px, 2×2 553 × 553 px, at 3.5 px a dp; 4×3 one cell higher.
    private val phone4x2 = 1183f / 3.5f to 553f / 3.5f
    private val phone2x2 = 553f / 3.5f to 553f / 3.5f
    private val phone4x3 = 1183f / 3.5f to 830f / 3.5f

    @Test
    fun shelfHoldsThreeBooksOnAWideWidgetOneOnASmallOneAndStaysInOneRow() {
        for ((w, h) in listOf(phone4x2, 340f to 170f)) {
            assertEquals(3, shelfCapacity(w, h, withNext = false))
            assertEquals(3, shelfCapacity(w, h, withNext = true))
        }
        for ((w, h) in listOf(phone2x2, 170f to 170f)) {
            assertEquals(1, shelfCapacity(w, h, withNext = false))
            assertEquals(1, shelfCapacity(w, h, withNext = true))
        }
        // A taller widget makes the books larger rather than adding a second shelf.
        assertEquals(2, shelfCapacity(phone4x3.first, phone4x3.second, withNext = true))
        assertEquals(2, shelfCapacity(250f, 170f, withNext = true))
        // A Pixel's 4×2 is taller (360 × 232 dp at 420 dpi): two large books rather than three small ones.
        assertEquals(2, shelfCapacity(360f, 232f, withNext = false))
        assertEquals(2, shelfCapacity(360f, 232f, withNext = true))
        // Every book of a row of two or more stands at least 75 % and at most 91 % of the widget's
        // height, leaving its shadow's room; covers 0.70 to 0.75 as wide as high, at least 8 dp
        // apart, at least 18 % of the next book showing.
        for ((w, h) in listOf(phone4x2, phone2x2, phone4x3, 340f to 170f, 250f to 170f, 170f to 170f, 360f to 232f)) {
            for (next in listOf(false, true)) {
                val n = shelfCapacity(w, h, next)
                val f = shelfFit(w, h, n, next)
                assertTrue("$w×$h $n", (n == 1 || f.bookH >= h * ShelfLeast - 0.01f) && f.bookH <= h * ShelfHeight + 0.01f)
                assertTrue(f.bookH <= h - ShelfAbove - ShelfBelow + 0.01f)
                assertTrue(f.aspect in ShelfAspectMin - 0.001f..ShelfAspect + 0.001f)
                assertTrue(f.gap >= ShelfGapMin - 0.01f)
                assertTrue(f.peek >= ShelfPeekMin - 0.001f)
            }
        }
        // On the user's phone the books stand 90 to 91 % of the height, all but the shared room
        // of the shadow; at least 86 % beside the next one, where the width holds them back.
        for ((w, h) in listOf(phone4x2, phone4x3, phone2x2)) {
            val withNext = shelfFit(w, h, shelfCapacity(w, h, true), true)
            assertTrue("$w×$h", withNext.bookH >= h * 0.86f - 0.01f)
            val without = shelfFit(w, h, shelfCapacity(w, h, false), false).bookH
            assertTrue("$w×$h", without >= h * 0.90f && without <= h * 0.91f + 0.01f)
        }
        // The single book of a 2×2 stands as tall beside the next one as without it.
        assertEquals(phone2x2.second * 0.908f, shelfFit(phone2x2.first, phone2x2.second, 1, true).bookH, 0.2f)
    }

    @Test
    fun shelfShowsEveryBookWhenTheyFitAndOtherwiseLeavesRoomForTheNextOne() {
        val (w, h) = phone4x2
        assertEquals(3, shelfSlots(w, h, 2))
        assertEquals(3, shelfSlots(w, h, 3))
        assertEquals(1, shelfPages(3, shelfSlots(w, h, 3)))
        assertEquals(3, shelfSlots(w, h, 6))
        assertEquals(2, shelfPages(6, shelfSlots(w, h, 6)))
        val (sw, sh) = phone2x2
        assertEquals(1, shelfSlots(sw, sh, 3))
        assertEquals(3, shelfPages(3, shelfSlots(sw, sh, 3)))
    }

    @Test
    fun withoutANextGroupTheBooksStandCentredWithEvenGaps() {
        val (w, h) = phone4x2
        for (n in 1..3) {
            val row = ShelfRow(w, h, n, 3, withNext = false)
            assertEquals(null, row.nextLeft)
            assertEquals(n, row.lefts.size)
            val leftMargin = row.lefts.first()
            val rightMargin = w - (row.lefts.last() + row.bookW)
            assertEquals(leftMargin, rightMargin, 0.01f)
            assertTrue(row.gap in ShelfGapMin..ShelfGapMax)
            for (i in 1 until n) assertEquals(row.gap, row.lefts[i] - (row.lefts[i - 1] + row.bookW), 0.01f)
            // Same size whatever the number of books; the shadow's room above and below (more below,
            // where it falls), the rest shared evenly; covers close to 3 : 4.
            assertEquals(ShelfRow(w, h, 3, 3, false).bookH, row.bookH, 0.01f)
            assertTrue(row.top >= ShelfAbove - 0.01f && h - row.bottom >= ShelfBelow - 0.01f)
            assertEquals(row.top - ShelfAbove, h - row.bottom - ShelfBelow, 0.01f)
            assertTrue(row.bookW / row.bookH in ShelfAspectMin - 0.001f..ShelfAspect + 0.001f)
            // A full row reaches out to the shadow's room at the sides.
            if (n == 3) assertEquals(ShelfSide, row.lefts.first(), 2f)
            assertTrue(row.lefts.first() >= ShelfSide - 0.01f)
            // No tap area for a next group: the books' columns cover the whole width.
            val zones = row.zones()
            assertEquals(n, zones.size)
            assertEquals(0f, zones.first().start, 0f)
            assertEquals(w, zones.last().endInclusive, 0f)
        }
    }

    @Test
    fun theNextBookPeeksInAtTheRightEdgeAndHasItsOwnTapColumn() {
        val (w, h) = phone4x2
        val row = ShelfRow(w, h, 3, 3, withNext = true)
        val next = row.nextLeft!!
        // A fifth to a third of it shows, a full gap after the last book.
        assertEquals(row.peek, (w - next) / row.bookW, 0.001f)
        assertTrue(row.peek in ShelfPeekMin..0.35f)
        assertEquals(row.gap, next - (row.lefts.last() + row.bookW), 0.01f)
        assertTrue(row.gap in ShelfGapMin..ShelfGapMax)
        // The row starts at the shadow's room from the left edge.
        assertEquals(ShelfSide, row.lefts.first(), 1f)
        assertTrue(row.bookH >= h * 0.86f - 0.01f)
        val zones = row.zones()
        assertEquals(4, zones.size)
        // Columns touch and cover the width; each holds most of its book (all but a sixth of the
        // last one), the last the visible part of the next one and is at least 40 dp wide.
        assertEquals(0f, zones.first().start, 0f)
        assertEquals(w, zones.last().endInclusive, 0f)
        for (i in 1 until zones.size) assertEquals(zones[i - 1].endInclusive, zones[i].start, 0f)
        for (i in 0 until 3) {
            assertTrue(row.lefts[i] >= zones[i].start && row.lefts[i] + row.bookW * 0.84f <= zones[i].endInclusive)
        }
        assertTrue(next >= zones[3].start)
        assertTrue(zones[3].endInclusive - zones[3].start >= ShelfNextTap - 0.01f)
    }

    @Test
    fun aSmallShelfCentresItsBookAndAShortLastPageKeepsTheBooksSize() {
        val (w, h) = phone2x2
        val one = ShelfRow(w, h, 1, 1, withNext = true)
        assertEquals((w - one.bookW) / 2f, one.lefts.single(), 0.01f)
        assertEquals(one.peek, (w - one.nextLeft!!) / one.bookW, 0.001f)
        assertTrue(one.peek in ShelfPeekMin..0.20f)
        assertTrue(one.nextLeft!! - (one.lefts.single() + one.bookW) >= ShelfGapMin - 0.01f)
        assertTrue(one.bookH >= h * 0.90f - 0.01f)
        val tap = one.zones()
        assertEquals(2, tap.size)
        assertTrue(tap[1].endInclusive - tap[1].start >= ShelfNextTap - 0.01f)
        assertTrue(one.lefts.single() + one.bookW / 2f < tap[0].endInclusive)
        // The last page of 4 books on a 4×2 holds one: as large as the others, in the middle of the full page's place.
        val (ww, wh) = phone4x2
        val full = ShelfRow(ww, wh, 3, 3, withNext = true)
        val last = ShelfRow(ww, wh, 1, 3, withNext = true)
        assertEquals(full.bookH, last.bookH, 0.001f)
        val middle = (full.lefts.first() + full.lefts.last() + full.bookW) / 2f
        assertEquals(middle, last.lefts.single() + last.bookW / 2f, 0.01f)
        assertEquals(2, last.zones().size)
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
