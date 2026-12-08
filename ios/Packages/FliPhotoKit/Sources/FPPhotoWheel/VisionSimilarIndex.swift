import CoreGraphics
import FPCore
import FPMedia
import Foundation
import Vision

/// Local Vision feature prints, compared in capture order within the clustering window.
@MainActor
public final class VisionSimilarIndex: SimilarIndexing {
    public let thumbnails: ThumbnailLoader
    public let cacheDirectory: URL?
    private let cache: FeaturePrintCache
    private let extractor: any SimilarFeatureExtracting
    private var groupByID: [String: SimilarGroup] = [:]
    private var latestRun = 0
    private var cacheGeneration = 0

    public private(set) var lastStats = Stats()

    public struct Stats: Sendable, Hashable {
        public var photos = 0
        public var computed = 0
        public var fromCache = 0
        public var groups = 0
        public var seconds: Double = 0
    }

    public convenience init(thumbnails: ThumbnailLoader, cacheDirectory: URL? = nil) {
        let directory = cacheDirectory ?? URL.applicationSupportDirectory
            .appending(path: "FliPhoto/Similar", directoryHint: .isDirectory)
        let revision = String(describing: GenerateImageFeaturePrintRequest().revision)
        self.init(thumbnails: thumbnails, directory: directory, name: "vision-\(revision)-v1",
                  extractor: VisionFeatureExtractor())
    }

    init(thumbnails: ThumbnailLoader, directory: URL, name: String, extractor: any SimilarFeatureExtracting) {
        self.thumbnails = thumbnails
        cacheDirectory = directory
        cache = FeaturePrintCache(file: directory.appending(path: name).appendingPathExtension("plist"))
        self.extractor = extractor
    }

    public func groups(for photos: [Photo], progress: @escaping @MainActor (Double) -> Void) async -> [SimilarGroup] {
        latestRun += 1
        let run = latestRun
        let generation = cacheGeneration
        let start = ProcessInfo.processInfo.systemUptime
        let stills = SimilarClustering.stills(photos)
        var stats = Stats(photos: stills.count)
        let snapshot = await cache.snapshot(generation: generation)
        var features: [String: SimilarFeatures] = [:]
        var added: [String: CachedFeaturePrint] = [:]
        let extractor = self.extractor
        let size = CGSize(width: 256, height: 256)
        progress(0)

        for (index, photo) in stills.enumerated() {
            guard !Task.isCancelled, generation == cacheGeneration else { return [] }
            // Isolated shots can never be compared. Avoid even requesting a thumbnail for them.
            let hasPrevious = index > 0 && photo.date.timeIntervalSince(stills[index - 1].date) <= SimilarClustering.window
            let hasNext = index + 1 < stills.count && stills[index + 1].date.timeIntervalSince(photo.date) <= SimilarClustering.window
            if hasPrevious || hasNext {
                if let entry = snapshot[photo.id], entry.modified == photo.modified {
                    features[photo.id] = entry.features
                    stats.fromCache += 1
                } else if let image = await thumbnails.image(photo.id, pixelSize: size, mode: .fit),
                          !Task.isCancelled, let feature = try? await extractor.features(of: image) {
                    let entry = CachedFeaturePrint(modified: photo.modified, features: feature)
                    features[photo.id] = entry.features
                    added[photo.id] = entry
                    stats.computed += 1
                }
            }
            let completed = index + 1
            if completed.isMultiple(of: 8), !Task.isCancelled, generation == cacheGeneration {
                progress(Double(completed) / Double(stills.count))
            }
            // Cached runs can otherwise hold the main actor across the entire look-up pass.
            if completed.isMultiple(of: 32) { await Task.yield() }
        }

        guard !Task.isCancelled, generation == cacheGeneration else { return [] }
        await cache.merge(added, generation: generation)
        let clustered = Task.detached(priority: .utility) {
            SimilarClustering.cluster(stills, features: features, isSimilar: extractor.isSimilar)
        }
        let groups = await withTaskCancellationHandler {
            await clustered.value
        } onCancel: {
            clustered.cancel()
        }
        guard !Task.isCancelled, generation == cacheGeneration else { return [] }
        if run == latestRun {
            groupByID.removeAll(keepingCapacity: true)
            for group in groups {
                for id in group.ids { groupByID[id] = group }
            }
            stats.groups = groups.count
            stats.seconds = ProcessInfo.processInfo.systemUptime - start
            lastStats = stats
        }
        progress(1)
        return groups
    }

    public func group(of photoID: String) -> SimilarGroup? { groupByID[photoID] }

    public func clearCache() async {
        cacheGeneration += 1
        groupByID.removeAll()
        lastStats = Stats()
        await cache.clear(generation: cacheGeneration)
    }
}

struct VisionFeatureExtractor: SimilarFeatureExtracting {
    // Normalized Vision vectors are compared by cosine so the same metric works after quantization.
    static let cosineThreshold: Float = 0.95

    nonisolated func features(of image: CGImage) async throws -> SimilarFeatures {
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let request = GenerateImageFeaturePrintRequest()
            let observation = try await request.perform(on: image)
            let vector: [Float]
            switch observation.elementType {
            case .float:
                vector = Self.values(Float.self, from: observation.data)
            case .double:
                vector = Self.values(Double.self, from: observation.data).map(Float.init)
            default:
                throw MediaError.unavailable
            }
            guard vector.count == observation.elementCount, !vector.isEmpty,
                  vector.allSatisfy(\.isFinite) else { throw MediaError.unavailable }
            return SimilarFeatures(vector: SimilarClustering.l2Normalized(vector),
                                   sharpness: SimilarClustering.sharpness(luma: SimilarClustering.luma(image), side: 64))
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    nonisolated func isSimilar(_ a: [Float], _ b: [Float]) -> Bool {
        SimilarClustering.cosine(a, b) >= Self.cosineThreshold
    }

    private static func values<T>(_ type: T.Type, from data: Data) -> [T] {
        let stride = MemoryLayout<T>.stride
        return data.withUnsafeBytes { buffer in
            (0..<(buffer.count / stride)).map { buffer.loadUnaligned(fromByteOffset: $0 * stride, as: type) }
        }
    }
}

struct CachedFeaturePrint: Codable {
    let modified: Date?
    private let vector: Data
    private let sharpness: Float

    init(modified: Date?, features: SimilarFeatures) {
        self.modified = modified
        let peak = max(features.vector.lazy.map(abs).max() ?? 0, 0.000001)
        vector = Data(SimilarClustering.quantize(features.vector.map { $0 / peak }).map(UInt8.init(bitPattern:)))
        sharpness = features.sharpness
    }

    var features: SimilarFeatures {
        SimilarFeatures(vector: SimilarClustering.dequantize(vector.map(Int8.init(bitPattern:))), sharpness: sharpness)
    }
}

private actor FeaturePrintCache {
    let file: URL
    private var entries: [String: CachedFeaturePrint]?
    private var generation = 0

    init(file: URL) { self.file = file }

    func snapshot(generation: Int) -> [String: CachedFeaturePrint] {
        guard generation >= self.generation else { return [:] }
        if generation > self.generation { clear(generation: generation) }
        if let entries { return entries }
        let saved = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListDecoder().decode([String: CachedFeaturePrint].self, from: $0)
        } ?? [:]
        entries = saved
        return saved
    }

    func merge(_ additions: [String: CachedFeaturePrint], generation: Int) {
        guard generation == self.generation, !additions.isEmpty else { return }
        var next = entries ?? [:]
        next.merge(additions) { old, new in
            (old.modified ?? .distantPast) > (new.modified ?? .distantPast) ? old : new
        }
        entries = next
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(next) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    func clear(generation: Int) {
        guard generation > self.generation else { return }
        self.generation = generation
        entries = [:]
        try? FileManager.default.removeItem(at: file)
    }
}
