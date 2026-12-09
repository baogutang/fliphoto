import Foundation

/// Shared constants for the "On This Day / 那年今日" widget snapshot and timeline.
public enum WidgetMemoryConfig {
    public static let appGroupID = "group.app.fliphoto"
    public static let directoryName = "MemoriesWidget"
    public static let manifestFileName = "manifest.json"
    public static let imagesDirectoryName = "images"
    public static let scheduleDays = 14
    public static let maxPhotosPerDay = 4
    /// Long edges sized for the screen pixels a photo fills: a memory spans a whole large widget
    /// (≈ 350 × 365 pt at 3×, aspect-filled), a calendar cell up to ≈ 55 pt tall, a shelf cover the whole
    /// small widget. The widget decodes each file down to what its family needs.
    public static let maxLongEdgePixels = 1600
    public static let calendarThumbnailPixels = 320
    /// The month's cover in the calendar's column: up to ≈ 80 × 130 pt on a phone (3×), ≈ 150 × 250 pt on
    /// an iPad's extra large widget (2×), aspect-filled.
    public static let monthCoverPixels = 640
    public static let shelfThumbnailPixels = 800
    public static let calendarJPEGBytes = 48 * 1024
    public static let monthCoverJPEGBytes = 120 * 1024
    public static let shelfJPEGBytes = 200 * 1024
    public static let albumPhotoLimit = 12
    /// Calendar pages in the snapshot: this month, up to `monthRadius` ahead (plus the month the schedule
    /// runs into) and `monthsBack` back, so "previous month" can be tapped three times from today.
    public static let monthRadius = 2
    public static let monthsBack = 3
    public static let maxJPEGBytes = 560 * 1024
    public static let widgetKind = "FliPhotoMemoriesWidget"
}

/// A timezone-independent Gregorian calendar date (`YYYY-MM-DD`).
public struct MemoryCalendarDate: Hashable, Sendable, Codable, Comparable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: PhotoCalendar = .current) {
        let c = calendar.ymd(date)
        self.year = c.year
        self.month = c.month
        self.day = c.day
    }

    /// Parses strict `YYYY-MM-DD` (validating Gregorian month/day including leap years).
    public init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...9999).contains(y), (1...12).contains(m)
        else { return nil }
        let maxDay = Self.daysInMonth(year: y, month: m)
        guard (1...maxDay).contains(d) else { return nil }
        self.year = y
        self.month = m
        self.day = d
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Proleptic Gregorian days since 1970-01-01 (Howard Hinnant's `days_from_civil`).
    public var epochDay: Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public func startOfDay(in calendar: PhotoCalendar = .current) -> Date? {
        calendar.date(year: year, month: month, day: day, hour: 0, minute: 0)
    }

    public func addingDays(_ offset: Int, calendar: PhotoCalendar = .current) -> MemoryCalendarDate? {
        guard let noon = calendar.date(year: year, month: month, day: day, hour: 12, minute: 0),
              let shifted = calendar.calendar.date(byAdding: .day, value: offset, to: noon)
        else { return nil }
        return MemoryCalendarDate(date: shifted, calendar: calendar)
    }

    public static func < (lhs: MemoryCalendarDate, rhs: MemoryCalendarDate) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }
}

/// How the widget's memories for a day were matched.
public enum MemorySelectionKind: String, Hashable, Sendable, Codable {
    /// Past years' photos on the exact same month and day.
    case onThisDay
    /// Past years' photos within three calendar days of the anniversary.
    case weekFallback
    /// Past years' photos from the same month.
    case monthFallback
    case currentMonth
    case recent
    case empty
}

/// One selected photo for a widget slot. Historical tiers use one per year.
public struct MemoryCandidate: Hashable, Sendable {
    public let photo: Photo
    public let takenDate: MemoryCalendarDate
    public let yearsAgo: Int

    public init(photo: Photo, takenDate: MemoryCalendarDate, yearsAgo: Int) {
        self.photo = photo
        self.takenDate = takenDate
        self.yearsAgo = yearsAgo
    }
}

/// Selection outcome for one calendar day.
public struct MemoryDaySelection: Hashable, Sendable {
    public let targetDate: MemoryCalendarDate
    public let kind: MemorySelectionKind
    /// Stably rotated for ``targetDate`` when the selection is an anniversary or current-month pick.
    public let items: [MemoryCandidate]

    public init(targetDate: MemoryCalendarDate, kind: MemorySelectionKind, items: [MemoryCandidate]) {
        self.targetDate = targetDate
        self.kind = kind
        self.items = items
    }
}

/// Deterministic anniversary selection with one photo per past year and a local-library fallback.
public enum MemoryWidgetSelector {
    package static let tiers: [MemorySelectionKind] = [
        .onThisDay, .weekFallback, .monthFallback, .currentMonth, .recent
    ]

    package static func match(_ date: MemoryCalendarDate, on target: MemoryCalendarDate) -> MemorySelectionKind {
        if date.year < target.year {
            if date.month == target.month && date.day == target.day { return .onThisDay }
            // Compare recurring dates in a leap reference year and wrap across New Year's Day.
            let lhs = MemoryCalendarDate(year: 2000, month: date.month, day: date.day)
            let rhs = MemoryCalendarDate(year: 2000, month: target.month, day: target.day)
            let gap = abs(lhs.epochDay - rhs.epochDay)
            if min(gap, 366 - gap) <= 3 { return .weekFallback }
            if date.month == target.month { return .monthFallback }
        } else if date.year == target.year && date.month == target.month {
            return .currentMonth
        }
        return .recent
    }

    public static func select(
        photos: [Photo],
        on targetDate: Date,
        calendar: PhotoCalendar = .current,
        limit: Int = WidgetMemoryConfig.maxPhotosPerDay
    ) -> MemoryDaySelection {
        select(photos: photos, on: MemoryCalendarDate(date: targetDate, calendar: calendar), calendar: calendar, limit: limit)
    }

    public static func select(
        photos: [Photo],
        on targetDay: MemoryCalendarDate,
        calendar: PhotoCalendar = .current,
        limit: Int = WidgetMemoryConfig.maxPhotosPerDay
    ) -> MemoryDaySelection {
        select(from: DatedPhotos(photos, calendar: calendar), on: targetDay, limit: limit)
    }

    private static func select(from photos: DatedPhotos, on targetDay: MemoryCalendarDate, limit: Int) -> MemoryDaySelection {
        guard limit > 0 else { return MemoryDaySelection(targetDate: targetDay, kind: .empty, items: []) }
        var matches: [MemorySelectionKind: [Int: [DatedPhoto]]] = [:]
        let months = [targetDay.month, (targetDay.month + 10) % 12 + 1, targetDay.month % 12 + 1]
        for month in months {
            for item in photos.byMonth[month] ?? [] {
                let kind = match(item.date, on: targetDay)
                if kind != .recent { matches[kind, default: [:]][item.date.year, default: []].append(item) }
            }
        }

        func selection(_ kind: MemorySelectionKind, _ items: [DatedPhoto]) -> MemoryDaySelection {
            MemoryDaySelection(targetDate: targetDay, kind: kind, items: items.map {
                MemoryCandidate(photo: $0.photo, takenDate: $0.date, yearsAgo: max(0, targetDay.year - $0.date.year))
            })
        }

        for kind in tiers {
            guard let groups = matches[kind] else { continue }
            if kind == .currentMonth, let sorted = groups[targetDay.year]?.sorted(by: stableOrder) {
                let offset = stablePickIndex(epochDay: targetDay.epochDay, salt: targetDay.year, count: sorted.count)
                return selection(kind, Array((sorted[offset...] + sorted[..<offset]).prefix(limit)))
            }
            let items = orderedYears(Array(groups.keys), for: targetDay, kind: kind).prefix(limit).compactMap { year -> DatedPhoto? in
                guard let group = groups[year] else { return nil }
                let sorted = group.sorted(by: stableOrder)
                let index = stablePickIndex(epochDay: targetDay.epochDay, salt: year, count: sorted.count)
                return sorted[index]
            }
            return selection(kind, items)
        }
        let recent = Array(photos.all.sorted(by: stableOrder).suffix(limit).reversed())
        return selection(recent.isEmpty ? .empty : .recent, recent)
    }

    private struct DatedPhoto {
        let photo: Photo
        let date: MemoryCalendarDate
    }

    private struct DatedPhotos {
        let all: [DatedPhoto]
        let byMonth: [Int: [DatedPhoto]]

        init(_ photos: [Photo], calendar: PhotoCalendar) {
            all = Array(photos.lazy.filter { !$0.isVideo && !$0.isScreenshot }
                .map { DatedPhoto(photo: $0, date: MemoryCalendarDate(date: $0.date, calendar: calendar)) })
            byMonth = Dictionary(grouping: all, by: \.date.month)
        }
    }

    private static func stableOrder(_ lhs: DatedPhoto, _ rhs: DatedPhoto) -> Bool {
        if lhs.photo.date != rhs.photo.date { return lhs.photo.date < rhs.photo.date }
        return lhs.photo.id < rhs.photo.id
    }

    /// Generates day-by-day selections starting from `startDate` for `days` consecutive calendar days.
    public static func schedule(
        photos: [Photo],
        startingOn startDate: Date,
        days: Int = WidgetMemoryConfig.scheduleDays,
        calendar: PhotoCalendar = .current,
        limit: Int = WidgetMemoryConfig.maxPhotosPerDay
    ) -> [MemoryDaySelection] {
        guard days > 0 else { return [] }
        let startDay = MemoryCalendarDate(date: startDate, calendar: calendar)
        let eligible = DatedPhotos(photos, calendar: calendar)
        return (0..<days).compactMap { offset -> MemoryDaySelection? in
            guard let day = startDay.addingDays(offset, calendar: calendar) else { return nil }
            return select(from: eligible, on: day, limit: limit)
        }
    }

    package static func orderedYears(_ years: [Int], for targetDay: MemoryCalendarDate,
                                     kind: MemorySelectionKind) -> [Int] {
        guard !years.isEmpty else { return [] }
        let sorted = years.sorted(by: >)
        let seed = kind == .onThisDay ? targetDay.year + targetDay.month * 31 + targetDay.day : targetDay.epochDay
        let offset = positiveMod(seed, sorted.count)
        return Array(sorted[offset...] + sorted[..<offset])
    }

    private static func positiveMod(_ value: Int, _ modulus: Int) -> Int {
        guard modulus > 0 else { return 0 }
        let r = value % modulus
        return r >= 0 ? r : r + modulus
    }

    /// Deterministic SplitMix64 hash so picking within a year is stable all day and order-independent.
    package static func stablePickIndex(epochDay: Int, salt: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        var z = UInt64(bitPattern: Int64(epochDay)) &* 0x9E37_79B9_7F4A_7C15
        z ^= UInt64(bitPattern: Int64(salt)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Int(z % UInt64(count))
    }
}

// MARK: - Shared App Group Manifest

/// High-level photo access state recorded in the shared widget manifest.
public enum WidgetLibraryAccessState: String, Hashable, Sendable, Codable {
    case authorized
    case limited
    case noAccess
}

/// One photo entry stored in the shared widget snapshot manifest.
public struct WidgetMemoryItem: Hashable, Sendable, Codable, Identifiable {
    public var id: String { assetID }
    public let assetID: String
    /// Capture date (`YYYY-MM-DD`).
    public let takenDate: String
    public let year: Int
    public let month: Int
    public let day: Int
    public let yearsAgo: Int
    /// Relative filename under `MemoriesWidget/images/`.
    public let imageFileName: String

    public init(
        assetID: String,
        takenDate: String,
        year: Int,
        month: Int,
        day: Int,
        yearsAgo: Int,
        imageFileName: String
    ) {
        self.assetID = assetID
        self.takenDate = takenDate
        self.year = year
        self.month = month
        self.day = day
        self.yearsAgo = yearsAgo
        self.imageFileName = imageFileName
    }

    public var calendarDate: MemoryCalendarDate {
        MemoryCalendarDate(year: year, month: month, day: day)
    }

    public var deepLinkURL: URL {
        WidgetDeepLink.url(for: .day(date: calendarDate, assetID: assetID))
    }
}

/// One scheduled day inside ``WidgetMemoryManifest``.
public struct WidgetMemoryDay: Hashable, Sendable, Codable {
    /// Display calendar date (`YYYY-MM-DD`).
    public let date: String
    public let kind: MemorySelectionKind
    public let items: [WidgetMemoryItem]

    public init(date: String, kind: MemorySelectionKind, items: [WidgetMemoryItem]) {
        self.date = date
        self.kind = kind
        self.items = items
    }

    public var calendarDate: MemoryCalendarDate? {
        MemoryCalendarDate(isoString: date)
    }
}

/// Manifest written by the main app to the App Group container and read by the widget extension.
public struct WidgetMemoryManifest: Hashable, Sendable, Codable {
    public static let currentVersion = 2

    public let version: Int
    public let generatedAt: Date
    public let access: WidgetLibraryAccessState
    public let isDemo: Bool
    public let days: [WidgetMemoryDay]
    public let months: [WidgetCalendarPage]
    public let shelf: [WidgetShelfBook]

    public init(
        version: Int = Self.currentVersion,
        generatedAt: Date,
        access: WidgetLibraryAccessState,
        isDemo: Bool = false,
        days: [WidgetMemoryDay],
        months: [WidgetCalendarPage] = [],
        shelf: [WidgetShelfBook] = []
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.access = access
        self.isDemo = isDemo
        self.days = days
        self.months = months
        self.shelf = shelf
    }

    private enum CodingKeys: String, CodingKey {
        case version, generatedAt, access, isDemo, days, months, shelf
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == 1 || version == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container,
                                                   debugDescription: "Unsupported widget manifest version")
        }
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        access = try container.decode(WidgetLibraryAccessState.self, forKey: .access)
        isDemo = try container.decodeIfPresent(Bool.self, forKey: .isDemo) ?? false
        days = try container.decode([WidgetMemoryDay].self, forKey: .days)
        months = version == 1 ? [] : try container.decode([WidgetCalendarPage].self, forKey: .months)
        shelf = version == 1 ? [] : try container.decode([WidgetShelfBook].self, forKey: .shelf)
    }

    public var imageFileNames: Set<String> {
        Set(days.flatMap { $0.items.map(\.imageFileName) })
            .union(months.flatMap { $0.dayCovers.values.map(\.imageFileName) })
            .union(months.compactMap { $0.cover?.imageFileName })
            .union(shelf.compactMap { $0.cover?.imageFileName })
    }

    /// True if the meaningful content (excluding `generatedAt`) is equal.
    public func hasSameContent(as other: WidgetMemoryManifest) -> Bool {
        version == other.version
            && access == other.access
            && isDemo == other.isDemo
            && days == other.days
            && months == other.months
            && shelf == other.shelf
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decoded(from data: Data) throws -> WidgetMemoryManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WidgetMemoryManifest.self, from: data)
    }
}
