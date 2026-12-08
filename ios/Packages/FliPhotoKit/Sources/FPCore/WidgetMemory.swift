import Foundation

/// Shared constants for the "On This Day / 那年今日" widget snapshot and timeline.
public enum WidgetMemoryConfig {
    public static let appGroupID = "group.app.fliphoto"
    public static let directoryName = "MemoriesWidget"
    public static let manifestFileName = "manifest.json"
    public static let imagesDirectoryName = "images"
    public static let scheduleDays = 14
    public static let maxPhotosPerDay = 4
    public static let maxLongEdgePixels = 1000
    public static let maxJPEGBytes = 300 * 1024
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
    /// No exact-day photo existed; fell back to past years' photos from the same month.
    case monthFallback
    /// No eligible photos exist for this day or month in past years.
    case empty
}

/// One selected photo for a widget slot, always from a distinct past year.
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
    /// One photo per distinct past year, stably rotated for ``targetDate``.
    public let items: [MemoryCandidate]

    public init(targetDate: MemoryCalendarDate, kind: MemorySelectionKind, items: [MemoryCandidate]) {
        self.targetDate = targetDate
        self.kind = kind
        self.items = items
    }
}

/// Pure, deterministic photo selection for the "On This Day / 那年今日" widget.
///
/// Rules:
///  1. Excludes videos (`isVideo`) and screenshots (`isScreenshot`).
///  2. Prefers photos from past years (`photoYear < targetYear`) on the exact same month & day.
///     When multiple years match, picks one photo per distinct year and rotates year order stably
///     for the target date so results stay fixed throughout the day.
///  3. If no exact-day photo exists, falls back to past years' photos from the same month
///     (`kind == .monthFallback`), still picking one per distinct year with stable daily rotation.
///  4. If neither exists, returns `.empty`.
public enum MemoryWidgetSelector {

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
        guard limit > 0, !photos.isEmpty else {
            return MemoryDaySelection(targetDate: targetDay, kind: .empty, items: [])
        }

        var exactByYear: [Int: [(Photo, MemoryCalendarDate)]] = [:]
        var monthByYear: [Int: [(Photo, MemoryCalendarDate)]] = [:]

        for photo in photos {
            guard !photo.isVideo, !photo.isScreenshot else { continue }
            let d = MemoryCalendarDate(date: photo.date, calendar: calendar)
            guard d.year < targetDay.year, d.month == targetDay.month else { continue }
            monthByYear[d.year, default: []].append((photo, d))
            if d.day == targetDay.day {
                exactByYear[d.year, default: []].append((photo, d))
            }
        }

        let kind: MemorySelectionKind
        let groups: [Int: [(Photo, MemoryCalendarDate)]]
        if !exactByYear.isEmpty {
            kind = .onThisDay
            groups = exactByYear
        } else if !monthByYear.isEmpty {
            kind = .monthFallback
            groups = monthByYear
        } else {
            return MemoryDaySelection(targetDate: targetDay, kind: .empty, items: [])
        }

        let rotatedYears = orderedYears(Array(groups.keys), for: targetDay, kind: kind)

        var chosen: [MemoryCandidate] = []
        chosen.reserveCapacity(min(limit, rotatedYears.count))

        for year in rotatedYears.prefix(limit) {
            guard let raw = groups[year], !raw.isEmpty else { continue }
            let sorted = raw.sorted { lhs, rhs in
                if lhs.0.date != rhs.0.date { return lhs.0.date < rhs.0.date }
                return lhs.0.id < rhs.0.id
            }
            let pickIndex = stablePickIndex(epochDay: targetDay.epochDay, salt: year, count: sorted.count)
            let picked = sorted[pickIndex]
            chosen.append(MemoryCandidate(
                photo: picked.0,
                takenDate: picked.1,
                yearsAgo: max(1, targetDay.year - year)
            ))
        }

        return MemoryDaySelection(targetDate: targetDay, kind: kind, items: chosen)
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
        // Pre-filter eligible photos once so 14-day scheduling stays linear on large libraries.
        let eligible = photos.filter { !$0.isVideo && !$0.isScreenshot }
        return (0..<days).compactMap { offset -> MemoryDaySelection? in
            guard let day = startDay.addingDays(offset, calendar: calendar) else { return nil }
            return select(photos: eligible, on: day, calendar: calendar, limit: limit)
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
    public static let currentVersion = 1

    public let version: Int
    public let generatedAt: Date
    public let access: WidgetLibraryAccessState
    public let isDemo: Bool
    public let days: [WidgetMemoryDay]

    public init(
        version: Int = Self.currentVersion,
        generatedAt: Date,
        access: WidgetLibraryAccessState,
        isDemo: Bool = false,
        days: [WidgetMemoryDay]
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.access = access
        self.isDemo = isDemo
        self.days = days
    }

    /// True if the meaningful content (excluding `generatedAt`) is equal.
    public func hasSameContent(as other: WidgetMemoryManifest) -> Bool {
        version == other.version
            && access == other.access
            && isDemo == other.isDemo
            && days == other.days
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

// MARK: - Deep Link URLs

/// Generates and parses `fliphoto://` URLs used when tapping a widget card.
///
/// Format:
///  - `fliphoto://` → home
///  - `fliphoto://day?date=YYYY-MM-DD&asset=<localIdentifier>` → open that day's photo wheel (or that year's book if the asset is gone)
public enum WidgetDeepLink {
    public static let scheme = "fliphoto"

    public enum Destination: Hashable, Sendable {
        case home
        case day(date: MemoryCalendarDate, assetID: String?)
    }

    public static func url(for destination: Destination) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        switch destination {
        case .home:
            return URL(string: "\(scheme)://")!
        case .day(let date, let assetID):
            components.host = "day"
            var query: [URLQueryItem] = [URLQueryItem(name: "date", value: date.isoString)]
            if let assetID, !assetID.isEmpty {
                query.append(URLQueryItem(name: "asset", value: assetID))
            }
            components.queryItems = query
            return components.url ?? URL(string: "\(scheme)://")!
        }
    }

    public static func parse(_ url: URL) -> Destination? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = components.host?.lowercased() ?? ""
        switch host {
        case "", "home":
            return .home
        case "day":
            let items = components.queryItems ?? []
            guard let dateString = items.first(where: { $0.name == "date" })?.value,
                  let date = MemoryCalendarDate(isoString: dateString)
            else { return nil }
            let rawAsset = items.first(where: { $0.name == "asset" })?.value
            let asset = (rawAsset?.isEmpty == false) ? rawAsset : nil
            return .day(date: date, assetID: asset)
        default:
            return nil
        }
    }
}
