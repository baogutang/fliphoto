#if canImport(UIKit)
import CoreGraphics
import FPCore
import FPMedia
import FPStage
import Foundation

struct BookContent: Equatable {
    let book: BookCollection
    let config: BookCoverConfig
    let dayCovers: [String: String]

    var coverTitle: String { book.coverTitle(config) }
    var numericCover: Bool { book.isYearBook && coverTitle == book.coverTitle() }

    func month(at page: Int) -> MonthSpread? {
        book.months.indices.contains(page - 1) ? book.months[page - 1] : nil
    }

    func covers(for month: MonthSpread) -> [SpreadRaster.DayCover] {
        month.days.keys.sorted().compactMap { day in
            guard (1...month.daysInMonth).contains(day) else { return nil }
            let photos = month.photos(on: day)
            let chosen = dayCovers[AtelierStore.dayKey(year: month.year, month: month.month, day: day)]
            let cover = photos.first { $0.id == chosen } ?? month.automaticCover(on: day)
            return cover.map { SpreadRaster.DayCover(day: day, photo: $0, count: photos.count) }
        }
    }
}

/// Separate queues keep the calendar legible while the photo requests are still in flight.
/// The engine can also hold completed uploads until the leaves come to rest.
@MainActor
final class SpreadCache {
    static let byteLimit = 48 << 20
    static let pageLimit = 9

    private struct Entry {
        var spread: BookSpread
        var hasPhotos: Bool
        var installed = false
    }

    private let thumbnails: ThumbnailLoader
    private var content: BookContent?
    private var raster: SpreadRaster?
    private var entries: [Int: Entry] = [:]
    private var order: [Int] = []
    private var baseTask: Task<Void, Never>?
    private var photoTask: Task<Void, Never>?
    private var basePage: Int?
    private var photoPage: Int?
    private var unavailable: Set<Int> = []
    private var pendingPhoto: (page: Int, spread: BookSpread)?
    private var photoDeferred = false
    private var baseDeferred = false

    var canUpload: () -> Bool = { true }
    var onInstall: (Int, BookSpread?) -> Void = { _, _ in }

    init(thumbnails: ThumbnailLoader) { self.thumbnails = thumbnails }

    var bytes: Int { entries.values.reduce(0) { $0 + $1.spread.bytes } + (pendingPhoto?.spread.bytes ?? 0) }

    func index(for page: Int) -> MonthIndex? {
        guard let entry = entries[page], entry.installed else { return nil }
        return entry.spread.index
    }

    func ready(_ page: Int) -> Bool { entries[page]?.installed == true }

    /// The installed spread of [page] once its photos are drawn in (nil before).
    func photoSpread(for page: Int) -> BookSpread? {
        guard let entry = entries[page], entry.installed, entry.hasPhotos else { return nil }
        return entry.spread
    }

    func reinstall(pages: Set<Int>) {
        for page in pages {
            if let entry = entries[page], entry.installed {
                onInstall(page, entry.spread)
            }
        }
    }

    func configure(content: BookContent, raster: SpreadRaster) {
        reset()
        self.content = content
        self.raster = raster
    }

    func reset() {
        baseTask?.cancel()
        photoTask?.cancel()
        baseTask = nil
        photoTask = nil
        basePage = nil
        photoPage = nil
        for page in entries.keys { onInstall(page, nil) }
        entries.removeAll()
        pendingPhoto = nil
        photoDeferred = false
        baseDeferred = false
        unavailable.removeAll()
        order.removeAll()
    }

    func prioritize(_ pages: [Int]) {
        guard let raster, let content else { return }
        let g = raster.grid.geometry
        let px = StageRaster.pixelSize(CGSize(width: g.h, height: g.pageHeight), scale: raster.scale)
        // Round each row up as the raster context does, with headroom for row alignment.
        let pageBytes = 2 * ((px.width * 4 + 63) / 64 * 64) * px.height
        let capacity = max(1, min(Self.pageLimit, Self.byteLimit / max(pageBytes, 1)))
        var seen: Set<Int> = []
        var nextOrder: [Int] = []
        nextOrder.reserveCapacity(capacity)
        let maxPage = content.book.months.count
        for page in pages {
            guard page >= 0, page <= maxPage, seen.insert(page).inserted else { continue }
            nextOrder.append(page)
            if nextOrder.count == capacity { break }
        }
        order = nextOrder
        if let page = basePage, !order.contains(page) {
            baseTask?.cancel()
            baseTask = nil
            basePage = nil
        }
        if let page = photoPage, !order.contains(page) {
            photoTask?.cancel()
            photoTask = nil
            photoPage = nil
        }
        if canUpload() { flush() }
        work()
    }

    func flush() {
        photoDeferred = false
        baseDeferred = false
        // Remove old images first to limit peak memory during page refreshes.
        for page in Array(entries.keys) where !order.contains(page) {
            entries.removeValue(forKey: page)
            onInstall(page, nil)
        }
        if let pendingPhoto {
            self.pendingPhoto = nil
            if order.contains(pendingPhoto.page) {
                entries[pendingPhoto.page] = Entry(spread: pendingPhoto.spread, hasPhotos: true)
            }
        }
        for page in order {
            if let value = entries[page], !value.installed {
                entries[page]?.installed = true
                onInstall(page, value.spread)
            }
        }
        work()
    }

    private func work() {
        guard let content, let raster else { return }
        if baseTask == nil, !baseDeferred, let page = order.first(where: { entries[$0] == nil && !unavailable.contains($0) }) {
            basePage = page
            let month = content.month(at: page)
            let covers = month.map { content.covers(for: $0) } ?? []
            let title = content.coverTitle
            let numeric = content.numericCover
            let color = Stage.spine(content.config.spineColor)
            baseTask = Task { [weak self] in
                let job = Task.detached(priority: .userInitiated) {
                    if let month { return raster.month(month, covers: covers, images: [:]) }
                    return raster.cover(title: title, numeric: numeric, color: color)
                }
                let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                guard let self, !Task.isCancelled else { return }
                self.basePage = nil
                self.baseTask = nil
                if let result {
                    self.save(result, page: page, hasPhotos: covers.isEmpty)
                } else {
                    self.unavailable.insert(page)
                }
                self.work()
            }
        }
        if photoTask == nil, pendingPhoto == nil, !photoDeferred, let page = order.first(where: { entries[$0]?.hasPhotos == false }),
           let month = content.month(at: page) {
            photoPage = page
            let size = CGSize(width: raster.grid.columnWidth * raster.scale, height: raster.grid.rowHeight * raster.scale)
            let covers = content.covers(for: month)
            let loader = thumbnails
            photoTask = Task { [weak self] in
                let images = await DayThumbnailBatch().load(covers, loader: loader, pixels: size)
                guard !Task.isCancelled else { return }
                let job = Task.detached(priority: .utility) {
                    images.isEmpty ? nil : raster.month(month, covers: covers, images: images)
                }
                let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                guard let self, !Task.isCancelled else { return }
                self.photoPage = nil
                self.photoTask = nil
                if let result {
                    self.savePhoto(result, page: page)
                } else {
                    self.entries[page]?.hasPhotos = true
                }
                self.work()
            }
        }
    }

    private func savePhoto(_ spread: BookSpread, page: Int) {
        guard order.contains(page) else { return }
        if canUpload() {
            save(spread, page: page, hasPhotos: true)
        } else if bytes + spread.bytes <= Self.byteLimit {
            pendingPhoto = (page, spread)
        } else {
            photoDeferred = true
        }
        // A deferred photo refresh is retried once the page window has settled.
    }

    private func save(_ spread: BookSpread, page: Int, hasPhotos: Bool) {
        guard order.contains(page) else { return }
        let otherBytes = bytes - (entries[page]?.spread.bytes ?? 0)
        guard otherBytes + spread.bytes <= Self.byteLimit else {
            if entries[page] == nil { baseDeferred = true } else { entries[page]?.hasPhotos = true }
            return
        }
        entries[page] = Entry(spread: spread, hasPhotos: hasPhotos)
        if canUpload() || !hasPhotos && otherBytes == 0 { flush() }
    }
}

/// Requests a local thumbnail once per day and keeps the best delivery for local-only iCloud
/// placeholders. Handles both synchronous cache hits and missing final callbacks.
@MainActor
private final class DayThumbnailBatch {
    private var remaining: Set<Int> = []
    private var images: [Int: CGImage] = [:]
    private var tickets: [ThumbnailTicket] = []
    private var timeout: Task<Void, Never>?
    private var continuation: CheckedContinuation<[Int: CGImage], Never>?
    private var isIssuing = false

    func load(_ covers: [SpreadRaster.DayCover], loader: ThumbnailLoader, pixels: CGSize) async -> [Int: CGImage] {
        guard !Task.isCancelled else { return [:] }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                remaining = Set(covers.map(\.day))
                isIssuing = true
                for cover in covers {
                    let original = CGSize(width: cover.photo.pixelWidth, height: cover.photo.pixelHeight)
                    let requested = StageRaster.aspectFill(original, into: CGRect(origin: .zero, size: pixels)).size
                    let ticket = loader.request(cover.photo.id, pixelSize: requested, mode: .fit) { [weak self] image, final in
                        guard let self, self.continuation != nil else { return }
                        self.images[cover.day] = image
                        if final {
                            self.remaining.remove(cover.day)
                            if self.remaining.isEmpty, !self.isIssuing { self.finish() }
                        }
                    }
                    tickets.append(ticket)
                }
                isIssuing = false
                if remaining.isEmpty {
                    finish()
                } else {
                    timeout = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        self?.finish()
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish() }
        }
    }

    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        for ticket in tickets { ticket.cancel() }
        tickets.removeAll()
        continuation.resume(returning: images)
    }
}
#endif
