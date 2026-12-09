import Foundation

/// What kind of book a [BookCollection] is. Same set and meaning as Android `BookKind`.
public enum BookKind: String, Sendable, Hashable, Codable {
    case year
    case onThisDay
    case custom
    case favorites
    case anthology
}

/// The eight jewel-toned hardcover colours (board + spine edge). Same values as Android
/// `BookSpineColor`. Colours are plain sRGB hex here; `FPStage` turns them into Color / CGColor.
public enum BookSpineColor: String, CaseIterable, Sendable, Hashable, Codable {
    case saffron
    case vermilion
    case meadow
    case cobalt
    case iris
    case tangerine
    case rose
    case obsidian

    /// Board colour, 0xRRGGBB.
    public var rgb: UInt32 {
        switch self {
        case .saffron: 0xF2C94C
        case .vermilion: 0xE85D4A
        case .meadow: 0x5EC46D
        case .cobalt: 0x4D8DF5
        case .iris: 0x9373F5
        case .tangerine: 0xF08A4B
        case .rose: 0xE86B8B
        case .obsidian: 0x34353C
        }
    }

    /// Darker edge / back-board colour, 0xRRGGBB.
    public var deepRGB: UInt32 {
        switch self {
        case .saffron: 0xC99D24
        case .vermilion: 0xB83B2B
        case .meadow: 0x399446
        case .cobalt: 0x2C61BA
        case .iris: 0x684AC4
        case .tangerine: 0xC26227
        case .rose: 0xB84564
        case .obsidian: 0x1D1E22
        }
    }

    /// Short Chinese name shown in the colour picker.
    public var label: String {
        switch self {
        case .saffron: String(localized: "暖黄", bundle: .module)
        case .vermilion: String(localized: "朱红", bundle: .module)
        case .meadow: String(localized: "森绿", bundle: .module)
        case .cobalt: String(localized: "钴蓝", bundle: .module)
        case .iris: String(localized: "鸢尾", bundle: .module)
        case .tangerine: String(localized: "橘橙", bundle: .module)
        case .rose: String(localized: "绯红", bundle: .module)
        case .obsidian: String(localized: "曜黑", bundle: .module)
        }
    }
}

/// A user's cover choice for one book. Android's `layout` field is gone: 4.0 has one cover design.
public struct BookCoverConfig: Hashable, Sendable, Codable {
    public var spineColor: BookSpineColor
    /// Photo chosen in the cover picker; nil = automatic ([BookCollection.defaultCover]).
    public var customPhotoID: String?
    /// Overrides the band text; empty = automatic (year or book title).
    public var customTitle: String

    public init(spineColor: BookSpineColor = .saffron, customPhotoID: String? = nil, customTitle: String = "") {
        self.spineColor = spineColor
        self.customPhotoID = customPhotoID
        self.customTitle = customTitle
    }
}

/// A book the user put together by hand (settings → 我的翻页书).
public struct CustomBookRecord: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public var title: String
    public var photoIDs: [String]
    public var spineColor: BookSpineColor
    public var createdAt: Date

    public init(id: String, title: String, photoIDs: [String], spineColor: BookSpineColor = .iris, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.photoIDs = photoIDs
        self.spineColor = spineColor
        self.createdAt = createdAt
    }
}

/// One month of a book: the calendar spread's data.
public struct MonthSpread: Hashable, Sendable {
    public let year: Int
    /// 1...12
    public let month: Int
    /// Oldest first.
    public let photos: [Photo]
    /// Day of month (1...31) → that day's photos, oldest first. Days without photos are absent.
    public let days: [Int: [Photo]]
    public let daysInMonth: Int
    /// Weekday of the 1st, Monday-based: 0 = Monday ... 6 = Sunday.
    public let firstWeekdayMondayBased: Int

    public init(year: Int, month: Int, photos: [Photo], days: [Int: [Photo]], daysInMonth: Int, firstWeekdayMondayBased: Int) {
        self.year = year
        self.month = month
        self.photos = photos
        self.days = days
        self.daysInMonth = daysInMonth
        self.firstWeekdayMondayBased = firstWeekdayMondayBased
    }

    /// "八月"
    public var title: String { CalendarText.monthName(month) }

    /// Key used by the store for per-month records, e.g. "2026-8".
    public var monthKey: String { "\(year)-\(month)" }

    public var isEmpty: Bool { photos.isEmpty }

    /// Photos of [day], oldest first (empty if none).
    public func photos(on day: Int) -> [Photo] { days[day] ?? [] }

    /// The automatic cover of [day]: first photo that is not a screenshot, else the first one.
    /// The user's pick (`AtelierStore.dayCoverPhotoID`) wins over this; see `AtelierStore.dayCover`.
    public func automaticCover(on day: Int) -> Photo? {
        let list = photos(on: day)
        return list.first { !$0.isScreenshot } ?? list.first
    }

    public func cover(on day: Int, preferredID: String?) -> Photo? {
        if let preferredID, let picked = photos(on: day).first(where: { $0.id == preferredID }) {
            return picked
        }
        return automaticCover(on: day)
    }
}

/// One book on the shelf.
public struct BookCollection: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: BookKind
    public let title: String
    /// Short text on the wheel's label ring ("2026", "今日", "收藏"...).
    public let wheelLabel: String
    public let subtitle: String
    /// Set for year books only.
    public let year: Int?
    /// Newest first for year books; as built for the others.
    public let photos: [Photo]
    /// Year books: always 12 (January...December, empty months included). Others: months that
    /// have photos, newest first.
    public let months: [MonthSpread]
    public let defaultCover: Photo

    public init(
        id: String, kind: BookKind, title: String, wheelLabel: String, subtitle: String, year: Int?,
        photos: [Photo], months: [MonthSpread], defaultCover: Photo
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.wheelLabel = wheelLabel
        self.subtitle = subtitle
        self.year = year
        self.photos = photos
        self.months = months
        self.defaultCover = defaultCover
    }

    public var isYearBook: Bool { kind == .year && year != nil }

    /// 0.22...1 from the photo count: how thick the closed book's page block looks.
    public var pageThicknessScore: Double {
        let clamped = Double(min(max(photos.count, 6), 300))
        return min(max((clamped - 6) / 294, 0.22), 1)
    }

    /// The photo the cover shows: the custom pick from [config] if it is still in the book.
    public func coverPhoto(_ config: BookCoverConfig) -> Photo {
        if let id = config.customPhotoID, let p = photos.first(where: { $0.id == id }) { return p }
        return defaultCover
    }

    /// The text on the cover band: a custom title, else the year for year books, else the title.
    public func coverTitle(_ config: BookCoverConfig? = nil) -> String {
        if let t = config?.customTitle, !t.trimmingCharacters(in: .whitespaces).isEmpty { return t }
        if kind == .year, let year { return String(year) }
        return title
    }
}
