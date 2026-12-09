import FPCore
import Foundation
import Observation

/// Observable state of the photo + video library (Android `media/MediaLibrary`).
///
///  - ``items`` is newest first and only gets a new array when the content changed.
///  - Changes from the system (other apps, iCloud, our own deletes and favourites) arrive as
///    incremental updates from the source; the library is never re-read for them.
///  - ``removeLocally(_:)`` drops items right after a confirmed delete; ids removed that way stay
///    hidden even if a read that started earlier still reports them.
///  - Favourites are the system's: ``setFavorite(_:_:)`` updates ``items`` at once and writes
///    `PHAssetChangeRequest.isFavorite`; a failure puts the old value back.
///
/// Nothing is read until ``reload()`` (so the permission can be asked first).
@MainActor
@Observable
public final class MediaLibrary {

    /// Photos and videos, newest first.
    public private(set) var items: [Photo] = []
    /// Permission as last seen.
    public private(set) var access: LibraryAccess
    /// True until the first ``reload()`` has finished, and while one is running.
    public private(set) var isLoading = true
    /// Completed full reads. Diagnostic; lets tests prove "no re-read".
    public private(set) var reloadCount = 0
    /// +1 on every change of ``items``. Cheap to observe from UIKit.
    public private(set) var revision = 0
    /// What the latest change touched (nil after a full read).
    public private(set) var lastChange: MediaLibraryChange?

    @ObservationIgnored public let source: any MediaSource
    @ObservationIgnored private var locallyRemoved = Set<String>()
    @ObservationIgnored private var indexByID: [String: Int] = [:]
    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var changeSequence = 0
    @ObservationIgnored private var deletionSequence = 0
    @ObservationIgnored private var deletionChanges: [String: Int] = [:]

    public init(source: any MediaSource) {
        self.source = source
        access = source.currentAccess()
        source.setChangeHandler { [weak self] change in
            // Strict FIFO onto the main queue (a Task per change could reorder them).
            let box = UncheckedSendable(change)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply(box.value) } }
        }
    }

    /// The photo with [id], if present.
    public func photo(id: String) -> Photo? {
        indexByID[id].map { items[$0] }
    }

    /// Index of [id] in ``items``.
    public func index(of id: String) -> Int? { indexByID[id] }

    /// Re-reads the permission (call when the app comes back to the foreground).
    public func refreshAccess() {
        let now = source.currentAccess()
        if now != access { access = now }
    }

    /// Prompts if needed; reads the library when allowed.
    @discardableResult
    public func requestAccess() async -> LibraryAccess {
        let answer = await source.requestAccess()
        access = answer
        if answer.canRead { await reload() } else { isLoading = false }
        return answer
    }

    /// Reads the whole library. Calls are serialised; safe to call repeatedly.
    public func reload() async {
        let previous = reloading
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            self.isLoading = true
            defer { self.isLoading = false }
            self.refreshAccess()
            let sequence = self.changeSequence
            let loaded = await self.source.loadAll()
            if sequence == self.changeSequence {
                self.locallyRemoved.formIntersection(loaded.map(\.id))
                let visible = self.locallyRemoved.isEmpty ? loaded : loaded.filter { !self.locallyRemoved.contains($0.id) }
                self.lastChange = nil
                self.publish(visible)
            }
            self.reloadCount += 1
        }
        reloading = task
        await task.value
    }

    /// Drops [ids] right away, without reading the library. Call after the system confirmed a delete.
    public func removeLocally(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        changeSequence &+= 1
        locallyRemoved.formUnion(ids)
        let next = items.filter { !ids.contains($0.id) }
        guard next.count != items.count else { return }
        lastChange = MediaLibraryChange(items: next, removed: ids.intersection(items.map(\.id)))
        publish(next)
    }

    func beginDeletion(_ ids: Set<String>) {
        deletionSequence = changeSequence
        deletionChanges = Dictionary(uniqueKeysWithValues: ids.map { ($0, changeSequence) })
    }

    func finishDeletion(_ ids: Set<String>) {
        // PhotoKit can send removal (and even a restoration) before its completion callback.
        removeLocally(ids.filter { deletionChanges[$0] == deletionSequence })
    }

    func endDeletion() { deletionChanges.removeAll() }

    /// Sets the system favourite of [id]. ``items`` changes at once; reverted if PhotoKit refuses.
    public func setFavorite(_ id: String, _ favorite: Bool) async throws {
        guard let old = photo(id: id), old.isFavorite != favorite else { return }
        replace(old.withFavorite(favorite))
        do {
            try await source.setFavorite([id], favorite)
        } catch {
            if let now = photo(id: id), now.isFavorite == favorite { replace(now.withFavorite(!favorite)) }
            throw error
        }
    }

    /// Flips the favourite of [id]; returns the new value.
    @discardableResult
    public func toggleFavorite(_ id: String) async throws -> Bool {
        let next = !(photo(id: id)?.isFavorite ?? false)
        try await setFavorite(id, next)
        return next
    }

    // MARK: Internals

    func apply(_ change: MediaLibraryChange) {
        changeSequence &+= 1
        for id in change.removed.union(change.inserted) where deletionChanges[id] != nil {
            deletionChanges[id] = changeSequence
        }
        locallyRemoved.subtract(change.removed)
        locallyRemoved.subtract(change.inserted)
        let visible = locallyRemoved.isEmpty ? change.items : change.items.filter { !locallyRemoved.contains($0.id) }
        lastChange = change
        publish(visible)
    }

    private func replace(_ photo: Photo) {
        guard let i = indexByID[photo.id] else { return }
        changeSequence &+= 1
        var next = items
        next[i] = photo
        lastChange = MediaLibraryChange(items: next, changed: [photo.id])
        publish(next)
    }

    private func publish(_ next: [Photo]) {
        guard next != items else { return }
        items = next
        var index: [String: Int] = [:]
        index.reserveCapacity(next.count)
        for (i, p) in next.enumerated() where index[p.id] == nil { index[p.id] = i }
        indexByID = index
        revision &+= 1
    }
}
