import CoreGraphics
import FPCore
import Foundation

/// A set of near-identical shots; [bestID] is the one to keep (sharpest, then largest).
public struct SimilarGroup: Hashable, Sendable {
    public var ids: [String]
    public var bestID: String
    public var sharpnessByID: [String: Float]

    public init(ids: [String], bestID: String, sharpnessByID: [String: Float] = [:]) {
        self.ids = ids
        self.bestID = bestID
        self.sharpnessByID = sharpnessByID
    }
}

/// Per-photo data similarity is decided on.
public struct SimilarFeatures: Sendable, Hashable {
    /// Embedding (for Vision: the feature print's floats).
    public var vector: [Float]
    /// Laplacian standard deviation on a 64 × 64 luma patch; higher is sharper.
    public var sharpness: Float
    public init(vector: [Float], sharpness: Float) {
        self.vector = vector
        self.sharpness = sharpness
    }
}

/// Computes features from a small local thumbnail. FliPhoto's implementation uses Vision's
/// `GenerateImageFeaturePrintRequest` (decided; written by the photo-wheel part, see
/// ARCHITECTURE.md §部件 C).
public protocol SimilarFeatureExtracting: Sendable {
    func features(of image: CGImage) async throws -> SimilarFeatures
    /// Are two feature vectors of the same scene? (Vision: feature-print distance below a tuned
    /// threshold.)
    func isSimilar(_ a: [Float], _ b: [Float]) -> Bool
}

/// The similar-photo index the photo wheel asks (Android `SimilarIndex`): groups computed off the
/// main thread, cached by photo id + modification date, looked up per photo.
@MainActor
public protocol SimilarIndexing: AnyObject {
    /// Groups among [photos] (videos ignored). [progress] 0...1.
    func groups(for photos: [Photo], progress: @escaping @MainActor (Double) -> Void) async -> [SimilarGroup]
    /// The group [photoID] belongs to, from results already computed.
    func group(of photoID: String) -> SimilarGroup?
}

/// The model-independent half of Android's `SimilarIndex`, ported as pure functions.
public enum SimilarClustering {
    /// Only photos taken this close together are compared (near-linear instead of quadratic).
    public static let window: TimeInterval = 10 * 60

    /// Greedy clustering in capture order: each unused photo collects the later photos within
    /// ``window`` that [isSimilar] to it. Groups of two or more, largest first.
    /// - Parameter stills: photos sorted by date, oldest first, no videos.
    public static func cluster(
        _ stills: [Photo],
        features: [String: SimilarFeatures],
        isSimilar: ([Float], [Float]) -> Bool
    ) -> [SimilarGroup] {
        var used = [Bool](repeating: false, count: stills.count)
        var out: [SimilarGroup] = []
        for i in stills.indices where !used[i] {
            guard let a = features[stills[i].id] else { continue }
            var members = [i]
            used[i] = true
            var j = i + 1
            while j < stills.count, stills[j].date.timeIntervalSince(stills[i].date) <= window {
                if !used[j], let b = features[stills[j].id], isSimilar(a.vector, b.vector) {
                    members.append(j)
                    used[j] = true
                }
                j += 1
            }
            guard members.count >= 2 else { continue }
            var best = members[0]
            var bestScore = -Float.infinity
            for m in members {
                let p = stills[m]
                let score = (features[p.id]?.sharpness ?? 0) + Float(min(p.megapixels, 24) / 24 * 18)
                if score > bestScore {
                    bestScore = score
                    best = m
                }
            }
            let ids = members.map { stills[$0].id }
            let sharpness = Dictionary(uniqueKeysWithValues: ids.compactMap { id in
                features[id].map { (id, $0.sharpness) }
            })
            out.append(SimilarGroup(ids: ids, bestID: stills[best].id, sharpnessByID: sharpness))
        }
        // Stable: equal sizes keep capture order.
        return out.enumerated().sorted { $0.element.ids.count != $1.element.ids.count ? $0.element.ids.count > $1.element.ids.count : $0.offset < $1.offset }.map(\.element)
    }

    /// Stills of [photos], oldest first (what ``cluster(_:features:isSimilar:)`` wants).
    public static func stills(_ photos: [Photo]) -> [Photo] {
        photos.filter { !$0.isVideo }.enumerated().sorted {
            $0.element.date != $1.element.date ? $0.element.date < $1.element.date : $0.offset < $1.offset
        }.map(\.element)
    }

    /// Laplacian standard deviation of a [side] × [side] luma patch (0...255 values).
    public static func sharpness(luma: [Float], side s: Int) -> Float {
        guard s >= 3, luma.count >= s * s else { return 0 }
        var sum = 0.0, sumSq = 0.0
        var n = 0
        for y in 1..<(s - 1) {
            for x in 1..<(s - 1) {
                let c = luma[y * s + x]
                let lap = Double(4 * c - luma[(y - 1) * s + x] - luma[(y + 1) * s + x] - luma[y * s + x - 1] - luma[y * s + x + 1])
                sum += lap
                sumSq += lap * lap
                n += 1
            }
        }
        let mean = sum / Double(n)
        return Float(max(sumSq / Double(n) - mean * mean, 0).squareRoot())
    }

    /// The image scaled to [side] × [side] luma (Rec. 601 weights, like Android).
    public static func luma(_ image: CGImage, side: Int = 64) -> [Float] {
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        var out = [Float](repeating: 0, count: side * side)
        for i in 0..<(side * side) {
            out[i] = 0.299 * Float(rgba[i * 4]) + 0.587 * Float(rgba[i * 4 + 1]) + 0.114 * Float(rgba[i * 4 + 2])
        }
        return out
    }

    /// Cosine similarity of two L2-normalised vectors (their dot product).
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        var dot: Float = 0
        for i in a.indices { dot += a[i] * b[i] }
        return dot
    }

    public static func l2Normalized(_ v: [Float]) -> [Float] {
        let norm = max(v.reduce(0) { $0 + $1 * $1 }.squareRoot(), 1e-6)
        return v.map { $0 / norm }
    }

    /// 8-bit form for the disk cache (Android's format: round(v·127), clamped).
    public static func quantize(_ v: [Float]) -> [Int8] {
        v.map { Int8(max(-127, min(127, ($0 * 127).rounded()))) }
    }

    public static func dequantize(_ q: [Int8]) -> [Float] {
        l2Normalized(q.map { Float($0) / 127 })
    }
}
