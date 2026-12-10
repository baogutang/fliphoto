#if canImport(UIKit)
import FPCore
import FPMedia
import Foundation
import Observation

/// Similar photos and bursts as groups (page A) with the keep suggestion for each, shared by the
/// category page and the group pages. Worked out in the background whenever the library changes;
/// the suggestion is worked out again when favourites or covers change. A month, a year or a book
/// ([CleanupScope]) gets the groups cut down to its photos ([grouped(_:in:photos:)]).
@MainActor
@Observable
public final class CleanupCatalog {
    public private(set) var similarGroups: [PhotoGroup]?
    public private(set) var burstGroups: [PhotoGroup]?
    public private(set) var groupedSimilar: GroupedCleanup?
    public private(set) var groupedBursts: GroupedCleanup?
    /// The groups are being worked out again (the library changed).
    public private(set) var isGrouping = false
    /// What "按建议勾选" picked on each group page, until undone or left.
    public private(set) var batches: [BatchKey: SuggestionBatch] = [:]

    /// One group page: its kind and the photos it covers.
    public struct BatchKey: Hashable, Sendable {
        public var category: CleanupCategory
        public var scope: CleanupScope
    }

    @ObservationIgnored private let media: MediaServices
    @ObservationIgnored private let similar: any SimilarIndexing
    @ObservationIgnored private let store: AtelierStore
    @ObservationIgnored private var groupedRevision = -1
    @ObservationIgnored private var grouping: Task<Void, Never>?
    @ObservationIgnored private var suggestionKey: SuggestionKey?
    @ObservationIgnored private var suggesting: Task<Void, Never>?
    /// +1 whenever the suggested groups change: the scoped groups are cut again.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var scopedCache: [ScopedKey: GroupedCleanup] = [:]

    public init(media: MediaServices, similar: any SimilarIndexing, store: AtelierStore) {
        self.media = media
        self.similar = similar
        self.store = store
    }

    /// The group page of [category] (similar photos or bursts).
    public func grouped(_ category: CleanupCategory) -> GroupedCleanup? {
        category == .bursts ? groupedBursts : groupedSimilar
    }

    /// The group page of [category] within [scope]: its groups cut down to [photos] (the scope's
    /// photos; ignored for the whole library). Nil while the groups are first worked out.
    public func grouped(_ category: CleanupCategory, in scope: CleanupScope, photos: [Photo]) -> GroupedCleanup? {
        guard !scope.isAll else { return grouped(category) }
        // Read for observation: a new suggestion cuts the scope again.
        guard grouped(category) != nil, let groups = category == .bursts ? burstGroups : similarGroups else { return nil }
        let key = ScopedKey(category: category, scope: scope, generation: generation, revision: media.library.revision,
                            count: photos.count, first: photos.first?.id, last: photos.last?.id)
        if let hit = scopedCache[key] { return hit }
        let ids = Set(photos.map(\.id))
        let library = media.library
        let restricted = CleanupRules.restrictGroups(groups) { ids.contains($0) }
        var favorites: Set<String> = []
        for group in restricted {
            for photo in group.photos where (library.photo(id: photo.id) ?? photo).isFavorite { favorites.insert(photo.id) }
        }
        let made = CleanupRules.suggestGroups(restricted, favorites: favorites, covers: coverIDs)
        if scopedCache.count >= 8 { scopedCache.removeAll() }
        scopedCache[key] = made
        return made
    }

    public func batch(for category: CleanupCategory, in scope: CleanupScope = .all) -> SuggestionBatch {
        batches[BatchKey(category: category, scope: scope)] ?? SuggestionBatch()
    }

    public func setBatch(_ batch: SuggestionBatch, for category: CleanupCategory, in scope: CleanupScope = .all) {
        batches[BatchKey(category: category, scope: scope)] = batch
    }

    /// A group page opened afresh: its button starts over.
    public func resetBatch(for category: CleanupCategory, in scope: CleanupScope = .all) {
        batches[BatchKey(category: category, scope: scope)] = nil
    }

    /// A photo picked or unpicked by hand (tap, comparison, preview): the user's choice from now
    /// on, so undoing "按建议勾选" leaves it alone.
    public func touched(_ id: String) {
        for (key, batch) in batches where batch.ids.contains(id) {
            batches[key] = batch.touched(id)
        }
    }

    /// Photos chosen as day or book covers: they stay on the group pages.
    public var coverIDs: Set<String> {
        var ids = Set(store.dayCovers.values)
        for config in store.coverConfigs.values {
            if let id = config.customPhotoID { ids.insert(id) }
        }
        return ids
    }

    /// Starts (or keeps) the grouping for the current library. Call while a cleanup page shows.
    public func prepare() {
        let library = media.library
        guard library.reloadCount > 0 || media.isDemo else { return }
        let revision = library.revision
        if groupedRevision != revision {
            groupedRevision = revision
            grouping?.cancel()
            isGrouping = true
            let items = library.items
            let similar = similar
            grouping = Task { [weak self] in
                let groups = await similar.groups(for: items) { _ in }
                guard !Task.isCancelled else { return }
                let made = await Task.detached(priority: .userInitiated) {
                    var sharpness: [String: Float] = [:]
                    for group in groups { sharpness.merge(group.sharpnessByID) { first, _ in first } }
                    let similarGroups = CleanupRules.similarPhotoGroups(items, groups: groups)
                    let burstGroups = CleanupRules.burstPhotoGroups(items, sharpness: sharpness)
                    return (similarGroups, burstGroups)
                }.value
                guard let self, !Task.isCancelled, self.groupedRevision == revision else { return }
                self.isGrouping = false
                self.similarGroups = made.0
                self.burstGroups = made.1
                self.suggestionKey = nil
                self.suggest()
            }
        } else {
            suggest()
        }
    }

    /// Works out the suggestion again when favourites or covers changed.
    private func suggest() {
        guard let similarGroups, let burstGroups else { return }
        let favorites = Set(media.library.items.lazy.filter(\.isFavorite).map(\.id))
        let covers = coverIDs
        let key = SuggestionKey(revision: groupedRevision, favorites: favorites, covers: covers)
        guard key != suggestionKey else { return }
        suggestionKey = key
        suggesting?.cancel()
        suggesting = Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) {
                (CleanupRules.suggestGroups(similarGroups, favorites: favorites, covers: covers),
                 CleanupRules.suggestGroups(burstGroups, favorites: favorites, covers: covers))
            }.value
            guard let self, !Task.isCancelled, self.suggestionKey == key else { return }
            self.generation &+= 1
            self.scopedCache.removeAll()
            self.groupedSimilar = made.0
            self.groupedBursts = made.1
        }
    }

    private struct ScopedKey: Hashable {
        let category: CleanupCategory
        let scope: CleanupScope
        let generation: Int
        let revision: Int
        let count: Int
        let first: String?
        let last: String?
    }

    private struct SuggestionKey: Equatable {
        let revision: Int
        let favorites: Set<String>
        let covers: Set<String>
    }
}
#endif
