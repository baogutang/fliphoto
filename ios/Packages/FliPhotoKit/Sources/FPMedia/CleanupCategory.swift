import FPCore
import Foundation

/// Local cleanup scopes. Unknown sizes never count as large files.
public enum CleanupCategory: String, CaseIterable, Sendable {
    case all, similar, screenshots, longVideos, largeFiles, bursts

    public static let longVideoSeconds: TimeInterval = 60
    public static let largeFileBytes: Int64 = 20_000_000

    public func matches(_ photo: Photo, byteSize: Int64? = nil, isSimilar: Bool = false) -> Bool {
        switch self {
        case .all: true
        case .similar: isSimilar
        case .screenshots: photo.isScreenshot
        case .longVideos: photo.isVideo && photo.duration >= Self.longVideoSeconds
        case .largeFiles: (byteSize ?? 0) >= Self.largeFileBytes
        case .bursts: photo.burstID != nil
        }
    }
}

/// Deterministic near-duplicate groups for generated bursts, including repeated demo libraries.
@MainActor
public final class DemoSimilarIndex: SimilarIndexing {
    private var byID: [String: SimilarGroup] = [:]

    public init() {}

    public func groups(for photos: [Photo], progress: @escaping @MainActor (Double) -> Void) async -> [SimilarGroup] {
        let bursts = Dictionary(grouping: photos) { $0.burstID }
        let groups = bursts.keys.compactMap { $0 }.sorted().compactMap { key -> SimilarGroup? in
            let members = bursts[key, default: []]
            guard members.count > 1, let best = members.max(by: { $0.megapixels < $1.megapixels }) else { return nil }
            let sharpness = Dictionary(uniqueKeysWithValues: members.map { photo in
                (photo.id, Float(photo.megapixels))
            })
            return SimilarGroup(ids: members.map(\.id), bestID: best.id, sharpnessByID: sharpness)
        }
        byID.removeAll(keepingCapacity: true)
        for group in groups {
            for id in group.ids { byID[id] = group }
        }
        progress(1)
        return groups
    }

    public func group(of photoID: String) -> SimilarGroup? { byID[photoID] }
}
