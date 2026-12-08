import CoreGraphics
import FPCore
import Foundation
import Testing
@testable import FPMedia

@Suite("WidgetSnapshot: JPEG compression and 14-day snapshot writer")
struct WidgetSnapshotTests {
    private let utc = PhotoCalendar(timeZone: TimeZone(identifier: "UTC")!)

    private func makeTestImage(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
        for row in stride(from: 0, to: height, by: 16) {
            ctx.setFillColor(CGColor(srgbRed: CGFloat(row % 255) / 255, green: 0.45, blue: 0.72, alpha: 1))
            ctx.fill(CGRect(x: 0, y: row, width: width, height: 16))
        }
        return ctx.makeImage()!
    }

    @Test func encoderCapsDimensionsAndByteBudget() {
        let big = makeTestImage(width: 2400, height: 1600)
        let data = WidgetImageEncoder.encodeJPEG(big)
        #expect(data != nil)
        if let data {
            #expect(data.count > 0)
            #expect(data.count <= WidgetMemoryConfig.maxJPEGBytes)
        }
        let downscaled = WidgetImageEncoder.downscaleIfNeeded(big, maxLongEdge: WidgetMemoryConfig.maxLongEdgePixels)
        #expect(max(downscaled.width, downscaled.height) == WidgetMemoryConfig.maxLongEdgePixels)
    }

    @Test func generatorWritesFourteenDayDemoSnapshotAndPrunesOnRevoke() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fliphoto-widget-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = WidgetSnapshotStore(containerURL: tempDir)
        let now = utc.date(year: 2026, month: 12, day: 8, hour: 12)!
        let demo = DemoSource(count: 180, now: now, calendar: utc)
        let photos = await demo.loadAll()
        let publication = WidgetSnapshotPublication()

        let changedFirst = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos,
            access: .full,
            isDemo: true,
            source: demo,
            store: store,
            now: now,
            calendar: utc,
            generation: publication.next()
        )
        #expect(changedFirst == true)

        let manifest = try #require(store.loadManifest())
        #expect(manifest.version == WidgetMemoryManifest.currentVersion)
        #expect(manifest.access == .authorized)
        #expect(manifest.isDemo == true)
        #expect(manifest.days.count == WidgetMemoryConfig.scheduleDays)
        #expect(manifest.days.first?.date == "2026-12-08")
        #expect(manifest.days.first?.kind == .onThisDay)
        #expect(!(manifest.days.first?.items.isEmpty ?? true))

        // Every referenced image exists on disk, stays within 300 KB, and downsamples cleanly.
        for day in manifest.days {
            for item in day.items {
                let url = store.imageURL(for: item.imageFileName)
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                #expect(size > 0 && size <= WidgetMemoryConfig.maxJPEGBytes)
                let decoded = WidgetImageEncoder.downsampleImage(at: url, maxPixelSize: 320)
                #expect(decoded != nil)
            }
        }
        try store.writeImage(Data(), fileName: "orphan.jpg")
        store.pruneUnusedImages(keeping: [])
        #expect(!store.imageExists("orphan.jpg"))
        #expect(manifest.days.flatMap(\.items).allSatisfy { store.imageExists($0.imageFileName) })

        // Second sync with identical inputs produces no redundant reload.
        let changedSecond = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos,
            access: .full,
            isDemo: true,
            source: demo,
            store: store,
            now: now,
            calendar: utc,
            generation: publication.next()
        )
        #expect(changedSecond == false)

        // Keep one previously published photo when access narrows and remove the other JPEGs.
        let publishedItems = manifest.days.flatMap(\.items)
        let kept = try #require(publishedItems.first)
        let revokedItems = publishedItems.filter { $0.assetID != kept.assetID }
        #expect(!revokedItems.isEmpty)
        let limited = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos.filter { $0.id == kept.assetID }, access: .limited, isDemo: true, source: demo,
            store: store, now: now, calendar: utc, generation: publication.next(), clearOnly: true
        )
        #expect(limited)
        let limitedManifest = try #require(store.loadManifest())
        #expect(limitedManifest.access == .limited)
        #expect(Set(limitedManifest.days.flatMap(\.items).map(\.assetID)) == [kept.assetID])
        #expect(store.imageExists(kept.imageFileName))
        #expect(revokedItems.allSatisfy { !store.imageExists($0.imageFileName) })

        // Revoking access writes `.noAccess` manifest and cleans up cached JPEGs.
        let stale = publication.next()
        let changedRevoked = await WidgetSnapshotGenerator.writeSnapshot(
            photos: [],
            access: .denied,
            isDemo: false,
            source: demo,
            store: store,
            now: now,
            calendar: utc,
            generation: publication.next()
        )
        #expect(changedRevoked == true)
        let revokedManifest = try #require(store.loadManifest())
        #expect(revokedManifest.access == .noAccess)
        #expect(revokedManifest.days.isEmpty)
        let leftover = (try? FileManager.default.contentsOfDirectory(atPath: store.imagesDirectoryURL.path)) ?? []
        #expect(leftover.isEmpty)

        let changedStale = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos, access: .full, isDemo: true, source: demo, store: store,
            now: now, calendar: utc, generation: stale
        )
        #expect(!changedStale)
        #expect(store.loadManifest()?.access == .noAccess)
        #expect((try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectoryURL.path)).isEmpty)
    }
}
