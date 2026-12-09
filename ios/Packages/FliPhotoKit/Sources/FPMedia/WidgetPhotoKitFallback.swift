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
/// Counts candidates in PhotoKit, then retains only the handful of assets it will load.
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
        var visible = Set<String>()
        let batchSize = 1024
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let batch = Array(ids[start..<min(start + batchSize, ids.count)])
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: batch, options: nil)
            fetched.enumerateObjects { asset, _, _ in visible.insert(asset.localIdentifier) }
        }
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
                maxPhotos: max(1, min(maxPhotos, WidgetMemoryConfig.albumPhotoLimit)),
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

        let month = WidgetMonth(date: today)
        let earliestYear = [firstCapture, firstEdited].compactMap { $0 }.min().map { calendar.year($0) }
        var months = Set([month])
        if let earliestYear, earliestYear < today.year {
            for year in earliestYear..<today.year {
                let candidates = [month, month.shifted(by: -1), month.shifted(by: 1)]
                for candidate in candidates.compactMap({ $0 }) {
                    let adjacent = candidate == month
                        || (candidate < month && today.day <= 3)
                        || (candidate > month && today.day > calendar.daysInMonth(year: 2000, month: today.month) - 3)
                    if adjacent, let past = WidgetMonth(year: year, month: candidate.month) { months.insert(past) }
                }
            }
        }

        let ranges: [NSPredicate] = months.sorted().compactMap { month in
            guard let day = calendar.date(year: month.year, month: month.month, day: 1),
                  let interval = calendar.calendar.dateInterval(of: .month, for: day) else { return nil }
            let start = interval.start as NSDate
            let end = interval.end as NSDate
            let capture = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start, end)
            guard firstEdited != nil else { return capture }
            let edited = NSPredicate(format: "creationDate == nil AND modificationDate >= %@ AND modificationDate < %@", start, end)
            return NSCompoundPredicate(orPredicateWithSubpredicates: [capture, edited])
        }

        let manager = PHImageManager.default()
        let targetSize = CGSize(width: targetPixelSize, height: targetPixelSize)
        func day(of asset: PHAsset) -> MemoryCalendarDate? {
            guard !asset.mediaSubtypes.contains(.photoScreenshot),
                  let date = asset.creationDate ?? asset.modificationDate else { return nil }
            return MemoryCalendarDate(date: date, calendar: calendar)
        }
        func load(_ asset: PHAsset) -> WidgetFallbackPhoto? {
            guard let taken = day(of: asset),
                  let image = requestSmallImage(asset: asset, targetSize: targetSize, manager: manager) else { return nil }
            let item = WidgetMemoryItem(assetID: asset.localIdentifier, takenDate: taken.isoString,
                                        year: taken.year, month: taken.month, day: taken.day,
                                        yearsAgo: max(0, today.year - taken.year), imageFileName: "")
            return WidgetFallbackPhoto(item: item, image: image)
        }

        if !ranges.isEmpty {
            let options = PHFetchOptions()
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                images, NSCompoundPredicate(orPredicateWithSubpredicates: ranges)
            ])
            options.sortDescriptors = [
                NSSortDescriptor(key: "creationDate", ascending: true),
                NSSortDescriptor(key: "modificationDate", ascending: true)
            ]
            let assets = PHAsset.fetchAssets(with: options)
            var counts: [MemorySelectionKind: [Int: Int]] = [:]
            assets.enumerateObjects { asset, _, _ in
                guard let taken = day(of: asset) else { return }
                let kind = MemoryWidgetSelector.match(taken, on: today)
                if kind != .recent { counts[kind, default: [:]][taken.year, default: 0] += 1 }
            }

            for kind in MemoryWidgetSelector.tiers where kind != .recent {
                guard let byYear = counts[kind] else { continue }
                let years = Array(MemoryWidgetSelector.orderedYears(Array(byYear.keys), for: today, kind: kind)
                    .prefix(maxPhotos))
                let picks = years.flatMap { year -> [Int] in
                    guard let count = byYear[year] else { return [] }
                    let start = MemoryWidgetSelector.stablePickIndex(epochDay: today.epochDay, salt: year, count: count)
                    let limit = kind == .currentMonth ? min(count, maxPhotos) : 1
                    return (0..<limit).map { (start + $0) % count }
                }
                var pending: [Int: [Int: Int]] = [:]
                if kind == .currentMonth {
                    pending[today.year] = Dictionary(uniqueKeysWithValues: picks.enumerated().map { ($0.element, $0.offset) })
                } else {
                    for (slot, pair) in zip(years, picks).enumerated() { pending[pair.0] = [pair.1: slot] }
                }
                var offsets: [Int: Int] = [:]
                var chosen: [Int: PHAsset] = [:]
                assets.enumerateObjects { asset, _, stop in
                    guard let taken = day(of: asset), let indices = pending[taken.year],
                          MemoryWidgetSelector.match(taken, on: today) == kind else { return }
                    let index = offsets[taken.year, default: 0]
                    offsets[taken.year] = index + 1
                    if let slot = indices[index] {
                        chosen[slot] = asset
                        if chosen.count == picks.count { stop.pointee = true }
                    }
                }
                let loaded = picks.indices.compactMap { chosen[$0].flatMap(load) }
                if !loaded.isEmpty { return WidgetFallbackResult(access: access, kind: kind, photos: loaded) }
            }
        }

        let options = PHFetchOptions()
        options.predicate = images
        options.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: false),
            NSSortDescriptor(key: "modificationDate", ascending: false)
        ]
        var recent: [WidgetFallbackPhoto] = []
        var attempts = 0
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, stop in
            guard day(of: asset) != nil else { return }
            attempts += 1
            if let photo = load(asset) { recent.append(photo) }
            if recent.count == maxPhotos || attempts >= maxPhotos * 4 { stop.pointee = true }
        }
        return WidgetFallbackResult(access: access, kind: recent.isEmpty ? .empty : .recent, photos: recent)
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
                return WidgetImageEncoder.downscaleIfNeeded(upright, maxLongEdge: Int(targetSize.width))
            }
        }
        return nil
    }
}
#endif
