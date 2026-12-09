import CoreGraphics
import Foundation

/// Rounds requested pixel sizes to a few steps so the same photo shown at nearly the same size
/// (a wheel item scaling, two calendar cells) hits one cache entry.
public enum ThumbnailSize {
    /// Longest-side steps, pixels.
    public static let steps: [Int] = [96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048]

    /// Smallest step ≥ the longest side of [pixels] (the largest step beyond it).
    public static func bucket(for pixels: CGSize) -> Int {
        let longest = Int(max(pixels.width, pixels.height).rounded(.up))
        return steps.first { $0 >= longest } ?? steps[steps.count - 1]
    }

    /// Square target for a bucket (`.fill` covers it, `.fit` fits its longest side in it).
    public static func target(_ bucket: Int) -> CGSize { CGSize(width: bucket, height: bucket) }
}

/// A pending thumbnail delivery. Cancel when the cell / layer goes away or is reused.
@MainActor
public final class ThumbnailTicket {
    private var token: MediaRequestToken?
    public private(set) var isCancelled = false

    init(_ token: MediaRequestToken?) { self.token = token }

    fileprivate func attach(_ token: MediaRequestToken) {
        if isCancelled { token.cancel() }
        else { self.token = token }
    }

    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        token?.cancel()
        token = nil
    }
}

/// Thumbnails for the engines and grids: memory-cached `CGImage`s at a few bucketed sizes,
/// cancellable, with a PhotoKit prefetch window. **Never touches the network** (an iCloud-only
/// photo shows the reduced copy the device keeps).
///
///     ticket = thumbnails.request(photo.id, pixelSize: CGSize(width: 300, height: 400)) { image, final in
///         layer.contents = image
///     }
///
/// A cached image (the same or a larger bucket) is delivered **synchronously** before `request`
/// returns, so a reused layer never flashes empty.
@MainActor
public final class ThumbnailLoader {
    public let source: any MediaSource
    private let cache = NSCache<NSString, ImageBox>()

    /// - Parameter costLimit: bytes of decoded pixels kept (default 160 MB; NSCache also evicts
    ///   under memory pressure).
    public init(source: any MediaSource, costLimit: Int = 160 << 20) {
        self.source = source
        cache.totalCostLimit = costLimit
    }

    /// Requests a thumbnail of at least [pixelSize] (pixels). [deliver] may run twice: a quick
    /// degraded image (`isFinal == false`), then the final one.
    @discardableResult
    public func request(_ id: String, pixelSize: CGSize, mode: ImageContentMode = .fill,
                        deliver: @escaping @MainActor (CGImage, _ isFinal: Bool) -> Void) -> ThumbnailTicket {
        requestResult(id, pixelSize: pixelSize, mode: mode) { image, isFinal in
            if let image { deliver(image, isFinal) }
        }
    }

    /// Starts the detail placeholder's PhotoKit lookup off the main thread.
    public func requestDetailPlaceholder(_ id: String, pixelSize: CGSize,
                                         deliver: @escaping @MainActor (CGImage) -> Void) -> ThumbnailTicket {
        requestResult(id, pixelSize: pixelSize, mode: .fit, inBackground: true) { image, _ in
            if let image { deliver(image) }
        }
    }

    private func requestResult(_ id: String, pixelSize: CGSize, mode: ImageContentMode, inBackground: Bool = false,
                               deliver: @escaping @MainActor (CGImage?, Bool) -> Void) -> ThumbnailTicket {
        let bucket = ThumbnailSize.bucket(for: pixelSize)
        if let hit = cached(id, bucket: bucket, mode: mode) {
            deliver(hit, true)
            return ThumbnailTicket(nil)
        }
        let ref = TicketRef()
        let ticket = ThumbnailTicket(nil)
        ref.ticket = ticket
        let key = Self.keyString(id, bucket, mode)
        let deliverBox = UncheckedSendable(deliver)
        let request = MediaImageRequest(id: id, targetPixels: ThumbnailSize.target(bucket), mode: mode, quality: .thumbnail)
        let receive: @Sendable (MediaImageResult) -> Void = { [weak self] result in
            guard result.image != nil || result.isFinal else { return }
            let isFinal = result.isFinal
            let image = result.image
            let work: @MainActor @Sendable () -> Void = {
                guard ref.ticket?.isCancelled != true else { return }
                if isFinal, let image { self?.store(ImageBox(image), key: key as NSString) }
                deliverBox.value(image, isFinal)
            }
            if Thread.isMainThread { MainActor.assumeIsolated(work) } else { DispatchQueue.main.async(execute: work) }
        }
        if inBackground {
            DispatchQueue.global(qos: .userInitiated).async { [source] in
                let token = source.requestImage(request, progress: nil, handler: receive)
                DispatchQueue.main.async { ticket.attach(token) }
            }
        } else {
            ticket.attach(source.requestImage(request, progress: nil, handler: receive))
        }
        return ticket
    }

    /// Async form: the final image, or nil.
    public func image(_ id: String, pixelSize: CGSize, mode: ImageContentMode = .fill) async -> CGImage? {
        let once = OnceBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                guard !Task.isCancelled else { cont.resume(returning: nil); return }
                once.cont = cont
                let ticket = requestResult(id, pixelSize: pixelSize, mode: mode) { image, isFinal in
                    if let image { once.fallback = image }
                    if isFinal { once.finish(once.fallback) }
                }
                if once.cont != nil {
                    once.ticket = ticket
                    // Some iCloud-only thumbnails stop at a degraded delivery.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak once] in
                        guard let once else { return }
                        once.finish(once.fallback, cancelRequest: true)
                    }
                }
            }
        } onCancel: {
            DispatchQueue.main.async { once.finish(nil, cancelRequest: true) }
        }
    }

    /// The cached image for [id] at this size or larger, if any.
    public func cached(_ id: String, pixelSize: CGSize, mode: ImageContentMode = .fill) -> CGImage? {
        cached(id, bucket: ThumbnailSize.bucket(for: pixelSize), mode: mode)
    }

    /// The largest uncropped thumbnail already in memory, even if below the new display size.
    public func bestFitCached(_ id: String) -> CGImage? {
        ThumbnailSize.steps.compactMap { cache.object(forKey: Self.key(id, $0, .fit))?.image }
            .max { max($0.width, $0.height) < max($1.width, $1.height) }
    }

    /// Warms the PhotoKit cache for items about to be shown (the wheel's next few, the next spread).
    public func prefetch(_ ids: [String], pixelSize: CGSize, mode: ImageContentMode = .fill) {
        source.startCaching(ids, targetPixels: ThumbnailSize.target(ThumbnailSize.bucket(for: pixelSize)), mode: mode)
    }

    public func cancelPrefetch(_ ids: [String], pixelSize: CGSize, mode: ImageContentMode = .fill) {
        source.stopCaching(ids, targetPixels: ThumbnailSize.target(ThumbnailSize.bucket(for: pixelSize)), mode: mode)
    }

    public func cancelAllPrefetch() { source.stopCachingAll() }

    /// Drops every cached image (memory warning, library reset).
    public func purge() { cache.removeAllObjects() }

    /// Drops cached images of [ids] (edited or deleted photos).
    public func evict(_ ids: some Sequence<String>) {
        for id in ids {
            for step in ThumbnailSize.steps {
                for mode in [ImageContentMode.fill, .fit] { cache.removeObject(forKey: Self.key(id, step, mode)) }
            }
        }
    }

    private func cached(_ id: String, bucket: Int, mode: ImageContentMode) -> CGImage? {
        for step in ThumbnailSize.steps where step >= bucket {
            if let box = cache.object(forKey: Self.key(id, step, mode)) { return box.image }
        }
        return nil
    }

    private func store(_ box: ImageBox, key: NSString) {
        cache.setObject(box, forKey: key, cost: box.image.bytesPerRow * box.image.height)
    }

    private static func key(_ id: String, _ bucket: Int, _ mode: ImageContentMode) -> NSString {
        keyString(id, bucket, mode) as NSString
    }

    private static func keyString(_ id: String, _ bucket: Int, _ mode: ImageContentMode) -> String {
        "\(id)|\(bucket)|\(mode == .fill ? "f" : "t")"
    }
}

/// Weak link from a request's handler to its ticket (set after the request starts).
final class TicketRef: @unchecked Sendable {
    @MainActor weak var ticket: ThumbnailTicket?
}

@MainActor
final class OnceBox: Sendable {
    var cont: CheckedContinuation<CGImage?, Never>?
    var ticket: ThumbnailTicket?
    var fallback: CGImage?

    func finish(_ image: CGImage?, cancelRequest: Bool = false) {
        guard let continuation = cont else { return }
        cont = nil
        if cancelRequest { ticket?.cancel() }
        ticket = nil
        fallback = nil
        continuation.resume(returning: image)
    }
}

final class ImageBox: NSObject, Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
