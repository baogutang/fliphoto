#if canImport(UIKit)
import FPCore
import FPMedia
import Foundation

/// The words of a scoped cleanup page (Android `scopeTitle`, `scopeName`, `scopeSubtitle`,
/// `kindTitle`): "清理一月 / 2026 年 1 月 · 共 312 项", "清理 2026 年", "清理《旅行》", and on the
/// kinds' pages "一月 · 相似照片".
public enum CleanupScopeText {
    private static var chinese: Bool { Bundle.module.preferredLocalizations.first?.hasPrefix("zh") ?? true }

    /// "2026 年 1 月", "January 2026".
    public static func monthYear(year: Int, month: Int) -> String {
        if chinese { return "\(year) 年 \(month) 月" }
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = 1
        let date = Calendar(identifier: .gregorian).date(from: parts) ?? Date()
        let locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")
        return date.formatted(Date.FormatStyle(locale: locale).year().month(.wide))
    }

    /// "2026 年".
    public static func year(_ year: Int) -> String { String(localized: "\(String(year)) 年", bundle: .module) }

    /// "《旅行》".
    public static func book(_ title: String) -> String { String(localized: "《\(title)》", bundle: .module) }

    /// The page title: "清理一月", "清理 2026 年", "清理《旅行》", "清理".
    public static func title(_ scope: CleanupScope, bookTitle: String?) -> String {
        if let month = scope.month {
            return String(localized: "清理\(CalendarText.monthName(month))", bundle: .module)
        }
        if scope.bookID == nil, let year = scope.year {
            return String(localized: "清理 \(String(year)) 年", bundle: .module)
        }
        if scope.bookID != nil {
            return String(localized: "清理《\(bookTitle ?? "")》", bundle: .module)
        }
        return String(localized: "清理", bundle: .module)
    }

    /// The scope's short name before a kind: "一月", "2026 年", "《旅行》".
    static func name(_ scope: CleanupScope, bookTitle: String?) -> String {
        if let month = scope.month { return CalendarText.monthName(month) }
        if scope.bookID == nil, let year = scope.year { return Self.year(year) }
        if scope.bookID != nil { return book(bookTitle ?? "") }
        return String(localized: "清理", bundle: .module)
    }

    /// A kind's page title: "相似照片", or within a scope "一月 · 相似照片".
    static func kindTitle(_ category: CleanupCategory, scope: CleanupScope, bookTitle: String?) -> String {
        let kind = CleanupCategoryScreen.title(for: category)
        if scope.isAll { return kind }
        return name(scope, bookTitle: bookTitle) + " · " + kind
    }

    /// "2026 年 1 月 · 共 312 项", "2026 年 · 共 1,204 项", "《旅行》 · 2026 年 1 月 · 共 40 项", or
    /// for a whole book (its name is the title) "共 86 项". No count while counting.
    static func subtitle(_ scope: CleanupScope, bookTitle: String?, total: Int?) -> String {
        let place: String? = {
            var time: String?
            if let year = scope.year, let month = scope.month {
                time = monthYear(year: year, month: month)
            } else if let year = scope.year, scope.bookID == nil {
                time = Self.year(year)
            }
            guard let time else { return nil }
            if scope.bookID != nil { return book(bookTitle ?? "") + " · " + time }
            return time
        }()
        guard let total else { return place ?? "" }
        let count = String(localized: "共 \(total) 项", bundle: .module)
        guard let place else { return count }
        return place + " · " + count
    }

    /// "逐张翻看本月", "逐张翻看全年", "逐张翻看这本书".
    static func oneByOne(_ scope: CleanupScope) -> String {
        if scope.month != nil { return String(localized: "逐张翻看本月", bundle: .module) }
        if scope.bookID == nil { return String(localized: "逐张翻看全年", bundle: .module) }
        return String(localized: "逐张翻看这本书", bundle: .module)
    }
}
#endif
