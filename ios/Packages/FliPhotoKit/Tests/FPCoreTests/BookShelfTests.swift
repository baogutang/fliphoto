import Foundation
import Testing
@testable import FPCore

/// Fixtures in UTC so the year / month / day split does not depend on the machine.
let utc = PhotoCalendar(timeZone: TimeZone(identifier: "UTC")!)

func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 12) -> Date {
    utc.date(year: y, month: m, day: d, hour: hour)!
}

func photo(_ id: String, _ y: Int, _ m: Int, _ d: Int, hour: Int = 12, w: Int = 4000, h: Int = 3000, screenshot: Bool = false, video: Bool = false) -> Photo {
    Photo(id: id, date: date(y, m, d, hour), pixelWidth: w, pixelHeight: h, kind: video ? .video : .image, duration: video ? 17 : 0, isScreenshot: screenshot)
}

@Suite("BookShelf: same shelf as Android buildBookShelf")
struct BookShelfTests {
    let now = date(2026, 8, 22)

    /// Newest first, like the library delivers it.
    var library: [Photo] {
        [
            photo("a", 2026, 8, 1),
            photo("b", 2026, 1, 15, hour: 18),
            photo("c", 2026, 1, 15, hour: 9),
            photo("d", 2025, 3, 1),
            photo("e", 2024, 8, 22, w: 800, h: 600),
            photo("f", 2024, 2, 29, screenshot: true),
        ]
    }

    @Test func emptyLibraryHasNoBooks() {
        #expect(BookShelf.build(photos: [], now: now, calendar: utc).isEmpty)
    }

    @Test func shelfOrder() {
        // Favourites are the system hearts carried on the photos.
        let hearted = library.map { $0.id == "d" ? $0.withFavorite(true) : $0 }
        let books = BookShelf.build(photos: hearted, now: now, calendar: utc)
        #expect(books[4].photos.map(\.id) == ["d"])
        #expect(books.map(\.id) == ["special:onthisday", "year:2026", "year:2025", "year:2024", "special:favorites", "special:anthology"])
        #expect(books.map(\.kind) == [.onThisDay, .year, .year, .year, .favorites, .anthology])
        #expect(books[1].wheelLabel == "2026")
        #expect(books[1].year == 2026)
        #expect(books[0].photos.map(\.id) == ["e"])
    }

    @Test func anthologyNeedsTwoYears() {
        let oneYear = library.filter { utc.year($0.date) == 2026 }
        let books = BookShelf.build(photos: oneYear, now: now, calendar: utc)
        #expect(books.map(\.id) == ["year:2026"])
    }

    @Test func yearBookHasAllTwelveMonths() {
        let books = BookShelf.build(photos: library, now: now, calendar: utc)
        let y2026 = books.first { $0.id == "year:2026" }!
        #expect(y2026.months.count == 12)
        #expect(y2026.months.map(\.month) == Array(1...12))
        #expect(y2026.months[1].isEmpty)
        // Newest first in the book, oldest first inside a month.
        #expect(y2026.photos.map(\.id) == ["a", "b", "c"])
        #expect(y2026.months[0].photos.map(\.id) == ["c", "b"])
        #expect(y2026.months[0].days[15]?.map(\.id) == ["c", "b"])
        #expect(y2026.months[0].days[14] == nil)
    }

    @Test func monthFacts() {
        let feb2024 = BookShelf.monthSpread(year: 2024, month: 2, photos: [], calendar: utc)
        #expect(feb2024.daysInMonth == 29)
        #expect(feb2024.firstWeekdayMondayBased == 3) // 2024-02-01 was a Thursday
        let aug2026 = BookShelf.monthSpread(year: 2026, month: 8, photos: [], calendar: utc)
        #expect(aug2026.daysInMonth == 31)
        #expect(aug2026.firstWeekdayMondayBased == 5) // 2026-08-01 is a Saturday
        let jun2025 = BookShelf.monthSpread(year: 2025, month: 6, photos: [], calendar: utc)
        #expect(jun2025.firstWeekdayMondayBased == 6) // 2025-06-01 was a Sunday
        #expect(jun2025.monthKey == "2025-6")
    }

    @Test func mixedBooksListMonthsNewestFirst() {
        let spreads = BookShelf.spreadsForMixed(library, calendar: utc)
        #expect(spreads.map { "\($0.year)-\($0.month)" } == ["2026-8", "2026-1", "2025-3", "2024-8", "2024-2"])
    }

    @Test func coverPicking() {
        let big = photo("big", 2026, 1, 1, w: 4000, h: 3000)
        let small = photo("small", 2026, 1, 1, w: 800, h: 600)
        let shot = photo("shot", 2026, 1, 1, w: 1170, h: 2532, screenshot: true)
        #expect(BookShelf.pickBestCover([shot, small, big])?.id == "big")
        #expect(BookShelf.pickBestCover([shot, small])?.id == "small")
        #expect(BookShelf.pickBestCover([shot])?.id == "shot")
        #expect(BookShelf.pickBestCover([]) == nil)
    }

    @Test func customBooksComeFirstAndSkipMissingPhotos() {
        let rec = CustomBookRecord(id: "custom:1", title: "夏天的海边旅行", photoIDs: ["d", "zzz", "a"], spineColor: .cobalt)
        let gone = CustomBookRecord(id: "custom:2", title: "没了", photoIDs: ["nope"])
        let books = BookShelf.build(photos: library, customBooks: [rec, gone], now: now, calendar: utc)
        #expect(books.first?.id == "custom:1")
        #expect(books.first?.photos.map(\.id) == ["d", "a"])
        #expect(books.first?.wheelLabel == "夏天的海")
        #expect(!books.contains { $0.id == "custom:2" })
    }

    @Test func stableOrderForEqualDates() {
        let p1 = photo("1", 2026, 5, 5)
        let p2 = photo("2", 2026, 5, 5)
        let p3 = photo("3", 2026, 5, 5)
        let books = BookShelf.build(photos: [p2, p1, p3], now: now, calendar: utc)
        #expect(books.first { $0.id == "year:2026" }?.photos.map(\.id) == ["2", "1", "3"])
    }

    @Test func pageThickness() {
        let few = BookCollection(id: "x", kind: .year, title: "", wheelLabel: "", subtitle: "", year: 1, photos: [], months: [], defaultCover: photo("x", 2026, 1, 1))
        #expect(few.pageThicknessScore == 0.22)
        let many = BookCollection(id: "x", kind: .year, title: "", wheelLabel: "", subtitle: "", year: 1, photos: Array(repeating: photo("x", 2026, 1, 1), count: 500), months: [], defaultCover: photo("x", 2026, 1, 1))
        #expect(many.pageThicknessScore == 1)
    }

    @Test func coverPhotoAndTitle() {
        let books = BookShelf.build(photos: library, now: now, calendar: utc)
        let y2026 = books.first { $0.id == "year:2026" }!
        #expect(y2026.coverTitle() == "2026")
        #expect(y2026.coverTitle(BookCoverConfig(customTitle: "我们的一年")) == "我们的一年")
        #expect(y2026.coverPhoto(BookCoverConfig(customPhotoID: "c")).id == "c")
        #expect(y2026.coverPhoto(BookCoverConfig(customPhotoID: "not-in-book")).id == y2026.defaultCover.id)
    }
}

@Suite("Formatting")
struct FormattingTests {
    @Test func bytes() {
        #expect(StageFormat.bytes(0) == "0 B")
        #expect(StageFormat.bytes(512) == "512 B")
        #expect(StageFormat.bytes(1_887_436) == "1.8 MB")
        #expect(StageFormat.bytes(3 * 1024 * 1024 * 1024) == "3.0 GB")
    }

    @Test func durations() {
        #expect(StageFormat.duration(17) == "0:17")
        #expect(StageFormat.duration(725) == "12:05")
        #expect(StageFormat.duration(3723) == "1:02:03")
    }

    @Test func dates() {
        #expect(StageFormat.monthDot(month: 8, day: 22) == "8.22")
        #expect(StageFormat.dateShort(year: 2026, month: 8, day: 2) == "2026.08.02")
        #expect(StageFormat.twoDigit(8) == "08")
    }
}
