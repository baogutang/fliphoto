import AVFoundation
import CoreGraphics
import FPCore
import Foundation

#if canImport(Photos)
import Photos

extension LibraryAccess {
    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: self = .full
        case .limited: self = .limited
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}
#endif

#if canImport(UIKit) && canImport(Photos)
import Photos
import PhotosUI
import UIKit

/// The system photo library through PhotoKit.
///
/// - One fetch of every image and video, newest first (`creationDate`), kept as the base of
///   incremental updates: `PHPhotoLibraryChangeObserver` changes are applied by index
///   (``LibraryDiff``), never by re-reading, except when a change has moves.
/// - Thumbnails come from a `PHCachingImageManager`, sized in pixels by the caller,
///   **network never allowed**. Full images and videos for the detail page may use the network
///   when the caller says so (the 设置 switch).
/// - Deleting is `PHAssetChangeRequest.deleteAssets` only (the system confirms and moves the items
///   to Recently Deleted). Favourites are `PHAssetChangeRequest.isFavorite`.
public final class PhotoKitSource: NSObject, MediaSource, PHPhotoLibraryChangeObserver, @unchecked Sendable {

    private let manager = PHCachingImageManager()
    private let state = LockedBox(State())
    private let imageDelivery = DispatchQueue(label: "app.fliphoto.photo-images", qos: .userInitiated)

    private struct State {
        var fetch: PHFetchResult<PHAsset>?
        var items: [Photo] = []
        var index: [String: Int] = [:]
        var handler: (@Sendable (MediaLibraryChange) -> Void)?
        var registered = false
        var changeSequence = 0
    }

    public override init() {
        super.init()
        manager.allowsCachingHighQualityImages = false
    }

    deinit {
        if state.withLock({ $0.registered }) { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    }

    // MARK: Access

    public func currentAccess() -> LibraryAccess {
        LibraryAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    public func requestAccess() async -> LibraryAccess {
        LibraryAccess(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    /// Lets a limited-access user change the selection (the app shows its own button for this;
    /// the automatic system alert is off via `PHPhotoLibraryPreventAutomaticLimitedAccessAlert`).
    @available(iOSApplicationExtension, unavailable)
    @MainActor
    public func presentLimitedLibraryPicker(from controller: UIViewController) async {
        _ = await PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }

    // MARK: Library

    public func loadAll() async -> [Photo] {
        guard currentAccess().canRead else { return [] }
        return await Task.detached(priority: .userInitiated) { [self] in fetchAll() }.value
    }

    public func setChangeHandler(_ handler: @escaping @Sendable (MediaLibraryChange) -> Void) {
        state.withLock { $0.handler = handler }
    }

    private func fetchAll() -> [Photo] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.includeAllBurstAssets = true
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let sequence = state.withLock { $0.changeSequence }
        let fetch = PHAsset.fetchAssets(with: options)
        let items = Self.map(fetch)
        let current = state.withLock { s in
            guard s.changeSequence == sequence else { return s.items }
            s.fetch = fetch
            s.items = items
            s.index = Self.index(items)
            return items
        }
        registerIfNeeded()
        return current
    }

    private func registerIfNeeded() {
        let first = state.withLock { s -> Bool in
            defer { s.registered = true }
            return !s.registered
        }
        if first { PHPhotoLibrary.shared().register(self) }
    }

    public func photoLibraryDidChange(_ changeInstance: PHChange) {
        let outcome = state.withLock { s -> (MediaLibraryChange, (@Sendable (MediaLibraryChange) -> Void)?)? in
            guard let fetch = s.fetch, let details = changeInstance.changeDetails(for: fetch) else { return nil }
            let after = details.fetchResultAfterChanges
            var change: MediaLibraryChange?
            if details.hasIncrementalChanges, !details.hasMoves {
                let inserted = (details.insertedIndexes ?? []).map { (index: $0, photo: Self.photo(after.object(at: $0))) }
                let changed = (details.changedIndexes ?? []).map { (index: $0, photo: Self.photo(after.object(at: $0))) }
                change = LibraryDiff.apply(to: s.items, removed: details.removedIndexes ?? [], inserted: inserted,
                                           changed: changed, expectedCount: after.count)?.change
            }
            let result = change ?? LibraryDiff.compare(old: s.items, new: Self.map(after))
            s.fetch = after
            s.items = result.items
            s.index = Self.index(result.items)
            s.changeSequence &+= 1
            return (result, s.handler)
        }
        guard let (change, handler) = outcome,
              !(change.removed.isEmpty && change.inserted.isEmpty && change.changed.isEmpty) else { return }
        handler?(change)
    }

    // MARK: Images

    public func requestImage(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?,
                             handler: @escaping @Sendable (MediaImageResult) -> Void) -> MediaRequestToken {
        guard let asset = asset(for: request.id) else {
            handler(MediaImageResult(image: nil, error: MediaError.notFound(request.id)))
            return .done
        }
        let options: PHImageRequestOptions
        switch request.quality {
        case .thumbnail:
            options = Self.thumbnailOptions()
        case .full(let allowNetwork):
            options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
            options.isNetworkAccessAllowed = allowNetwork
            if let progress {
                options.progressHandler = { value, _, _, _ in progress(value) }
            }
        }
        let cancelled = LockedBox(false)
        let requestID = manager.requestImage(for: asset, targetSize: request.targetPixels,
                                             contentMode: request.mode.photoKit, options: options) { [imageDelivery] image, info in
            if (info?[PHImageCancelledKey] as? Bool) == true { return }
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let error = info?[PHImageErrorKey] as? any Error
            let image = UncheckedSendable(image)
            imageDelivery.async {
                guard !cancelled.withLock({ $0 }) else { return }
                let upright = image.value.flatMap(Self.upright)
                guard !cancelled.withLock({ $0 }) else { return }
                handler(MediaImageResult(image: upright, isDegraded: degraded, isInCloud: inCloud,
                                         isFinal: !degraded, error: error))
            }
        }
        let manager = UncheckedSendable(manager)
        return MediaRequestToken {
            cancelled.withLock { $0 = true }
            manager.value.cancelImageRequest(requestID)
        }
    }

    public func startCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {
        let assets = ids.compactMap(asset(for:))
        guard !assets.isEmpty else { return }
        manager.startCachingImages(for: assets, targetSize: targetPixels, contentMode: mode.photoKit, options: Self.thumbnailOptions())
    }

    public func stopCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {
        let assets = ids.compactMap(asset(for:))
        guard !assets.isEmpty else { return }
        manager.stopCachingImages(for: assets, targetSize: targetPixels, contentMode: mode.photoKit, options: Self.thumbnailOptions())
    }

    public func stopCachingAll() { manager.stopCachingImagesForAllAssets() }

    @MainActor
    public func requestPlayerItem(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                                  completion: @escaping @MainActor (AVPlayerItem?, (any Error)?) -> Void) -> MediaRequestToken {
        guard let asset = asset(for: id), asset.mediaType == .video else {
            completion(nil, MediaError.notFound(id))
            return .done
        }
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = allowNetwork
        if let progress {
            options.progressHandler = { value, _, _, _ in progress(value) }
        }
        let cancelled = LockedBox(false)
        let requestID = manager.requestPlayerItem(forVideo: asset, options: options) { item, info in
            let error = info?[PHImageErrorKey] as? any Error
            let box = UncheckedSendable(item)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !cancelled.withLock({ $0 }) else { return }
                    completion(box.value, error)
                }
            }
        }
        let manager = UncheckedSendable(manager)
        return MediaRequestToken {
            cancelled.withLock { $0 = true }
            manager.value.cancelImageRequest(requestID)
        }
    }

    // MARK: Sharing and details

    public func exportFile(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                           completion: @escaping @Sendable (Result<MediaShareFile, MediaError>) -> Void) -> MediaRequestToken {
        guard let asset = asset(for: id) else {
            completion(.failure(.notFound(id)))
            return .done
        }
        let resources = PHAssetResource.assetResources(for: asset)
        // The current edit if there is one, else the original. Live Photos share their still.
        let preferred: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first,
              let folder = try? MediaShareFile.makeFolder() else {
            completion(.failure(.unavailable))
            return .done
        }
        let url = folder.appendingPathComponent(resource.originalFilename.isEmpty ? "FliPhoto" : resource.originalFilename)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            completion(.failure(.unavailable))
            return .done
        }
        let file = UncheckedSendable(handle)
        let failed = LockedBox(false)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        if let progress { options.progressHandler = { value in progress(value) } }
        let manager = PHAssetResourceManager.default()
        let requestID = manager.requestData(for: resource, options: options, dataReceivedHandler: { chunk in
            do { try file.value.write(contentsOf: chunk) } catch { failed.withLock { $0 = true } }
        }, completionHandler: { error in
            try? file.value.close()
            if let error = error as NSError?, error.domain == PHPhotosErrorDomain, error.code == PHPhotosError.Code.userCancelled.rawValue {
                MediaShareFile(url: url).discard()
                return
            }
            if error != nil || failed.withLock({ $0 }) {
                MediaShareFile(url: url).discard()
                completion(.failure(.unavailable))
            } else {
                completion(.success(MediaShareFile(url: url)))
            }
        })
        let resourceManager = UncheckedSendable(manager)
        return MediaRequestToken { resourceManager.value.cancelDataRequest(requestID) }
    }

    public func details(for id: String) async -> PhotoDetails? {
        guard let asset = asset(for: id) else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        var details = PhotoDetails(
            fileName: resources.first { $0.type == .photo || $0.type == .video }?.originalFilename,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            duration: asset.mediaType == .video ? asset.duration : nil
        )
        guard asset.mediaType == .image else { return details }
        let options = PHImageRequestOptions()
        options.version = .current
        options.isNetworkAccessAllowed = false
        let data: Data? = await withCheckedContinuation { continuation in
            manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        if let data { details.apply(imageData: data) }
        return details
    }

    // MARK: Facts and changes

    public func byteSize(of id: String) async -> Int64? {
        guard let asset = asset(for: id) else { return nil }
        // PhotoKit has no public size; `fileSize` on PHAssetResource is the long-standing KVC key.
        // Every resource counts: deleting a Live Photo or an edited photo frees all of them.
        let key = "fileSize"
        var total: Int64 = 0
        for resource in PHAssetResource.assetResources(for: asset) where resource.responds(to: NSSelectorFromString(key)) {
            total += (resource.value(forKey: key) as? NSNumber)?.int64Value ?? 0
        }
        return total > 0 ? total : nil
    }

    func accessibleIDs(_ ids: Set<String>) -> Set<String> {
        WidgetPhotoKitFallback.accessibleIDs(Array(ids))
    }

    public func delete(_ ids: [String]) async throws -> Bool {
        guard !ids.isEmpty else { return true }
        guard currentAccess().canRead else { throw MediaError.notAuthorized }
        let unique = Set(ids)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(unique), options: nil)
        guard assets.count == unique.count else { throw MediaError.unavailable }
        let snapshot = UncheckedSendable(assets)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(snapshot.value)
            }
            return true
        } catch let error as NSError where error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.userCancelled.rawValue {
            return false
        }
    }

    public func setFavorite(_ ids: [String], _ favorite: Bool) async throws {
        guard !ids.isEmpty else { return }
        guard currentAccess().canRead else { throw MediaError.notAuthorized }
        try await PHPhotoLibrary.shared().performChanges {
            PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
                PHAssetChangeRequest(for: asset).isFavorite = favorite
            }
        }
    }

    // MARK: Helpers

    private func asset(for id: String) -> PHAsset? {
        state.withLock { s in
            guard let fetch = s.fetch, let i = s.index[id], i < fetch.count else { return nil }
            let asset = fetch.object(at: i)
            return asset.localIdentifier == id ? asset : nil
        } ?? PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private static func thumbnailOptions() -> PHImageRequestOptions {
        let o = PHImageRequestOptions()
        o.version = .current
        o.deliveryMode = .opportunistic
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        return o
    }

    static func photo(_ a: PHAsset) -> Photo {
        Photo(
            id: a.localIdentifier,
            date: a.creationDate ?? a.modificationDate ?? Date(timeIntervalSince1970: 0),
            modified: a.modificationDate,
            pixelWidth: a.pixelWidth,
            pixelHeight: a.pixelHeight,
            kind: a.mediaType == .video ? .video : .image,
            duration: a.mediaType == .video ? a.duration : 0,
            isScreenshot: a.mediaSubtypes.contains(.photoScreenshot),
            isFavorite: a.isFavorite,
            burstID: a.burstIdentifier
        )
    }

    static func map(_ fetch: PHFetchResult<PHAsset>) -> [Photo] {
        var out: [Photo] = []
        out.reserveCapacity(fetch.count)
        fetch.enumerateObjects { asset, _, _ in out.append(photo(asset)) }
        return out
    }

    static func index(_ items: [Photo]) -> [String: Int] {
        var index: [String: Int] = [:]
        index.reserveCapacity(items.count)
        for (i, p) in items.enumerated() where index[p.id] == nil { index[p.id] = i }
        return index
    }

    /// Photos may hand back an image with an EXIF orientation; layers want pixels upright.
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}

extension ImageContentMode {
    var photoKit: PHImageContentMode {
        switch self {
        case .fill: .aspectFill
        case .fit: .aspectFit
        }
    }
}
#endif
