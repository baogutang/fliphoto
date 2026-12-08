import FPCore
import FPMedia
import Foundation

/// The app's similar-photo index (Android `SimilarIndex`): Vision feature prints on small local
/// thumbnails, compared only within `SimilarClustering.window`, cached on disk by id + modification
/// date (Application Support/Similar). Create one in the app model and share it.
///
/// **Shell**: part C/D fills it in (`GenerateImageFeaturePrintRequest` as the
/// `SimilarFeatureExtracting`, `SimilarClustering.cluster` for the groups, `SimilarClustering.sharpness`
/// for the best shot). Until then it finds no groups.
@MainActor
public final class VisionSimilarIndex: SimilarIndexing {
    public let thumbnails: ThumbnailLoader
    public let cacheDirectory: URL?
    private var groupByID: [String: SimilarGroup] = [:]

    /// Statistics of the last ``groups(for:progress:)`` (diagnostics, Android `lastStats`).
    public private(set) var lastStats = Stats()

    public struct Stats: Sendable, Hashable {
        public var photos = 0
        public var computed = 0
        public var fromCache = 0
        public var groups = 0
        public var seconds: Double = 0
    }

    public init(thumbnails: ThumbnailLoader, cacheDirectory: URL? = nil) {
        self.thumbnails = thumbnails
        self.cacheDirectory = cacheDirectory
    }

    public func groups(for photos: [Photo], progress: @escaping @MainActor (Double) -> Void) async -> [SimilarGroup] {
        lastStats = Stats(photos: SimilarClustering.stills(photos).count)
        progress(1)
        return []
    }

    public func group(of photoID: String) -> SimilarGroup? { groupByID[photoID] }

    /// Drops memory and disk caches.
    public func clearCache() async {
        groupByID.removeAll()
    }
}
