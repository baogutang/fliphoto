import FPCore
import Foundation

/// Applies an index-based PhotoKit change (`PHFetchResultChangeDetails`) to the photo list without
/// reading the library again. Pure, so it is tested on macOS.
///
/// Order, as PhotoKit documents it for batch updates: remove (old indexes), insert (new indexes),
/// replace changed (new indexes). Moves are not handled here: the caller re-maps the whole fetch
/// result when a change has moves (they are rare: only an edited capture date moves an item).
public enum LibraryDiff {
    public struct Result: Sendable {
        public var items: [Photo]
        public var change: MediaLibraryChange
    }

    /// - Returns: nil if the indexes do not fit (the caller re-maps everything instead).
    public static func apply(
        to old: [Photo],
        removed: IndexSet,
        inserted: [(index: Int, photo: Photo)],
        changed: [(index: Int, photo: Photo)],
        expectedCount: Int? = nil
    ) -> Result? {
        var items = old
        var removedIDs = Set<String>()
        for i in removed.reversed() {
            guard i >= 0, i < items.count else { return nil }
            removedIDs.insert(items.remove(at: i).id)
        }
        var insertedIDs = Set<String>()
        for (i, photo) in inserted.sorted(by: { $0.index < $1.index }) {
            guard i >= 0, i <= items.count else { return nil }
            items.insert(photo, at: i)
            insertedIDs.insert(photo.id)
        }
        var changedIDs = Set<String>()
        for (i, photo) in changed {
            guard i >= 0, i < items.count else { return nil }
            items[i] = photo
            changedIDs.insert(photo.id)
        }
        if let expectedCount, expectedCount != items.count { return nil }
        // An id that left and came back in the same change is a change, not a removal.
        let back = removedIDs.intersection(insertedIDs)
        removedIDs.subtract(back)
        insertedIDs.subtract(back)
        changedIDs.formUnion(back)
        return Result(items: items, change: MediaLibraryChange(items: items, removed: removedIDs, inserted: insertedIDs, changed: changedIDs))
    }

    /// Change between two full lists (used after a full re-map and by the demo source).
    public static func compare(old: [Photo], new: [Photo]) -> MediaLibraryChange {
        var oldByID: [String: Photo] = [:]
        oldByID.reserveCapacity(old.count)
        for p in old { oldByID[p.id] = p }
        var inserted = Set<String>(), changed = Set<String>(), seen = Set<String>()
        seen.reserveCapacity(new.count)
        for p in new {
            seen.insert(p.id)
            if let before = oldByID[p.id] {
                if before != p { changed.insert(p.id) }
            } else {
                inserted.insert(p.id)
            }
        }
        let removed = Set(oldByID.keys).subtracting(seen)
        return MediaLibraryChange(items: new, removed: removed, inserted: inserted, changed: changed)
    }
}
