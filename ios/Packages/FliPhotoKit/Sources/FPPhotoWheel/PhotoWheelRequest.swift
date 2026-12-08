import FPCore
import Foundation

/// What one photo wheel shows (Android `PhotoWheelRequest`).
public struct PhotoWheelRequest: Hashable, Sendable {
    /// The scope (a whole book, one month, everything), any order; the wheel sorts it.
    public var items: [Photo]
    /// Selected on entry (the first photo of the tapped day); nil = first in the current order.
    public var startPhotoID: String?
    /// Text of the back pill, e.g. "2026" or "八月".
    public var scopeTitle: String
    /// "2026-8" when the scope is one month: deletes committed from here are recorded for that
    /// month (`AtelierStore.recordCleanedBytes(_:monthKey:)`). nil otherwise.
    public var monthKey: String?

    public init(items: [Photo], startPhotoID: String?, scopeTitle: String, monthKey: String? = nil) {
        self.items = items
        self.startPhotoID = startPhotoID
        self.scopeTitle = scopeTitle
        self.monthKey = monthKey
    }
}

/// The photo wheel's sort toggle (top-right button). The selection stays on the same photo.
public enum PhotoWheelOrder: String, Sendable, Hashable, CaseIterable {
    case newestFirst
    case oldestFirst

    public var toggled: PhotoWheelOrder { self == .newestFirst ? .oldestFirst : .newestFirst }

    /// [items] in this order (stable for equal dates).
    public func sorted(_ items: [Photo]) -> [Photo] {
        items.enumerated().sorted { a, b in
            if a.element.date != b.element.date {
                return self == .newestFirst ? a.element.date > b.element.date : a.element.date < b.element.date
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}
