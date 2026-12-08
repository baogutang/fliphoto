import Foundation

/// Capture month in the same Gregorian calendar as the album books.
public struct CleaningMonth: Hashable, Sendable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(_ date: Date, calendar: PhotoCalendar = .current) {
        let parts = calendar.ymd(date)
        self.init(year: parts.year, month: parts.month)
    }

    public init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let year = Int(parts[0]), year > 0,
              let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        self.init(year: year, month: month)
    }

    public var key: String { "\(year)-\(month)" }
}

public struct CleaningMonthRecord: Codable, Equatable, Sendable {
    public private(set) var count: Int
    public private(set) var bytes: Int64
    public private(set) var originalCount: Int

    public init(count: Int = 0, bytes: Int64 = 0, originalCount: Int = 0) {
        self.count = count
        self.bytes = bytes
        self.originalCount = originalCount
    }

    /// Capture the visible library size before the confirmed deletion. Keep the earlier baseline
    /// when photos disappear outside FliPhoto, and raise it when the month gains photos.
    public mutating func add(count deleted: Int, bytes: Int64, visibleBefore: Int) {
        guard deleted > 0 else { return }
        originalCount = max(originalCount, visibleBefore + count, count + deleted)
        count += deleted
        self.bytes += max(0, bytes)
    }

    public func baseline(remaining: Int) -> Int { max(originalCount, count + remaining) }

    /// Nil represents a month without any items. Zero represents a month with no recorded cleanup.
    public func heatLevel(remaining: Int) -> Int? {
        let total = baseline(remaining: remaining)
        guard total > 0 else { return nil }
        guard count > 0 else { return 0 }
        return min(4, Int(ceil(4 * Double(count) / Double(total))))
    }
}
