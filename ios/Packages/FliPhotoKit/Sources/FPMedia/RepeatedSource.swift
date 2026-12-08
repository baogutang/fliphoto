import AVFoundation
import CoreGraphics
import FPCore
import Foundation

/// `-repeat N`: the wrapped library N times over, in memory, for stress tests (a 2 000-photo
/// library becomes 12 000). Copy k > 0 of item `X` has id `X#r<k>` and the same date, so the
/// order stays newest first.
///
/// Safety: deleting or favouriting through this source only changes the in-memory copies; it
/// never reaches the wrapped (real) library.
public final class RepeatedSource: MediaSource, @unchecked Sendable {
    public let base: any MediaSource
    public let times: Int
    private let state = LockedBox(State())

    private struct State {
        var items: [Photo] = []
        var deleted = Set<String>()
        var favorite: [String: Bool] = [:]
        var handler: (@Sendable (MediaLibraryChange) -> Void)?
    }

    public init(_ base: any MediaSource, times: Int) {
        self.base = base
        self.times = max(1, times)
        base.setChangeHandler { [weak self] change in self?.baseChanged(change.items) }
    }

    /// Id of the real item behind a copy.
    public static func baseID(_ id: String) -> String {
        guard let r = id.range(of: "#r", options: .backwards) else { return id }
        return String(id[..<r.lowerBound])
    }

    public static func expand(_ items: [Photo], times: Int) -> [Photo] {
        var out: [Photo] = []
        out.reserveCapacity(items.count * times)
        for p in items {
            out.append(p)
            for k in 1..<max(times, 1) { out.append(p.withID("\(p.id)#r\(k)")) }
        }
        return out
    }

    public func currentAccess() -> LibraryAccess { base.currentAccess() }
    public func requestAccess() async -> LibraryAccess { await base.requestAccess() }

    public func loadAll() async -> [Photo] {
        let loaded = await base.loadAll()
        return state.withLock { s in
            s.items = Self.apply(Self.expand(loaded, times: times), s)
            return s.items
        }
    }

    public func setChangeHandler(_ handler: @escaping @Sendable (MediaLibraryChange) -> Void) {
        state.withLock { $0.handler = handler }
    }

    private func baseChanged(_ baseItems: [Photo]) {
        emit { s in Self.apply(Self.expand(baseItems, times: times), s) }
    }

    private static func apply(_ items: [Photo], _ s: State) -> [Photo] {
        items.compactMap { p in
            if s.deleted.contains(p.id) { return nil }
            if let f = s.favorite[p.id] { return p.withFavorite(f) }
            return p
        }
    }

    private func emit(_ next: (State) -> [Photo]) {
        let (change, handler) = state.withLock { s -> (MediaLibraryChange, (@Sendable (MediaLibraryChange) -> Void)?) in
            let old = s.items
            s.items = next(s)
            return (LibraryDiff.compare(old: old, new: s.items), s.handler)
        }
        handler?(change)
    }

    public func requestImage(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?,
                             handler: @escaping @Sendable (MediaImageResult) -> Void) -> MediaRequestToken {
        var r = request
        r.id = Self.baseID(request.id)
        return base.requestImage(r, progress: progress, handler: handler)
    }

    public func startCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {
        base.startCaching(Array(Set(ids.map(Self.baseID))), targetPixels: targetPixels, mode: mode)
    }

    public func stopCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {
        base.stopCaching(Array(Set(ids.map(Self.baseID))), targetPixels: targetPixels, mode: mode)
    }

    public func stopCachingAll() { base.stopCachingAll() }

    @MainActor
    public func requestPlayerItem(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                                  completion: @escaping @MainActor (AVPlayerItem?, (any Error)?) -> Void) -> MediaRequestToken {
        base.requestPlayerItem(for: Self.baseID(id), allowNetwork: allowNetwork, progress: progress, completion: completion)
    }

    public func exportFile(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                           completion: @escaping @Sendable (Result<MediaShareFile, MediaError>) -> Void) -> MediaRequestToken {
        base.exportFile(for: Self.baseID(id), allowNetwork: allowNetwork, progress: progress, completion: completion)
    }

    public func details(for id: String) async -> PhotoDetails? { await base.details(for: Self.baseID(id)) }

    public func byteSize(of id: String) async -> Int64? { await base.byteSize(of: Self.baseID(id)) }

    public func delete(_ ids: [String]) async throws -> Bool {
        emit { s in
            var s = s
            s.deleted.formUnion(ids)
            return s.items.filter { !s.deleted.contains($0.id) }
        }
        state.withLock { $0.deleted.formUnion(ids) }
        return true
    }

    public func setFavorite(_ ids: [String], _ favorite: Bool) async throws {
        state.withLock { s in for id in ids { s.favorite[id] = favorite } }
        emit { s in Self.apply(s.items, s) }
    }
}
