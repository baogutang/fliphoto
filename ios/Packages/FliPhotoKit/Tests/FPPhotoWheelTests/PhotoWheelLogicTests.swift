import CoreGraphics
import FPCore
import FPMedia
@testable import FPPhotoWheel
import FPPhysics
import FPStage
import Foundation
import Testing

@Suite struct PhotoWheelLogicTests {
    @Test func aspectFitsEachStageSize() {
        let windows = [
            CGSize(width: 320, height: 640), CGSize(width: 430, height: 932),
            CGSize(width: 744, height: 1_133), CGSize(width: 1_024, height: 1_366),
            CGSize(width: 1_366, height: 1_024),
        ]
        for window in windows {
            let unit = StageLayout(size: window).unit
            let vertical = PhotoWheelLogic.cardSize(aspect: 9.0 / 16, unit: unit)
            let horizontal = PhotoWheelLogic.cardSize(aspect: 16.0 / 9, unit: unit)
            #expect(abs(vertical.width / unit - 0.30) < 0.002)
            #expect(abs(vertical.height / unit - 0.535) < 0.0001)
            #expect(abs(horizontal.width / unit - 0.48) < 0.0001)
            #expect(abs(horizontal.width / horizontal.height - 16.0 / 9) < 0.0001)

            let geometry = WheelGeometry.standard
            let focused = geometry.itemPose(0, unit: unit, height: window.height, size: vertical)
            let neighbor = geometry.itemPose(1, unit: unit, height: window.height, size: vertical)
            #expect(focused.rotation == 0)
            let neighborTop = neighbor.center.y - (abs(sin(neighbor.rotation)) * vertical.width
                + abs(cos(neighbor.rotation)) * vertical.height) / 2
            #expect(neighborTop > focused.bounds.maxY)
        }
    }

    @Test func swipeCanDisarmBeforeRelease() {
        let unit: CGFloat = 400
        #expect(PhotoWheelLogic.isDeleteArmed(offset: 100, unit: unit))
        #expect(PhotoWheelLogic.release(offset: 100, velocity: 0, unit: unit) == .delete)
        #expect(PhotoWheelLogic.release(offset: 100, velocity: -601, unit: unit) == .restore)
        #expect(PhotoWheelLogic.release(offset: 15, velocity: 1800, unit: unit) == .restore)
        #expect(PhotoWheelLogic.release(offset: 18, velocity: 1800, unit: unit) == .delete)
        #expect(PhotoWheelLogic.release(offset: 10, velocity: -400, unit: unit) == .restore)
        #expect(PhotoWheelLogic.release(offset: -50, velocity: 0, unit: unit) == .keep)
        #expect(PhotoWheelLogic.displayedSwipe(77, unit: unit) == 77)
        let resisted = PhotoWheelLogic.displayedSwipe(-60, unit: unit)
        #expect(resisted > -60)
        #expect(abs(PhotoWheelLogic.rawSwipe(resisted, unit: unit) + 60) < 0.0001)
    }

    @Test func removalShiftsAndSorting() throws {
        let middle = try #require(PhotoWheelLogic.removalShift(at: 2, remaining: 4))
        #expect(middle.from == 2)
        #expect(middle.amount == 1)
        let last = try #require(PhotoWheelLogic.removalShift(at: 4, remaining: 4))
        #expect(last.from == 0)
        #expect(last.amount == -1)
        #expect(PhotoWheelLogic.removalShift(at: 0, remaining: 0) == nil)
        let date = Date(timeIntervalSince1970: 1_000_000)
        let photos = ["a", "b", "c"].enumerated().map { offset, id in
            Photo(id: id, date: date.addingTimeInterval(offset == 2 ? -60 : 0), pixelWidth: 4, pixelHeight: 3)
        }
        #expect(PhotoWheelOrder.newestFirst.sorted(photos).map(\.id) == ["a", "b", "c"])
        let reversed = PhotoWheelOrder.newestFirst.toggled.sorted(photos)
        #expect(reversed.map(\.id) == ["c", "a", "b"])
        #expect(reversed.firstIndex { $0.id == "b" } == 2)
    }

    @Test func detailPoseMatchesRotatedFullViewport() {
        let window = CGSize(width: 320, height: 628)
        for orientation in [StageOrientation.portrait, .landscapeLeft, .landscapeRight] {
            let size = DetailLayout.contentSize(window: window, orientation: orientation)
            let frame = DetailLayout.mediaFrame(in: size, aspectRatio: 1.25)
            let pose = DetailLayout.screenPose(of: frame, window: window, orientation: orientation)
            #expect(abs(pose.center.x - window.width / 2) < 0.001)
            #expect(abs(pose.center.y - window.height / 2) < 0.001)
            #expect(pose.size == frame.size)
            #expect(pose.rotation == orientation.contentRotation)
            #expect(abs(frame.width / frame.height - 1.25) < 0.001)
            #expect(frame.width == size.width || frame.height == size.height)
        }
        let landscape = StageOrientation.landscapeLeft
        let rect = CGRect(x: 100, y: 20, width: 80, height: 60)
        let size = DetailLayout.contentSize(window: window, orientation: landscape)
        let offset = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        let turned = offset.applying(CGAffineTransform(rotationAngle: landscape.contentRotation))
        let pose = DetailLayout.screenPose(of: rect, window: window, orientation: landscape)
        #expect(pose.center == CGPoint(x: turned.x + window.width / 2, y: turned.y + window.height / 2))
    }

    @Test func pinchAnchorsAndClampsPan() {
        let viewport = CGSize(width: 400, height: 800)
        let frame = CGRect(x: 50, y: 200, width: 300, height: 400)
        let touch = CGPoint(x: 220, y: 430)
        let moved = CGPoint(x: 240, y: 460)
        let zoom = DetailZoom().magnified(to: 3, from: touch, to: moved, frame: frame)
        #expect(zoom.scale == 3)
        #expect(zoom.offset == CGPoint(x: -20, y: -30))
        #expect(zoom.bounded(frame: frame, viewport: viewport) == zoom)
        let large = DetailZoom(scale: 5, offset: CGPoint(x: 100_000, y: -100_000)).bounded(frame: frame, viewport: viewport)
        #expect(large.offset == CGPoint(x: 550, y: -600))
        let maxZoom = zoom.magnified(to: 10, from: touch, to: touch, frame: frame)
        #expect(maxZoom.scale > DetailZoom.maxScale)
        #expect(maxZoom.bounded(frame: frame, viewport: viewport).scale == DetailZoom.maxScale)
        let minZoom = zoom.magnified(to: 0, from: touch, to: touch, frame: frame)
        #expect(minZoom.bounded(frame: frame, viewport: viewport) == DetailZoom())
        #expect(DetailZoom.dismissProgress(drag: 240, height: 800) == 1)
        #expect(!DetailZoom.shouldDismiss(drag: 50, velocity: 0, height: 800))
        #expect(DetailZoom.shouldDismiss(drag: 140, velocity: 0, height: 800))
        #expect(DetailZoom.shouldDismiss(drag: 30, velocity: 1500, height: 800))
    }

    @Test func featureQuantizationPreservesSimilarity() throws {
        let original = SimilarClustering.l2Normalized((1...1024).map { Float(sin(Double($0))) })
        let feature = SimilarFeatures(vector: original, sharpness: 42)
        let date = Date(timeIntervalSince1970: 1_000_000)
        let cached = CachedFeaturePrint(modified: date, features: feature)
        let data = try PropertyListEncoder().encode(cached)
        let decoded = try PropertyListDecoder().decode(CachedFeaturePrint.self, from: data)
        #expect(decoded.modified == date)
        #expect(decoded.features.sharpness == 42)
        #expect(SimilarClustering.cosine(original, decoded.features.vector) > 0.999)
        #expect(!VisionFeatureExtractor().isSimilar([1, 0], [0, 1]))
    }

    @Test @MainActor func indexUsesDiskCacheAndInvalidatesAnEditedPhoto() async throws {
        let directory = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: ".vision-cache-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let demo = DemoSource(count: 12, now: Date(timeIntervalSince1970: 1_790_000_000))
        let photos = await demo.loadAll()
        let burst = photos.filter { ["demo/0", "demo/1", "demo/2"].contains($0.id) }
        let firstVideo = photos.first(where: \.isVideo)
        let video = try #require(firstVideo)
        try #require(burst.count == 3)
        let thumbnails = ThumbnailLoader(source: demo)
        let index = VisionSimilarIndex(thumbnails: thumbnails, directory: directory, name: "mock",
                                       extractor: FixedFeatureExtractor())
        var progress: [Double] = []
        let groups = await index.groups(for: photos) { progress.append($0) }
        #expect(index.lastStats.computed >= 3)
        #expect(index.lastStats.fromCache == 0)
        #expect(progress.first == 0 && progress.last == 1)
        #expect(index.group(of: burst[0].id)?.ids.count == 3)
        #expect(index.group(of: video.id) == nil)

        let reloaded = VisionSimilarIndex(thumbnails: thumbnails, directory: directory, name: "mock",
                                          extractor: FixedFeatureExtractor())
        #expect(await reloaded.groups(for: photos) { _ in } == groups)
        #expect(reloaded.lastStats.fromCache == index.lastStats.computed)
        #expect(reloaded.lastStats.computed == 0)

        let first = burst[0]
        let edited = Photo(id: first.id, date: first.date, modified: first.date.addingTimeInterval(1),
                           pixelWidth: first.pixelWidth, pixelHeight: first.pixelHeight)
        let updated = photos.map { $0.id == edited.id ? edited : $0 }
        #expect(await reloaded.groups(for: updated) { _ in } == groups)
        #expect(reloaded.lastStats.computed == 1)
        await reloaded.clearCache()
        #expect(reloaded.group(of: edited.id) == nil)
        #expect(reloaded.lastStats.computed == 0)
    }
}

private struct FixedFeatureExtractor: SimilarFeatureExtracting {
    func features(of image: CGImage) async throws -> SimilarFeatures {
        SimilarFeatures(vector: [1, 0], sharpness: Float(image.width))
    }

    func isSimilar(_ a: [Float], _ b: [Float]) -> Bool {
        SimilarClustering.cosine(a, b) >= 0.95
    }
}

@Suite("Cleanup order")
struct CleanupOrderTests {
    @Test func rankingUsesLocalSignalsAndBreaksTiesByDate() {
        func make(_ id: String, time: Double, video: Bool = false, duration: Double = 0, shot: Bool = false) -> Photo {
            Photo(id: id, date: Date(timeIntervalSince1970: time), pixelWidth: 20, pixelHeight: 20,
                  kind: video ? .video : .image, duration: duration, isScreenshot: shot)
        }
        let best = make("best", time: 7)
        let similar = make("similar", time: 1)
        let shot = make("shot", time: 2, shot: true)
        let long = make("long", time: 3, video: true, duration: 60)
        let big = make("big", time: 4)
        let ordinary = make("ordinary", time: 6)
        let group = SimilarGroup(ids: [best.id, similar.id], bestID: best.id)
        let groups = [best.id: group, similar.id: group]
        let sizes: [String: Int64] = [big.id: 24_000_000, long.id: 40_000_000, shot.id: 800_000]
        let photos = [ordinary, big, similar, best, shot, long]
        #expect(PhotoWheelOrder.recommendationScore(for: best, byteSize: nil, group: group) == 0)
        #expect(PhotoWheelOrder.recommendationScore(for: long, byteSize: sizes[long.id], group: nil) == 3)
        // The similar group stays together, ranked by its extra shot and led by its best shot.
        #expect(PhotoWheelOrder.recommended.sorted(photos, sizes: sizes, groups: groups).map(\.id) ==
                ["best", "similar", "shot", "long", "big", "ordinary"])
        #expect(PhotoWheelOrder.largestFirst.sorted(photos, sizes: sizes).map(\.id) ==
                ["long", "big", "shot", "best", "ordinary", "similar"])
        #expect(PhotoWheelOrder.newestFirst.sorted(photos).map(\.id) ==
                ["best", "ordinary", "big", "long", "shot", "similar"])
    }
}

@Suite struct WheelModeTests {
    private func request(_ session: DeleteSession) -> PhotoWheelRequest {
        PhotoWheelRequest(items: [], startPhotoID: nil, scopeTitle: "", deleteSession: session)
    }

    @Test func aDayOfTheCalendarOpensAViewingWheelAndTheCleanupEntriesACleaningOne() {
        #expect(request(.bookMonth(bookID: "year:2026", month: "2026-1", day: 12)).mode == .view)
        #expect(request(.book("year:2026")).mode == .view)
        #expect(request(.widgetDay(year: 2026, month: 1, day: 12)).mode == .view)
        #expect(request(.standalone).mode == .view)
        #expect(request(.cleanupCategory(.all)).mode == .clean)
        #expect(request(.cleanupScope(CleanupScope(year: 2026, month: 1))).mode == .clean)
    }

    @Test func viewingHasNoRecommendedOrderAndBothStartByDate() {
        #expect(!WheelMode.view.decides)
        #expect(WheelMode.clean.decides)
        #expect(!WheelMode.view.orders.contains(.recommended))
        #expect(WheelMode.clean.orders.contains(.recommended))
        #expect(WheelMode.view.defaultOrder == .newestFirst)
        #expect(WheelMode.clean.defaultOrder == .newestFirst)
    }
}
