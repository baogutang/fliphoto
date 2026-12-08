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

    public static func currentAccess() -> WidgetLibraryAccessState {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return switch status {
        case .authorized: .authorized
        case .limited: .limited
        default: .noAccess
        }
    }

    /// Resolves a candidate list against the widget's current limited-library selection.
    public static func accessibleIDs(_ ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var visible = Set<String>()
        fetched.enumerateObjects { asset, _, _ in visible.insert(asset.localIdentifier) }
        return visible
    }

    public static func loadToday(
        now: Date = Date(),
        calendar: PhotoCalendar = .current,
        maxPhotos: Int = 1,
        targetPixelSize: CGFloat = 480
    ) async -> WidgetFallbackResult {
        let access = currentAccess()
        guard access != .noAccess else {
            return WidgetFallbackResult(access: .noAccess, kind: .empty, photos: [])
        }

        return await Task.detached(priority: .utility) {
            fetchSynchronously(
                now: now,
                calendar: calendar,
                access: access,
                maxPhotos: max(1, min(maxPhotos, WidgetMemoryConfig.maxPhotosPerDay)),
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
        let images = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        func earliestDate(_ key: String, matching predicate: NSPredicate) -> Date? {
            let options = PHFetchOptions()
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [images, predicate])
            options.sortDescriptors = [NSSortDescriptor(key: key, ascending: true)]
            options.fetchLimit = 1
            return PHAsset.fetchAssets(with: options).firstObject.flatMap { $0.creationDate ?? $0.modificationDate }
        }
        let firstCapture = earliestDate("creationDate", matching: NSPredicate(format: "creationDate != nil"))
        let firstEdited = earliestDate("modificationDate",
                                      matching: NSPredicate(format: "creationDate == nil AND modificationDate != nil"))
        guard let earliest = [firstCapture, firstEdited].compactMap({ $0 }).min(),
              calendar.year(earliest) < today.year else {
            return WidgetFallbackResult(access: access, kind: .empty, photos: [])
        }

        let ranges = (calendar.year(earliest)..<today.year).compactMap { year -> NSPredicate? in
            guard let day = calendar.date(year: year, month: today.month, day: 1),
                  let interval = calendar.calendar.dateInterval(of: .month, for: day) else { return nil }
            let start = interval.start as NSDate
            let end = interval.end as NSDate
            let capture = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start, end)
            guard firstEdited != nil else { return capture }
            let edited = NSPredicate(format: "creationDate == nil AND modificationDate >= %@ AND modificationDate < %@", start, end)
            return NSCompoundPredicate(orPredicateWithSubpredicates: [capture, edited])
        }
        let options = PHFetchOptions()
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            images, NSCompoundPredicate(orPredicateWithSubpredicates: ranges)
        ])
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true),
                                   NSSortDescriptor(key: "modificationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: options)
        var monthCounts: [Int: Int] = [:]
        var dayCounts: [Int: Int] = [:]
        assets.enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot),
                  let date = asset.creationDate ?? asset.modificationDate else { return }
            let ymd = calendar.ymd(date)
            monthCounts[ymd.year, default: 0] += 1
            if ymd.day == today.day { dayCounts[ymd.year, default: 0] += 1 }
        }

        let kind: MemorySelectionKind = dayCounts.isEmpty ? .monthFallback : .onThisDay
        let counts = dayCounts.isEmpty ? monthCounts : dayCounts
        let years = MemoryWidgetSelector.orderedYears(Array(counts.keys), for: today, kind: kind).prefix(maxPhotos)
        guard !years.isEmpty else { return WidgetFallbackResult(access: access, kind: .empty, photos: []) }

        // A second pass skips to the seeded index for each selected year.
        var remaining = Dictionary(uniqueKeysWithValues: years.compactMap { year in
            counts[year].map { (year, MemoryWidgetSelector.stablePickIndex(epochDay: today.epochDay, salt: year, count: $0)) }
        })
        var selected: [Int: PHAsset] = [:]
        assets.enumerateObjects { asset, _, stop in
            guard !asset.mediaSubtypes.contains(.photoScreenshot),
                  let date = asset.creationDate ?? asset.modificationDate else { return }
            let ymd = calendar.ymd(date)
            guard let left = remaining[ymd.year], kind == .monthFallback || ymd.day == today.day else { return }
            if left == 0 {
                selected[ymd.year] = asset
                remaining[ymd.year] = nil
                if remaining.isEmpty { stop.pointee = true }
            } else {
                remaining[ymd.year] = left - 1
            }
        }

        let manager = PHImageManager.default()
        let targetSize = CGSize(width: targetPixelSize, height: targetPixelSize)
        var loaded: [WidgetFallbackPhoto] = []
        loaded.reserveCapacity(years.count)

        for year in years {
            guard let asset = selected[year], let date = asset.creationDate ?? asset.modificationDate else { continue }
            guard let cgImage = requestSmallImage(asset: asset, targetSize: targetSize, manager: manager) else { continue }
            let taken = MemoryCalendarDate(date: date, calendar: calendar)
            let item = WidgetMemoryItem(
                assetID: asset.localIdentifier,
                takenDate: taken.isoString,
                year: taken.year,
                month: taken.month,
                day: taken.day,
                yearsAgo: today.year - taken.year,
                imageFileName: ""
            )
            loaded.append(WidgetFallbackPhoto(item: item, image: cgImage))
        }

        let effectiveKind: MemorySelectionKind = loaded.isEmpty ? .empty : kind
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
