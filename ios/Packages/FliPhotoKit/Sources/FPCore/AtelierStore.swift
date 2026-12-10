import Foundation
import Observation

/// Everything FliPhoto remembers, 100% on the device. Port of Android `AtelierStore`.
///
/// Kept: cover configs, day covers (the calendar cell's photo), the sound / haptics switches, the
/// iCloud originals switch, bytes freed by cleaning (+ which months were cleaned), custom books.
/// Not here, unlike Android: favourites (they are the system Photos favourites, read from
/// `Photo.isFavorite` and written through `FPMedia`), the dark/light appearance switch (4.0 has
/// none), month notes and stickers (not part of the iOS scope yet).
///
/// Observable: SwiftUI views re-render on change. UIKit code that caches derived drawings (closed
/// books, spreads) watches [revision], which goes up by one on every change — see
/// `observeChanges(of:_:)` in `ObservationHelpers.swift`.
@MainActor
@Observable
public final class AtelierStore {

    public private(set) var soundEnabled: Bool
    public private(set) var hapticsEnabled: Bool
    /// May the photo detail download a full-quality original from iCloud when zoomed in?
    /// (Default on. Everything else only ever uses what is on the device.)
    public private(set) var iCloudOriginalsEnabled: Bool
    public private(set) var totalBytesCleaned: Int64
    public private(set) var cleaningHistory: [String: CleaningMonthRecord]
    public var totalItemsCleaned: Int { cleaningHistory.values.reduce(0) { $0 + $1.count } }
    public private(set) var coverConfigs: [String: BookCoverConfig]
    /// "2026-8-22" → photo id.
    public private(set) var dayCovers: [String: String]
    /// "2026-8"
    public private(set) var cleanedMonths: Set<String>
    /// Newest first.
    public private(set) var customBooks: [CustomBookRecord]
    /// The one-time hints of the cleanup pages have been seen (the card wheel's swipe hint, the
    /// "only noted, review later" hint after the first pick).
    public private(set) var wheelTipSeen: Bool
    public private(set) var markTipSeen: Bool
    /// How dense the timeline grid was last left (a zoom level's raw value; see `GridZoomLevel`).
    public private(set) var gridZoomLevel: Int

    /// +1 on every change. Cheap to observe from UIKit.
    public private(set) var revision: Int = 0

    @ObservationIgnored private let persistence: any AtelierPersistence

    public init(persistence: any AtelierPersistence) {
        self.persistence = persistence
        let doc = persistence.load() ?? AtelierDocument()
        soundEnabled = doc.soundEnabled
        hapticsEnabled = doc.hapticsEnabled
        iCloudOriginalsEnabled = doc.iCloudOriginalsEnabled
        totalBytesCleaned = doc.totalBytesCleaned
        cleaningHistory = doc.cleaningHistory
        coverConfigs = doc.coverConfigs
        dayCovers = doc.dayCovers
        cleanedMonths = Set(doc.cleanedMonths)
        customBooks = doc.customBooks
        wheelTipSeen = doc.wheelTipSeen
        markTipSeen = doc.markTipSeen
        gridZoomLevel = doc.gridZoomLevel
    }

    /// The app's store: a JSON file in Application Support.
    public static func live() -> AtelierStore {
        AtelierStore(persistence: FileAtelierPersistence.default)
    }

    /// Nothing persisted (previews, tests, demo mode).
    public static func inMemory() -> AtelierStore {
        AtelierStore(persistence: MemoryAtelierPersistence())
    }

    // MARK: Switches

    public func setSoundEnabled(_ on: Bool) {
        guard on != soundEnabled else { return }
        soundEnabled = on
        commit()
    }

    public func setHapticsEnabled(_ on: Bool) {
        guard on != hapticsEnabled else { return }
        hapticsEnabled = on
        commit()
    }

    public func setICloudOriginalsEnabled(_ on: Bool) {
        guard on != iCloudOriginalsEnabled else { return }
        iCloudOriginalsEnabled = on
        commit()
    }

    public func markWheelTipSeen() {
        guard !wheelTipSeen else { return }
        wheelTipSeen = true
        commit()
    }

    public func markMarkTipSeen() {
        guard !markTipSeen else { return }
        markTipSeen = true
        commit()
    }

    /// Remembers the grid's zoom level. Saved, but not counted as a change of the books
    /// (``revision`` stays: nothing drawn from the store depends on it).
    public func setGridZoomLevel(_ level: Int) {
        guard level != gridZoomLevel else { return }
        gridZoomLevel = level
        persistence.save(snapshot())
    }

    public func toggleSound() { setSoundEnabled(!soundEnabled) }
    public func toggleHaptics() { setHapticsEnabled(!hapticsEnabled) }

    // MARK: Cleaning

    /// Adds [bytes] freed by a confirmed move to Recently Deleted; marks [monthKey] ("2026-8") cleaned.
    public func recordCleanedBytes(_ bytes: Int64, monthKey: String? = nil) {
        var changed = false
        if bytes > 0 {
            totalBytesCleaned += bytes
            changed = true
        }
        if let monthKey, !cleanedMonths.contains(monthKey) {
            cleanedMonths.insert(monthKey)
            changed = true
        }
        if changed { commit() }
    }

    /// Records one confirmed batch using capture dates, regardless of the route that submitted it.
    public func recordCleaned(_ photos: [Photo], byteSizes: [String: Int64],
                              countsBefore: [CleaningMonth: Int], calendar: PhotoCalendar = .current) {
        var seen = Set<String>()
        let months = Dictionary(grouping: photos.filter { seen.insert($0.id).inserted }) {
            CleaningMonth($0.date, calendar: calendar)
        }
        guard !months.isEmpty else { return }
        for (month, items) in months {
            let bytes = items.reduce(Int64(0)) { $0 + max(0, byteSizes[$1.id] ?? 0) }
            cleaningHistory[month.key, default: CleaningMonthRecord()]
                .add(count: items.count, bytes: bytes, visibleBefore: countsBefore[month, default: 0])
            cleanedMonths.insert(month.key)
            totalBytesCleaned += bytes
        }
        commit()
    }

    public func isMonthCleaned(year: Int, month: Int) -> Bool { cleanedMonths.contains("\(year)-\(month)") }

    // MARK: Covers

    /// The stored config, or the default for this book. [indexHint] is the book's index on the
    /// home shelf (it picks the default spine colour, so pass the real shelf index everywhere).
    public func coverConfig(for bookID: String, indexHint: Int = 0) -> BookCoverConfig {
        if let c = coverConfigs[bookID] { return c }
        return BookCoverConfig(spineColor: Self.defaultSpine(for: bookID, indexHint: indexHint, customBooks: customBooks))
    }

    public func saveCoverConfig(_ config: BookCoverConfig, for bookID: String) {
        coverConfigs[bookID] = config
        commit()
    }

    /// Default spine colours, same rule as Android.
    public nonisolated static func defaultSpine(for bookID: String, indexHint: Int, customBooks: [CustomBookRecord]) -> BookSpineColor {
        let paletteOrder: [BookSpineColor] = [.meadow, .vermilion, .saffron, .cobalt, .iris, .tangerine, .rose]
        switch bookID {
        case BookID.onThisDay: return .saffron
        case BookID.favorites: return .rose
        case BookID.anthology: return .cobalt
        default:
            if bookID.hasPrefix(BookID.customPrefix) {
                return customBooks.first { $0.id == bookID }?.spineColor ?? .iris
            }
            let n = paletteOrder.count
            return paletteOrder[((indexHint % n) + n) % n]
        }
    }

    // MARK: Custom books

    @discardableResult
    public func addCustomBook(title: String, photoIDs: [String], spineColor: BookSpineColor, now: Date = Date()) -> CustomBookRecord {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var id = BookID.customPrefix + String(Int64(now.timeIntervalSince1970 * 1000))
        while customBooks.contains(where: { $0.id == id }) { id += "+" }
        let rec = CustomBookRecord(
            id: id,
            title: trimmed.isEmpty ? String(localized: "我的翻页书", bundle: .module) : trimmed,
            photoIDs: photoIDs,
            spineColor: spineColor,
            createdAt: now
        )
        customBooks.insert(rec, at: 0)
        coverConfigs[rec.id] = BookCoverConfig(spineColor: spineColor, customTitle: rec.title)
        commit()
        return rec
    }

    public func deleteCustomBook(id: String) {
        customBooks.removeAll { $0.id == id }
        coverConfigs[id] = nil
        commit()
    }

    // MARK: Day covers (the photo a calendar cell shows)

    public nonisolated static func dayKey(year: Int, month: Int, day: Int) -> String { "\(year)-\(month)-\(day)" }

    public func dayCoverPhotoID(year: Int, month: Int, day: Int) -> String? {
        dayCovers[Self.dayKey(year: year, month: month, day: day)]
    }

    public func setDayCoverPhoto(year: Int, month: Int, day: Int, photoID: String) {
        dayCovers[Self.dayKey(year: year, month: month, day: day)] = photoID
        commit()
    }

    /// Back to the automatic choice for that day.
    public func clearDayCoverPhoto(year: Int, month: Int, day: Int) {
        if dayCovers.removeValue(forKey: Self.dayKey(year: year, month: month, day: day)) != nil { commit() }
    }

    /// The photo the calendar cell of [day] shows: the user's pick if it is still among that
    /// day's photos, else the first non-screenshot, else the first photo; nil if the day is empty.
    public func dayCover(in month: MonthSpread, day: Int) -> Photo? {
        month.cover(on: day, preferredID: dayCoverPhotoID(year: month.year, month: month.month, day: day))
    }

    // MARK: Persistence

    private func commit() {
        revision &+= 1
        persistence.save(snapshot())
    }

    /// The whole state as a document (what gets written).
    public func snapshot() -> AtelierDocument {
        AtelierDocument(
            soundEnabled: soundEnabled,
            hapticsEnabled: hapticsEnabled,
            iCloudOriginalsEnabled: iCloudOriginalsEnabled,
            totalBytesCleaned: totalBytesCleaned,
            coverConfigs: coverConfigs,
            dayCovers: dayCovers,
            cleanedMonths: cleanedMonths.sorted(),
            customBooks: customBooks,
            cleaningHistory: cleaningHistory,
            wheelTipSeen: wheelTipSeen,
            markTipSeen: markTipSeen,
            gridZoomLevel: gridZoomLevel
        )
    }
}

/// The persisted form of [AtelierStore]. Versioned JSON; unknown or missing fields fall back to
/// defaults (so a field can be added or dropped without a migration).
public struct AtelierDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 2
    public var version: Int = Self.currentVersion
    public var soundEnabled: Bool = true
    public var hapticsEnabled: Bool = true
    public var iCloudOriginalsEnabled: Bool = true
    public var totalBytesCleaned: Int64 = 0
    public var coverConfigs: [String: BookCoverConfig] = [:]
    public var dayCovers: [String: String] = [:]
    public var cleanedMonths: [String] = []
    public var customBooks: [CustomBookRecord] = []
    public var cleaningHistory: [String: CleaningMonthRecord] = [:]
    public var wheelTipSeen: Bool = false
    public var markTipSeen: Bool = false
    /// The timeline grid's zoom level (3 = the default density).
    public var gridZoomLevel: Int = Self.defaultGridZoomLevel
    public static let defaultGridZoomLevel = 3

    public init(
        soundEnabled: Bool = true, hapticsEnabled: Bool = true, iCloudOriginalsEnabled: Bool = true,
        totalBytesCleaned: Int64 = 0, coverConfigs: [String: BookCoverConfig] = [:], dayCovers: [String: String] = [:],
        cleanedMonths: [String] = [], customBooks: [CustomBookRecord] = [],
        cleaningHistory: [String: CleaningMonthRecord] = [:],
        wheelTipSeen: Bool = false, markTipSeen: Bool = false, gridZoomLevel: Int = Self.defaultGridZoomLevel
    ) {
        self.soundEnabled = soundEnabled
        self.hapticsEnabled = hapticsEnabled
        self.iCloudOriginalsEnabled = iCloudOriginalsEnabled
        self.totalBytesCleaned = totalBytesCleaned
        self.coverConfigs = coverConfigs
        self.dayCovers = dayCovers
        self.cleanedMonths = cleanedMonths
        self.customBooks = customBooks
        self.cleaningHistory = cleaningHistory
        self.wheelTipSeen = wheelTipSeen
        self.markTipSeen = markTipSeen
        self.gridZoomLevel = gridZoomLevel
    }

    private enum CodingKeys: String, CodingKey {
        case version, soundEnabled, hapticsEnabled, iCloudOriginalsEnabled, totalBytesCleaned, coverConfigs, dayCovers, cleanedMonths, customBooks, cleaningHistory
        case wheelTipSeen, markTipSeen, gridZoomLevel
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        soundEnabled = (try? c.decode(Bool.self, forKey: .soundEnabled)) ?? true
        hapticsEnabled = (try? c.decode(Bool.self, forKey: .hapticsEnabled)) ?? true
        iCloudOriginalsEnabled = (try? c.decode(Bool.self, forKey: .iCloudOriginalsEnabled)) ?? true
        totalBytesCleaned = (try? c.decode(Int64.self, forKey: .totalBytesCleaned)) ?? 0
        coverConfigs = (try? c.decode([String: BookCoverConfig].self, forKey: .coverConfigs)) ?? [:]
        dayCovers = (try? c.decode([String: String].self, forKey: .dayCovers)) ?? [:]
        cleanedMonths = (try? c.decode([String].self, forKey: .cleanedMonths)) ?? []
        customBooks = (try? c.decode([CustomBookRecord].self, forKey: .customBooks)) ?? []
        wheelTipSeen = (try? c.decode(Bool.self, forKey: .wheelTipSeen)) ?? false
        markTipSeen = (try? c.decode(Bool.self, forKey: .markTipSeen)) ?? false
        gridZoomLevel = (try? c.decode(Int.self, forKey: .gridZoomLevel)) ?? Self.defaultGridZoomLevel
        cleaningHistory = ((try? c.decode([String: CleaningMonthRecord].self, forKey: .cleaningHistory)) ?? [:])
            .filter { key, record in
                CleaningMonth(key: key)?.key == key && record.count > 0
                    && record.bytes >= 0 && record.originalCount >= record.count
            }
    }
}

/// Where the store's document lives.
public protocol AtelierPersistence: Sendable {
    func load() -> AtelierDocument?
    func save(_ document: AtelierDocument)
}

/// JSON file, written atomically on every change (the document is small).
public struct FileAtelierPersistence: AtelierPersistence {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// `Application Support/FliPhoto/atelier.json`.
    public static var `default`: FileAtelierPersistence {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return FileAtelierPersistence(url: base.appendingPathComponent("FliPhoto", isDirectory: true).appendingPathComponent("atelier.json"))
    }

    public func load() -> AtelierDocument? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AtelierDocument.self, from: data)
    }

    public func save(_ document: AtelierDocument) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(document).write(to: url, options: [.atomic])
        } catch {
            // Losing one write of preferences is not worth crashing for; the next change retries.
        }
    }
}

/// Keeps the document in memory only.
public final class MemoryAtelierPersistence: AtelierPersistence, @unchecked Sendable {
    private let lock = NSLock()
    private var document: AtelierDocument?

    public init(_ initial: AtelierDocument? = nil) { document = initial }

    public func load() -> AtelierDocument? {
        lock.lock(); defer { lock.unlock() }
        return document
    }

    public func save(_ document: AtelierDocument) {
        lock.lock(); defer { lock.unlock() }
        self.document = document
    }
}
