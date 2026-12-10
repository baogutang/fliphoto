import FPBook
import FPCore
import FPMedia
import FPPages
import FPPhotoWheel
import FPSensory
import FPStage
import FPWheel
import Observation
import os
import UIKit
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel(options: .current)
    static let log = Logger(subsystem: "app.fliphoto", category: "app")

    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let orientation: StageOrientationController
    let home = HomeWheelState()
    let similar: any SimilarIndexing
    let catalog: CleanupCatalog
    var nightStage = false
    var deleteFailed = false
    /// The route entry on top of the stack (cleanup tips show only there).
    var topRoute: ObjectIdentifier?
    var pendingDeepLink: WidgetDeepLink.Destination?
    private(set) var refreshingAccess = false

    @ObservationIgnored private var bookStates: [String: BookState] = [:]
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private var shelfKey: ShelfKey?
    @ObservationIgnored private var shelfCache: [BookCollection] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var askingAccess = false
    @ObservationIgnored private var showingLimitedPicker = false
    @ObservationIgnored private var sensoryWatch: ObservationWatch<SensorySettings>?
    @ObservationIgnored private var widgetLibraryWatch: ObservationWatch<WidgetSyncSignal>?
    @ObservationIgnored private var widgetDayObservation: WidgetDayObservation?
    @ObservationIgnored private var widgetSyncTask: Task<Void, Never>?
    @ObservationIgnored private let widgetPublication = WidgetSnapshotPublication()

    init(options: LaunchOptions) {
        self.options = options
        let demo = options.isDemo || options.screen != nil
        let store: AtelierStore
        if let name = options.string("store-file")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let safeName = URL(fileURLWithPath: name).lastPathComponent
            let base = FileAtelierPersistence.default.url.deletingLastPathComponent()
            store = AtelierStore(persistence: FileAtelierPersistence(url: base.appendingPathComponent(safeName)))
        } else {
            store = demo || options.repeatCount > 1 ? .inMemory() : .live()
        }
        self.store = store
        media = demo ? .demo(store: store, count: options.demoCount, repeatCount: options.repeatCount)
            : .make(options: options, store: store)
        let sensory = Sensory.live()
        self.sensory = sensory
        orientation = StageOrientationController(forced: options.orient.flatMap(StageOrientation.init(launchValue:)))
        similar = demo ? DemoSimilarIndex() : VisionSimilarIndex(thumbnails: media.thumbnails)
        catalog = CleanupCatalog(media: media, similar: similar, store: store)
        _ = StageType.registerFonts()

        sensoryWatch = ObservationWatch({
            SensorySettings(sound: store.soundEnabled, haptics: store.hapticsEnabled)
        }) { settings in
            sensory.apply(soundEnabled: settings.sound, hapticsEnabled: settings.haptics)
        }
        sensory.apply(soundEnabled: store.soundEnabled, hapticsEnabled: store.hapticsEnabled)

        widgetLibraryWatch = ObservationWatch({ [weak self] in
            guard let self else { return WidgetSyncSignal(revision: 0, access: .notDetermined, reloadCount: 0, books: nil) }
            return WidgetSyncSignal(
                revision: self.media.library.revision,
                access: self.media.library.access,
                reloadCount: self.media.library.reloadCount,
                books: self.widgetBookSettings
            )
        }) { [weak self] _ in
            guard let self, self.started else { return }
            self.scheduleWidgetSnapshotSync()
        }
    }

    var books: [BookCollection] {
        let key = ShelfKey(revision: media.library.revision, custom: store.customBooks)
        if key != shelfKey {
            shelfCache = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
            shelfKey = key
        }
        return shelfCache
    }

    func start() async {
        guard !started else { return }
        started = true
        orientation.start()
        widgetDayObservation = observeWidgetDayChanges()
        media.library.refreshAccess()
        if media.library.access.canRead { await media.library.reload() }
        if options.screen == "stats", options.bool("empty") != true { seedDemoCleaningHistory() }
        scheduleWidgetSnapshotSync()
    }

    private func seedDemoCleaningHistory() {
        let calendar = PhotoCalendar.current
        let byMonth = Dictionary(grouping: media.library.items) { CleaningMonth($0.date, calendar: calendar) }
        let months = byMonth.keys.sorted {
            $0.year == $1.year ? $0.month > $1.month : $0.year > $1.year
        }
        for (index, month) in months.prefix(6).enumerated() {
            let items = byMonth[month, default: []]
            let exampleCount = max(1, items.count * [1, 3, 8, 20][index % 4] / 4)
            let examples = (0..<exampleCount).map { offset in
                items[offset % items.count].withID("cleaned/\(month.key)/\(offset)")
            }
            store.recordCleaned(examples, byteSizes: Dictionary(uniqueKeysWithValues: examples.map { ($0.id, 4_000_000) }),
                                countsBefore: [month: items.count + examples.count], calendar: calendar)
        }
    }

    func handleForeground() async {
        await refreshAccess()
        if started { scheduleWidgetSnapshotSync() }
    }

    func handleOpenURL(_ url: URL) {
        guard let destination = WidgetDeepLink.parse(url) else {
            Self.log.warning("ignored unsupported URL: \(url.absoluteString, privacy: .public)")
            return
        }
        pendingDeepLink = destination
    }

    func consumePendingDeepLink() -> WidgetDeepLink.Destination? {
        defer { pendingDeepLink = nil }
        return pendingDeepLink
    }

    func scheduleWidgetSnapshotSync(clearOnly: Bool = false) {
        guard clearOnly || !refreshingAccess else { return }
        widgetSyncTask?.cancel()
        let access = media.library.access
        // Avoid writing an empty authorized manifest before the first reload finishes.
        if !clearOnly && access.canRead && media.library.reloadCount == 0 { return }
        let photos = media.library.items
        let isDemo = media.isDemo
        let source = media.source
        let books = widgetBookSettings
        let log = Self.log
        let generation = widgetPublication.next()

        widgetSyncTask = Task.detached(priority: .utility) {
            guard let store = WidgetSnapshotStore.appGroupStore() else {
                log.info("widget App Group container unavailable; skipping snapshot write")
                return
            }
            let changed = await WidgetSnapshotGenerator.writeSnapshot(
                photos: photos,
                access: access,
                isDemo: isDemo,
                source: source,
                store: store,
                generation: generation,
                clearOnly: clearOnly,
                books: books
            )
            guard changed || clearOnly, !Task.isCancelled else { return }
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
    }

    func refreshAccess() async {
        guard started, !askingAccess, !media.isDemo else { return }
        let before = media.library.access
        media.library.refreshAccess()
        let access = media.library.access
        guard access != before else { return }
        refreshingAccess = true
        nightStage = false
        defer { refreshingAccess = false }
        if !access.canRead || (before == .full && access == .limited) {
            scheduleWidgetSnapshotSync(clearOnly: true)
            await widgetSyncTask?.value
        }
        if access.canRead { await media.library.reload() }
    }

    func requestAccess() async {
        guard !askingAccess else { return }
        askingAccess = true
        defer { askingAccess = false }
        await media.library.requestAccess()
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func presentLimitedPicker() {
        guard media.library.access == .limited, !showingLimitedPicker,
              let controller = scene?.keyWindow?.rootViewController,
              controller.presentedViewController == nil else { return }
        let source = (media.source as? RepeatedSource)?.base ?? media.source
        guard let source = source as? PhotoKitSource else { return }
        showingLimitedPicker = true
        Task {
            defer { showingLimitedPicker = false }
            await source.presentLimitedLibraryPicker(from: controller)
            await media.library.reload()
        }
    }

    func bookState(for id: String) -> BookState {
        if let state = bookStates[id] { return state }
        let state = BookState(bookID: id)
        bookStates[id] = state
        return state
    }

    /// The review page's main button: every pick goes to the system confirmation, in batches.
    /// Picks no longer in the library are dropped first (the review page says so).
    func commitPicks() {
        guard !media.deleter.running, !media.deleteQueue.isEmpty else { return }
        Task {
            await media.deleter.commitPicks()
            guard let report = media.deleter.report else { return }
            Self.log.info("moved \(report.moved) items, \(report.movedBytes) bytes, left \(report.left), dropped \(report.dropped), cancelled \(report.cancelled)")
        }
    }

    /// Delete from the timeline detail: this one photo, straight to the system confirmation.
    func deleteNow(_ photo: Photo) {
        guard !media.deleter.isCommitting, !media.deleter.running else { return }
        Task {
            do {
                if let result = try await media.deleter.commitNow([photo]) {
                    Self.log.info("deleted \(result.count) items, \(result.bytes) bytes")
                }
            } catch {
                deleteFailed = true
                Self.log.error("delete failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The group a comparison shows, while it is still the same group with every photo in the
    /// library and the groups are not being worked out again.
    func compareGroup(_ category: CleanupCategory, groupID: String, ids: [String]) -> SuggestedGroup? {
        guard !catalog.isGrouping,
              let group = catalog.grouped(category)?.groups.first(where: { $0.id == groupID }),
              group.photos.map(\.id) == ids else { return nil }
        let library = media.library
        guard library.reloadCount == 0 || group.photos.allSatisfy({ library.photo(id: $0.id) != nil }) else { return nil }
        return group
    }

    func adopt(_ scene: UIWindowScene) {
        self.scene = scene
        orientation.adopt(scene)
    }

    var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    private struct ShelfKey: Equatable {
        var revision: Int
        var custom: [CustomBookRecord]
    }

    private struct SensorySettings {
        var sound: Bool
        var haptics: Bool
    }

    private struct WidgetSyncSignal: Equatable {
        var revision: Int
        var access: LibraryAccess
        var reloadCount: Int
        var books: WidgetBookSettings?
    }
}
