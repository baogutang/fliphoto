import CoreGraphics
import FPCore
@testable import FPMedia
import Foundation
import Testing

private let calendar = PhotoCalendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

private func at(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, _ id: String, fav: Bool = false,
                screenshot: Bool = false) -> Photo {
    Photo(id: id, date: calendar.date(year: year, month: month, day: day, hour: hour)!, pixelWidth: 1000, pixelHeight: 800,
          isScreenshot: screenshot, isFavorite: fav)
}

@Suite("Cleanup scopes")
struct CleanupScopeTests {
    @Test func yearBooksUseTheCalendarAndOtherBooksTheirOwnPhotos() {
        #expect(CleanupScope.forBook(id: "year:2026", kind: .year, bookYear: 2026, monthYear: 2026, month: 1)
            == CleanupScope(year: 2026, month: 1))
        #expect(CleanupScope.forBook(id: "year:2026", kind: .year, bookYear: 2026, monthYear: nil, month: nil)
            == CleanupScope(year: 2026))
        #expect(CleanupScope.forBook(id: "custom:1", kind: .custom, bookYear: nil, monthYear: 2025, month: 7)
            == CleanupScope(bookID: "custom:1", year: 2025, month: 7))
        #expect(CleanupScope.forBook(id: "special:favorites", kind: .favorites, bookYear: nil, monthYear: nil, month: nil)
            == CleanupScope(bookID: "special:favorites"))
        // The year books share the library's progress; any other book keeps its own.
        #expect(CleanupScope(year: 2026, month: 1).progressKey == CleanupScope.libraryProgressKey)
        #expect(CleanupScope(bookID: "custom:1", year: 2025, month: 7).progressKey == "custom:1")
        #expect(CleanupScope(year: 2026, month: 1).isMonth)
        #expect(!CleanupScope(year: 2026).isMonth)
        #expect(CleanupScope.all.isAll)
    }

    @Test func aMonthIsItsCalendarDaysFromMidnightToMidnight() {
        let items = [
            at(2025, 12, 31, hour: 23, "dec31"), at(2026, 1, 1, hour: 0, "jan1"), at(2026, 1, 31, hour: 23, "jan31"),
            at(2026, 2, 1, hour: 0, "feb1"), at(2026, 12, 31, hour: 23, "dec"), at(2027, 1, 1, hour: 0, "next"),
        ]
        let january = CleanupScope(year: 2026, month: 1).filter(items, members: nil, calendar: calendar)
        #expect(january.map(\.id) == ["jan1", "jan31"])
        let year = CleanupScope(year: 2026).filter(items, members: nil, calendar: calendar)
        #expect(year.map(\.id) == ["jan1", "jan31", "feb1", "dec"])
        let december = CleanupScope(year: 2026, month: 12).filter(items, members: nil, calendar: calendar)
        #expect(december.map(\.id) == ["dec"])
        #expect(CleanupScope.all.filter(items, members: nil, calendar: calendar).count == items.count)
    }

    @Test func aBookScopeHasOnlyItsMembersAndNothingWithoutThem() {
        let items = [at(2025, 7, 1, "a"), at(2025, 7, 2, "b"), at(2025, 8, 1, "c")]
        let book = CleanupScope(bookID: "custom:1")
        #expect(book.filter(items, members: ["a", "c"], calendar: calendar).map(\.id) == ["a", "c"])
        #expect(book.filter(items, members: nil, calendar: calendar).isEmpty)
        let july = CleanupScope(bookID: "custom:1", year: 2025, month: 7)
        #expect(july.filter(items, members: ["a", "c"], calendar: calendar).map(\.id) == ["a"])
    }

    @Test func groupsAreCutToTheScopeAndKeepAKeeper() {
        let photos = ["a", "b", "c"].map { at(2026, 1, 1, $0) }
        let group = PhotoGroup(photos: photos, bestID: "b", sharpness: ["a": 1, "b": 3, "c": 2])
        // All in: the same group.
        #expect(CleanupRules.restrictGroups([group]) { _ in true } == [group])
        // The best is out: the sharpest left keeps.
        let cut = CleanupRules.restrictGroups([group]) { $0 != "b" }
        #expect(cut.first?.photos.map(\.id) == ["a", "c"])
        #expect(cut.first?.bestID == "c")
        #expect(cut.first?.sharpness == ["a": 1, "c": 2])
        // Fewer than two left: no group.
        #expect(CleanupRules.restrictGroups([group]) { $0 == "a" }.isEmpty)
        // Without scores the first left keeps.
        #expect(CleanupRules.scopedGroup(ids: ["a", "b", "c"], bestID: "a", inScope: { $0 != "a" },
                                         score: { _ in nil })?.bestID == "b")
    }

    @Test func withinAMonthTheScreenshotsQuickPickTakesTheMonthSkippingFavourites() {
        let now = calendar.date(year: 2026, month: 1, day: 20)!
        let shots = [at(2026, 1, 19, "recent", screenshot: true), at(2026, 1, 2, "older", screenshot: true),
                     at(2026, 1, 3, "fav", fav: true, screenshot: true)]
        let month = CleanupRules.screenshotQuickPicks(shots, scope: CleanupScope(year: 2026, month: 1), now: now)
        #expect(month.map(\.id) == ["recent", "older"])
        // A year, a book or the library: still the 30-day rule.
        let old = [at(2025, 11, 1, "old", screenshot: true), at(2026, 1, 19, "new", screenshot: true)]
        #expect(CleanupRules.screenshotQuickPicks(old, scope: CleanupScope(year: 2026), now: now).map(\.id) == ["old"])
        #expect(CleanupRules.screenshotQuickPicks(old, scope: CleanupScope(bookID: "custom:1"), now: now).map(\.id) == ["old"])
        #expect(CleanupRules.screenshotQuickPicks(old, scope: .all, now: now).map(\.id) == ["old"])
    }

    @Test func progressCountsWhatWasLookedAtAndWhatIsStillOpen() {
        let items = (1...5).map { at(2026, 1, $0, "p\($0)") }
        let progress = CleanupRules.scopeProgress(items, seen: ["p1", "p2", "elsewhere"], pending: ["p2", "p3"])
        #expect(progress == ScopeProgress(total: 5, seen: 2, open: 2))
    }

    @Test func theWheelStartsOnTheNewestPhotoNotLookedAtOrPicked() {
        let items = (1...5).map { at(2026, 1, $0, "p\($0)") }
        #expect(CleanupRules.firstUnseen(items, seen: ["p5"], pending: ["p4"])?.id == "p3")
        #expect(CleanupRules.firstUnseen(items, seen: [], pending: [])?.id == "p5")
        #expect(CleanupRules.firstUnseen(items, seen: Set(items.map(\.id)), pending: []) == nil)
        // Same time: the larger id, as Android.
        let twins = [at(2026, 1, 1, "a"), at(2026, 1, 1, "b")]
        #expect(CleanupRules.firstUnseen(twins, seen: [], pending: [])?.id == "b")
    }

    @Test func movedToRecentlyDeletedComesFromTheMonthlyRecordExceptForBooks() {
        var jan = CleaningMonthRecord()
        jan.add(count: 4, bytes: 10, visibleBefore: 10)
        var feb = CleaningMonthRecord()
        feb.add(count: 3, bytes: 10, visibleBefore: 10)
        var old = CleaningMonthRecord()
        old.add(count: 9, bytes: 10, visibleBefore: 10)
        let history = ["2026-1": jan, "2026-2": feb, "2025-1": old]
        #expect(CleanupRules.trashedIn(CleanupScope(year: 2026, month: 1), history: history) == 4)
        #expect(CleanupRules.trashedIn(CleanupScope(year: 2026), history: history) == 7)
        #expect(CleanupRules.trashedIn(CleanupScope(year: 2024, month: 3), history: history) == 0)
        #expect(CleanupRules.trashedIn(CleanupScope(bookID: "custom:1", year: 2026, month: 1), history: history) == nil)
        #expect(CleanupRules.trashedIn(.all, history: history) == nil)
    }

    @Test func regularWidthsShowEveryGridAboutOneHundredAndSixtyPointsAPhoto() {
        #expect(CleanupRules.cellTarget(dense: true, regular: false) == CleanupRules.denseCellTarget)
        #expect(CleanupRules.cellTarget(dense: false, regular: false) == CleanupRules.groupCellTarget)
        #expect(CleanupRules.cellTarget(dense: true, regular: true) == CleanupRules.regularCellTarget)
        // 13" landscape (980 − 2 × 28) and portrait (952 − 2 × 28), 11" portrait (760 − 2 × 28).
        for width in [924, 896, 704] as [CGFloat] {
            let columns = CleanupRules.columns(width: width, gap: 4, target: CleanupRules.regularCellTarget)
            let gaps: CGFloat = CGFloat(columns - 1) * 4
            let cell: CGFloat = (width - gaps) / CGFloat(columns)
            #expect(cell >= 140 && cell <= 180, "width \(width): \(columns) columns of \(cell)")
        }
    }
}

@Suite("Seen ledger")
struct SeenLedgerTests {
    @Test func decisionsAreKeptPerBookAndMonth() {
        let jan = CleaningMonth(year: 2026, month: 1)
        let feb = CleaningMonth(year: 2026, month: 2)
        var ledger = SeenLedger()
        ledger = ledger.recording("all", month: jan, id: "a")
        ledger = ledger.recording("all", month: feb, id: "b")
        ledger = ledger.recording("custom:1", month: jan, id: "c")
        #expect(ledger.seen("all") == ["a", "b"])
        #expect(ledger.seen("custom:1") == ["c"])
        #expect(ledger.entries.keys.sorted() == ["all|2026-1", "all|2026-2", "custom:1|2026-1"])
        // Recording twice changes nothing; forgetting takes one back and drops an empty month.
        #expect(ledger.recording("all", month: jan, id: "a") == ledger)
        let undone = ledger.forgetting("all", month: feb, id: "b")
        #expect(undone.seen("all") == ["a"])
        #expect(undone.entries["all|2026-2"] == nil)
        #expect(undone.forgetting("all", month: feb, id: "b") == undone)
    }

    @Test func photosThatLeftTheLibraryAreDroppedAndTheLedgerSurvivesARoundTrip() throws {
        let jan = CleaningMonth(year: 2026, month: 1)
        let ledger = SeenLedger().recording("all", month: jan, id: "a").recording("all", month: jan, id: "gone")
        let kept = ledger.retaining(["a", "b"])
        #expect(kept.seen("all") == ["a"])
        #expect(kept.retaining(["a"]) == kept)
        let data = try JSONEncoder().encode(kept)
        #expect(try JSONDecoder().decode(SeenLedger.self, from: data) == kept)
    }

    @MainActor @Test func theProgressStoreRecordsByTheCaptureMonthAndForgets() {
        let progress = CleanupProgress.inMemory()
        let photo = at(2026, 3, 5, "x")
        progress.record("all", photo: photo, calendar: calendar)
        #expect(progress.ledger.entries == ["all|2026-3": ["x"]])
        progress.forget("all", photo: photo, calendar: calendar)
        #expect(progress.ledger.entries.isEmpty)
    }
}

@Suite("Viewing and cleaning wheels")
struct WheelSessionTests {
    @Test func aDayOfTheCalendarIsForViewingTheCleanupEntriesForCleaning() {
        // Book → a day of the calendar; book → 全部照片; a widget's day.
        #expect(!DeleteSession.bookMonth(bookID: "year:2026", month: "2026-1", day: 12).isCleanup)
        #expect(!DeleteSession.book("year:2026").isCleanup)
        #expect(!DeleteSession.widgetDay(year: 2026, month: 1, day: 12).isCleanup)
        #expect(!DeleteSession.standalone.isCleanup)
        // Home → 清理 → 全部; a month page → 逐张翻看本月.
        #expect(DeleteSession.cleanupCategory(.all).isCleanup)
        #expect(DeleteSession.cleanupScope(CleanupScope(year: 2026, month: 1)).isCleanup)
        // Where the decisions count.
        #expect(DeleteSession.cleanupCategory(.all).progressKey == CleanupScope.libraryProgressKey)
        #expect(DeleteSession.cleanupScope(CleanupScope(bookID: "custom:1", year: 2025, month: 7)).progressKey == "custom:1")
        #expect(DeleteSession.bookMonth(bookID: "year:2026", month: "2026-1", day: 12).progressKey == nil)
    }
}
