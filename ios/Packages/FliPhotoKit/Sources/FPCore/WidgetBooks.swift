import Foundation

/// Gregorian month identity. The calendar grid follows the app's Monday-first layout.
public struct WidgetMonth: Hashable, Sendable, Codable, Comparable, Identifiable {
    public let year: Int
    public let month: Int

    public init?(year: Int, month: Int) {
        guard (1...9999).contains(year), (1...12).contains(month) else { return nil }
        self.year = year
        self.month = month
    }

    public init(date: MemoryCalendarDate) {
        year = date.year
        month = date.month
    }

    private enum CodingKeys: String, CodingKey { case year, month }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let year = try container.decode(Int.self, forKey: .year)
        let month = try container.decode(Int.self, forKey: .month)
        guard let valid = Self(year: year, month: month) else {
            throw DecodingError.dataCorruptedError(forKey: .month, in: container,
                                                   debugDescription: "Invalid Gregorian year or month")
        }
        self = valid
    }

    public var id: String { "\(year)-\(month)" }

    public func shifted(by offset: Int) -> Self? {
        let index = (year - 1) * 12 + month - 1
        let (shifted, overflow) = index.addingReportingOverflow(offset)
        guard !overflow, shifted >= 0, shifted < 9999 * 12 else { return nil }
        return Self(year: shifted / 12 + 1, month: shifted % 12 + 1)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

public struct WidgetMonthGrid: Sendable {
    public struct Cell: Identifiable, Sendable {
        public let id: Int
        public let day: Int?
        public var isWeekend: Bool { id % 7 >= 5 }
    }

    public let cells: [Cell]
    public var rows: Int { cells.count / 7 }

    public init(month: WidgetMonth, calendar: PhotoCalendar = .current) {
        let first = calendar.firstWeekdayMondayBased(year: month.year, month: month.month)
        let count = calendar.daysInMonth(year: month.year, month: month.month)
        let slots = ((first + count + 6) / 7) * 7
        cells = (0..<slots).map { index in
            let day = index - first + 1
            return Cell(id: index, day: (1...count).contains(day) ? day : nil)
        }
    }
}

public struct WidgetThumbnail: Hashable, Sendable, Codable {
    public let assetID: String
    public let imageFileName: String

    public init(assetID: String, imageFileName: String) {
        self.assetID = assetID
        self.imageFileName = imageFileName
    }
}

public struct WidgetCalendarPage: Hashable, Sendable, Codable, Identifiable {
    public var id: String { month.id }
    public let month: WidgetMonth
    public let spine: BookSpineColor
    public let note: String?
    public let dayCovers: [Int: WidgetThumbnail]
    /// The month's cover photo for the calendar's column (`WidgetCoverChoice.monthCoverDay`), read larger
    /// than a day's cell. Absent in snapshots written before it existed.
    public let cover: WidgetThumbnail?

    public init(month: WidgetMonth, spine: BookSpineColor, note: String? = nil,
                dayCovers: [Int: WidgetThumbnail] = [:], cover: WidgetThumbnail? = nil) {
        self.month = month
        self.spine = spine
        self.note = note
        self.dayCovers = dayCovers
        self.cover = cover
    }
}

public struct WidgetShelfBook: Hashable, Sendable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let kind: BookKind
    public let year: Int?
    public let spine: BookSpineColor
    public let photoCount: Int?
    public let cover: WidgetThumbnail?

    public init(id: String, title: String, kind: BookKind, year: Int?, spine: BookSpineColor,
                photoCount: Int?, cover: WidgetThumbnail?) {
        self.id = id
        self.title = title
        self.kind = kind
        self.year = year
        self.spine = spine
        self.photoCount = photoCount
        self.cover = cover
    }
}

public enum WidgetShelfSelection {
    /// Custom books retain the app's order. The favourites book precedes the descending year run.
    public static func ordered(_ books: [BookCollection]) -> [BookCollection] {
        books.filter { $0.kind == .custom }
            + books.filter { $0.kind == .favorites }
            + books.filter { $0.kind == .year }.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    /// The page of `slots` books holding the anchor (the first page if the anchor is gone). Pages are
    /// fixed runs of the shelf, so a short last page keeps its books' size and stands where a full one does.
    public static func group(_ books: [WidgetShelfBook], slots: Int, anchor: String?) -> [WidgetShelfBook] {
        guard !books.isEmpty, slots > 0 else { return [] }
        let range = WidgetShelfLayout.page(total: books.count, slots: slots, page: page(books, slots: slots, anchor: anchor))
        return Array(books[range])
    }

    /// The first book of the page after the anchor's (wrapping to the first page), or nil on a one-page shelf.
    public static func nextAnchor(_ books: [WidgetShelfBook], slots: Int, anchor: String?) -> String? {
        guard slots > 0, books.count > slots else { return nil }
        let range = WidgetShelfLayout.page(total: books.count, slots: slots, page: page(books, slots: slots, anchor: anchor) + 1)
        return books[range.lowerBound].id
    }

    /// The first book of the page after the anchor's, if any (the book peeking in at the right edge).
    public static func next(_ books: [WidgetShelfBook], slots: Int, anchor: String?) -> WidgetShelfBook? {
        nextAnchor(books, slots: slots, anchor: anchor).flatMap { id in books.first { $0.id == id } }
    }

    private static func page(_ books: [WidgetShelfBook], slots: Int, anchor: String?) -> Int {
        (books.firstIndex { $0.id == anchor } ?? 0) / slots
    }
}
