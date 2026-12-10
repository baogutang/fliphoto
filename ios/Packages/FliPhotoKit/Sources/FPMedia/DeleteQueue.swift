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

    /// Starts resolving [ids] without waiting. Many at once go through one bounded pass.
    public func prefetch(_ ids: [String]) {
        let missing = ids.filter { sizes[$0] == nil && inFlight[$0] == nil }
        guard !missing.isEmpty else { return }
        if missing.count <= 8 {
            for id in missing { Task { await self.resolve(id) } }
        } else {
            Task { _ = await self.resolveKnown(missing) }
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

/// Where a photo wheel was opened from. Cleaning ([isCleanup]): the cleanup page's "全部" and the
/// one-by-one look at a month, a year or a book; everything else (a day of the calendar, a whole
/// book, a widget day) is for viewing.
public enum DeleteSession: Hashable, Sendable {
    case standalone
    case timelineDetail
    case book(String)
    case bookMonth(bookID: String, month: String, day: Int?)
    case cleanupCategory(CleanupCategory)
    /// "逐张翻看本月" (or the year, or the book) on a scoped cleanup page.
    case cleanupScope(CleanupScope)
    case widgetDay(year: Int, month: Int, day: Int)

    /// A cleanup wheel: 留着 / 待删, swipes and tips. Every other wheel only shows photos.
    public var isCleanup: Bool {
        switch self {
        case .cleanupCategory, .cleanupScope: true
        case .standalone, .timelineDetail, .book, .bookMonth, .widgetDay: false
        }
    }

    /// Where the decisions made one by one here count ([CleanupProgress]); nil when they do not.
    public var progressKey: String? {
        switch self {
        case .cleanupCategory(let category): category == .all ? CleanupScope.libraryProgressKey : nil
        case .cleanupScope(let scope): scope.progressKey
        case .standalone, .timelineDetail, .book, .bookMonth, .widgetDay: nil
        }
    }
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
    /// The page each pending item was picked on (the first one, if picked twice).
    public private(set) var sources: [String: CleanupSource] = [:]
    /// Items that left the queue without being unmarked: moved to Recently Deleted, or gone from
    /// the library. The review page hides them instead of offering to put them back.
    public private(set) var settledIDs: Set<String> = []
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

    /// Where [id] was picked (one by one when unknown).
    public func source(of id: String) -> CleanupSource { sources[id] ?? .oneByOne }

    public func mark(_ photo: Photo, source: CleanupSource = .oneByOne) {
        guard !pendingIDs.contains(photo.id) else { return }
        var nextSources = sources
        nextSources[photo.id] = source
        sources = nextSources
        set(pending + [photo])
        sizes.prefetch([photo.id])
    }

    /// Marks every photo of [photos] not marked yet, in one change.
    public func markAll(_ photos: [Photo], source: CleanupSource) {
        var seen = pendingIDs
        let added = photos.filter { seen.insert($0.id).inserted }
        guard !added.isEmpty else { return }
        var nextSources = sources
        for photo in added { nextSources[photo.id] = source }
        sources = nextSources
        set(pending + added)
        sizes.prefetch(added.map(\.id))
    }

    public func unmark(_ id: String) {
        guard pendingIDs.contains(id) else { return }
        set(pending.filter { $0.id != id })
    }

    /// Takes [ids] out of the queue (the user changed their mind; nothing is deleted).
    public func unmarkAll(_ ids: Set<String>) {
        guard !ids.isDisjoint(with: pendingIDs) else { return }
        set(pending.filter { !ids.contains($0.id) })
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
        let gone = ids.intersection(pendingIDs)
        guard !gone.isEmpty else { return }
        settledIDs.formUnion(gone)
        set(pending.filter { !gone.contains($0.id) })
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
        let ids = Set(next.map(\.id))
        pendingIDs = ids
        if sources.keys.contains(where: { !ids.contains($0) }) {
            sources = sources.filter { ids.contains($0.key) }
        }
    }
}

/// How the last ``DeleteCommitter/commitPicks(batchLimit:)`` ended: [moved] items went to Recently
/// Deleted (about [movedBytes]); [left] are still pending because the user declined a system
/// confirmation ([cancelled]) or a request failed ([failed]); [dropped] were no longer in the
/// library and were taken out of the queue.
public struct CommitReport: Hashable, Sendable {
    public var moved: Int
    public var movedBytes: Int64
    public var left: Int
    public var dropped: Int
    public var cancelled: Bool
    public var failed: Bool

    public init(moved: Int, movedBytes: Int64, left: Int, dropped: Int = 0, cancelled: Bool = false, failed: Bool = false) {
        self.moved = moved
        self.movedBytes = movedBytes
        self.left = left
        self.dropped = dropped
        self.cancelled = cancelled
        self.failed = failed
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
    /// ``commitPicks(batchLimit:)`` is under way (from the tap to the last system answer).
    public private(set) var running = false
    /// 1-based number of the system confirmation being shown, of [batchTotal].
    public private(set) var batchIndex = 0
    public private(set) var batchTotal = 0
    /// How the last ``commitPicks(batchLimit:)`` ended; nil while one runs or before the first.
    public private(set) var report: CommitReport?

    @ObservationIgnored private let queue: DeleteQueue
    @ObservationIgnored private let library: MediaLibrary
    @ObservationIgnored private let store: AtelierStore

    public init(queue: DeleteQueue, library: MediaLibrary, store: AtelierStore) {
        self.queue = queue
        self.library = library
        self.store = store
    }

    /// Forgets how the last commit ended (a fresh visit to the review page).
    public func clearReport() {
        if !running { report = nil }
    }

    @discardableResult
    public func restoreOutOfScopeMarks(_ ids: Set<String>) -> Int {
        let candidates = queue.pendingIDs.intersection(ids)
        return queue.retainInScope(ids, accessibleIDs: accessible(candidates))
    }

    /// Drops pending items that are no longer in the library (deleted elsewhere, access
    /// withdrawn). Returns how many were dropped.
    @discardableResult
    public func dropUnavailablePicks() -> Int {
        let ids = queue.pendingIDs
        guard !ids.isEmpty else { return 0 }
        return queue.retainInScope(ids, accessibleIDs: accessible(ids))
    }

    private func accessible(_ candidates: Set<String>) -> Set<String> {
        guard !candidates.isEmpty, library.source.currentAccess().canRead else { return [] }
        var accessible = library.reloadCount == 0 ? candidates : candidates.filter { library.photo(id: $0) != nil }
        #if canImport(UIKit) && canImport(Photos)
        if let source = library.source as? PhotoKitSource {
            accessible = source.accessibleIDs(accessible)
        }
        #endif
        return accessible
    }

    /// The review page's main button: every pending item goes to the system confirmation, in
    /// batches of at most [batchLimit]. Before each batch, picks no longer in the library are
    /// dropped. A declined confirmation or a failed request stops the run; whatever was not moved
    /// stays pending. The outcome is in ``report``.
    public func commitPicks(batchLimit: Int = CleanupRules.trashBatchLimit) async {
        guard !running, !isCommitting, !queue.isEmpty else { return }
        let limit = max(1, batchLimit)
        let initial = Set(queue.pendingIDs)
        running = true
        report = nil
        batchIndex = 0
        batchTotal = CleanupRules.trashBatchCount(initial.count, limit: limit)
        var moved = 0
        var movedBytes: Int64 = 0
        var dropped = 0
        var cancelled = false
        var failed = false
        defer {
            running = false
            batchIndex = 0
            batchTotal = 0
        }
        while true {
            dropped += dropUnavailablePicks()
            let remaining = queue.pending.filter { initial.contains($0.id) }
            guard !remaining.isEmpty else { break }
            let batch = Array(remaining.prefix(limit))
            let after = remaining.count - batch.count
            batchTotal = batchIndex + 1 + CleanupRules.trashBatchCount(after, limit: limit)
            batchIndex += 1
            do {
                switch try await submit(batch, generation: queue.sessionGeneration) {
                case .confirmed(let result):
                    moved += result.count
                    movedBytes += result.bytes
                case .declined:
                    cancelled = true
                case .empty:
                    break
                }
            } catch {
                failed = true
            }
            if cancelled || failed || Task.isCancelled { break }
        }
        let left = queue.pending.filter { initial.contains($0.id) }.count
        report = CommitReport(moved: moved, movedBytes: movedBytes, left: left, dropped: dropped,
                              cancelled: cancelled, failed: failed)
    }

    /// Sends [photos] straight to the system confirmation without the queue (the timeline
    /// detail's own delete). Nil when declined or nothing was left to send.
    @discardableResult
    public func commitNow(_ photos: [Photo]) async throws -> DeleteResult? {
        guard !photos.isEmpty, !isCommitting, !running else { return nil }
        isCommitting = true
        defer { isCommitting = false }
        await queue.sizes.resolveAll(photos.map(\.id))
        guard !Task.isCancelled else { return nil }
        let snapshot = library.reloadCount == 0 ? photos : photos.compactMap { library.photo(id: $0.id) }
        guard !snapshot.isEmpty else { return nil }
        if case .confirmed(let result) = try await send(snapshot, generation: nil) { return result }
        return nil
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
        guard session == queue.session, !queue.isEmpty, !isCommitting, !running else { return nil }
        func restoreOutsideScope() {
            guard let scopeIDs else { return }
            let count = restoreOutOfScopeMarks(scopeIDs())
            if count > 0 { onRestored(count) }
        }
        restoreOutsideScope()
        let queued = ids.map { ids in queue.pending.filter { ids.contains($0.id) } } ?? queue.pending
        guard !queued.isEmpty else { return nil }
        let generation = queue.sessionGeneration
        let outcome = try await submit(queued, generation: generation, beforeSend: restoreOutsideScope)
        if case .confirmed(let result) = outcome { return result }
        return nil
    }

    private enum Submission {
        case confirmed(DeleteResult)
        case declined
        case empty
    }

    /// Resolves sizes, drops what was unmarked or left the library meanwhile, then asks the system.
    private func submit(_ queued: [Photo], generation: Int, beforeSend: () -> Void = {}) async throws -> Submission {
        isCommitting = true
        defer { isCommitting = false }
        await queue.sizes.resolveAll(queued.map(\.id))
        guard !Task.isCancelled, generation == queue.sessionGeneration else { return .empty }
        beforeSend()
        let stillPending = queued.filter { queue.contains($0.id) }
        let snapshot = library.reloadCount == 0 ? stillPending : stillPending.compactMap { library.photo(id: $0.id) }
        let submittedIDs = Set(snapshot.map(\.id))
        queue.removeAll(Set(stillPending.map(\.id)).subtracting(submittedIDs))
        guard !snapshot.isEmpty else { return .empty }
        return try await send(snapshot, generation: generation)
    }

    private func send(_ snapshot: [Photo], generation: Int?) async throws -> Submission {
        let submittedIDs = Set(snapshot.map(\.id))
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
        guard confirmed else { return .declined }
        let sizes = queue.sizes.sizes
        let store = store
        let library = library
        let result = queue.settleConfirmed(
            submitted: snapshot,
            removeLocally: { library.finishDeletion($0) },
            recordCleanedBytes: { _ in
                store.recordCleaned(snapshot, byteSizes: sizes, countsBefore: countsBefore, calendar: calendar)
            },
            inSessionGeneration: generation
        )
        return .confirmed(result)
    }
}
