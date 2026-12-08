#if canImport(UIKit) && canImport(Photos)
import CoreGraphics
import FPCore
import Foundation
import Photos
import UIKit

/// One memory photo fetched directly via PhotoKit when the shared App Group container is unavailable.
public struct WidgetFallbackPhoto: Sendable {
    public let item: WidgetMemoryItem
    public let image: CGImage

    public init(item: WidgetMemoryItem, image: CGImage) {
        self.item = item
        self.image = image
    }
}

/// Result of a direct PhotoKit fallback query inside the widget extension.
public struct WidgetFallbackResult: Sendable {
    public let access: WidgetLibraryAccessState
    public let kind: MemorySelectionKind
    public let photos: [WidgetFallbackPhoto]

    public init(access: WidgetLibraryAccessState, kind: MemorySelectionKind, photos: [WidgetFallbackPhoto]) {
        self.access = access
        self.kind = kind
        self.photos = photos
    }
}

/// Low-memory PhotoKit fallback used by the widget extension when `containerURL(forSecurityApplicationGroupIdentifier:)`
/// returns `nil` (for instance after third-party re-signing strips the App Group entitlement) or when no valid
/// manifest is present.
///
/// Only scans image assets from past years in the current month and requests small thumbnails so peak memory
/// stays well under the ~30 MB WidgetKit extension limit.
public enum WidgetPhotoKitFallback {

    public static func loadToday(
        now: Date = Date(),
        calendar: PhotoCalendar = .current,
        maxPhotos: Int = 1,
        targetPixelSize: CGFloat = 480
    ) async -> WidgetFallbackResult {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let access: WidgetLibraryAccessState = switch status {
        case .authorized: .authorized
        case .limited: .limited
        default: .noAccess
        }
        guard access != .noAccess else {
            return WidgetFallbackResult(access: .noAccess, kind: .empty, photos: [])
        }

        return await Task.detached(priority: .utility) {
            fetchSynchronously(
                now: now,
                calendar: calendar,
                access: access,
                maxPhotos: max(1, maxPhotos),
                targetPixelSize: max(160, min(targetPixelSize, 640))
            )
        }.value
    }

    private static func fetchSynchronously(
        now: Date,
        calendar: PhotoCalendar,
        access: WidgetLibraryAccessState,
        maxPhotos: Int,
        targetPixelSize: CGFloat
    ) -> WidgetFallbackResult {
        let today = MemoryCalendarDate(date: now, calendar: calendar)
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let assets = PHAsset.fetchAssets(with: fetchOptions)
        var matchedPhotos: [Photo] = []
        var assetsByID: [String: PHAsset] = [:]

        assets.enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            let captureDate = asset.creationDate ?? asset.modificationDate ?? Date(timeIntervalSince1970: 0)
            let ymd = calendar.ymd(captureDate)
            guard ymd.year < today.year, ymd.month == today.month else { return }
            let photo = Photo(
                id: asset.localIdentifier,
                date: captureDate,
                modified: asset.modificationDate,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                kind: .image,
                duration: 0,
                isScreenshot: false,
                isFavorite: asset.isFavorite,
                burstID: asset.burstIdentifier
            )
            matchedPhotos.append(photo)
            assetsByID[photo.id] = asset
        }

        let selection = MemoryWidgetSelector.select(
            photos: matchedPhotos,
            on: today,
            calendar: calendar,
            limit: maxPhotos
        )

        guard selection.kind != .empty, !selection.items.isEmpty else {
            return WidgetFallbackResult(access: access, kind: .empty, photos: [])
        }

        let manager = PHImageManager.default()
        let targetSize = CGSize(width: targetPixelSize, height: targetPixelSize)
        var loaded: [WidgetFallbackPhoto] = []
        loaded.reserveCapacity(selection.items.count)

        for candidate in selection.items {
            guard let asset = assetsByID[candidate.photo.id] else { continue }
            guard let cgImage = requestSmallImage(asset: asset, targetSize: targetSize, manager: manager) else { continue }
            let item = WidgetMemoryItem(
                assetID: candidate.photo.id,
                takenDate: candidate.takenDate.isoString,
                year: candidate.takenDate.year,
                month: candidate.takenDate.month,
                day: candidate.takenDate.day,
                yearsAgo: candidate.yearsAgo,
                imageFileName: ""
            )
            loaded.append(WidgetFallbackPhoto(item: item, image: cgImage))
        }

        let effectiveKind: MemorySelectionKind = loaded.isEmpty ? .empty : selection.kind
        return WidgetFallbackResult(access: access, kind: effectiveKind, photos: loaded)
    }

    private static func requestSmallImage(
        asset: PHAsset,
        targetSize: CGSize,
        manager: PHImageManager
    ) -> CGImage? {
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = mode
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            options.isSynchronous = true

            var fetched: UIImage?
            manager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                if let image { fetched = image }
            }
            if let fetched, let upright = PhotoKitSource.upright(fetched) {
                return upright
            }
        }
        return nil
    }
}
#endif
