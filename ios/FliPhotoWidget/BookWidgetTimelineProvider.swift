import CoreGraphics
import FPCore
import FPMedia
import Foundation
import ImageIO
import UIKit
import WidgetKit

enum WidgetArtwork: Sendable {
    case photo(CGImage)
    case sample(Int)
}

struct WidgetMemoryPhoto: Identifiable, Sendable {
    var id: String { item.assetID }
    let item: WidgetMemoryItem
    let artwork: WidgetArtwork
    let spine: BookSpineColor
}

struct WidgetMemoryScene: Sendable {
    let kind: MemorySelectionKind
    let photos: [WidgetMemoryPhoto]
    let nextID: String?
}

struct WidgetCalendarScene: Sendable {
    struct DayPhoto: Sendable {
        let assetID: String?
        let artwork: WidgetArtwork
    }

    let page: WidgetCalendarPage
    let grid: WidgetMonthGrid
    let photos: [Int: DayPhoto]
    /// The month's cover photo for the column (shown where the column has room for it).
    let cover: WidgetArtwork?
    let previous: WidgetMonth?
    let next: WidgetMonth?
}

struct WidgetShelfScene: Sendable {
    struct Book: Identifiable, Sendable {
        var id: String { book.id }
        let book: WidgetShelfBook
        let artwork: WidgetArtwork?
    }

    /// The books of this page, and the first of the next page, peeking in at the right edge.
    let books: [Book]
    let next: Book?
    /// Books on a full page (a short last page stands where a full one does).
    let slots: Int

    func row(in size: CGSize) -> WidgetShelfLayout.Row {
        WidgetShelfLayout.Row(width: size.width, height: size.height, count: books.count, slots: slots, withNext: next != nil)
    }
}

struct BookWidgetEntry: TimelineEntry, Sendable {
    enum Scene: Sendable {
        case calendar(WidgetCalendarScene)
        case memories(WidgetMemoryScene)
        case shelf(WidgetShelfScene)
        case blank(needsPermission: Bool)
    }

    let date: Date
    let today: MemoryCalendarDate
    let scene: Scene
    var backward = false
    var canTurn = true
}

/// Pixel sizes a family needs: the widget's size in points times the screen scale. Every photo is decoded
/// just large enough to aspect-fill the frame it lands in, so it is sharp without holding big bitmaps.
struct WidgetCanvas: Sendable {
    let points: CGSize
    let scale: CGFloat
    let family: WidgetFamily

    func pixels(_ size: CGSize) -> CGSize { CGSize(width: size.width * scale, height: size.height * scale) }

    var full: CGSize { pixels(points) }

    /// A print behind the memory: only a strip shows, but at the full height.
    var stackCard: CGSize { pixels(CGSize(width: 64, height: points.height)) }

    /// The calendar page of `month` as this widget lays it out (to read its photos at their cells' and the
    /// cover's size).
    func calendar(_ page: WidgetCalendarPage, today: MemoryCalendarDate) -> CalendarPageLayout {
        CalendarPageLayout(size: points, month: page.month, isCurrent: page.month == WidgetMonth(date: today),
                           photoDays: max(1, page.dayCovers.count), withCover: true, note: page.note)
    }

    /// The shelf's books per page and where they stand, for a shelf of `total` books.
    func shelf(total: Int, count: Int, withNext: Bool) -> (slots: Int, row: WidgetShelfLayout.Row) {
        let slots = WidgetShelfLayout.slots(width: points.width, height: points.height, total: total)
        return (slots, WidgetShelfLayout.Row(width: points.width, height: points.height, count: count, slots: slots, withNext: withNext))
    }
}

struct BookWidgetTimelineProvider: TimelineProvider, Sendable {
    let kind: WidgetBookKind

    func placeholder(in context: Context) -> BookWidgetEntry {
        let canvas = WidgetCanvas(points: context.displaySize, scale: 3, family: context.family)
        return WidgetBookSamples.entry(kind, canvas: canvas, now: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (BookWidgetEntry) -> Void) {
        let deliver = UncheckedSendable(completion)
        let family = context.family
        let points = context.displaySize
        let preview = context.isPreview
        Task.detached(priority: .utility) {
            let canvas = await Self.canvas(points: points, family: family)
            let entry = await self.loadEntry(canvas: canvas, preview: preview, now: Date())
            deliver.value(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BookWidgetEntry>) -> Void) {
        let deliver = UncheckedSendable(completion)
        let family = context.family
        let points = context.displaySize
        Task.detached(priority: .utility) {
            let now = Date()
            let canvas = await Self.canvas(points: points, family: family)
            let entry = await self.loadEntry(canvas: canvas, preview: false, now: now)
            let calendar = PhotoCalendar.current
            let midnight = calendar.calendar.dateInterval(of: .day, for: now)?.end
                ?? now.addingTimeInterval(60 * 60)
            deliver.value(Timeline(entries: [entry], policy: .after(midnight)))
        }
    }

    private static func canvas(points: CGSize, family: WidgetFamily) async -> WidgetCanvas {
        let scale = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad ? CGFloat(2) : 3 }
        return WidgetCanvas(points: points, scale: scale, family: family)
    }

    private func loadEntry(canvas: WidgetCanvas, preview: Bool, now: Date) async -> BookWidgetEntry {
        let family = canvas.family
        let calendar = PhotoCalendar.current
        let today = MemoryCalendarDate(date: now, calendar: calendar)
        let store = WidgetSnapshotStore.appGroupStore()
        let stored = store?.loadManifest()
        // A demo snapshot holds the app's drawn sample photos, never library photos, so it needs no photo access.
        let demo = stored?.isDemo == true
        let access = demo ? .authorized : WidgetPhotoKitFallback.currentAccess()
        guard access != .noAccess else {
            if preview { return WidgetBookSamples.entry(kind, canvas: canvas, now: now) }
            return BookWidgetEntry(date: now, today: today, scene: .blank(needsPermission: true))
        }

        let manifest = stored.flatMap { $0.access != .noAccess ? $0 : nil }
        let snapshot = SnapshotImages(store: store, limited: access == .limited)
        var backward = false
        let scene: BookWidgetEntry.Scene
        switch kind {
        case .calendar:
            let current = WidgetMonth(date: today)
            let selection = preview ? nil : WidgetPageSelection.read(.calendar)
            let pages = manifest?.months ?? []
            let hasCurrent = pages.contains { $0.month == current }
            if preview && !hasCurrent { return WidgetBookSamples.entry(kind, canvas: canvas, now: now) }
            let page = (hasCurrent ? pages.first { $0.id == selection?.anchor } : nil)
                ?? pages.first { $0.month == current }
                ?? WidgetCalendarPage(month: current, spine: .meadow)
            backward = selection?.backward ?? false
            let visibleIDs = snapshot.visibleIDs(page.dayCovers.values.map(\.assetID) + [page.cover?.assetID].compactMap { $0 })
            let layout = canvas.calendar(page, today: today)
            let cell = canvas.pixels(layout.cellSize)
            let photos = page.dayCovers.compactMapValues { thumbnail -> WidgetCalendarScene.DayPhoto? in
                guard visibleIDs?.contains(thumbnail.assetID) != false,
                      let artwork = snapshot.artwork(thumbnail.imageFileName, fill: cell) else { return nil }
                return WidgetCalendarScene.DayPhoto(assetID: thumbnail.assetID, artwork: artwork)
            }
            let cover = page.cover.flatMap { thumbnail -> WidgetArtwork? in
                guard let slot = layout.slot, !photos.isEmpty, visibleIDs?.contains(thumbnail.assetID) != false else { return nil }
                return snapshot.artwork(thumbnail.imageFileName, fill: canvas.pixels(slot.size))
            }
            let previous = pages.first { $0.month.shifted(by: 1) == page.month }?.month
            let next = pages.first { page.month.shifted(by: 1) == $0.month }?.month
            scene = .calendar(WidgetCalendarScene(page: page, grid: WidgetMonthGrid(month: page.month, calendar: calendar),
                                                  photos: photos, cover: cover, previous: previous, next: next))
        case .album, .memories:
            let channel: WidgetPageChannel = kind == .album ? .album : .memories
            let selection = preview ? nil : WidgetPageSelection.read(channel)
            let anchor = selection?.scope == today.isoString ? selection?.anchor : nil
            let day = manifest?.days.first { $0.calendarDate == today }
            let maxPhotos = memoryCapacity(family)
            let items = day?.items ?? []
            let visibleIDs = snapshot.visibleIDs(items.map(\.assetID))
            let visible = items.filter {
                visibleIDs?.contains($0.assetID) != false && store?.imageExists($0.imageFileName) == true
            }
            let offset = visible.firstIndex { $0.assetID == anchor } ?? 0
            let ordered = visible[offset...] + visible[..<offset]
            let shelf = manifest?.shelf ?? []
            func spine(for year: Int) -> BookSpineColor {
                shelf.first { $0.year == year }?.spine ?? .saffron
            }
            var photos: [WidgetMemoryPhoto] = []
            for item in ordered {
                // Only the first memory fills the widget; the ones behind it show as strips.
                let target = photos.isEmpty ? canvas.full : canvas.stackCard
                if let artwork = snapshot.artwork(item.imageFileName, fill: target) {
                    photos.append(WidgetMemoryPhoto(item: item, artwork: artwork, spine: spine(for: item.year)))
                    if photos.count == maxPhotos { break }
                }
            }

            var match = day?.kind ?? .empty
            if photos.isEmpty && !preview && !demo {
                let fallback = await WidgetPhotoKitFallback.loadToday(
                    now: now, calendar: calendar, maxPhotos: maxPhotos,
                    targetPixelSize: min(1600, max(canvas.full.width, canvas.full.height))
                )
                if fallback.access == .noAccess || WidgetPhotoKitFallback.currentAccess() == .noAccess {
                    return BookWidgetEntry(date: now, today: today, scene: .blank(needsPermission: true))
                }
                match = fallback.kind
                let index = fallback.photos.firstIndex { $0.item.assetID == anchor } ?? 0
                let rotated = fallback.photos[index...] + fallback.photos[..<index]
                photos = rotated.prefix(maxPhotos).map {
                    WidgetMemoryPhoto(item: $0.item, artwork: .photo($0.image), spine: spine(for: $0.item.year))
                }
            }

            guard !photos.isEmpty else {
                if preview { return WidgetBookSamples.entry(kind, canvas: canvas, now: now) }
                return BookWidgetEntry(date: now, today: today, scene: .blank(needsPermission: false))
            }
            backward = anchor != nil && (selection?.backward ?? false)
            scene = .memories(WidgetMemoryScene(kind: match, photos: photos, nextID: photos.dropFirst().first?.id))
        case .shelf:
            let selection = preview ? nil : WidgetPageSelection.read(.shelf(for: family))
            let shelf = manifest?.shelf ?? []
            let slots = WidgetShelfLayout.slots(width: canvas.points.width, height: canvas.points.height, total: shelf.count)
            let group = WidgetShelfSelection.group(shelf, slots: slots, anchor: selection?.anchor)
            guard !group.isEmpty else {
                if preview { return WidgetBookSamples.entry(kind, canvas: canvas, now: now) }
                return BookWidgetEntry(date: now, today: today, scene: .blank(needsPermission: false))
            }
            let following = WidgetShelfSelection.next(shelf, slots: slots, anchor: selection?.anchor)
            let row = canvas.shelf(total: shelf.count, count: group.count, withNext: following != nil).row
            let coverPixels = canvas.pixels(CGSize(width: row.bookWidth, height: row.bookHeight))
            let visibleIDs = snapshot.visibleIDs((group + [following].compactMap { $0 }).compactMap { $0.cover?.assetID })
            let showCount = access == .authorized || manifest?.access == .limited
            func resolve(_ original: WidgetShelfBook) -> WidgetShelfScene.Book {
                let reference = original.cover.flatMap { visibleIDs?.contains($0.assetID) != false ? $0 : nil }
                let book = WidgetShelfBook(id: original.id, title: original.title, kind: original.kind, year: original.year,
                                           spine: original.spine, photoCount: showCount ? original.photoCount : nil,
                                           cover: reference)
                let artwork = reference.flatMap { snapshot.artwork($0.imageFileName, fill: coverPixels) }
                return WidgetShelfScene.Book(book: book, artwork: artwork)
            }
            scene = .shelf(WidgetShelfScene(books: group.map(resolve), next: following.map(resolve), slots: slots))
        }

        return BookWidgetEntry(date: now, today: today, scene: scene, backward: backward, canTurn: !preview)
    }

    /// The memory filling the widget plus up to three behind it (small shows one).
    private func memoryCapacity(_ family: WidgetFamily) -> Int {
        family == .systemSmall ? 1 : 4
    }
}

/// Decodes a JPEG or PNG just large enough to aspect-fill `target` pixels, then crops it to the target's
/// shape (portraits keep their upper part, where faces usually are). WidgetKit refuses a timeline whose
/// archive grows past about 10 MB of bitmaps, so nothing outside the visible frame is kept.
enum WidgetImageFill {
    static func image(at url: URL, fill target: CGSize) -> CGImage? {
        guard target.width >= 1, target.height >= 1,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let scale = min(1, max(target.width / width, target.height / height))
        let edge = Int((max(width, height) * scale).rounded(.up))
        guard let decoded = WidgetImageEncoder.downsampleImage(at: url, maxPixelSize: max(16, edge)) else { return nil }
        return crop(decoded, to: target)
    }

    static func crop(_ image: CGImage, to target: CGSize) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let fit = max(target.width / width, target.height / height)
        let cropWidth = min(width, (target.width / fit).rounded(.down))
        let cropHeight = min(height, (target.height / fit).rounded(.down))
        guard cropWidth >= 1, cropHeight >= 1, cropWidth < width || cropHeight < height else { return image }
        let bias: CGFloat = height > width ? 0.22 : 0.5
        let rect = CGRect(x: ((width - cropWidth) / 2).rounded(.down),
                          y: ((height - cropHeight) * bias).rounded(.down),
                          width: cropWidth, height: cropHeight)
        return image.cropping(to: rect) ?? image
    }
}

private struct SnapshotImages {
    let store: WidgetSnapshotStore?
    let limited: Bool

    func visibleIDs(_ ids: [String]) -> Set<String>? {
        limited ? WidgetPhotoKitFallback.accessibleIDs(ids) : nil
    }

    func artwork(_ file: String, fill target: CGSize) -> WidgetArtwork? {
        guard !file.isEmpty, let store,
              let image = WidgetImageFill.image(at: store.imageURL(for: file), fill: target)
        else { return nil }
        return .photo(image)
    }
}
