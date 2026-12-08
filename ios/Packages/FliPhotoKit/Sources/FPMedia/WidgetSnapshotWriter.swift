import CoreGraphics
import FPCore
import Foundation
import ImageIO
import os

/// Encodes and downsamples widget images completely off the main thread using CoreGraphics & ImageIO.
public enum WidgetImageEncoder {
    private static let jpegUTI = "public.jpeg"

    /// Scales `image` so its longest edge is at most `maxLongEdge` pixels, then compresses to JPEG
    /// fitting within `maxBytes` (default 300 KB).
    public static func encodeJPEG(
        _ image: CGImage,
        maxLongEdge: Int = WidgetMemoryConfig.maxLongEdgePixels,
        maxBytes: Int = WidgetMemoryConfig.maxJPEGBytes
    ) -> Data? {
        let base = downscaleIfNeeded(image, maxLongEdge: maxLongEdge)
        let qualities: [CGFloat] = [0.82, 0.72, 0.62, 0.50, 0.38]
        var smallest: Data?
        for q in qualities {
            guard let data = jpegData(base, quality: q) else { continue }
            smallest = data
            if data.count <= maxBytes { return data }
        }

        // Still over budget (rare high-frequency detail): shrink dimensions once more and retry.
        let reducedEdge = max(320, Int(Double(maxLongEdge) * 0.72))
        let smaller = downscaleIfNeeded(base, maxLongEdge: reducedEdge)
        for q in [CGFloat(0.55), 0.42, 0.30] {
            guard let data = jpegData(smaller, quality: q) else { continue }
            smallest = data
            if data.count <= maxBytes { return data }
        }
        return smallest
    }

    /// Memory-efficient ImageIO thumbnail decode from disk for the widget extension (~30 MB limit).
    public static func downsampleImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceShouldCache: false,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func downscaleIfNeeded(_ image: CGImage, maxLongEdge: Int) -> CGImage {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxLongEdge, maxLongEdge > 0, w > 0, h > 0 else { return image }
        let scale = Double(maxLongEdge) / Double(longest)
        let targetW = max(1, Int((Double(w) * scale).rounded()))
        let targetH = max(1, Int((Double(h) * scale).rounded()))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return ctx.makeImage() ?? image
    }

    private static func jpegData(_ image: CGImage, quality: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, jpegUTI as CFString, 1, nil) else { return nil }
        let props = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, image, props)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

/// Reads and writes the widget snapshot folder (`MemoriesWidget/manifest.json` + `images/*.jpg`).
public struct WidgetSnapshotStore: Sendable {
    public let rootDirectory: URL
    public var manifestURL: URL { rootDirectory.appendingPathComponent(WidgetMemoryConfig.manifestFileName, isDirectory: false) }
    public var imagesDirectoryURL: URL { rootDirectory.appendingPathComponent(WidgetMemoryConfig.imagesDirectoryName, isDirectory: true) }

    public init(containerURL: URL) {
        self.rootDirectory = containerURL.appendingPathComponent(WidgetMemoryConfig.directoryName, isDirectory: true)
    }

    /// Returns a store backed by the shared App Group container, or `nil` if the App Group is
    /// unavailable (for example after third-party re-signing).
    public static func appGroupStore(groupID: String = WidgetMemoryConfig.appGroupID) -> WidgetSnapshotStore? {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            return nil
        }
        return WidgetSnapshotStore(containerURL: url)
    }

    public func imageURL(for fileName: String) -> URL {
        imagesDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    public func imageExists(_ fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: imageURL(for: fileName).path)
    }

    public func loadManifest() -> WidgetMemoryManifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        return try? WidgetMemoryManifest.decoded(from: data)
    }

    public func writeImage(_ data: Data, fileName: String) throws {
        try FileManager.default.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
        try data.write(to: imageURL(for: fileName), options: .atomic)
    }

    public func writeManifest(_ manifest: WidgetMemoryManifest) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let data = try manifest.encoded()
        try data.write(to: manifestURL, options: .atomic)
    }

    public func pruneUnusedImages(keeping activeFileNames: Set<String>) {
        let referenced = loadManifest()?.days.flatMap { $0.items.map(\.imageFileName) } ?? []
        let keep = activeFileNames.union(referenced)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: imagesDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents where !keep.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Stable, filesystem-safe filename for a photo version (`id` + `modified` timestamp).
    public static func imageFileName(for photo: Photo) -> String {
        let modifiedMillis = Int64(((photo.modified ?? photo.date).timeIntervalSince1970 * 1000).rounded())
        let key = "\(photo.id)#\(modifiedMillis)"
        let (h1, h2) = fnv1a128(key)
        return String(format: "%016llx%016llx.jpg", h1, h2)
    }

    private static func fnv1a128(_ string: String) -> (UInt64, UInt64) {
        var h1: UInt64 = 0xcbf2_9ce4_8422_2325
        var h2: UInt64 = 0x8422_2325_cbf2_9ce4
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for byte in string.utf8 {
            h1 ^= UInt64(byte)
            h1 &*= prime
            h2 ^= UInt64(byte &+ 0x5a)
            h2 = (h2 &* prime) ^ (h1 >> 29)
        }
        return (h1, h2)
    }
}

/// Serializes shared files and invalidates older writes as soon as a new sync is scheduled.
public final class WidgetSnapshotPublication: Sendable {
    private let latest = LockedBox(0)

    public init() {}

    public func next() -> Generation {
        latest.withLock { value in
            value &+= 1
            return Generation(publication: self, number: value)
        }
    }

    public struct Generation: Sendable {
        fileprivate let publication: WidgetSnapshotPublication
        fileprivate let number: Int

        fileprivate func perform(_ write: () throws -> Bool) rethrows -> Bool {
            try publication.latest.withLock { latest in
                guard latest == number, !Task.isCancelled else { return false }
                return try write()
            }
        }
    }
}

/// Builds the 14-day widget snapshot and writes JPEGs + JSON manifest to the shared store off the main thread.
public enum WidgetSnapshotGenerator {
    private static let log = Logger(subsystem: "app.fliphoto", category: "widget")

    /// Generates and writes the snapshot. Returns `true` if the manifest changed and timelines should reload.
    /// Errors are logged and swallowed so widget syncing never disrupts the app.
    @discardableResult
    public static func writeSnapshot(
        photos: [Photo],
        access: LibraryAccess,
        isDemo: Bool,
        source: any MediaSource,
        store: WidgetSnapshotStore,
        now: Date = Date(),
        calendar: PhotoCalendar = .current,
        generation: WidgetSnapshotPublication.Generation? = nil,
        clearOnly: Bool = false
    ) async -> Bool {
        let accessState: WidgetLibraryAccessState = switch access {
        case .full: .authorized
        case .limited: .limited
        case .notDetermined, .denied, .restricted: .noAccess
        }

        func publish(_ write: () throws -> Bool) rethrows -> Bool {
            if let generation { return try generation.perform(write) }
            return try write()
        }
        var previous = store.loadManifest()
        var cleared = false
        var shouldClear = clearOnly || !access.canRead || (access == .limited && previous?.access == .authorized)
        #if canImport(UIKit) && canImport(Photos)
        if access == .limited, let previous, !shouldClear {
            let ids = Set(previous.days.flatMap { $0.items.map(\.assetID) })
            shouldClear = WidgetPhotoKitFallback.accessibleIDs(Array(ids)) != ids
        }
        #endif
        if shouldClear {
            let manifest = WidgetMemoryManifest(
                generatedAt: now,
                access: accessState,
                isDemo: isDemo,
                days: []
            )
            do {
                cleared = try publish {
                    let changed = store.loadManifest()?.hasSameContent(as: manifest) != true
                    if changed { try store.writeManifest(manifest) }
                    store.pruneUnusedImages(keeping: [])
                    return changed
                }
                if clearOnly || !access.canRead { return cleared }
                previous = store.loadManifest()
            } catch {
                log.error("failed to write no-access widget manifest: \(String(describing: error), privacy: .public)")
                return false
            }
        }

        let selections = MemoryWidgetSelector.schedule(
            photos: photos,
            startingOn: now,
            days: WidgetMemoryConfig.scheduleDays,
            calendar: calendar,
            limit: WidgetMemoryConfig.maxPhotosPerDay
        )

        // Collect unique photos referenced across the 14-day window.
        var uniquePhotos: [String: Photo] = [:]
        for day in selections {
            for candidate in day.items where uniquePhotos[candidate.photo.id] == nil {
                uniquePhotos[candidate.photo.id] = candidate.photo
            }
        }
        #if canImport(UIKit) && canImport(Photos)
        if access == .limited {
            let visible = WidgetPhotoKitFallback.accessibleIDs(Array(uniquePhotos.keys))
            uniquePhotos = uniquePhotos.filter { visible.contains($0.key) }
        }
        #endif

        var availableFiles: [String: String] = [:]
        let targetSize = CGSize(
            width: WidgetMemoryConfig.maxLongEdgePixels,
            height: WidgetMemoryConfig.maxLongEdgePixels
        )

        for (id, photo) in uniquePhotos {
            if Task.isCancelled { return false }
            let fileName = WidgetSnapshotStore.imageFileName(for: photo)
            if store.imageExists(fileName) {
                availableFiles[id] = fileName
                continue
            }
            guard let cgImage = await fetchImageOffMain(id: id, targetPixels: targetSize, source: source),
                  let jpeg = WidgetImageEncoder.encodeJPEG(cgImage) else {
                continue
            }
            do {
                guard try publish({
                    try store.writeImage(jpeg, fileName: fileName)
                    return true
                }) else { return cleared }
                availableFiles[id] = fileName
            } catch {
                log.error("failed to write widget JPEG \(fileName, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }

        if Task.isCancelled { return false }

        var activeFiles = Set<String>()
        let manifestDays: [WidgetMemoryDay] = selections.map { selection in
            let items: [WidgetMemoryItem] = selection.items.compactMap { candidate in
                guard let fileName = availableFiles[candidate.photo.id] else { return nil }
                activeFiles.insert(fileName)
                return WidgetMemoryItem(
                    assetID: candidate.photo.id,
                    takenDate: candidate.takenDate.isoString,
                    year: candidate.takenDate.year,
                    month: candidate.takenDate.month,
                    day: candidate.takenDate.day,
                    yearsAgo: candidate.yearsAgo,
                    imageFileName: fileName
                )
            }
            let effectiveKind: MemorySelectionKind = items.isEmpty ? .empty : selection.kind
            return WidgetMemoryDay(date: selection.targetDate.isoString, kind: effectiveKind, items: items)
        }

        let manifest = WidgetMemoryManifest(
            generatedAt: now,
            access: accessState,
            isDemo: isDemo,
            days: manifestDays
        )

        if let previous, previous.hasSameContent(as: manifest),
           activeFiles.allSatisfy({ store.imageExists($0) }) {
            return cleared
        }

        do {
            let written = try publish {
                try store.writeManifest(manifest)
                store.pruneUnusedImages(keeping: activeFiles)
                return true
            }
            return written || cleared
        } catch {
            log.error("failed to write widget manifest: \(String(describing: error), privacy: .public)")
            return cleared
        }
    }

    private static func fetchImageOffMain(
        id: String,
        targetPixels: CGSize,
        source: any MediaSource
    ) async -> CGImage? {
        // Prefer high-quality local fit first (never network); fall back to local thumbnail for iCloud-only assets.
        if let image = await requestOnce(
            MediaImageRequest(id: id, targetPixels: targetPixels, mode: .fit, quality: .full(allowNetwork: false)),
            source: source
        ) {
            return image
        }
        return await requestOnce(
            MediaImageRequest(id: id, targetPixels: targetPixels, mode: .fit, quality: .thumbnail),
            source: source
        )
    }

    private static func requestOnce(_ request: MediaImageRequest, source: any MediaSource) async -> CGImage? {
        await withCheckedContinuation { continuation in
            let state = LockedBox(ContinuationState(continuation: continuation))
            let token = source.requestImage(request, progress: nil) { result in
                if let image = result.image {
                    let cont = state.withLock { s -> CheckedContinuation<CGImage?, Never>? in
                        s.fallback = image
                        if result.isFinal {
                            let c = s.continuation
                            s.continuation = nil
                            return c
                        }
                        return nil
                    }
                    cont?.resume(returning: image)
                } else if result.isFinal {
                    let pair = state.withLock { s -> (CheckedContinuation<CGImage?, Never>?, CGImage?) in
                        let c = s.continuation
                        s.continuation = nil
                        return (c, s.fallback)
                    }
                    pair.0?.resume(returning: pair.1)
                }
            }
            // Safety guard in case an iCloud thumbnail only delivers a degraded frame.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0) {
                let pair = state.withLock { s -> (CheckedContinuation<CGImage?, Never>?, CGImage?) in
                    let c = s.continuation
                    s.continuation = nil
                    return (c, s.fallback)
                }
                if let cont = pair.0 {
                    token.cancel()
                    cont.resume(returning: pair.1)
                }
            }
        }
    }

    private struct ContinuationState {
        var continuation: CheckedContinuation<CGImage?, Never>?
        var fallback: CGImage?
    }
}
