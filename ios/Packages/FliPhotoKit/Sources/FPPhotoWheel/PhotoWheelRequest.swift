import FPCore
import FPMedia
import Foundation

/// What one photo wheel shows (Android `PhotoWheelRequest`).
public struct PhotoWheelRequest: Hashable, Sendable {
    /// The scope (a whole book, one month, everything), any order; the wheel sorts it.
    public var items: [Photo]
    /// Selected on entry (the first photo of the tapped day); nil = first in the current order.
    public var startPhotoID: String?
    /// Text of the back pill, e.g. "2026" or "八月".
    public var scopeTitle: String
    /// "2026-8" when the scope is one month. The cleanup record uses individual capture dates.
    public var monthKey: String?
    public var deleteSession: DeleteSession

    public init(items: [Photo], startPhotoID: String?, scopeTitle: String, monthKey: String? = nil,
                deleteSession: DeleteSession = .standalone) {
        self.items = items
        self.startPhotoID = startPhotoID
        self.scopeTitle = scopeTitle
        self.monthKey = monthKey
        self.deleteSession = deleteSession
    }
}

extension PhotoWheelRequest {
    /// Where marks made on this wheel are listed on the review page: the cleanup kind it was opened
    /// for, else one by one (a book, a month, a widget day).
    public var cleanupSource: CleanupSource {
        if case .cleanupCategory(let category) = deleteSession { return CleanupSource(category) }
        return .oneByOne
    }

    /// Viewing (a day of the calendar, a whole book, a widget day) or cleaning (the cleanup page's
    /// "全部", "逐张翻看本月").
    public var mode: WheelMode { deleteSession.isCleanup ? .clean : .view }
}

/// What a wheel is for (Android `WheelMode`). [view]: looking at photos: no 留着 / 待删, no swipe to
/// pick, no comparison, no cleanup tips, no "推荐" order. [clean]: the one-by-one cleanup with all
/// of those. Both start by date.
public enum WheelMode: Sendable, Hashable {
    case view, clean

    /// Swipes, the 留着 / 待删 buttons, the comparison and the tips.
    public var decides: Bool { self == .clean }

    /// The orders the sort menu offers, in menu order.
    public var orders: [PhotoWheelOrder] {
        decides ? [.newestFirst, .largestFirst, .recommended] : [.newestFirst, .largestFirst]
    }

    public var defaultOrder: PhotoWheelOrder { .newestFirst }
}

/// The photo wheel's sort choices. Date breaks score and size ties, newest first.
public enum PhotoWheelOrder: String, Sendable, Hashable, CaseIterable {
    case recommended, newestFirst, largestFirst
    /// Retained for callers of the earlier date toggle.
    case oldestFirst

    public var toggled: PhotoWheelOrder { self == .newestFirst ? .oldestFirst : .newestFirst }

    /// Each condition adds priority independently. Extra shots in a group take precedence.
    public static func recommendationScore(for photo: Photo, byteSize: Int64?, group: SimilarGroup?) -> Int {
        var score = 0
        if let group, group.ids.count > 1, group.bestID != photo.id { score += 8 }
        if CleanupCategory.screenshots.matches(photo) { score += 4 }
        if CleanupCategory.longVideos.matches(photo) { score += 2 }
        if CleanupCategory.largeFiles.matches(photo, byteSize: byteSize) { score += 1 }
        return score
    }

    /// Stable for equal dates and equal priority. Unknown sizes come after known sizes. In the
    /// recommended order the members of one similar group stay together, best shot first
    /// (``CleanupRules/recommendedOrder(_:id:group:score:newerFirst:)``).
    public func sorted(_ items: [Photo], sizes: [String: Int64] = [:],
                       groups: [String: SimilarGroup] = [:]) -> [Photo] {
        if self == .recommended {
            let offsets = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            return CleanupRules.recommendedOrder(
                items, id: { $0.id }, group: { groups[$0] },
                score: { Self.recommendationScore(for: $0, byteSize: sizes[$0.id], group: groups[$0.id]) },
                newerFirst: { a, b in
                    if a.date != b.date { return a.date > b.date }
                    return (offsets[a.id] ?? 0) < (offsets[b.id] ?? 0)
                }
            )
        }
        return items.enumerated().map { offset, photo in
            let size = sizes[photo.id]
            let rank: Int64 = switch self {
            case .recommended: Int64(Self.recommendationScore(for: photo, byteSize: size, group: groups[photo.id]))
            case .largestFirst: size ?? -1
            case .newestFirst, .oldestFirst: 0
            }
            return (offset: offset, photo: photo, rank: rank)
        }.sorted { a, b in
            if a.rank != b.rank { return a.rank > b.rank }
            if a.photo.date != b.photo.date {
                return self == .oldestFirst ? a.photo.date < b.photo.date : a.photo.date > b.photo.date
            }
            return a.offset < b.offset
        }.map(\.photo)
    }
}
