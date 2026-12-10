import CoreGraphics
import FPCore
import Foundation

/// Where a pending item was picked. The review page shows its sections in this order.
public enum CleanupSource: String, CaseIterable, Sendable, Hashable {
    case similar, bursts, screenshots, longVideos, largeFiles, oneByOne

    public init(_ category: CleanupCategory) {
        switch category {
        case .all: self = .oneByOne
        case .similar: self = .similar
        case .screenshots: self = .screenshots
        case .longVideos: self = .longVideos
        case .largeFiles: self = .largeFiles
        case .bursts: self = .bursts
        }
    }
}

/// Why a photo of a group is suggested to stay. The first that applies wins.
public enum KeepReason: Sendable, Hashable {
    case favorite, cover, best
    /// The keeper chosen without sharpness data (a burst not analysed yet): no claim to be sharpest.
    case suggested
}

/// What a group page suggests for one group: [keep] stays, [delete] may go. Nothing is marked by it.
public struct GroupSuggestion: Sendable, Hashable {
    public var keep: [String: KeepReason]
    public var delete: [String]

    public init(keep: [String: KeepReason], delete: [String]) {
        self.keep = keep
        self.delete = delete
    }
}

/// Near-identical shots shown together on a group page: in capture order, [bestID] the best shot,
/// [sharpness] its score per photo where known. [bestIsSharpest]: the best was picked with every
/// photo's sharpness at hand (otherwise the page does not call it the sharpest).
public struct PhotoGroup: Sendable, Hashable, Identifiable {
    public var photos: [Photo]
    public var bestID: String
    public var sharpness: [String: Float]
    public var bestIsSharpest: Bool

    public init(photos: [Photo], bestID: String, sharpness: [String: Float] = [:], bestIsSharpest: Bool = true) {
        self.photos = photos
        self.bestID = bestID
        self.sharpness = sharpness
        self.bestIsSharpest = bestIsSharpest
    }

    public var id: String { bestID }
}

/// One group with what the page suggests keeping.
public struct SuggestedGroup: Sendable, Hashable, Identifiable {
    public var group: PhotoGroup
    public var suggestion: GroupSuggestion

    public init(group: PhotoGroup, suggestion: GroupSuggestion) {
        self.group = group
        self.suggestion = suggestion
    }

    public var id: String { group.id }
    public var photos: [Photo] { group.photos }
}

/// The groups of a group page with the suggestion for each. [suggested] is everything suggested
/// for deletion, in page order.
public struct GroupedCleanup: Sendable, Hashable {
    public var groups: [SuggestedGroup]
    public var photoCount: Int
    public var suggested: [Photo]

    public init(groups: [SuggestedGroup], photoCount: Int, suggested: [Photo]) {
        self.groups = groups
        self.photoCount = photoCount
        self.suggested = suggested
    }

    public static let empty = GroupedCleanup(groups: [], photoCount: 0, suggested: [])
}

/// One section of a grid page; [month] is nil for the single size-ordered section.
public struct GridSection: Sendable, Hashable {
    public var month: CleaningMonth?
    public var photos: [Photo]

    public init(month: CleaningMonth?, photos: [Photo]) {
        self.month = month
        self.photos = photos
    }
}

/// Count and size of a set of pending items. [unknown] items have no known size yet (counted as 0).
public struct BasketTotals: Sendable, Hashable {
    public var count: Int
    public var bytes: Int64
    public var unknown: Int

    public init(count: Int, bytes: Int64, unknown: Int = 0) {
        self.count = count
        self.bytes = bytes
        self.unknown = unknown
    }
}

/// The picks "select suggested" made on one page, minus every photo the user has touched by hand
/// since (picked, unpicked or switched in the comparison or the preview): undoing the button takes
/// back exactly these and leaves the user's own choices alone.
public struct SuggestionBatch: Sendable, Hashable {
    public private(set) var ids: Set<String>

    public init(ids: Set<String> = []) { self.ids = ids }

    /// Photos the button picks now: suggested ones not picked yet. They join the batch.
    public func adopt(_ suggested: [String], pending: Set<String>) -> (batch: SuggestionBatch, picks: [String]) {
        var seen: Set<String> = []
        let picks = suggested.filter { !pending.contains($0) && seen.insert($0).inserted }
        return (SuggestionBatch(ids: ids.union(picks)), picks)
    }

    /// The user decided [id] by hand: it is theirs from now on.
    public func touched(_ id: String) -> SuggestionBatch {
        guard ids.contains(id) else { return self }
        var next = ids
        next.remove(id)
        return SuggestionBatch(ids: next)
    }

    /// What undoing takes out of the picks: the batch photos still picked.
    public func undo(pending: Set<String>) -> Set<String> { ids.intersection(pending) }

    /// Something the button picked is still picked, so it can be undone.
    public func undoable(pending: Set<String>) -> Bool { !ids.isDisjoint(with: pending) }
}

/// The cleanup rules shared by the group, grid and review pages and the photo wheel (Android
/// `KeepSuggestion.kt`, `CleanupRules.kt`, `Basket.kt`), as plain functions.
public enum CleanupRules {

    // MARK: Keep suggestion

    /// The keep rule of the group pages (similar photos and bursts):
    ///  1. every favourite of the group stays;
    ///  2. every photo used as a day cover or a book cover stays;
    ///  3. when neither applies, the group's best shot stays ([bestID], else its first photo);
    ///  4. so at least one photo always stays; everything else is suggested for deletion.
    public static func suggestGroup(ids: [String], bestID: String?, favorites: Set<String>,
                                    covers: Set<String>, bestReason: KeepReason = .best) -> GroupSuggestion {
        guard let first = ids.first else { return GroupSuggestion(keep: [:], delete: []) }
        var keep: [String: KeepReason] = [:]
        for id in ids {
            if favorites.contains(id) {
                keep[id] = .favorite
            } else if covers.contains(id) {
                keep[id] = .cover
            }
        }
        if keep.isEmpty {
            if let bestID, ids.contains(bestID) {
                keep[bestID] = bestReason
            } else {
                keep[first] = .suggested
            }
        }
        return GroupSuggestion(keep: keep, delete: ids.filter { keep[$0] == nil })
    }

    /// The best shot of [ids] by [score] (higher is better): the earliest of equals, the first
    /// when none has a score.
    public static func pickBest(_ ids: [String], score: (String) -> Float?) -> String? {
        var best: String?
        var bestScore = -Float.infinity
        for id in ids {
            guard let value = score(id) else { continue }
            if best == nil || value > bestScore {
                best = id
                bestScore = value
            }
        }
        return best ?? ids.first
    }

    /// Score of a shot as the similar index ranks a group: sharpness plus up to 18 for
    /// resolution (24 MP and up).
    public static func shotScore(sharpness: Float, megapixels: Double) -> Float {
        let clamped: Double = min(max(megapixels, 0), 24)
        let resolution: Float = Float(clamped / 24) * 18
        return sharpness + resolution
    }

    /// Similar groups as photo groups: photos in capture order, newest group first. Groups that
    /// lost photos below two are left out.
    public static func similarPhotoGroups(_ items: [Photo], groups: [SimilarGroup]) -> [PhotoGroup] {
        var byID: [String: Photo] = [:]
        byID.reserveCapacity(items.count)
        for photo in items { byID[photo.id] = photo }
        let made: [PhotoGroup] = groups.compactMap { group in
            let photos = captureOrder(group.ids.compactMap { byID[$0] })
            guard photos.count >= 2, let first = photos.first else { return nil }
            let best = photos.contains { $0.id == group.bestID } ? group.bestID : first.id
            return PhotoGroup(photos: photos, bestID: best, sharpness: group.sharpnessByID)
        }
        return newestGroupFirst(made)
    }

    /// Bursts (shots sharing a burst id) as photo groups, newest first. Each keeps its best shot by
    /// [shotScore]: [sharpness] where the similar index measured it, else resolution alone (and
    /// then the keeper is not called the sharpest).
    public static func burstPhotoGroups(_ items: [Photo], sharpness: [String: Float]) -> [PhotoGroup] {
        var members: [String: [Photo]] = [:]
        var order: [String] = []
        for photo in items where !photo.isVideo {
            guard let burst = photo.burstID else { continue }
            if members[burst] == nil { order.append(burst) }
            members[burst, default: []].append(photo)
        }
        let made: [PhotoGroup] = order.compactMap { burst in
            let photos = captureOrder(members[burst] ?? [])
            guard photos.count >= 2, let first = photos.first else { return nil }
            var megapixels: [String: Double] = [:]
            for photo in photos { megapixels[photo.id] = photo.megapixels }
            let best = pickBest(photos.map(\.id)) { id in
                shotScore(sharpness: sharpness[id] ?? 0, megapixels: megapixels[id] ?? 0)
            } ?? first.id
            var known: [String: Float] = [:]
            for photo in photos { if let value = sharpness[photo.id] { known[photo.id] = value } }
            return PhotoGroup(photos: photos, bestID: best, sharpness: known, bestIsSharpest: known.count == photos.count)
        }
        return newestGroupFirst(made)
    }

    /// The suggestion for every group ([suggestGroup]).
    public static func suggestGroups(_ groups: [PhotoGroup], favorites: Set<String>, covers: Set<String>) -> GroupedCleanup {
        var out: [SuggestedGroup] = []
        out.reserveCapacity(groups.count)
        var suggested: [Photo] = []
        var count = 0
        for group in groups {
            let suggestion = suggestGroup(ids: group.photos.map(\.id), bestID: group.bestID,
                                          favorites: favorites, covers: covers,
                                          bestReason: group.bestIsSharpest ? .best : .suggested)
            out.append(SuggestedGroup(group: group, suggestion: suggestion))
            count += group.photos.count
            let delete = Set(suggestion.delete)
            suggested.append(contentsOf: group.photos.filter { delete.contains($0.id) })
        }
        return GroupedCleanup(groups: out, photoCount: count, suggested: suggested)
    }

    /// What "select suggested" picks in one group right now: its photos suggested for deletion that
    /// are not picked yet, minus any that is a favourite or a cover at this moment (the suggestion
    /// may have been worked out before that changed), and never all that is left: when the picks
    /// would leave the group with nothing kept, the one [preference] rates highest (else the first)
    /// is spared.
    public static func pickSuggested(groupIDs: [String], suggestedDelete: [String], pending: Set<String>,
                                     favorites: Set<String>, covers: Set<String>,
                                     preference: (String) -> Float? = { _ in nil }) -> [String] {
        var picks = suggestedDelete.filter { !pending.contains($0) && !favorites.contains($0) && !covers.contains($0) }
        guard let first = picks.first else { return picks }
        let chosen = Set(picks)
        if groupIDs.allSatisfy({ pending.contains($0) || chosen.contains($0) }) {
            var spare = first
            var best = preference(first) ?? -Float.infinity
            for id in picks {
                guard let value = preference(id) else { continue }
                if value > best {
                    spare = id
                    best = value
                }
            }
            picks.removeAll { $0 == spare }
        }
        return picks
    }

    /// Everything "select suggested" would pick on a group page now (``pickSuggested`` per
    /// group), in page order.
    public static func suggestedPicks(_ grouped: GroupedCleanup, pending: Set<String>, favorites: Set<String>,
                                      covers: Set<String>) -> [Photo] {
        var out: [Photo] = []
        for group in grouped.groups {
            let sharpness = group.group.sharpness
            let ids = Set(pickSuggested(groupIDs: group.photos.map(\.id), suggestedDelete: group.suggestion.delete,
                                        pending: pending, favorites: favorites, covers: covers,
                                        preference: { sharpness[$0] }))
            if !ids.isEmpty { out.append(contentsOf: group.photos.filter { ids.contains($0.id) }) }
        }
        return out
    }

    // MARK: Screenshots, sections and columns

    public static let oldScreenshotDays = 30

    /// The "older than 30 days" sweep of the screenshot page: strictly older than [days] days,
    /// never undated photos or favourites.
    public static func oldScreenshots(_ items: [Photo], now: Date, days: Int = oldScreenshotDays) -> [Photo] {
        let seconds: TimeInterval = Double(days) * 86_400
        let cutoff = now.addingTimeInterval(-seconds)
        return items.filter { photo in
            photo.date.timeIntervalSince1970 > 0 && photo.date < cutoff && !photo.isFavorite
        }
    }

    /// Sections of a grid page: screenshots by month (newest first), long videos and large files
    /// as one section, largest first (unknown sizes last), newer first among equals.
    public static func gridSections(_ category: CleanupCategory, items: [Photo], sizes: [String: Int64],
                                    calendar: PhotoCalendar = .current) -> [GridSection] {
        if category == .screenshots {
            let sorted = items.enumerated().sorted { a, b in
                if a.element.date != b.element.date { return a.element.date > b.element.date }
                return a.offset < b.offset
            }.map(\.element)
            var sections: [GridSection] = []
            for photo in sorted {
                let month = CleaningMonth(photo.date, calendar: calendar)
                if let last = sections.indices.last, sections[last].month == month {
                    sections[last].photos.append(photo)
                } else {
                    sections.append(GridSection(month: month, photos: [photo]))
                }
            }
            return sections
        }
        let sorted = items.enumerated().sorted { a, b in
            let left: Int64 = sizes[a.element.id] ?? -1
            let right: Int64 = sizes[b.element.id] ?? -1
            if left != right { return left > right }
            if a.element.date != b.element.date { return a.element.date > b.element.date }
            return a.offset < b.offset
        }.map(\.element)
        return sorted.isEmpty ? [] : [GridSection(month: nil, photos: sorted)]
    }

    /// Thumbnail target widths: group pages and the size-ordered grids show three a row on a phone
    /// held upright, the screenshot grid and the review page four; wider phone screens add columns to
    /// keep each photo about that size rather than making it bigger. An iPad shows every grid at
    /// [regularCellTarget] (about 150–170 pt a photo), as many columns as fit.
    public static let groupCellTarget: CGFloat = 124
    public static let denseCellTarget: CGFloat = 94
    public static let regularCellTarget: CGFloat = 160

    /// The thumbnail target of a grid: [dense] (screenshots, the review page) or not, on a phone or
    /// a [regular] (iPad) width.
    public static func cellTarget(dense: Bool, regular: Bool) -> CGFloat {
        if regular { return regularCellTarget }
        return dense ? denseCellTarget : groupCellTarget
    }

    /// Columns for a content [width]: as many as keep each cell about [target] wide, never fewer
    /// than [minimum].
    public static func columns(width: CGFloat, gap: CGFloat, target: CGFloat = groupCellTarget, minimum: Int = 3) -> Int {
        guard width > 0 else { return minimum }
        let room: CGFloat = width + gap
        let slot: CGFloat = max(target + gap, 1)
        let fit = Int((room / slot).rounded())
        return max(minimum, fit)
    }

    /// Size of marks and badges on a [cell] wide photo, relative to the 92 pt they were drawn for.
    public static func thumbScale(_ cell: CGFloat) -> CGFloat {
        let ratio: CGFloat = cell / 92
        return min(max(ratio, 1), 1.3)
    }

    // MARK: Review page

    /// Count and size of the pending items (unknown sizes count as 0).
    public static func basketTotals(_ sizes: [Int64?]) -> BasketTotals {
        var bytes: Int64 = 0
        var unknown = 0
        for size in sizes {
            if let size { bytes += max(size, 0) } else { unknown += 1 }
        }
        return BasketTotals(count: sizes.count, bytes: bytes, unknown: unknown)
    }

    /// The pending items by source, in [CleanupSource] order, each in marking order; empty sources left out.
    public static func basketSections<T>(_ items: [T], source: (T) -> CleanupSource) -> [(source: CleanupSource, items: [T])] {
        var by: [CleanupSource: [T]] = [:]
        for item in items { by[source(item), default: []].append(item) }
        var out: [(source: CleanupSource, items: [T])] = []
        for kind in CleanupSource.allCases {
            guard let list = by[kind], !list.isEmpty else { continue }
            out.append((source: kind, items: list))
        }
        return out
    }

    /// Largest number of items one system "move to Recently Deleted" request carries (as Android).
    public static let trashBatchLimit = 2_000

    /// How many system confirmations [count] items take.
    public static func trashBatchCount(_ count: Int, limit: Int = trashBatchLimit) -> Int {
        guard count > 0, limit > 0 else { return 0 }
        return (count + limit - 1) / limit
    }

    // MARK: Hold and drag

    /// Desired picked state of each index a hold-and-drag has touched: everything between [anchor]
    /// and [current] gets [select]; indexes [visited] earlier but now outside that range go back
    /// to [originallyPicked].
    public static func dragPickStates(anchor: Int, current: Int, visited: ClosedRange<Int>, select: Bool,
                                      originallyPicked: (Int) -> Bool) -> [Int: Bool] {
        let low = min(anchor, current)
        let high = max(anchor, current)
        let first = min(visited.lowerBound, low)
        let last = max(visited.upperBound, high)
        var out: [Int: Bool] = [:]
        for index in first...last {
            out[index] = (low...high).contains(index) ? select : originallyPicked(index)
        }
        return out
    }

    // MARK: Wheel order

    /// The wheel's "recommended" order. Items rank by [score] (higher first, then [newerFirst]),
    /// but the members of one similar group stay together as one block, ranked by their highest
    /// score and led by the group's best shot; the rest of a block follows in [newerFirst] order.
    public static func recommendedOrder<T>(_ items: [T], id: (T) -> String, group: (String) -> SimilarGroup?,
                                           score: (T) -> Int, newerFirst: (T, T) -> Bool) -> [T] {
        var members: [String: [T]] = [:]
        for item in items {
            guard let g = group(id(item)) else { continue }
            members[g.bestID, default: []].append(item)
        }
        // (items, score, lead, offset); a tuple because generic functions cannot nest types.
        var blocks: [(items: [T], score: Int, lead: T, offset: Int)] = []
        blocks.reserveCapacity(items.count)
        var placed: Set<String> = []
        for item in items {
            let g = group(id(item))
            guard let g, let together = members[g.bestID], together.count >= 2 else {
                blocks.append((items: [item], score: score(item), lead: item, offset: blocks.count))
                continue
            }
            guard placed.insert(g.bestID).inserted else { continue }
            let newest = stableSorted(together, by: newerFirst)
            let best = together.first { id($0) == g.bestID }
            let rest = newest.filter { id($0) != g.bestID }
            let ordered: [T] = best.map { [$0] + rest } ?? rest
            let top = together.map(score).max() ?? 0
            blocks.append((items: ordered, score: top, lead: newest[0], offset: blocks.count))
        }
        blocks.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if newerFirst(a.lead, b.lead) { return true }
            if newerFirst(b.lead, a.lead) { return false }
            return a.offset < b.offset
        }
        return blocks.flatMap { $0.items }
    }

    // MARK: Helpers

    private static func captureOrder(_ photos: [Photo]) -> [Photo] {
        photos.sorted { a, b in a.date != b.date ? a.date < b.date : a.id < b.id }
    }

    private static func newestGroupFirst(_ groups: [PhotoGroup]) -> [PhotoGroup] {
        groups.enumerated().sorted { a, b in
            let left = a.element.photos.last?.date ?? .distantPast
            let right = b.element.photos.last?.date ?? .distantPast
            if left != right { return left > right }
            return a.offset < b.offset
        }.map(\.element)
    }

    private static func stableSorted<T>(_ items: [T], by before: (T, T) -> Bool) -> [T] {
        items.enumerated().sorted { a, b in
            if before(a.element, b.element) { return true }
            if before(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}
