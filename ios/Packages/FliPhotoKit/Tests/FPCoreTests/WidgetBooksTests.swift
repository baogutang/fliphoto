import Foundation
import Testing
@testable import FPCore

struct WidgetBooksTests {
    private let utc = PhotoCalendar(timeZone: TimeZone(secondsFromGMT: 0)!)

    @Test func calendarGridHandlesLeapDayAndSixWeekMonths() throws {
        let leap = try #require(WidgetMonth(year: 2024, month: 2))
        let grid = WidgetMonthGrid(month: leap, calendar: utc)
        #expect(grid.rows == 5)
        #expect(grid.cells.firstIndex { $0.day == 1 } == 3)
        #expect(grid.cells.firstIndex { $0.day == 29 } == 31)
        #expect(grid.cells.filter(\.isWeekend).compactMap(\.day) == [3, 4, 10, 11, 17, 18, 24, 25])
        #expect(grid.cells.compactMap(\.day) == Array(1...29))

        let august = try #require(WidgetMonth(year: 2026, month: 8))
        let sixWeeks = WidgetMonthGrid(month: august, calendar: utc)
        #expect(sixWeeks.rows == 6)
        #expect(sixWeeks.cells.firstIndex { $0.day == 31 } == 35)
        #expect(WidgetMonth(year: 2026, month: 12)?.shifted(by: 1) == WidgetMonth(year: 2027, month: 1))
        #expect(WidgetMonth(year: 2027, month: 1)?.shifted(by: -1) == WidgetMonth(year: 2026, month: 12))
    }

    @Test func shelfPrioritisesCustomThenFavouritesThenRecentYears() throws {
        let now = try #require(utc.date(year: 2026, month: 12, day: 9))
        let photos = [
            Photo(id: "2025", date: try #require(utc.date(year: 2025, month: 12, day: 9)),
                  pixelWidth: 1000, pixelHeight: 1000, isFavorite: true),
            Photo(id: "2026", date: now, pixelWidth: 1000, pixelHeight: 1000)
        ]
        let custom = [
            CustomBookRecord(id: "custom:2", title: "Second", photoIDs: ["2026"]),
            CustomBookRecord(id: "custom:1", title: "First", photoIDs: ["2025"])
        ]
        let books = BookShelf.build(photos: photos, customBooks: custom, now: now, calendar: utc)
        let ordered = WidgetShelfSelection.ordered(books)
        #expect(ordered.map(\.id) == ["custom:2", "custom:1", BookID.favorites, BookID.year(2026), BookID.year(2025)])

        let entries = ordered.map {
            WidgetShelfBook(id: $0.id, title: $0.title, kind: $0.kind, year: $0.year, spine: .cobalt,
                            photoCount: $0.photos.count, cover: nil)
        }
        // Fixed pages of three: the last one is short and the next book wraps to the first page.
        #expect(WidgetShelfSelection.group(entries, slots: 3, anchor: nil).map(\.id) == Array(entries.prefix(3).map(\.id)))
        let next = WidgetShelfSelection.nextAnchor(entries, slots: 3, anchor: nil)
        #expect(next == BookID.year(2026))
        #expect(WidgetShelfSelection.next(entries, slots: 3, anchor: nil)?.id == BookID.year(2026))
        #expect(WidgetShelfSelection.group(entries, slots: 3, anchor: next).map(\.id) == [BookID.year(2026), BookID.year(2025)])
        #expect(WidgetShelfSelection.nextAnchor(entries, slots: 3, anchor: next) == entries.first?.id)
        // Any book of a page shows that page; a book that is gone shows the first.
        #expect(WidgetShelfSelection.group(entries, slots: 3, anchor: BookID.year(2025)).map(\.id) == [BookID.year(2026), BookID.year(2025)])
        #expect(WidgetShelfSelection.group(entries, slots: 1, anchor: "removed").first?.id == entries.first?.id)
        #expect(WidgetShelfSelection.nextAnchor(entries, slots: 5, anchor: nil) == nil)
        #expect(WidgetShelfSelection.next(entries, slots: 5, anchor: nil) == nil)
    }

    @Test func manifestVersionsAndBookContentRoundTrip() throws {
        let month = try #require(WidgetMonth(year: 2026, month: 12))
        let page = WidgetCalendarPage(month: month, spine: .iris, note: "First snow",
                                      dayCovers: [9: WidgetThumbnail(assetID: "asset", imageFileName: "day.jpg")],
                                      cover: WidgetThumbnail(assetID: "asset", imageFileName: "cover.jpg"))
        let book = WidgetShelfBook(id: BookID.year(2026), title: "2026", kind: .year, year: 2026, spine: .iris,
                                   photoCount: 47, cover: WidgetThumbnail(assetID: "asset", imageFileName: "book.jpg"))
        let instant = Date(timeIntervalSince1970: 1_800_000_000)
        let manifest = WidgetMemoryManifest(generatedAt: instant, access: .limited, days: [], months: [page], shelf: [book])
        #expect(try WidgetMemoryManifest.decoded(from: manifest.encoded()) == manifest)
        #expect(manifest.imageFileNames == ["day.jpg", "cover.jpg", "book.jpg"])
        // A page written before the month cover existed still reads.
        let older = #"{"month":{"year":2026,"month":12},"spine":"iris","dayCovers":{}}"#
        #expect(try JSONDecoder().decode(WidgetCalendarPage.self, from: Data(older.utf8)).cover == nil)
        #expect(!manifest.hasSameContent(as: WidgetMemoryManifest(generatedAt: instant, access: .limited, days: [])))

        let legacyJSON = #"{"version":1,"generatedAt":"2026-12-09T00:00:00Z","access":"authorized","isDemo":false,"days":[{"date":"2026-12-09","kind":"monthFallback","items":[]}]}"#
        let legacy = try WidgetMemoryManifest.decoded(from: Data(legacyJSON.utf8))
        #expect(legacy.version == 1)
        #expect(legacy.days.first?.kind == .monthFallback)
        #expect(legacy.months.isEmpty && legacy.shelf.isEmpty)

        let unsupported = legacyJSON.replacingOccurrences(of: #""version":1"#, with: #""version":999"#)
        #expect(throws: DecodingError.self) {
            try WidgetMemoryManifest.decoded(from: Data(unsupported.utf8))
        }
    }

    @Test func bookAndMonthDeepLinksRoundTripAndRejectInvalidValues() throws {
        let month = try #require(WidgetMonth(year: 2026, month: 12))
        let routes: [WidgetDeepLink.Destination] = [
            .month(month),
            .book(id: "custom:a&b/汉+字", page: nil),
            .book(id: BookID.year(2026), page: 12),
            .book(id: BookID.favorites, page: 0)
        ]
        for route in routes { #expect(WidgetDeepLink.parse(WidgetDeepLink.url(for: route)) == route) }

        for invalid in [
            "fliphoto://month?year=2026&month=0", "fliphoto://month?year=10000&month=8",
            "fliphoto://book?page=1", "fliphoto://book?id=year:2026&page", "fliphoto://book?id=year:2026&page=-2",
            "fliphoto://book?id=year:2026&page=NaN"
        ] {
            let url = try #require(URL(string: invalid))
            #expect(WidgetDeepLink.parse(url) == nil)
        }
    }
}
