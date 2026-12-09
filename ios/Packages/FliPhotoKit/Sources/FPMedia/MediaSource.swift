import AVFoundation
import CoreGraphics
import FPCore
import Foundation

/// Photo library permission, platform neutral (mirrors `PHAuthorizationStatus` for `.readWrite`).
public enum LibraryAccess: String, Sendable, Hashable {
    /// Never asked.
    case notDetermined
    /// Everything.
    case full
    /// Only the photos the user picked ("仅部分照片"). Works like ``full`` on that subset.
    case limited
    /// Refused in the prompt or in Settings.
    case denied
    /// Blocked by parental controls / MDM; the user cannot change it.
    case restricted

    /// The library can be read.
    public var canRead: Bool { self == .full || self == .limited }
}

/// How an image fills its target.
public enum ImageContentMode: Sendable, Hashable {
    /// Covers the target (cropping), like a wheel cover or a calendar cell.
    case fill
    /// Fits inside the target, like the photo detail.
    case fit
}

/// What to fetch for one image request.
public struct MediaImageRequest: Sendable, Hashable {
    public enum Quality: Sendable, Hashable {
        /// Thumbnails for wheels, books, grids: fast, possibly a degraded image first, and **never
        /// from the network** (an iCloud-only photo shows the low-resolution copy the device keeps).
        case thumbnail
        /// The photo detail: best quality up to the target size. Downloads the iCloud original only
        /// when [allowNetwork] (the 设置 switch) says so.
        case full(allowNetwork: Bool)
    }

    public var id: String
    /// Target size in pixels (points × screen scale).
    public var targetPixels: CGSize
    public var mode: ImageContentMode
    public var quality: Quality

    public init(id: String, targetPixels: CGSize, mode: ImageContentMode = .fill, quality: Quality = .thumbnail) {
        self.id = id
        self.targetPixels = targetPixels
        self.mode = mode
        self.quality = quality
    }

    public var allowsNetwork: Bool {
        if case .full(let allow) = quality { return allow }
        return false
    }
}

/// One delivery of an image request. A request can deliver more than once (a fast degraded
/// image, then the final one); the last delivery has ``isFinal``.
public struct MediaImageResult: Sendable {
    /// Upright (orientation already applied), sRGB-ish, ready for `CALayer.contents`.
    public var image: CGImage?
    /// Not the requested quality yet (more to come unless ``isFinal``).
    public var isDegraded: Bool
    /// The full-quality original is only in iCloud and was not downloaded.
    public var isInCloud: Bool
    /// No more deliveries for this request.
    public var isFinal: Bool
    public var error: (any Error)?

    public init(image: CGImage?, isDegraded: Bool = false, isInCloud: Bool = false, isFinal: Bool = true, error: (any Error)? = nil) {
        self.image = image
        self.isDegraded = isDegraded
        self.isInCloud = isInCloud
        self.isFinal = isFinal
        self.error = error
    }
}

/// Cancels an in-flight request. Cancelling twice, or after completion, does nothing.
public final class MediaRequestToken: Sendable {
    private let state: LockedBox<(@Sendable () -> Void)?>

    public init(_ cancel: @escaping @Sendable () -> Void) { state = LockedBox(cancel) }

    /// A token for a request that already completed.
    public static var done: MediaRequestToken { MediaRequestToken {} }

    public func cancel() {
        let action = state.withLock { value -> (@Sendable () -> Void)? in
            defer { value = nil }
            return value
        }
        action?()
    }
}

/// A library change, with the whole new list (newest first) and what changed.
public struct MediaLibraryChange: Sendable {
    public var items: [Photo]
    public var removed: Set<String>
    public var inserted: Set<String>
    /// Same id, new facts (favourite toggled, edited, date changed).
    public var changed: Set<String>

    public init(items: [Photo], removed: Set<String> = [], inserted: Set<String> = [], changed: Set<String> = []) {
        self.items = items
        self.removed = removed
        self.inserted = inserted
        self.changed = changed
    }
}

public enum MediaError: Error, Sendable, Equatable {
    case notAuthorized
    case notFound(String)
    case unavailable
}

/// Where photos come from: the system library (`PhotoKitSource`) or the generated demo album
/// (`DemoSource`). Everything above (library state, thumbnails, deletion) talks to this only.
///
/// Implementations are thread-safe; handlers may be called on any thread.
public protocol MediaSource: AnyObject, Sendable {
    /// Current permission, without prompting.
    func currentAccess() -> LibraryAccess
    /// Prompts if never asked; returns the answer.
    func requestAccess() async -> LibraryAccess
    /// The whole library, newest first. Empty when not authorised.
    func loadAll() async -> [Photo]
    /// Receives every later change (other apps, iCloud, our own deletes / favourites).
    func setChangeHandler(_ handler: @escaping @Sendable (MediaLibraryChange) -> Void)

    /// Requests one image. [handler] may be called more than once (see ``MediaImageResult``),
    /// possibly synchronously, on any thread.
    func requestImage(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?,
                      handler: @escaping @Sendable (MediaImageResult) -> Void) -> MediaRequestToken
    /// Warms thumbnails of [ids] (PhotoKit caching window). Thumbnail quality, never network.
    func startCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode)
    func stopCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode)
    func stopCachingAll()

    /// Bytes freed if the item is deleted (all its resources), nil if unknown.
    func byteSize(of id: String) async -> Int64?
    /// Moves [ids] to Recently Deleted (系统「最近删除」). The system asks the user to confirm;
    /// returns false if they cancelled. There is no permanent-delete path.
    func delete(_ ids: [String]) async throws -> Bool
    /// Sets the system Photos favourite of [ids].
    func setFavorite(_ ids: [String], _ favorite: Bool) async throws
    /// A player item for a video (photo detail). Streams / downloads from iCloud only if
    /// [allowNetwork]. [completion] runs on the main actor, once (not at all after cancel).
    @MainActor
    func requestPlayerItem(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                           completion: @escaping @MainActor (AVPlayerItem?, (any Error)?) -> Void) -> MediaRequestToken

    /// Writes the item's file (the current edit of a still, the video) into a fresh folder under
    /// the temporary directory, for the share sheet. Downloads from iCloud only if [allowNetwork].
    /// [completion] runs once, on any thread (not at all after cancel). The caller removes the
    /// folder when the share sheet is done (``MediaShareFile/discard()``).
    func exportFile(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                    completion: @escaping @Sendable (Result<MediaShareFile, MediaError>) -> Void) -> MediaRequestToken

    /// Capture details for the info card (camera, lens, exposure), read from the local file.
    /// Never touches the network: an iCloud-only original gives the facts PhotoKit knows (size,
    /// file name) and nil for the rest.
    func details(for id: String) async -> PhotoDetails?
}

/// A temporary copy of one library item, made for sharing.
public struct MediaShareFile: Sendable, Hashable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Deletes the copy (and its private folder).
    public func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// A fresh private folder for one export: `tmp/fliphoto-share/<uuid>/`.
    public static func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fliphoto-share", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// Lets a non-Sendable value cross a concurrency boundary we know is safe (a hand-off to the
/// main queue, an immutable framework object).
public struct UncheckedSendable<Value>: @unchecked Sendable {
    public let value: Value
    public init(_ value: Value) { self.value = value }
}

/// Tiny lock-protected box (no Foundation `Mutex` on the deployment target).
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
