import Foundation
import Testing
@testable import FPCore

/// The calendar's and the shelf's layout rules, with the Android widget tests' expectations
/// (`WidgetLogicTest`), sizes in points for Android's dp.
struct WidgetLayoutTests {
    // The Android reference phone: 4×2 is 1183 × 553 px, 2×2 553 × 553 px, at 3.5 px a dp; 4×3 one cell higher.
    private let phone4x2 = (1183.0 / 3.5, 553.0 / 3.5)
    private let phone2x2 = (553.0 / 3.5, 553.0 / 3.5)
    private let phone4x3 = (1183.0 / 3.5, 830.0 / 3.5)

    // MARK: Ink

    @Test func monthInkKeepsColoursThatReadAndDeepensTheOthers() {
        // January's red already reads on the light paper and is kept as it is.
        #expect(WidgetInk.monthInk(0xD9534F, dark: false) == 0xD9534F)
        // February's ochre is too light for the warm white paper and is darkened.
        let february = WidgetInk.monthInk(0xD3A24D, dark: false)
        #expect(february != 0xD3A24D && WidgetInk.luminance(february) < WidgetInk.luminance(0xD3A24D))
        #expect(WidgetInk.mix(0x000000, 0xFFFFFF, 0.5) == 0x808080)
        #expect(WidgetInk.contrast(0x000000, 0xFFFFFF) > 20.9)
        #expect(WidgetInk.contrast(0x777777, 0x777777) == 1)
    }

    @Test func plainCoversAreQuietAndCarryWhiteType() {
        func saturation(_ rgb: UInt32) -> Int {
            let channels = [rgb >> 16 & 0xFF, rgb >> 8 & 0xFF, rgb & 0xFF].map(Int.init)
            return channels.max()! - channels.min()!
        }
        for spine in BookSpineColor.allCases {
            let cover = WidgetInk.plainCover(spine.rgb)
            #expect(WidgetInk.contrast(cover, 0xFFFFFF) >= 3.2, "\(spine)")
            #expect(saturation(cover) < saturation(spine.rgb), "\(spine)")
        }
    }

    // MARK: Calendar

    @Test func onThePhonesFourByTwoTheDatesAreLargeEnoughAndTheCoverFillsATallColumn() {
        let figures = 0.71 // Playfair Display's lining figures, for a size of 1
        let g = WidgetCalendarLayout.Geometry(width: phone4x2.0, height: phone4x2.1)
        // Five weeks: at least 12 pt; six weeks: at least 10.5 pt; the figures under 45 % of a week.
        for (rows, least) in [(5, 12.0), (6, 10.5)] {
            let size = WidgetCalendarLayout.dateSize(rowHeight: g.rowHeight(rows: rows), columnWidth: g.columnWidth, figures: figures)
            #expect(size >= least, "\(rows) weeks: \(size)")
            #expect(size * figures <= g.rowHeight(rows: rows) * 0.45 + 0.01)
        }
        // The column: 24 %, wider (up to 28 %) where the link needs it beside the arrow's 40 pt.
        let w = phone4x2.0
        #expect(WidgetCalendarLayout.columnShare(width: w, backWidth: 30) == WidgetCalendarLayout.columnShare)
        #expect(abs(WidgetCalendarLayout.columnShare(width: w, backWidth: 44) - (40 + 2 + 44 + 4) / w) < 0.0001)
        #expect(WidgetCalendarLayout.columnShare(width: w, backWidth: 80) == WidgetCalendarLayout.columnShareMax)
        // The cover takes the room down to the foot, up to 3 : 5; none under 0.6 of its width.
        #expect(WidgetCalendarLayout.coverHeight(width: 70, room: 90) == 90)
        #expect(abs((WidgetCalendarLayout.coverHeight(width: 70, room: 400) ?? 0) - 70 * 5 / 3) < 0.001)
        #expect(WidgetCalendarLayout.coverHeight(width: 70, room: 41) == nil)
        // Small type 11 to 12 pt; the page is tall only from 4×3 up.
        #expect(abs(WidgetCalendarLayout.typeSize(height: 158) - 11.06) < 0.0001)
        #expect(WidgetCalendarLayout.typeSize(height: 354) == 12)
        #expect(!g.tall && WidgetCalendarLayout.Geometry(width: 338, height: 354).tall)
    }

    @Test func theGridIsMondayFirstWithTheRightNumberOfRows() throws {
        let utc = PhotoCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let december = WidgetMonthGrid(month: try #require(WidgetMonth(year: 2026, month: 12)), calendar: utc)
        #expect(december.cells.firstIndex { $0.day == 1 } == 1) // 1 Dec 2026 is a Tuesday
        #expect(december.rows == 5)
        #expect(december.cells[4 * 7 + 3].day == 31 && december.cells[4 * 7 + 4].day == nil)
        let february = WidgetMonthGrid(month: try #require(WidgetMonth(year: 2027, month: 2)), calendar: utc)
        #expect(february.cells.first?.day == 1 && february.rows == 4)
        let march = WidgetMonthGrid(month: try #require(WidgetMonth(year: 2026, month: 3)), calendar: utc)
        #expect(march.cells.firstIndex { $0.day == 1 } == 6 && march.rows == 6)
        #expect(march.cells[5 * 7 + 1].day == 31)
    }

    @Test func theMonthsCoverIsAWideNonScreenshotPhotoPickedByTheUserElseTheEarliest() {
        func c(_ day: Int, _ w: Int, _ h: Int, screenshot: Bool = false, picked: Bool = false) -> WidgetCoverChoice {
            WidgetCoverChoice(day: day, width: w, height: h, screenshot: screenshot, picked: picked)
        }
        // Landscape before portrait, even later in the month.
        #expect(WidgetCoverChoice.monthCoverDay([c(3, 1024, 1536), c(12, 1536, 1024), c(20, 1536, 1024)]) == 12)
        // Near square counts as wide; among wide ones a photo the user picked comes first.
        #expect(WidgetCoverChoice.monthCoverDay([c(3, 1000, 1080), c(12, 1536, 1024), c(20, 1536, 1024, picked: true)]) == 20)
        #expect(WidgetCoverChoice.monthCoverDay([c(3, 1000, 1080), c(12, 1536, 1024)]) == 3)
        // A portrait the user picked does not beat a landscape.
        #expect(WidgetCoverChoice.monthCoverDay([c(2, 1024, 1536, picked: true), c(9, 1536, 1024)]) == 9)
        // Screenshots only when there is nothing else; unknown sizes count as portrait.
        #expect(WidgetCoverChoice.monthCoverDay([c(1, 1920, 1080, screenshot: true, picked: true), c(15, 0, 0)]) == 15)
        #expect(WidgetCoverChoice.monthCoverDay([c(1, 1080, 1920, screenshot: true)]) == 1)
        #expect(WidgetCoverChoice.monthCoverDay([]) == nil)
        // The order the days come in does not matter.
        #expect(WidgetCoverChoice.monthCoverDay([c(20, 1536, 1024), c(12, 1536, 1024)]) == 12)
    }

    // MARK: Shelf

    @Test func shelfPagesWrapAndKeepTheirBooks() {
        #expect(WidgetShelfLayout.pages(total: 0, slots: 3) == 1)
        #expect(WidgetShelfLayout.pages(total: 3, slots: 3) == 1)
        #expect(WidgetShelfLayout.pages(total: 7, slots: 3) == 3)
        #expect(WidgetShelfLayout.page(total: 7, slots: 3, page: 0) == 0..<3)
        #expect(WidgetShelfLayout.page(total: 7, slots: 3, page: 2) == 6..<7)
        #expect(WidgetShelfLayout.page(total: 7, slots: 3, page: 3) == 0..<3)
        #expect(WidgetShelfLayout.page(total: 7, slots: 3, page: -1) == 6..<7)
        #expect(WidgetShelfLayout.page(total: 0, slots: 3, page: 0).isEmpty)
        // Every book is on exactly one page.
        let all = (0..<WidgetShelfLayout.pages(total: 11, slots: 4)).flatMap { WidgetShelfLayout.page(total: 11, slots: 4, page: $0) }
        #expect(all == Array(0..<11))
    }

    @Test func shelfHoldsThreeBooksOnAWideWidgetOneOnASmallOneAndStaysInOneRow() {
        for (w, h) in [phone4x2, (340, 170), (338, 158)] {
            #expect(WidgetShelfLayout.capacity(width: w, height: h, withNext: false) == 3, "\(w)×\(h)")
            #expect(WidgetShelfLayout.capacity(width: w, height: h, withNext: true) == 3, "\(w)×\(h)")
        }
        for (w, h) in [phone2x2, (170, 170), (158, 158)] {
            #expect(WidgetShelfLayout.capacity(width: w, height: h, withNext: false) == 1)
            #expect(WidgetShelfLayout.capacity(width: w, height: h, withNext: true) == 1)
        }
        // A Pro Max's medium widget (364 × 170 pt) has room for a fourth.
        #expect(WidgetShelfLayout.capacity(width: 364, height: 170, withNext: true) == 4)
        // A taller widget makes the books larger rather than adding a second shelf.
        #expect(WidgetShelfLayout.capacity(width: phone4x3.0, height: phone4x3.1, withNext: true) == 2)
        #expect(WidgetShelfLayout.capacity(width: 250, height: 170, withNext: true) == 2)
        #expect(WidgetShelfLayout.capacity(width: 360, height: 232, withNext: false) == 3)
        #expect(WidgetShelfLayout.capacity(width: 360, height: 232, withNext: true) == 2)
        // Every book stands at least 62 % and at most 86 % of the widget's height; covers 0.70 to 0.75 as
        // wide as high, at least 8 pt apart, at least 18 % of the next book showing.
        let sizes = [phone4x2, phone2x2, phone4x3, (340, 170), (250, 170), (170, 170), (360, 232), (338, 158), (158, 158)]
        for (w, h) in sizes {
            for next in [false, true] {
                let n = WidgetShelfLayout.capacity(width: w, height: h, withNext: next)
                let f = WidgetShelfLayout.fit(width: w, height: h, slots: n, withNext: next)
                #expect(f.bookHeight >= h * 0.62 - 0.01 && f.bookHeight <= h * 0.86 + 0.01, "\(w)×\(h) \(n)")
                #expect(f.aspect >= WidgetShelfLayout.aspectMin - 0.001 && f.aspect <= WidgetShelfLayout.aspect + 0.001)
                #expect(f.gap >= WidgetShelfLayout.gapMin - 0.01)
                #expect(f.peek >= WidgetShelfLayout.peekMin - 0.001)
            }
        }
        // The books stand at least 80 % of the height beside the next one (84 % for the single book of a
        // small widget), 86 % without it.
        for (w, h) in [phone4x2, phone4x3, phone2x2, (338, 158), (158, 158)] {
            let withNext = WidgetShelfLayout.fit(width: w, height: h,
                                                 slots: WidgetShelfLayout.capacity(width: w, height: h, withNext: true), withNext: true)
            #expect(withNext.bookHeight >= h * (w < 200 ? 0.84 : 0.80) - 0.01, "\(w)×\(h)")
            let without = WidgetShelfLayout.fit(width: w, height: h,
                                                slots: WidgetShelfLayout.capacity(width: w, height: h, withNext: false), withNext: false)
            #expect(abs(without.bookHeight - h * 0.86) < 0.01)
        }
    }

    @Test func shelfShowsEveryBookWhenTheyFitAndOtherwiseLeavesRoomForTheNextOne() {
        let (w, h) = phone4x2
        #expect(WidgetShelfLayout.slots(width: w, height: h, total: 2) == 3)
        #expect(WidgetShelfLayout.slots(width: w, height: h, total: 3) == 3)
        #expect(WidgetShelfLayout.pages(total: 3, slots: WidgetShelfLayout.slots(width: w, height: h, total: 3)) == 1)
        #expect(WidgetShelfLayout.slots(width: w, height: h, total: 6) == 3)
        #expect(WidgetShelfLayout.pages(total: 6, slots: WidgetShelfLayout.slots(width: w, height: h, total: 6)) == 2)
        let (sw, sh) = phone2x2
        #expect(WidgetShelfLayout.slots(width: sw, height: sh, total: 3) == 1)
        #expect(WidgetShelfLayout.pages(total: 3, slots: WidgetShelfLayout.slots(width: sw, height: sh, total: 3)) == 3)
    }

    @Test func withoutANextGroupTheBooksStandCentredWithEvenGaps() {
        let (w, h) = phone4x2
        for n in 1...3 {
            let row = WidgetShelfLayout.Row(width: w, height: h, count: n, slots: 3, withNext: false)
            #expect(row.nextLeft == nil)
            #expect(row.lefts.count == n)
            let leftMargin = row.lefts[0]
            let rightMargin = w - (row.lefts[n - 1] + row.bookWidth)
            #expect(abs(leftMargin - rightMargin) < 0.01)
            #expect(row.gap >= WidgetShelfLayout.gapMin && row.gap <= WidgetShelfLayout.gapMax)
            for i in 1..<n { #expect(abs(row.gap - (row.lefts[i] - (row.lefts[i - 1] + row.bookWidth))) < 0.01) }
            // Same size whatever the number of books; even margins above and below; covers close to 3 : 4.
            #expect(abs(WidgetShelfLayout.Row(width: w, height: h, count: 3, slots: 3, withNext: false).bookHeight - row.bookHeight) < 0.01)
            #expect(abs(row.top - (h - row.bottom)) < 0.01)
            let aspect = row.bookWidth / row.bookHeight
            #expect(aspect >= WidgetShelfLayout.aspectMin - 0.001 && aspect <= WidgetShelfLayout.aspect + 0.001)
            // A full row stands as far from the sides as from the top and the foot.
            if n == 3 { #expect(abs(row.top - row.lefts[0]) < 1) }
            // No tap area for a next group: the books' columns cover the whole width.
            let zones = row.zones()
            #expect(zones.count == n)
            #expect(zones.first?.lowerBound == 0)
            #expect(zones.last?.upperBound == w)
        }
    }

    @Test func theNextBookPeeksInAtTheRightEdgeAndHasItsOwnTapColumn() throws {
        let (w, h) = phone4x2
        let row = WidgetShelfLayout.Row(width: w, height: h, count: 3, slots: 3, withNext: true)
        let next = try #require(row.nextLeft)
        // A fifth to a third of it shows, a full gap after the last book.
        #expect(abs(row.peek - (w - next) / row.bookWidth) < 0.001)
        #expect(row.peek >= WidgetShelfLayout.peekMin && row.peek <= 0.35)
        #expect(abs(row.gap - (next - (row.lefts[2] + row.bookWidth))) < 0.01)
        #expect(row.gap >= WidgetShelfLayout.gapMin && row.gap <= WidgetShelfLayout.gapMax)
        // The row starts as far from the left edge as the books stand from the top.
        #expect(abs(row.top - row.lefts[0]) < 1)
        #expect(row.bookHeight >= h * 0.80 - 0.01)
        let zones = row.zones()
        #expect(zones.count == 4)
        // Columns touch and cover the width; each holds most of its book, the last the visible part of the
        // next one and is at least 40 pt wide.
        #expect(zones.first?.lowerBound == 0)
        #expect(zones.last?.upperBound == w)
        for i in 1..<zones.count { #expect(zones[i - 1].upperBound == zones[i].lowerBound) }
        for i in 0..<3 {
            #expect(row.lefts[i] >= zones[i].lowerBound && row.lefts[i] + row.bookWidth * 0.85 <= zones[i].upperBound)
        }
        #expect(next >= zones[3].lowerBound)
        #expect(zones[3].upperBound - zones[3].lowerBound >= WidgetShelfLayout.nextTap - 0.01)
    }

    @Test func aSmallShelfCentresItsBookAndAShortLastPageKeepsTheBooksSize() throws {
        let (w, h) = phone2x2
        let one = WidgetShelfLayout.Row(width: w, height: h, count: 1, slots: 1, withNext: true)
        let next = try #require(one.nextLeft)
        #expect(abs((w - one.bookWidth) / 2 - one.lefts[0]) < 0.01)
        #expect(abs(one.peek - (w - next) / one.bookWidth) < 0.001)
        #expect(one.peek >= WidgetShelfLayout.peekMin && one.peek <= 0.20)
        #expect(next - (one.lefts[0] + one.bookWidth) >= WidgetShelfLayout.gapMin - 0.01)
        #expect(one.bookHeight >= h * 0.84 - 0.01)
        let tap = one.zones()
        #expect(tap.count == 2)
        #expect(tap[1].upperBound - tap[1].lowerBound >= WidgetShelfLayout.nextTap - 0.01)
        #expect(one.lefts[0] + one.bookWidth / 2 < tap[0].upperBound)
        // The last page of 4 books on a 4×2 holds one: as large as the others, in the middle of the full page's place.
        let (ww, wh) = phone4x2
        let full = WidgetShelfLayout.Row(width: ww, height: wh, count: 3, slots: 3, withNext: true)
        let last = WidgetShelfLayout.Row(width: ww, height: wh, count: 1, slots: 3, withNext: true)
        #expect(abs(full.bookHeight - last.bookHeight) < 0.001)
        let middle = (full.lefts[0] + full.lefts[2] + full.bookWidth) / 2
        #expect(abs(middle - (last.lefts[0] + last.bookWidth / 2)) < 0.01)
        #expect(last.zones().count == 2)
    }
}
