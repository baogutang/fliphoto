import Foundation
import Testing
@testable import FPCore

@MainActor
@Suite("AtelierStore")
struct AtelierStoreTests {

    @Test func defaultsOnFirstLaunch() {
        let store = AtelierStore.inMemory()
        #expect(store.soundEnabled)
        #expect(store.hapticsEnabled)
        #expect(store.totalBytesCleaned == 0)
        #expect(store.iCloudOriginalsEnabled)
        #expect(store.customBooks.isEmpty)
    }

    @Test func defaultSpineColours() {
        let store = AtelierStore.inMemory()
        // Year books walk the Android palette order by shelf index.
        #expect(store.coverConfig(for: "year:2026", indexHint: 0).spineColor == .meadow)
        #expect(store.coverConfig(for: "year:2025", indexHint: 1).spineColor == .vermilion)
        #expect(store.coverConfig(for: "year:2019", indexHint: 7).spineColor == .meadow)
        #expect(store.coverConfig(for: "year:2019", indexHint: -1).spineColor == .rose)
        #expect(store.coverConfig(for: BookID.onThisDay).spineColor == .saffron)
        #expect(store.coverConfig(for: BookID.favorites).spineColor == .rose)
        #expect(store.coverConfig(for: BookID.anthology).spineColor == .cobalt)
        #expect(store.coverConfig(for: "custom:unknown").spineColor == .iris)
    }

    @Test func savedConfigWins() {
        let store = AtelierStore.inMemory()
        store.saveCoverConfig(BookCoverConfig(spineColor: .obsidian, customPhotoID: "p1"), for: "year:2026")
        #expect(store.coverConfig(for: "year:2026", indexHint: 0) == BookCoverConfig(spineColor: .obsidian, customPhotoID: "p1"))
    }

    @Test func iCloudOriginalsSwitch() {
        let store = AtelierStore.inMemory()
        store.setICloudOriginalsEnabled(false)
        #expect(!store.iCloudOriginalsEnabled)
        #expect(!store.snapshot().iCloudOriginalsEnabled)
    }

    @Test func cleaningIsRecorded() {
        let store = AtelierStore.inMemory()
        store.recordCleanedBytes(1000, monthKey: "2026-8")
        store.recordCleanedBytes(500)
        #expect(store.totalBytesCleaned == 1500)
        #expect(store.isMonthCleaned(year: 2026, month: 8))
        #expect(!store.isMonthCleaned(year: 2026, month: 7))
    }

    @Test func customBooks() {
        let store = AtelierStore.inMemory()
        let a = store.addCustomBook(title: "  ", photoIDs: ["1"], spineColor: .rose, now: Date(timeIntervalSince1970: 100))
        let b = store.addCustomBook(title: "旅行", photoIDs: ["2"], spineColor: .cobalt, now: Date(timeIntervalSince1970: 100))
        #expect(["我的翻页书", "My Flipbook"].contains(a.title)) // default name follows the app language
        #expect(a.id != b.id)
        #expect(store.customBooks.map(\.id) == [b.id, a.id])
        #expect(store.coverConfig(for: b.id).spineColor == .cobalt)
        #expect(store.coverConfig(for: b.id).customTitle == "旅行")
        store.deleteCustomBook(id: b.id)
        #expect(store.customBooks.map(\.id) == [a.id])
        #expect(store.coverConfigs[b.id] == nil)
    }

    @Test func dayCoverRule() {
        let store = AtelierStore.inMemory()
        let shot = photo("s", 2026, 8, 22, hour: 8, screenshot: true)
        let p1 = photo("p1", 2026, 8, 22, hour: 9)
        let p2 = photo("p2", 2026, 8, 22, hour: 10)
        let month = BookShelf.monthSpread(year: 2026, month: 8, photos: [p2, shot, p1], calendar: utc)
        #expect(store.dayCover(in: month, day: 22)?.id == "p1") // first non-screenshot
        store.setDayCoverPhoto(year: 2026, month: 8, day: 22, photoID: "p2")
        #expect(store.dayCover(in: month, day: 22)?.id == "p2")
        store.setDayCoverPhoto(year: 2026, month: 8, day: 22, photoID: "gone")
        #expect(store.dayCover(in: month, day: 22)?.id == "p1")
        store.clearDayCoverPhoto(year: 2026, month: 8, day: 22)
        #expect(store.dayCoverPhotoID(year: 2026, month: 8, day: 22) == nil)
        #expect(store.dayCover(in: month, day: 21) == nil)
    }

    @Test func persistsAcrossLaunches() {
        let disk = MemoryAtelierPersistence()
        do {
            let store = AtelierStore(persistence: disk)
            store.setSoundEnabled(false)
            store.setICloudOriginalsEnabled(false)
            store.saveCoverConfig(BookCoverConfig(spineColor: .iris, customPhotoID: "c", customTitle: "T"), for: "year:2020")
            store.setDayCoverPhoto(year: 2020, month: 1, day: 2, photoID: "d")
            store.recordCleanedBytes(42, monthKey: "2020-1")
            store.addCustomBook(title: "书", photoIDs: ["a", "b"], spineColor: .meadow)
        }
        let again = AtelierStore(persistence: disk)
        #expect(!again.soundEnabled)
        #expect(again.hapticsEnabled)
        #expect(!again.iCloudOriginalsEnabled)
        #expect(again.coverConfig(for: "year:2020").customTitle == "T")
        #expect(again.dayCoverPhotoID(year: 2020, month: 1, day: 2) == "d")
        #expect(again.totalBytesCleaned == 42)
        #expect(again.isMonthCleaned(year: 2020, month: 1))
        #expect(again.customBooks.first?.photoIDs == ["a", "b"])
    }

    @Test func fileRoundTripAndForwardCompatibility() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fp-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = FileAtelierPersistence(url: dir.appendingPathComponent("atelier.json"))
        file.save(AtelierDocument(soundEnabled: false, iCloudOriginalsEnabled: false))
        #expect(file.load()?.soundEnabled == false)
        #expect(file.load()?.iCloudOriginalsEnabled == false)
        // A document from a newer version with unknown fields (or an old dropped one, like
        // favoriteIDs) and a missing one still loads.
        try Data(#"{"version": 9, "hapticsEnabled": false, "favoriteIDs": ["x"], "somethingNew": [1, 2]}"#.utf8).write(to: file.url)
        let doc = try #require(file.load())
        #expect(doc.hapticsEnabled == false)
        #expect(doc.soundEnabled == true)
        #expect(doc.iCloudOriginalsEnabled == true)
    }

    @Test func gridZoomLevelIsRememberedWithoutCountingAsAChange() throws {
        let persistence = MemoryAtelierPersistence()
        let store = AtelierStore(persistence: persistence)
        #expect(store.gridZoomLevel == 3)
        let r0 = store.revision
        store.setGridZoomLevel(5)
        #expect(store.revision == r0)
        #expect(AtelierStore(persistence: persistence).gridZoomLevel == 5)
        // Older documents have no level: the default.
        let old = try JSONDecoder().decode(AtelierDocument.self, from: Data(#"{"version": 2}"#.utf8))
        #expect(old.gridZoomLevel == 3)
    }

    @Test func revisionCountsChanges() {
        let store = AtelierStore.inMemory()
        let r0 = store.revision
        store.toggleHaptics()
        store.setSoundEnabled(store.soundEnabled) // no change
        #expect(store.revision == r0 + 1)
    }
}

@Suite("LaunchOptions")
struct LaunchOptionsTests {
    @Test func parsesPairsAndFlags() {
        let o = LaunchOptions(arguments: ["/app", "-screen", "book", "-page", "8", "-demo", "-orient", "left", "-repeat", "6", "-offset", "-2"])
        #expect(o.screen == "book")
        #expect(o.int("page") == 8)
        #expect(o.isDemo)
        #expect(o.orient == "left")
        #expect(o.repeatCount == 6)
        #expect(o.int("offset") == -2)
        #expect(o["missing"] == nil)
    }

    @Test func ignoresSystemArguments() {
        let o = LaunchOptions(arguments: ["/app", "-NSDocumentRevisionsDebugMode", "YES", "-AppleLanguages", "(zh-Hans)", "--extra", "x", "-screen", "home"])
        #expect(o.values == ["screen": "home"])
    }

    @Test func defaults() {
        let o = LaunchOptions(arguments: ["/app"])
        #expect(o.screen == nil)
        #expect(!o.isDemo)
        #expect(o.repeatCount == 1)
        #expect(o.demoCount == 240)
        #expect(LaunchOptions(arguments: ["/app", "-demo", "0"]).isDemo == false)
    }
}

@MainActor
@Suite("ObservationWatch")
struct ObservationWatchTests {
    @Test func firesAfterChange() async throws {
        let store = AtelierStore.inMemory()
        var seen: [Int] = []
        let watch = ObservationWatch({ store.revision }, onChange: { seen.append($0) })
        store.toggleSound()
        store.toggleHaptics() // same main-queue turn: coalesced
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen == [2])
        store.toggleSound()
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen == [2, 3])
        watch.cancel()
        store.toggleHaptics()
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen == [2, 3])
    }
}

@MainActor
@Suite("Cleanup history")
struct CleanupHistoryTests {
    @Test func confirmedBatchesUseCaptureMonthsAndKeepTheirBaseline() throws {
        let disk = MemoryAtelierPersistence()
        let store = AtelierStore(persistence: disk)
        let july = CleaningMonth(year: 2026, month: 7)
        let august = CleaningMonth(year: 2026, month: 8)
        let earlier = photo("earlier", 2026, 7, 16)
        let later = photo("later", 2026, 8, 1)
        store.recordCleaned([earlier, later, earlier], byteSizes: ["earlier": 4_000],
                            countsBefore: [july: 8, august: 2], calendar: utc)
        store.recordCleaned([photo("another", 2026, 7, 2)], byteSizes: ["another": 3_000],
                            countsBefore: [july: 2], calendar: utc)
        let restored = AtelierStore(persistence: disk)
        #expect(restored.totalItemsCleaned == 3)
        #expect(restored.totalBytesCleaned == 7_000)
        #expect(restored.cleaningHistory[july.key] == CleaningMonthRecord(count: 2, bytes: 7_000, originalCount: 8))
        #expect(restored.cleaningHistory[august.key] == CleaningMonthRecord(count: 1, originalCount: 2))
        #expect(restored.snapshot().version == 2)
        #expect(restored.isMonthCleaned(year: 2026, month: 7))

        restored.recordCleaned([photo("new", 2026, 7, 31)], byteSizes: [:],
                               countsBefore: [july: 9], calendar: utc)
        #expect(restored.cleaningHistory[july.key]?.originalCount == 11)
    }

    @Test func legacyBytesAndMonthMarkersSurviveWithoutInventingCounts() throws {
        let json = Data(#"{"version":1,"totalBytesCleaned":42000,"cleanedMonths":["2026-8"]}"#.utf8)
        let document = try JSONDecoder().decode(AtelierDocument.self, from: json)
        let store = AtelierStore(persistence: MemoryAtelierPersistence(document))
        #expect(store.totalBytesCleaned == 42_000)
        #expect(store.totalItemsCleaned == 0)
        #expect(store.cleaningHistory.isEmpty)
        #expect(store.isMonthCleaned(year: 2026, month: 8))
        #expect(store.snapshot().version == 2)
    }

    @Test func heatLevelsAndEmptyMonths() {
        #expect(CleaningMonthRecord().heatLevel(remaining: 0) == nil)
        #expect(CleaningMonthRecord().heatLevel(remaining: 3) == 0)
        let levels = [1, 2, 3, 4, 5, 6, 7, 8].map {
            CleaningMonthRecord(count: $0, originalCount: 8).heatLevel(remaining: 8 - $0)
        }
        #expect(levels == [1, 1, 2, 2, 3, 3, 4, 4])
        #expect(CleaningMonthRecord(count: 8, originalCount: 8).heatLevel(remaining: 0) == 4)
        #expect(CleaningMonthRecord(count: 8, originalCount: 8).heatLevel(remaining: 24) == 1)
        #expect(CleaningMonth(key: "2026-13") == nil)
    }
}
