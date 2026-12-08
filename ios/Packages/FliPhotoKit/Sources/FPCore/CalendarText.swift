import Foundation

/// Calendar arithmetic used to sort photos into years, months and days.
///
/// Always Gregorian (books are calendar years) in the device's time zone, like Android's
/// `Calendar.getInstance()`. Tests pass a fixed time zone.
public struct PhotoCalendar: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "en_US_POSIX")
        self.calendar = c
    }

    public static var current: PhotoCalendar { PhotoCalendar() }

    public func year(_ date: Date) -> Int { calendar.component(.year, from: date) }
    public func month(_ date: Date) -> Int { calendar.component(.month, from: date) }
    public func day(_ date: Date) -> Int { calendar.component(.day, from: date) }

    public func ymd(_ date: Date) -> (year: Int, month: Int, day: Int) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// Number of days in [month] of [year].
    public func daysInMonth(year: Int, month: Int) -> Int {
        guard let first = date(year: year, month: month, day: 1),
              let range = calendar.range(of: .day, in: .month, for: first) else { return 30 }
        return range.count
    }

    /// Weekday of the 1st of the month, Monday-based (0 = Monday ... 6 = Sunday).
    public func firstWeekdayMondayBased(year: Int, month: Int) -> Int {
        guard let first = date(year: year, month: month, day: 1) else { return 0 }
        let sunday1 = calendar.component(.weekday, from: first) // 1 = Sunday ... 7 = Saturday
        return (sunday1 + 5) % 7
    }

    /// Noon of the given day (noon keeps DST shifts from moving it to another day).
    public func date(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
    }
}

/// Chinese calendar words, through the String Catalog.
public enum CalendarText {
    /// "一月" ... "十二月" for 1...12.
    public static func monthName(_ month: Int) -> String {
        switch month {
        case 1: String(localized: "一月", bundle: .module)
        case 2: String(localized: "二月", bundle: .module)
        case 3: String(localized: "三月", bundle: .module)
        case 4: String(localized: "四月", bundle: .module)
        case 5: String(localized: "五月", bundle: .module)
        case 6: String(localized: "六月", bundle: .module)
        case 7: String(localized: "七月", bundle: .module)
        case 8: String(localized: "八月", bundle: .module)
        case 9: String(localized: "九月", bundle: .module)
        case 10: String(localized: "十月", bundle: .module)
        case 11: String(localized: "十一月", bundle: .module)
        case 12: String(localized: "十二月", bundle: .module)
        default: String(localized: "\(month)月", bundle: .module)
        }
    }

    /// Weekday column titles, Monday first: "一" ... "日".
    public static var weekdayNamesMondayFirst: [String] {
        [
            String(localized: "weekday.mon", defaultValue: "一", bundle: .module),
            String(localized: "weekday.tue", defaultValue: "二", bundle: .module),
            String(localized: "weekday.wed", defaultValue: "三", bundle: .module),
            String(localized: "weekday.thu", defaultValue: "四", bundle: .module),
            String(localized: "weekday.fri", defaultValue: "五", bundle: .module),
            String(localized: "weekday.sat", defaultValue: "六", bundle: .module),
            String(localized: "weekday.sun", defaultValue: "日", bundle: .module),
        ]
    }

    /// "8月22日"
    public static func monthDay(month: Int, day: Int) -> String {
        String(localized: "\(month)月\(day)日", bundle: .module)
    }
}

/// Numbers and sizes as the UI prints them. Pure, locale-independent (the design fixes these formats).
public enum StageFormat {
    /// "8.22" (month.day, no padding) — the photo wheel's date label.
    public static func monthDot(month: Int, day: Int) -> String { "\(month).\(day)" }

    /// "2026.08.22"
    public static func dateShort(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d.%02d.%02d", year, month, day)
    }

    /// "08" — the month numeral on the calendar page.
    public static func twoDigit(_ n: Int) -> String { String(format: "%02d", n) }

    /// "0:17", "12:05", "1:02:03" for a video length.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "1.8 MB" in binary units, matching the existing photo detail and Android.
    public static func bytes(_ bytes: Int64) -> String { Self.bytes(bytes, decimal: false) }

    /// Decimal units match the storage thresholds in cleanup.
    public static func bytes(_ bytes: Int64, decimal: Bool) -> String {
        if bytes <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(bytes)
        var i = 0
        let base: Double = decimal ? 1000 : 1024
        while v >= base, i < units.count - 1 {
            v /= base
            i += 1
        }
        return i == 0 ? "\(bytes) B" : String(format: "%.1f %@", v, units[i])
    }
}
