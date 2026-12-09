import CoreGraphics
import FPCore
@testable import FPMedia
import Foundation
import Testing

let utc = PhotoCalendar(timeZone: TimeZone(identifier: "UTC")!)
let demoNow = utc.date(year: 2026, month: 8, day: 22, hour: 18)!

func p(_ id: String, minutes: Double = 0, fav: Bool = false, w: Int = 4000, h: Int = 3000, video: Bool = false) -> Photo {
    Photo(id: id, date: Date(timeIntervalSince1970: 1_000_000 + minutes * 60), pixelWidth: w, pixelHeight: h,
          kind: video ? .video : .image, duration: video ? 5 : 0, isFavorite: fav)
}

/// Lets main-queue hops (change delivery, thumbnail delivery) run.
@MainActor func drain(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }

@Suite("LibraryDiff")
struct LibraryDiffTests {
    let old = [p("a"), p("b"), p("c"), p("d")]

    @Test func removeInsertChange() throws {
        let r = try #require(LibraryDiff.apply(
            to: old,
            removed: IndexSet([1, 3]), // b, d
            inserted: [(index: 0, photo: p("n")), (index: 3, photo: p("m"))],
            changed: [(index: 1, photo: p("a", fav: true))],
            expectedCount: 4
        ))
        #expect(r.items.map(\.id) == ["n", "a", "c", "m"])
        #expect(r.items[1].isFavorite)
        #expect(r.change.removed == ["b", "d"])
        #expect(r.change.inserted == ["n", "m"])
        #expect(r.change.changed == ["a"])
    }

    @Test func badIndexesAskForAFullRemap() {
        #expect(LibraryDiff.apply(to: old, removed: IndexSet([9]), inserted: [], changed: []) == nil)
        #expect(LibraryDiff.apply(to: old, removed: [], inserted: [(index: 7, photo: p("x"))], changed: []) == nil)
        #expect(LibraryDiff.apply(to: old, removed: [], inserted: [], changed: [], expectedCount: 5) == nil)
    }

    @Test func outAndBackIsAChange() throws {
        let r = try #require(LibraryDiff.apply(to: old, removed: IndexSet([0]), inserted: [(index: 0, photo: p("a", fav: true))], changed: []))
        #expect(r.change.removed.isEmpty && r.change.inserted.isEmpty)
        #expect(r.change.changed == ["a"])
    }

    @Test func compareLists() {
        let c = LibraryDiff.compare(old: old, new: [p("a", fav: true), p("c"), p("z")])
        #expect(c.removed == ["b", "d"])
        #expect(c.inserted == ["z"])
        #expect(c.changed == ["a"])
    }
}

@Suite("Demo album")
struct DemoTests {
    @Test func deterministicAndNewestFirst() {
        let a = DemoSource.generate(count: 240, now: demoNow, calendar: utc)
        let b = DemoSource.generate(count: 240, now: demoNow, calendar: utc)
        #expect(a == b)
        #expect(a.count == 240)
        #expect(Set(a.map(\.id)).count == 240)
        #expect(zip(a, a.dropFirst()).allSatisfy { $0.date >= $1.date })
        #expect(a.contains { $0.isVideo })
        #expect(a.contains { $0.isScreenshot })
        #expect(a.contains { $0.isFavorite })
    }

    @Test func makesAFullShelf() {
        let photos = DemoSource.generate(count: 240, now: demoNow, calendar: utc)
        let shelf = BookShelf.build(photos: photos, now: demoNow, calendar: utc)
        let kinds = shelf.map(\.kind)
        #expect(kinds.first == .onThisDay)
        #expect(kinds.filter { $0 == .year }.count >= 3)
        #expect(kinds.contains(.favorites))
        #expect(kinds.last == .anthology)
    }

    @Test func rendersAtTheRightShape() throws {
        let photo = p("demo/4", w: 3000, h: 4000)
        let fill = try #require(DemoSource.render(photo, targetPixels: CGSize(width: 300, height: 300), mode: .fill))
        #expect(fill.width == 300 && fill.height == 400)
        let fit = try #require(DemoSource.render(photo, targetPixels: CGSize(width: 300, height: 300), mode: .fit))
        #expect(fit.width == 225 && fit.height == 300)
    }

    @Test func burstsAreSimilar() {
        let photos = DemoSource.generate(count: 60, now: demoNow, calendar: utc)
        // Three shots 4 s apart start every burst.
        let burst = photos.filter { ["demo/0", "demo/1", "demo/2"].contains($0.id) }
        #expect(burst.count == 3)
        let span = burst.map(\.date.timeIntervalSince1970)
        #expect((span.max()! - span.min()!) <= 8)
    }
}

@MainActor
@Suite("MediaLibrary")
struct MediaLibraryTests {
    @Test func readsDeletesAndFavourites() async throws {
        let source = DemoSource(count: 50, now: demoNow, calendar: utc)
        let library = MediaLibrary(source: source)
        #expect(library.isLoading)
        await library.reload()
        #expect(!library.isLoading)
        #expect(library.items.count == 50)
        #expect(library.reloadCount == 1)
        #expect(library.access == .full)

        let first = library.items[0]
        #expect(library.photo(id: first.id) == first)
        #expect(library.index(of: first.id) == 0)

        // Favourite: immediate, then confirmed by the source's change.
        let r0 = library.revision
        try await library.setFavorite(first.id, !first.isFavorite)
        #expect(library.photo(id: first.id)?.isFavorite == !first.isFavorite)
        #expect(library.revision == r0 + 1)
        await drain()
        #expect(library.photo(id: first.id)?.isFavorite == !first.isFavorite)
        #expect(library.reloadCount == 1) // no re-read

        // Local removal stays hidden through a change that still lists the item.
        let gone = library.items[1].id
        library.removeLocally([gone])
        #expect(library.photo(id: gone) == nil)
        try await source.setFavorite([library.items[2].id], true) // a change listing `gone`
        await drain()
        #expect(library.photo(id: gone) == nil)
        #expect(library.items.count == 49)
    }

    @Test func repeatedLibrary() async throws {
        let base = DemoSource(count: 10, now: demoNow, calendar: utc)
        let repeated = RepeatedSource(base, times: 3)
        let library = MediaLibrary(source: repeated)
        await library.reload()
        #expect(library.items.count == 30)
        #expect(Set(library.items.map(\.id)).count == 30)
        #expect(RepeatedSource.baseID("demo/3#r2") == "demo/3")
        #expect(RepeatedSource.baseID("demo/3") == "demo/3")
        // Deleting a copy never reaches the real library.
        let copy = try #require(library.items.first { $0.id.contains("#r") })
        #expect(try await repeated.delete([copy.id]))
        await drain()
        #expect(library.items.count == 29)
        #expect(await base.loadAll().count == 10)
    }

    @Test func staleReloadDoesNotOverwriteANewerNotification() async {
        let read = SuspendedCall<[Photo]>()
        let source = ControlledSource(read: { await read.wait() })
        let library = MediaLibrary(source: source)
        let reload = Task { await library.reload() }
        await read.waitUntilStarted()

        let old = p("deleted")
        let new = p("inserted")
        library.apply(MediaLibraryChange(items: [new], removed: [old.id], inserted: [new.id]))
        await read.resume(returning: [old])
        await reload.value

        #expect(library.items == [new])
        #expect(library.lastChange?.inserted == [new.id])
        #expect(!library.isLoading)
    }

    @Test(arguments: [false, true])
    func lateDeleteCompletionDoesNotHideARestoredPhoto(restoredBeforeCompletion: Bool) async throws {
        let deletion = SuspendedCall<Bool>()
        let photo = p("restored")
        let source = ControlledSource(read: { [photo] }, delete: { _ in await deletion.wait() })
        let media = MediaServices(source: source, store: .inMemory())
        await media.library.reload()
        media.deleteQueue.mark(photo)
        let commit = Task { try await media.deleter.commit() }
        await deletion.waitUntilStarted()

        media.library.apply(MediaLibraryChange(items: [], removed: [photo.id]))
        let restoration = MediaLibraryChange(items: [photo], inserted: [photo.id])
        if restoredBeforeCompletion { media.library.apply(restoration) }
        await deletion.resume(returning: true)
        #expect(try await commit.value?.count == 1)
        if !restoredBeforeCompletion { media.library.apply(restoration) }

        #expect(media.library.items == [photo])
        #expect(media.deleteQueue.isEmpty)
    }

    @Test func insertionClearsALocalDeletionFilter() {
        let photo = p("restored")
        let library = MediaLibrary(source: SilentSource())
        library.apply(MediaLibraryChange(items: [photo], inserted: [photo.id]))
        library.removeLocally([photo.id])
        #expect(library.items.isEmpty)

        library.apply(MediaLibraryChange(items: [photo], inserted: [photo.id]))
        #expect(library.items == [photo])
    }
}

@MainActor
@Suite("Images")
struct ImageTests {
    @Test func buckets() {
        #expect(ThumbnailSize.bucket(for: CGSize(width: 90, height: 60)) == 96)
        #expect(ThumbnailSize.bucket(for: CGSize(width: 200, height: 300)) == 384)
        #expect(ThumbnailSize.bucket(for: CGSize(width: 512, height: 100)) == 512)
        #expect(ThumbnailSize.bucket(for: CGSize(width: 9000, height: 10)) == 2048)
    }

    @Test func thumbnailsAreCachedAndReusedDownwards() async throws {
        let source = DemoSource(count: 20, now: demoNow, calendar: utc)
        let loader = ThumbnailLoader(source: source)
        let id = "demo/5"
        let image = await loader.image(id, pixelSize: CGSize(width: 500, height: 500))
        #expect(image != nil)
        // Same or smaller size: delivered synchronously from the cache.
        var sync: CGImage?
        loader.request(id, pixelSize: CGSize(width: 200, height: 200)) { img, final in
            #expect(final)
            sync = img
        }
        #expect(sync != nil)
        #expect(loader.cached(id, pixelSize: CGSize(width: 1500, height: 1500)) == nil)
        loader.evict([id])
        #expect(loader.cached(id, pixelSize: CGSize(width: 200, height: 200)) == nil)
    }

    @Test func cancelledTicketsDeliverNothing() async {
        let loader = ThumbnailLoader(source: DemoSource(count: 20, now: demoNow, calendar: utc))
        var delivered = false
        let ticket = loader.request("demo/1", pixelSize: CGSize(width: 300, height: 300)) { _, _ in delivered = true }
        ticket.cancel()
        await drain(150)
        #expect(!delivered)
    }

    @Test func fullImages() async throws {
        let store = AtelierStore.inMemory()
        let source = DemoSource(count: 20, now: demoNow, calendar: utc)
        let full = FullImageLoader(source: source) { store.iCloudOriginalsEnabled }
        let screen = try await full.screenImage("demo/3", pixelSize: CGSize(width: 600, height: 600))
        #expect(max(screen.image.width, screen.image.height) == 600)
        var progress: [Double] = []
        let original = try await full.original("demo/3", maxPixels: 1024) { progress.append($0) }
        #expect(max(original.image.width, original.image.height) == 1024)
        #expect(original.isFullQuality)
        await drain()
        #expect(progress.last == 1)
        await #expect(throws: MediaError.self) { try await full.screenImage("nope", pixelSize: CGSize(width: 10, height: 10)) }
    }

    @Test func fullImageCancellation() async {
        let full = FullImageLoader(source: SilentSource()) { true }
        let task = Task { try await full.original("x") }
        await drain(20)
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }
}

@MainActor
@Suite("Delete queue")
struct DeleteTests {
    @Test func markUnmarkUndo() async {
        let source = DemoSource(count: 20, now: demoNow, calendar: utc)
        let sizes = ByteSizeIndex(source: source)
        let q = DeleteQueue(sizes: sizes)
        let items = await source.loadAll()
        q.mark(items[0]); q.mark(items[1]); q.mark(items[1]); q.mark(items[2])
        #expect(q.pending.map(\.id) == [items[0].id, items[1].id, items[2].id])
        q.unmark(items[1].id)
        #expect(q.undoLast()?.id == items[2].id)
        #expect(q.pendingIDs == [items[0].id])
        await sizes.resolveAll([items[0].id])
        #expect(q.pendingBytes == DemoSource.byteSize(items[0]))
        #expect(!q.isSizing)
        q.clear()
        #expect(q.isEmpty)
    }

    @Test func settleConfirmed() async {
        let source = DemoSource(count: 20, now: demoNow, calendar: utc)
        let sizes = ByteSizeIndex(source: source)
        let q = DeleteQueue(sizes: sizes)
        let items = await source.loadAll()
        for i in 0..<3 { q.mark(items[i]) }
        await sizes.resolveAll(items.prefix(3).map(\.id))
        var removed = Set<String>(), recorded: Int64 = 0
        let r = q.settleConfirmed(submitted: Array(items.prefix(2)), removeLocally: { removed = $0 }, recordCleanedBytes: { recorded = $0 })
        #expect(r.count == 2)
        #expect(removed == Set(items.prefix(2).map(\.id)))
        #expect(recorded == DemoSource.byteSize(items[0]) + DemoSource.byteSize(items[1]))
        #expect(q.pending.map(\.id) == [items[2].id]) // marked meanwhile: stays
    }

    @Test func commitThroughTheSource() async throws {
        let store = AtelierStore.inMemory()
        let media = MediaServices.demo(store: store, count: 30, now: demoNow)
        await media.library.reload()
        let originals = media.library.items
        let calendar = PhotoCalendar.current
        let victims = Array(originals.prefix(3)) + Array(originals.suffix(1))
        for v in victims { media.deleteQueue.mark(v) }
        let result = try #require(try await media.deleter.commit(monthKey: "2026-8"))
        #expect(result.count == 4)
        #expect(result.bytes == victims.reduce(0) { $0 + DemoSource.byteSize($1) })
        #expect(media.library.items.count == 26)
        #expect(media.deleteQueue.isEmpty)
        #expect(store.totalBytesCleaned == result.bytes)
        let months = Dictionary(grouping: victims) { CleaningMonth($0.date, calendar: calendar) }
        #expect(months.count > 1)
        #expect(store.totalItemsCleaned == 4)
        for (month, items) in months {
            let record = try #require(store.cleaningHistory[month.key])
            #expect(record.count == items.count)
            #expect(record.bytes == items.reduce(0) { $0 + DemoSource.byteSize($1) })
            #expect(record.originalCount == originals.filter { CleaningMonth($0.date, calendar: calendar) == month }.count)
        }
        #expect(try await media.deleter.commit() == nil) // nothing left
        await drain()
        #expect(media.library.items.count == 26)
    }

    @Test func committingFromDetailLeavesEarlierMarksQueued() async throws {
        let media = MediaServices.demo(store: .inMemory(), count: 2, now: demoNow)
        await media.library.reload()
        let earlier = try #require(media.library.items.first)
        let selected = try #require(media.library.items.last)
        media.deleteQueue.mark(earlier)
        media.deleteQueue.mark(selected)

        let result = try #require(try await media.deleter.commit(limitingTo: [selected.id]))
        #expect(result.count == 1)
        #expect(media.library.items == [earlier])
        #expect(media.deleteQueue.undoLast() == earlier)
    }

    @Test func cancellingConfirmationLeavesMarksAvailableToUndo() async throws {
        let media = MediaServices(source: SilentSource(), store: .inMemory())
        let photo = p("keep", minutes: 0)
        media.deleteQueue.mark(photo)
        #expect(try await media.deleter.commit(limitingTo: [photo.id]) == nil)
        #expect(media.deleteQueue.undoLast() == photo)
    }

    @Test func cancelledMarksStayInTheSameSessionAndAreRestoredOnSwitch() async throws {
        let timelinePhoto = p("timeline")
        let wheelPhoto = p("wheel")
        let source = ControlledSource(read: { [timelinePhoto, wheelPhoto] }, delete: { $0 == [wheelPhoto.id] })
        let media = MediaServices(source: source, store: .inMemory())
        await media.library.reload()
        let queue = media.deleteQueue

        #expect(queue.enter(.timelineDetail) == 0)
        queue.mark(timelinePhoto)
        #expect(try await media.deleter.commit(session: .timelineDetail) == nil)
        #expect(queue.enter(.timelineDetail) == 0)
        #expect(queue.pendingIDs == [timelinePhoto.id])

        let wheelSession = DeleteSession.cleanupCategory(.all)
        #expect(queue.enter(wheelSession) == 1)
        #expect(queue.isEmpty)
        queue.mark(wheelPhoto)
        #expect(try await media.deleter.commit(session: .timelineDetail) == nil)
        #expect(try await media.deleter.commit(session: wheelSession)?.count == 1)
        #expect(media.library.items == [timelinePhoto])
    }

    @Test func undoDuringSizingKeepsThePhotoOutOfTheSystemRequest() async throws {
        let size = SuspendedCall<Int64?>()
        let undone = p("undone")
        let keptPending = p("pending")
        let source = ControlledSource(
            read: { [undone, keptPending] },
            size: { $0 == undone.id ? await size.wait() : 200 },
            delete: { $0 == [keptPending.id] }
        )
        let media = MediaServices(source: source, store: .inMemory())
        await media.library.reload()
        media.deleteQueue.mark(undone)
        media.deleteQueue.mark(keptPending)
        await size.waitUntilStarted()

        let commit = Task { try await media.deleter.commit() }
        while !media.deleter.isCommitting { await Task.yield() }
        media.deleteQueue.unmark(undone.id)
        await size.resume(returning: 100)

        #expect(try await commit.value == DeleteResult(count: 1, bytes: 200))
        #expect(media.library.items == [undone])
    }

    @Test func scopedCommitRestoresMarksThatLeaveTheScopeOrLoseAccess() async throws {
        let unfavorited = p("unfavorited", fav: true)
        let inaccessible = p("inaccessible", fav: true)
        let stillInScope = p("still-in-scope", fav: true)
        let source = ControlledSource(
            read: { [unfavorited, inaccessible, stillInScope] },
            delete: { $0 == [stillInScope.id] }
        )
        let media = MediaServices(source: source, store: .inMemory())
        await media.library.reload()
        let session = DeleteSession.book(BookID.favorites)
        let queue = media.deleteQueue
        queue.enter(session)
        for photo in media.library.items { queue.mark(photo) }
        #expect(try await media.deleter.commit(session: session, scopeIDs: { queue.pendingIDs }) == nil)

        media.library.apply(.init(items: [unfavorited.withFavorite(false), stillInScope],
                                  removed: [inaccessible.id], changed: [unfavorited.id]))
        var restored = 0
        let result = try await media.deleter.commit(
            session: session,
            scopeIDs: { [inaccessible.id, stillInScope.id] },
            onRestored: { restored += $0 }
        )

        #expect(restored == 2)
        #expect(result?.count == 1)
        #expect(media.library.items.map(\.id) == [unfavorited.id])
        #expect(queue.isEmpty)
    }
}

@Suite("Similar clustering")
struct SimilarTests {
    func f(_ v: [Float], sharp: Float = 10) -> SimilarFeatures { SimilarFeatures(vector: SimilarClustering.l2Normalized(v), sharpness: sharp) }

    @Test func groupsNearInTimeAndLook() {
        let stills = [p("a", minutes: 0), p("b", minutes: 1, w: 8000, h: 6000), p("c", minutes: 2), p("d", minutes: 30), p("e", minutes: 31)]
        let features: [String: SimilarFeatures] = [
            "a": f([1, 0, 0], sharp: 5), "b": f([0.99, 0.05, 0], sharp: 5), "c": f([0, 1, 0]),
            "d": f([1, 0, 0]), "e": f([0.98, 0.1, 0], sharp: 30),
        ]
        let groups = SimilarClustering.cluster(stills, features: features) { SimilarClustering.cosine($0, $1) >= 0.85 }
        #expect(groups.count == 2)
        #expect(groups[0].ids == ["a", "b"])
        #expect(groups[0].bestID == "b") // same sharpness, more megapixels
        #expect(groups[1].ids == ["d", "e"])
        #expect(groups[1].bestID == "e") // sharper
    }

    @Test func windowLimitsComparisons() {
        let stills = [p("a", minutes: 0), p("b", minutes: 11)]
        let features = ["a": f([1, 0]), "b": f([1, 0])]
        #expect(SimilarClustering.cluster(stills, features: features) { _, _ in true }.isEmpty)
    }

    @Test func stillsAreOldestFirstWithoutVideos() {
        let s = SimilarClustering.stills([p("new", minutes: 5), p("vid", minutes: 3, video: true), p("old", minutes: 1)])
        #expect(s.map(\.id) == ["old", "new"])
    }

    @Test func sharpness() {
        let flat = [Float](repeating: 128, count: 64 * 64)
        #expect(SimilarClustering.sharpness(luma: flat, side: 64) == 0)
        let checker = (0..<(64 * 64)).map { i -> Float in ((i / 64 + i % 64) % 2 == 0) ? 0 : 255 }
        #expect(SimilarClustering.sharpness(luma: checker, side: 64) > 500)
    }

    @Test func lumaOfARenderedImage() throws {
        let img = try #require(DemoSource.render(p("demo/1"), targetPixels: CGSize(width: 128, height: 128), mode: .fill))
        let luma = SimilarClustering.luma(img)
        #expect(luma.count == 64 * 64)
        #expect(luma.contains { $0 > 0 })
    }

    @Test func quantizationRoundTrip() {
        let v = SimilarClustering.l2Normalized([0.3, -0.5, 0.8, 0.1])
        let back = SimilarClustering.dequantize(SimilarClustering.quantize(v))
        #expect(SimilarClustering.cosine(v, back) > 0.999)
    }
}

/// A source that never answers (cancellation tests).
class SilentSource: MediaSource, @unchecked Sendable {
    func currentAccess() -> LibraryAccess { .full }
    func requestAccess() async -> LibraryAccess { .full }
    func loadAll() async -> [Photo] { [] }
    func setChangeHandler(_ handler: @escaping @Sendable (MediaLibraryChange) -> Void) {}
    func requestImage(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?,
                      handler: @escaping @Sendable (MediaImageResult) -> Void) -> MediaRequestToken { MediaRequestToken {} }
    func startCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {}
    func stopCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {}
    func stopCachingAll() {}
    func byteSize(of id: String) async -> Int64? { nil }
    func delete(_ ids: [String]) async throws -> Bool { false }
    func setFavorite(_ ids: [String], _ favorite: Bool) async throws {}
    @MainActor
    func requestPlayerItem(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                           completion: @escaping @MainActor (AVPlayerItem?, (any Error)?) -> Void) -> MediaRequestToken { .done }
    func exportFile(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                    completion: @escaping @Sendable (Result<MediaShareFile, MediaError>) -> Void) -> MediaRequestToken { .done }
    func details(for id: String) async -> PhotoDetails? { nil }
}

private final class ControlledSource: SilentSource, @unchecked Sendable {
    let read: @Sendable () async -> [Photo]
    let size: @Sendable (String) async -> Int64?
    let remove: @Sendable ([String]) async -> Bool

    init(read: @escaping @Sendable () async -> [Photo],
         size: @escaping @Sendable (String) async -> Int64? = { _ in nil },
         delete: @escaping @Sendable ([String]) async -> Bool = { _ in false }) {
        self.read = read
        self.size = size
        self.remove = delete
    }

    override func loadAll() async -> [Photo] { await read() }
    override func byteSize(of id: String) async -> Int64? { await size(id) }
    override func delete(_ ids: [String]) async throws -> Bool { await remove(ids) }
}

private actor SuspendedCall<Value: Sendable> {
    private var result: CheckedContinuation<Value, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func wait() async -> Value {
        await withCheckedContinuation {
            result = $0
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if result == nil { await withCheckedContinuation { started = $0 } }
    }

    func resume(returning value: Value) {
        result?.resume(returning: value)
        result = nil
    }
}

@Suite struct ShareAndDetailsTests {
    @Test func demoExportWritesAJPEGAndDiscardsIt() async throws {
        let source = DemoSource(count: 12, now: Date(timeIntervalSince1970: 1_780_000_000))
        let id = try #require(await source.loadAll().first { !$0.isVideo }?.id)
        let result: Result<MediaShareFile, MediaError> = await withCheckedContinuation { continuation in
            _ = source.exportFile(for: id, allowNetwork: false, progress: nil) { continuation.resume(returning: $0) }
        }
        let file = try result.get()
        let data = try Data(contentsOf: file.url)
        #expect(data.count > 1000)
        #expect(data.prefix(2) == Data([0xFF, 0xD8])) // JPEG
        file.discard()
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func detailsReadExifFromImageData() throws {
        // A tiny JPEG with camera facts, written by ImageIO and read back.
        let ctx = try #require(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue))
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 16 Pro"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifFNumber: 1.78, kCGImagePropertyExifExposureTime: 1.0 / 120,
                kCGImagePropertyExifISOSpeedRatings: [64], kCGImagePropertyExifFocalLenIn35mmFilm: 24,
                kCGImagePropertyExifLensModel: "iPhone 16 Pro back camera 6.765mm f/1.78",
            ],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        var details = PhotoDetails()
        details.apply(imageData: data as Data)
        #expect(details.cameraModel == "iPhone 16 Pro")
        #expect(details.cameraMake == "Apple")
        #expect(details.iso == 64)
        #expect(details.focalLength35mm == 24)
        #expect(details.pixelWidth == 30 && details.pixelHeight == 40) // orientation 6: shown turned
        #expect(PhotoDetails.exposureText(try #require(details.exposureTime)) == "1/120 s")
        #expect(PhotoDetails.apertureText(try #require(details.aperture)) == "f/1.8")
    }

    @Test func repeatedSourceForwardsDetails() async throws {
        let base = DemoSource(count: 6, now: Date(timeIntervalSince1970: 1_780_000_000))
        let repeated = RepeatedSource(base, times: 2)
        let id = try #require(await repeated.loadAll().last?.id)
        #expect(id.contains("#r"))
        let details = await repeated.details(for: id)
        #expect(details?.fileName?.hasPrefix("DEMO_") == true)
    }
}

import AVFoundation
import ImageIO

@MainActor
@Suite("Cleanup categories")
struct CleanupCategoryTests {
    @Test func usesMediaFactsAndInclusiveThresholds() {
        let date = Date(timeIntervalSince1970: 0)
        let burst = Photo(id: "burst", date: date, pixelWidth: 10, pixelHeight: 10, burstID: "b1")
        let shot = Photo(id: "shot", date: date, pixelWidth: 10, pixelHeight: 10, isScreenshot: true)
        let short = Photo(id: "short", date: date, pixelWidth: 10, pixelHeight: 10, kind: .video, duration: 59.99)
        let long = Photo(id: "long", date: date, pixelWidth: 10, pixelHeight: 10, kind: .video, duration: 60)
        #expect(CleanupCategory.all.matches(shot))
        #expect(CleanupCategory.bursts.matches(burst.withID("copy").withFavorite(true)))
        #expect(!CleanupCategory.bursts.matches(shot))
        #expect(CleanupCategory.screenshots.matches(shot))
        #expect(!CleanupCategory.screenshots.matches(long))
        #expect(!CleanupCategory.longVideos.matches(short))
        #expect(CleanupCategory.longVideos.matches(long))
        #expect(!CleanupCategory.largeFiles.matches(burst))
        #expect(!CleanupCategory.largeFiles.matches(burst, byteSize: 19_999_999))
        #expect(CleanupCategory.largeFiles.matches(burst, byteSize: 20_000_000))
        #expect(CleanupCategory.similar.matches(burst, isSimilar: true))
        #expect(!CleanupCategory.similar.matches(burst))
    }

    @Test func repeatedDemoSuppliesAllCleanupScopes() async {
        let media = MediaServices.demo(store: .inMemory(), count: 240, now: demoNow, repeatCount: 2)
        await media.library.reload()
        let items = media.library.items
        let sizes = await media.sizes.resolveKnown(items.map(\.id))
        let groups = await DemoSimilarIndex().groups(for: items) { _ in }
        let ids = Set(groups.flatMap(\.ids))
        for category in CleanupCategory.allCases {
            #expect(items.contains {
                category.matches($0, byteSize: sizes[$0.id], isSimilar: ids.contains($0.id))
            })
        }
        #expect(sizes.count == items.count)
        #expect(groups.contains { $0.ids.contains { $0.hasSuffix("#r1") } })
    }
}
