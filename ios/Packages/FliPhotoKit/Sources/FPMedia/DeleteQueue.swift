import FPCore
import Foundation
import Observation

/// File sizes, asked lazily (PhotoKit has no cheap size column) and remembered.
@MainActor
@Observable
public final class ByteSizeIndex {
    public private(set) var sizes: [String: Int64] = [:]
    @ObservationIgnored public let source: any MediaSource
    @ObservationIgnored private var inFlight: [String: Task<Int64?, Never>] = [:]

    public init(source: any MediaSource) { self.source = source }

    /// Known size of [id], nil until resolved.
    public func size(of id: String) -> Int64? { sizes[id] }

    /// Resolves (or returns the remembered) size of [id].
    @discardableResult
    public func resolve(_ id: String) async -> Int64? {
        if let known = sizes[id] { return known }
        if let task = inFlight[id] { return await task.value }
        let source = source
        let task = Task.detached(priority: .utility) { await source.byteSize(of: id) }
        inFlight[id] = task
        let value = await task.value
        inFlight[id] = nil
        if let value { sizes[id] = value }
        return value
    }

    /// Resolves a scope with bounded concurrency. Unavailable sizes are omitted.
    public func resolveKnown(_ ids: [String]) async -> [String: Int64] {
        guard !Task.isCancelled else { return [:] }
        var remaining = ids.makeIterator()
        return await withTaskGroup(of: (String, Int64?).self) { group in
            for _ in 0..<min(8, ids.count) {
                guard let id = remaining.next() else { break }
                group.addTask { (id, await self.resolve(id)) }
            }
            var known: [String: Int64] = [:]
            for await (id, bytes) in group {
                if let bytes { known[id] = bytes }
                if !Task.isCancelled, let next = remaining.next() {
                    group.addTask { (next, await self.resolve(next)) }
                }
            }
            return known
        }
    }

    /// Resolves all of [ids]; returns the sum of the known ones.
    @discardableResult
    public func resolveAll(_ ids: [String]) async -> Int64 {
        await resolveKnown(ids).values.reduce(0, +)
    }

    /// Starts resolving [ids] without waiting.
    public func prefetch(_ ids: [String]) {
        for id in ids where sizes[id] == nil && inFlight[id] == nil {
            Task { await self.resolve(id) }
        }
    }

    public func forget(_ ids: some Sequence<String>) {
        for id in ids { sizes[id] = nil }
    }
}

/// What a confirmed commit achieved.
public struct DeleteResult: Hashable, Sendable {
    public var count: Int
    public var bytes: Int64
    public init(count: Int, bytes: Int64) {
        self.count = count
        self.bytes = bytes
    }
}

/// Stable entry points for pending deletions, independent of the currently selected photo.
public enum DeleteSession: Hashable, Sendable {
    case standalone
    case timelineDetail
    case book(String)
    case bookMonth(bookID: String, month: String, day: Int?)
    case cleanupCategory(CleanupCategory)
    case cleanupStats(month: String)
    case widgetDay(year: Int, month: Int, day: Int)
}

/// Photos marked for deletion but not yet handed to the system (Android `DeleteQueue`).
///
/// Marking is cheap and reversible. One session's queue goes to the system through a
/// ``DeleteCommitter``; iOS shows its own confirmation and moves the items to 最近删除
/// (Recently Deleted, recoverable for 30 days). There is no permanent-delete path.
@MainActor
@Observable
public final class DeleteQueue {
    /// In the order they were marked.
    public private(set) var pending: [Photo] = []
    public private(set) var pendingIDs: Set<String> = []
    public private(set) var session: DeleteSession = .standalone
    @ObservationIgnored private(set) var sessionGeneration = 0
    @ObservationIgnored public let sizes: ByteSizeIndex

    public init(sizes: ByteSizeIndex) { self.sizes = sizes }

    /// Keeps marks when returning to the same entry point. Returns the number put back on a switch.
    @discardableResult
    public func enter(_ session: DeleteSession) -> Int {
        guard self.session != session else { return 0 }
        let restored = count
        clear()
        self.session = session
        sessionGeneration &+= 1
        return restored
    }

    public var isEmpty: Bool { pending.isEmpty }
    public var count: Int { pending.count }

    /// Sum of the known sizes of the pending items (grows as sizes resolve).
    public var pendingBytes: Int64 { pending.reduce(0) { $0 + (sizes.size(of: $1.id) ?? 0) } }

    /// Some sizes are still being looked up.
    public var isSizing: Bool { pending.contains { sizes.size(of: $0.id) == nil } }

    public func contains(_ id: String) -> Bool { pendingIDs.contains(id) }

    public func mark(_ photo: Photo) {
        guard !pendingIDs.contains(photo.id) else { return }
        set(pending + [photo])
        sizes.prefetch([photo.id])
    }

    public func unmark(_ id: String) {
        guard pendingIDs.contains(id) else { return }
        set(pending.filter { $0.id != id })
    }

    /// Removes and returns the most recently marked photo.
    @discardableResult
    public func undoLast() -> Photo? {
        guard let last = pending.last else { return nil }
        set(Array(pending.dropLast()))
        return last
    }

    public func clear() {
        if !pending.isEmpty { set([]) }
    }

    func removeAll(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        set(pending.filter { !ids.contains($0.id) })
    }

    @discardableResult
    func retainInScope(_ ids: Set<String>, accessibleIDs: Set<String>) -> Int {
        let excluded = pendingIDs.subtracting(ids.intersection(accessibleIDs))
        removeAll(excluded)
        return excluded.count
    }

    /// Everything that happens after the system confirmed the move to Recently Deleted, as a plain
    /// function (testable with fakes). [submitted] is the snapshot sent to the system; items marked
    /// while the dialog was open stay queued.
    public func settleConfirmed(
        submitted: [Photo],
        removeLocally: (Set<String>) -> Void,
        recordCleanedBytes: (Int64) -> Void,
        inSessionGeneration generation: Int? = nil
    ) -> DeleteResult {
        guard !submitted.isEmpty else { return DeleteResult(count: 0, bytes: 0) }
        let ids = Set(submitted.map(\.id))
        let bytes = submitted.reduce(Int64(0)) { $0 + (sizes.size(of: $1.id) ?? 0) }
        removeLocally(ids)
        recordCleanedBytes(bytes)
        if generation == nil || generation == sessionGeneration { removeAll(ids) }
        return DeleteResult(count: ids.count, bytes: bytes)
    }

    private func set(_ next: [Photo]) {
        pending = next
        pendingIDs = Set(next.map(\.id))
    }
}

/// Hands a ``DeleteQueue`` to the system (Android `DeleteCommitter`).
///
/// ``commit(monthKey:)`` resolves the sizes first (the items are gone afterwards), then calls
/// `PHAssetChangeRequest.deleteAssets` through the source; iOS asks the user. Confirmed: the
/// library drops the items from memory (no re-read), the store records the counts and known bytes
/// by capture month, and the queue forgets the submitted items. Cancelled: nothing changes.
@MainActor
@Observable
public final class DeleteCommitter {
    public private(set) var isCommitting = false

    @ObservationIgnored private let queue: DeleteQueue
    @ObservationIgnored private let library: MediaLibrary
    @ObservationIgnored private let store: AtelierStore

    public init(queue: DeleteQueue, library: MediaLibrary, store: AtelierStore) {
        self.queue = queue
        self.library = library
        self.store = store
    }

    @discardableResult
    public func restoreOutOfScopeMarks(_ ids: Set<String>) -> Int {
        let candidates = queue.pendingIDs.intersection(ids)
        var accessible = Set<String>()
        if !candidates.isEmpty, library.source.currentAccess().canRead {
            accessible = library.reloadCount == 0 ? candidates : candidates.filter { library.photo(id: $0) != nil }
            #if canImport(UIKit) && canImport(Photos)
            if let source = library.source as? PhotoKitSource {
                accessible = source.accessibleIDs(accessible)
            }
            #endif
        }
        return queue.retainInScope(ids, accessibleIDs: accessible)
    }

    /// Passing IDs submits only those queued photos. Other marks stay available for a later commit.
    /// The legacy month key is accepted for callers that still pass one. History uses capture dates.
    /// - Returns: the result, or nil if there was nothing to do, a commit is already running, or the
    ///   user cancelled the system dialog.
    @discardableResult
    public func commit(monthKey _: String? = nil, limitingTo ids: Set<String>? = nil,
                       session: DeleteSession = .standalone,
                       scopeIDs: (() -> Set<String>)? = nil,
                       onRestored: (Int) -> Void = { _ in }) async throws -> DeleteResult? {
        guard session == queue.session, !queue.isEmpty, !isCommitting else { return nil }
        func restoreOutsideScope() {
            guard let scopeIDs else { return }
            let count = restoreOutOfScopeMarks(scopeIDs())
            if count > 0 { onRestored(count) }
        }
        restoreOutsideScope()
        let queued = ids.map { ids in queue.pending.filter { ids.contains($0.id) } } ?? queue.pending
        guard !queued.isEmpty else { return nil }
        let generation = queue.sessionGeneration
        isCommitting = true
        defer { isCommitting = false }
        await queue.sizes.resolveAll(queued.map(\.id))
        guard !Task.isCancelled, generation == queue.sessionGeneration else { return nil }
        restoreOutsideScope()
        let stillPending = queued.filter { queue.contains($0.id) }
        let snapshot = library.reloadCount == 0 ? stillPending : stillPending.compactMap { library.photo(id: $0.id) }
        let submittedIDs = Set(snapshot.map(\.id))
        queue.removeAll(Set(stillPending.map(\.id)).subtracting(submittedIDs))
        guard !snapshot.isEmpty else { return nil }

        let calendar = PhotoCalendar.current
        let months = Set(snapshot.map { CleaningMonth($0.date, calendar: calendar) })
        var countsBefore: [CleaningMonth: Int] = [:]
        for photo in library.items {
            let month = CleaningMonth(photo.date, calendar: calendar)
            if months.contains(month) { countsBefore[month, default: 0] += 1 }
        }
        library.beginDeletion(submittedIDs)
        defer { library.endDeletion() }
        let confirmed = try await library.source.delete(snapshot.map(\.id))
        guard confirmed else { return nil }
        let sizes = queue.sizes.sizes
        return queue.settleConfirmed(
            submitted: snapshot,
            removeLocally: { library.finishDeletion($0) },
            recordCleanedBytes: { _ in
                store.recordCleaned(snapshot, byteSizes: sizes, countsBefore: countsBefore, calendar: calendar)
            },
            inSessionGeneration: generation
        )
    }
}
