import FPCore
import Foundation

/// The photos a cleanup page works on (Android `CleanupScope`): the whole library ([all]), one year
/// or one month of it, or a book's own photos (all of them, or one month). A year book holds every
/// photo of its year, so its pages use the calendar scopes ([forBook]); only the other books are
/// book scopes.
public struct CleanupScope: Hashable, Sendable {
    public var bookID: String?
    public var year: Int?
    public var month: Int?

    public init(bookID: String? = nil, year: Int? = nil, month: Int? = nil) {
        self.bookID = bookID
        self.year = year
        self.month = month
    }

    public static let all = CleanupScope()

    /// Where the decisions made one by one on the whole library and on year books are kept.
    public static let libraryProgressKey = "all"

    public var isAll: Bool { bookID == nil && year == nil && month == nil }

    /// One month (of the library or of a book).
    public var isMonth: Bool { year != nil && month != nil }

    /// Where the one-by-one decisions of this scope are kept ([SeenLedger]).
    public var progressKey: String { bookID ?? Self.libraryProgressKey }

    /// The scope of a book's "清理" pill: [month] of [monthYear] ("清理一月"), or the whole book (nil
    /// month, the cover). Year books map to the calendar; the other books keep their own photos.
    public static func forBook(id: String, kind: BookKind, bookYear: Int?, monthYear: Int?, month: Int?) -> CleanupScope {
        if kind == .year, let bookYear {
            if let month { return CleanupScope(year: monthYear ?? bookYear, month: month) }
            return CleanupScope(year: bookYear)
        }
        if let month, let monthYear { return CleanupScope(bookID: id, year: monthYear, month: month) }
        return CleanupScope(bookID: id)
    }

    /// The calendar days of the year or month, start included, end not; nil without a year.
    public func dateRange(calendar: PhotoCalendar = .current) -> Range<Date>? {
        guard let year else { return nil }
        let startMonth = month ?? 1
        let endYear = month == nil || month == 12 ? year + 1 : year
        let endMonth = month.map { $0 == 12 ? 1 : $0 + 1 } ?? 1
        guard let start = calendar.date(year: year, month: startMonth, day: 1, hour: 0),
              let end = calendar.date(year: endYear, month: endMonth, day: 1, hour: 0), start < end else { return nil }
        return start..<end
    }

    /// The items of this scope, in their order. [members] are the ids of the scope's book (nil for
    /// the library scopes; a book scope without them has nothing).
    public func filter(_ items: [Photo], members: Set<String>?, calendar: PhotoCalendar = .current) -> [Photo] {
        if isAll { return items }
        if bookID != nil && members == nil { return [] }
        let range = dateRange(calendar: calendar)
        if year != nil && range == nil { return [] }
        return items.filter { photo in
            if let members, !members.contains(photo.id) { return false }
            if let range, !range.contains(photo.date) { return false }
            return true
        }
    }
}

/// How far the one-by-one look at a scope has got. [open]: neither looked at nor picked yet.
public struct ScopeProgress: Hashable, Sendable {
    public var total: Int
    public var seen: Int
    public var open: Int

    public init(total: Int, seen: Int, open: Int) {
        self.total = total
        self.seen = seen
        self.open = open
    }
}

extension CleanupRules {

    // MARK: Scopes

    /// One group cut down to the photos in scope: the members left, in order, and the one to keep
    /// (the old best if it is still there, else the best left by [score], else the first). Nil when
    /// fewer than two are left: that is no group any more.
    public static func scopedGroup(ids: [String], bestID: String, inScope: (String) -> Bool,
                                   score: (String) -> Float?) -> (ids: [String], bestID: String)? {
        let left = ids.filter(inScope)
        guard left.count >= 2, let first = left.first else { return nil }
        if left.contains(bestID) { return (left, bestID) }
        return (left, pickBest(left, score: score) ?? first)
    }

    /// Groups (similar photos or bursts) cut down to the photos [inScope] ([scopedGroup]).
    public static func restrictGroups(_ groups: [PhotoGroup], inScope: (String) -> Bool) -> [PhotoGroup] {
        groups.compactMap { group in
            let ids = group.photos.map(\.id)
            guard let cut = scopedGroup(ids: ids, bestID: group.bestID, inScope: inScope,
                                        score: { group.sharpness[$0] }) else { return nil }
            if cut.ids.count == ids.count { return group }
            let keep = Set(cut.ids)
            let photos = group.photos.filter { keep.contains($0.id) }
            let sharpness = group.sharpness.filter { keep.contains($0.key) }
            let sharpest = group.bestIsSharpest && photos.allSatisfy { sharpness[$0.id] != nil }
            return PhotoGroup(photos: photos, bestID: cut.bestID, sharpness: sharpness, bestIsSharpest: sharpest)
        }
    }

    /// The screenshot page's quick pick: within one month every screenshot of the month, elsewhere
    /// the ones older than 30 days ([oldScreenshots]). Favourites never.
    public static func screenshotQuickPicks(_ items: [Photo], scope: CleanupScope, now: Date) -> [Photo] {
        guard scope.isMonth else { return oldScreenshots(items, now: now) }
        return items.filter { !$0.isFavorite }
    }

    /// How far the one-by-one look at [items] has got: [seen] decided there, [pending] picked anywhere.
    public static func scopeProgress(_ items: [Photo], seen: Set<String>, pending: Set<String>) -> ScopeProgress {
        var looked = 0
        var open = 0
        for photo in items {
            if seen.contains(photo.id) { looked += 1 } else if !pending.contains(photo.id) { open += 1 }
        }
        return ScopeProgress(total: items.count, seen: looked, open: open)
    }

    /// Where the one-by-one wheel starts: the newest photo neither looked at nor picked yet.
    public static func firstUnseen(_ items: [Photo], seen: Set<String>, pending: Set<String>) -> Photo? {
        var best: Photo?
        for photo in items where !seen.contains(photo.id) && !pending.contains(photo.id) {
            guard let current = best else {
                best = photo
                continue
            }
            if photo.date > current.date || (photo.date == current.date && photo.id > current.id) { best = photo }
        }
        return best
    }

    /// The "已移到最近删除" count of [scope] from the monthly record; nil where it cannot tell (books,
    /// the whole library).
    public static func trashedIn(_ scope: CleanupScope, history: [String: CleaningMonthRecord]) -> Int? {
        guard scope.bookID == nil, let year = scope.year else { return nil }
        var total = 0
        for (key, record) in history {
            guard let month = CleaningMonth(key: key), month.year == year else { continue }
            if let wanted = scope.month, wanted != month.month { continue }
            total += record.count
        }
        return total
    }
}

/// The photos decided (留着 or 待删) on the one-by-one wheel, per book and month: "key|2026-1" →
/// ids (Android `SeenLedger`). The library and the year books share
/// ``CleanupScope/libraryProgressKey``; any other book has its own.
public struct SeenLedger: Hashable, Sendable, Codable {
    public private(set) var entries: [String: Set<String>]

    public init(entries: [String: Set<String>] = [:]) {
        self.entries = entries.filter { !$0.value.isEmpty }
    }

    public static func slot(_ key: String, month: CleaningMonth) -> String { "\(key)|\(month.key)" }

    public func recording(_ key: String, month: CleaningMonth, id: String) -> SeenLedger {
        let slot = Self.slot(key, month: month)
        var current = entries[slot] ?? []
        guard current.insert(id).inserted else { return self }
        var next = entries
        next[slot] = current
        return SeenLedger(entries: next)
    }

    public func forgetting(_ key: String, month: CleaningMonth, id: String) -> SeenLedger {
        let slot = Self.slot(key, month: month)
        guard var current = entries[slot], current.remove(id) != nil else { return self }
        var next = entries
        next[slot] = current.isEmpty ? nil : current
        return SeenLedger(entries: next)
    }

    /// Everything decided under [key], all months.
    public func seen(_ key: String) -> Set<String> {
        let prefix = "\(key)|"
        var out: Set<String> = []
        for (slot, ids) in entries where slot.hasPrefix(prefix) { out.formUnion(ids) }
        return out
    }

    /// Drops photos that are gone; the same ledger when nothing went.
    public func retaining(_ ids: Set<String>) -> SeenLedger {
        var changed = false
        var next: [String: Set<String>] = [:]
        for (slot, value) in entries {
            let kept = value.intersection(ids)
            if kept.count != value.count { changed = true }
            if !kept.isEmpty { next[slot] = kept }
        }
        return changed ? SeenLedger(entries: next) : self
    }
}
