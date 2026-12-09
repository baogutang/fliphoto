#if canImport(UIKit)
import FPMedia
import FPStage
import UIKit

/// Point sizes and content are part of the key so a resized window or an edited cover cannot
/// receive the result from a request for an older slot binding.
final class HomeArtworkKey: NSObject, Sendable {
    let bookID: String
    let loaderID: ObjectIdentifier
    let cover: CoverContent
    let label: String
    let itemSize: CGSize
    let labelSize: CGSize
    let scale: CGFloat
    let labelFontSize: CGFloat

    init(bookID: String, loaderID: ObjectIdentifier, cover: CoverContent, label: String, itemSize: CGSize, labelSize: CGSize,
         scale: CGFloat, labelFontSize: CGFloat) {
        self.bookID = bookID
        self.loaderID = loaderID
        self.cover = cover
        self.label = label
        self.itemSize = itemSize
        self.labelSize = labelSize
        self.scale = scale
        self.labelFontSize = labelFontSize
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(bookID)
        hasher.combine(loaderID)
        hasher.combine(cover)
        hasher.combine(label)
        hasher.combine(itemSize)
        hasher.combine(labelSize)
        hasher.combine(scale)
        hasher.combine(labelFontSize)
        return hasher.finalize()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HomeArtworkKey else { return false }
        return self === other || (bookID == other.bookID && loaderID == other.loaderID && cover == other.cover && label == other.label
            && itemSize == other.itemSize && labelSize == other.labelSize && scale == other.scale
            && labelFontSize == other.labelFontSize)
    }

    func renderLabel() -> CGImage? {
        let makeStyle: (CGFloat) -> StageType.Style = Int(label) != nil
            ? { StageType.numeral(size: $0) } : { StageType.title(size: $0) }
        let ink = Stage.paper.ink.cgColor
        let metrics = StageText.metrics(StageText.line(label, style: makeStyle(labelFontSize), color: ink))
        let factor = min(1, labelSize.width * 0.94 / max(1, metrics.width), labelSize.height / max(1, metrics.height))
        let line = StageText.line(label, style: makeStyle(labelFontSize * factor), color: ink)
        return StageRaster.image(size: labelSize, scale: scale) { ctx in
            StageText.draw(line, centeredIn: CGRect(origin: .zero, size: labelSize), context: ctx)
        }
    }
}

final class HomeArtwork: NSObject, Sendable {
    let label: CGImage?
    let cover: CGImage?
    let complete: Bool

    init(label: CGImage?, cover: CGImage?, complete: Bool) {
        self.label = label
        self.cover = cover
        self.complete = complete
    }

    var cost: Int {
        (label.map { $0.bytesPerRow * $0.height } ?? 0) + (cover.map { $0.bytesPerRow * $0.height } ?? 0)
    }
}

/// Bounded artwork cache and work queue. The main thread only binds prepared images or schedules
/// jobs. The queue includes a few slots on each side of the wheel as well as the visible ones.
@MainActor
final class HomeArtworkLoader {
    let thumbnails: ThumbnailLoader
    var onDelivery: ((HomeArtworkKey, HomeArtwork) -> Void)?
    private let cache = NSCache<HomeArtworkKey, HomeArtwork>()
    private var desired: [HomeArtworkKey] = []
    private var jobs: [HomeArtworkKey: Task<Void, Never>] = [:]
    private var completed: Set<HomeArtworkKey> = []

    init(thumbnails: ThumbnailLoader) {
        self.thumbnails = thumbnails
        cache.totalCostLimit = 40 * 1024 * 1024
        cache.countLimit = 24
    }

    func cached(_ key: HomeArtworkKey) -> HomeArtwork? { cache.object(forKey: key) }

    func allowRetry(_ key: HomeArtworkKey) { completed.remove(key) }

    func update(_ keys: [HomeArtworkKey]) {
        desired = keys
        completed.formIntersection(keys)
        if keys.isEmpty {
            for job in jobs.values { job.cancel() }
            jobs.removeAll(keepingCapacity: true)
            return
        }
        pump()
    }

    private func pump() {
        for key in desired {
            guard jobs.count < 3 else { return }
            guard jobs[key] == nil, !completed.contains(key), cached(key)?.complete != true else { continue }
            jobs[key] = Task { [weak self] in await self?.load(key) }
        }
    }

    private func load(_ key: HomeArtworkKey) async {
        guard !Task.isCancelled else { return }
        let photo = key.cover.photo
        let faceSize = ClosedCoverGeometry(size: key.itemSize, thickness: key.cover.thickness).face.size
        let pixels = photo.map { CoverRenderer.thumbnailPixels(photo: $0, size: faceSize, scale: key.scale) }
        let existingPhoto = photo.flatMap { photo in pixels.flatMap { thumbnails.cached(photo.id, pixelSize: $0, mode: .fit) } }
        let existing = cached(key)
        var artwork: HomeArtwork
        if let existing, existingPhoto == nil {
            artwork = existing
        } else {
            artwork = await Task.detached(priority: .userInitiated) {
                HomeArtwork(label: key.renderLabel(),
                            cover: CoverRenderer.closedBook(key.cover, photo: existingPhoto, size: key.itemSize, scale: key.scale),
                            complete: photo == nil || existingPhoto != nil)
            }.value
            guard !Task.isCancelled else { return }
            store(artwork, for: key)
        }
        if !artwork.complete, let photo, let pixels {
            let image = await thumbnails.image(photo.id, pixelSize: pixels, mode: .fit)
            guard !Task.isCancelled else { return }
            let fallback = artwork
            artwork = await Task.detached(priority: .userInitiated) {
                let cover = image.flatMap { CoverRenderer.closedBook(key.cover, photo: $0, size: key.itemSize, scale: key.scale) }
                return HomeArtwork(label: fallback.label, cover: cover ?? fallback.cover, complete: cover != nil)
            }.value
            guard !Task.isCancelled else { return }
            store(artwork, for: key)
        }
        if desired.contains(key) { completed.insert(key) }
        jobs[key] = nil
        pump()
    }

    private func store(_ artwork: HomeArtwork, for key: HomeArtworkKey) {
        cache.setObject(artwork, forKey: key, cost: artwork.cost)
        onDelivery?(key, artwork)
    }
}
#endif
