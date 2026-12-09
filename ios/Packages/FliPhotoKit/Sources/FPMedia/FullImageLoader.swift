import CoreGraphics
import Foundation

/// Full-quality images for the photo detail.
///
/// iCloud rule (decided): wheels, books and grids only ever use what is on the device
/// (``ThumbnailLoader``). Only here, when the user zooms into a photo, may the original be
/// downloaded from iCloud: with progress, cancellable (cancel the `Task`), and only while the
/// 设置 switch (`AtelierStore.iCloudOriginalsEnabled`, read through [allowsNetwork]) is on.
/// FliPhoto itself contains no networking code; PhotoKit does the download.
@MainActor
public final class FullImageLoader {
    public struct Result: Sendable {
        public var image: CGImage
        /// False when only a reduced local copy was available (original in iCloud, not downloaded).
        public var isFullQuality: Bool
    }

    public let source: any MediaSource
    private let allowsNetwork: @MainActor () -> Bool

    /// Longest side of a zoom original (a 48 MP photo decoded whole is ~190 MB).
    public static let defaultMaxPixels: CGFloat = 4096

    public init(source: any MediaSource, allowsNetwork: @escaping @MainActor () -> Bool) {
        self.source = source
        self.allowsNetwork = allowsNetwork
    }

    /// The best local image fitting [pixelSize] (the detail before zooming). Never downloads.
    public func screenImage(_ id: String, pixelSize: CGSize) async throws -> Result {
        try await load(MediaImageRequest(id: id, targetPixels: pixelSize, mode: .fit, quality: .full(allowNetwork: false)), progress: nil)
    }

    /// The original for zooming, up to [maxPixels] on its longest side. Downloads from iCloud when
    /// allowed; [progress] (0...1, main actor) reports the download. Cancel the calling task to stop.
    public func original(_ id: String, maxPixels: CGFloat = FullImageLoader.defaultMaxPixels,
                         progress: (@MainActor (Double) -> Void)? = nil) async throws -> Result {
        let request = MediaImageRequest(id: id, targetPixels: CGSize(width: maxPixels, height: maxPixels), mode: .fit,
                                        quality: .full(allowNetwork: allowsNetwork()))
        let report: (@Sendable (Double) -> Void)? = progress.map { p in
            let box = UncheckedSendable(p)
            return { value in DispatchQueue.main.async { MainActor.assumeIsolated { box.value(value) } } }
        }
        return try await load(request, progress: report)
    }

    private func load(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?) async throws -> Result {
        let pending = PendingResult()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Result, any Error>) in
                pending.attach(cont)
                DispatchQueue.global(qos: .userInitiated).async { [source] in
                    guard !pending.isCancelled else { return }
                    let token = source.requestImage(request, progress: progress) { result in
                        guard result.isFinal else { return }
                        if let image = result.image {
                            pending.finish(.success(Result(image: image, isFullQuality: !result.isInCloud && !result.isDegraded)))
                        } else {
                            pending.finish(.failure(result.error ?? MediaError.unavailable))
                        }
                    }
                    pending.setToken(token)
                }
            }
        } onCancel: {
            pending.cancel()
        }
    }
}

/// Resumes a continuation exactly once, from a result, or with CancellationError on cancel.
final class PendingResult: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<FullImageLoader.Result, any Error>?
    private var token: MediaRequestToken?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func attach(_ c: CheckedContinuation<FullImageLoader.Result, any Error>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            c.resume(throwing: CancellationError())
            return
        }
        cont = c
        lock.unlock()
    }

    func setToken(_ t: MediaRequestToken) {
        lock.lock()
        let cancelNow = cancelled
        if !cancelNow { token = t }
        lock.unlock()
        if cancelNow { t.cancel() }
    }

    func finish(_ result: Swift.Result<FullImageLoader.Result, any Error>) {
        lock.lock()
        let c = cont
        cont = nil
        token = nil
        lock.unlock()
        c?.resume(with: result)
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let c = cont, t = token
        cont = nil
        token = nil
        lock.unlock()
        t?.cancel()
        c?.resume(throwing: CancellationError())
    }
}
