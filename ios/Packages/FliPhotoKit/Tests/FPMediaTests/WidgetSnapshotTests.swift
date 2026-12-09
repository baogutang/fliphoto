import CoreGraphics
import FPCore
import Foundation
import Testing
@testable import FPMedia

@Suite("WidgetSnapshot: JPEG compression and book snapshots")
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
        let day = try #require(photos.first { utc.year($0.date) == 2026 && utc.month($0.date) == 12 })
        let key = AtelierStore.dayKey(year: 2026, month: 12, day: utc.day(day.date))
        let yearID = BookID.year(2026)
        let settings = WidgetBookSettings(
            customBooks: [CustomBookRecord(id: "custom:test", title: "Outdoors", photoIDs: [day.id])],
            coverConfigs: [yearID: BookCoverConfig(spineColor: .iris, customPhotoID: day.id)],
            dayCovers: [key: day.id],
            monthNotes: ["2026-12": "A December note"]
        )

        let changedFirst = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos,
            access: .full,
            isDemo: true,
            source: demo,
            store: store,
            now: now,
            calendar: utc,
            generation: publication.next(),
            books: settings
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

        #expect(manifest.months.map(\.month.id) == ["2026-9", "2026-10", "2026-11", "2026-12", "2027-1", "2027-2"])
        let december = try #require(manifest.months.first { $0.id == "2026-12" })
        #expect(december.spine == .iris)
        #expect(december.note == "A December note")
        let dayCover = try #require(december.dayCovers[utc.day(day.date)])
        #expect(dayCover.assetID == day.id)
        #expect(manifest.shelf.first?.id == "custom:test")
        let yearBook = try #require(manifest.shelf.first { $0.id == yearID })
        let yearCover = try #require(yearBook.cover)
        #expect(yearCover.assetID == day.id)
        #expect(yearBook.spine == .iris)
        #expect(yearBook.photoCount == photos.filter { utc.year($0.date) == 2026 }.count)
        #expect(dayCover.imageFileName != yearCover.imageFileName)
        // The month's cover is one of its day covers, read larger.
        let monthCover = try #require(december.cover)
        #expect(december.dayCovers.values.contains { $0.assetID == monthCover.assetID })
        #expect(manifest.imageFileNames.contains(monthCover.imageFileName))
        for (thumbnail, edge, bytes) in [
            (dayCover, WidgetMemoryConfig.calendarThumbnailPixels, WidgetMemoryConfig.calendarJPEGBytes),
            (monthCover, WidgetMemoryConfig.monthCoverPixels, WidgetMemoryConfig.monthCoverJPEGBytes),
            (yearCover, WidgetMemoryConfig.shelfThumbnailPixels, WidgetMemoryConfig.shelfJPEGBytes)
        ] {
            let url = store.imageURL(for: thumbnail.imageFileName)
            let data = try Data(contentsOf: url)
            #expect(!data.isEmpty && data.count <= bytes)
            let image = try #require(WidgetImageEncoder.downsampleImage(at: url, maxPixelSize: 2000))
            #expect(max(image.width, image.height) <= edge)
        }

        // Every memory image exists on disk, stays within the byte limit, and downsamples cleanly.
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
        #expect(manifest.imageFileNames.allSatisfy { store.imageExists($0) })

        // Second sync with identical inputs produces no redundant reload.
        let changedSecond = await WidgetSnapshotGenerator.writeSnapshot(
            photos: photos,
            access: .full,
            isDemo: true,
            source: demo,
            store: store,
            now: now,
            calendar: utc,
            generation: publication.next(),
            books: settings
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
        #expect(limitedManifest.months.flatMap { $0.dayCovers.values }.allSatisfy { $0.assetID == kept.assetID })
        #expect(limitedManifest.shelf.allSatisfy { $0.photoCount == nil })
        #expect(limitedManifest.shelf.compactMap(\.cover).allSatisfy { $0.assetID == kept.assetID })
        #expect(!store.imageExists(yearCover.imageFileName))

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
        #expect(revokedManifest.months.isEmpty)
        #expect(revokedManifest.shelf.isEmpty)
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
