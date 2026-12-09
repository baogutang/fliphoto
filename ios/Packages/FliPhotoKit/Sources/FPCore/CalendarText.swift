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
    /// Strings bundle for an explicit [locale] (tests, previews); nil means the app's current language.
    private static func bundle(for locale: Locale) -> Bundle {
        let best = Bundle.preferredLocalizations(from: Bundle.module.localizations,
                                                 forPreferences: [locale.identifier]).first
        guard let best, let path = Bundle.module.path(forResource: best, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .module }
        return bundle
    }

    /// "一月" ... "十二月" for 1...12. Pass [locale] to force a language; default follows the app.
    public static func monthName(_ month: Int, locale: Locale? = nil) -> String {
        if let locale, (1...12).contains(month) {
            let zh = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
            return bundle(for: locale).localizedString(forKey: zh[month - 1], value: zh[month - 1], table: nil)
        }
        return switch month {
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

    /// Short month labels for compact indexes ("一月"..."十二月" in Chinese, "Jan"..."Dec" in English).
    public static func shortMonthName(_ month: Int) -> String {
        shortMonthName(month, locale: nil)
    }

    /// Short month labels in an explicit [locale] when given.
    public static func shortMonthName(_ month: Int, locale: Locale?) -> String {
        if let locale, (1...12).contains(month) {
            let zh = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
            return bundle(for: locale).localizedString(forKey: "month.short.\(month)", value: zh[month - 1], table: nil)
        }
        switch month {
        case 1: return String(localized: "month.short.1", defaultValue: "一月", bundle: .module)
        case 2: return String(localized: "month.short.2", defaultValue: "二月", bundle: .module)
        case 3: return String(localized: "month.short.3", defaultValue: "三月", bundle: .module)
        case 4: return String(localized: "month.short.4", defaultValue: "四月", bundle: .module)
        case 5: return String(localized: "month.short.5", defaultValue: "五月", bundle: .module)
        case 6: return String(localized: "month.short.6", defaultValue: "六月", bundle: .module)
        case 7: return String(localized: "month.short.7", defaultValue: "七月", bundle: .module)
        case 8: return String(localized: "month.short.8", defaultValue: "八月", bundle: .module)
        case 9: return String(localized: "month.short.9", defaultValue: "九月", bundle: .module)
        case 10: return String(localized: "month.short.10", defaultValue: "十月", bundle: .module)
        case 11: return String(localized: "month.short.11", defaultValue: "十一月", bundle: .module)
        case 12: return String(localized: "month.short.12", defaultValue: "十二月", bundle: .module)
        default: return monthName(month, locale: locale)
        }
    }

    /// Weekday column titles, Monday first: "一" ... "日" ("Mon" ... "Sun" in English).
    public static var weekdayNamesMondayFirst: [String] { weekdayNamesMondayFirst(locale: nil) }

    /// Same as `weekdayNamesMondayFirst`, in an explicit [locale] when given.
    public static func weekdayNamesMondayFirst(locale: Locale?) -> [String] {
        if let locale {
            let b = bundle(for: locale)
            let items = [("mon", "一"), ("tue", "二"), ("wed", "三"), ("thu", "四"), ("fri", "五"), ("sat", "六"), ("sun", "日")]
            return items.map { b.localizedString(forKey: "weekday.\($0.0)", value: $0.1, table: nil) }
        }
        return [
            String(localized: "weekday.mon", defaultValue: "一", bundle: .module),
            String(localized: "weekday.tue", defaultValue: "二", bundle: .module),
            String(localized: "weekday.wed", defaultValue: "三", bundle: .module),
            String(localized: "weekday.thu", defaultValue: "四", bundle: .module),
            String(localized: "weekday.fri", defaultValue: "五", bundle: .module),
            String(localized: "weekday.sat", defaultValue: "六", bundle: .module),
            String(localized: "weekday.sun", defaultValue: "日", bundle: .module),
        ]
    }

    /// "8月22日" in Chinese, "Aug 22" in English.
    public static func monthDay(month: Int, day: Int) -> String {
        let short = shortMonthName(month)
        return String(localized: "date.monthDay",
                      defaultValue: "\(month)月\(day)日 \(short)",
                      bundle: .module)
    }

    /// Compact localized full date for memory captions: "2021.12.8" in Chinese, "Dec 8, 2021" in English.
    public static func memoryDate(year: Int, month: Int, day: Int, locale: Locale? = nil) -> String {
        let yearText = String(year)
        let short = shortMonthName(month, locale: locale)
        if let locale {
            let format = bundle(for: locale).localizedString(
                forKey: "date.memoryFull",
                value: "%1$@.%2$lld.%3$lld",
                table: nil
            )
            return String(format: format, locale: locale, yearText as NSString, Int64(month), Int64(day), short as NSString)
        }
        return String(localized: "date.memoryFull",
                      defaultValue: "\(yearText).\(month).\(day) \(short)",
                      bundle: .module)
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
