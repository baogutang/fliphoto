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
    /// How far the one-by-one wheel has got in each book and month (ids only, app storage).
    let progress: CleanupProgress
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
    @ObservationIgnored private var progressWatch: ObservationWatch<Int>?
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
        progress = demo || options.repeatCount > 1 ? .inMemory() : .live()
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

        // Progress of photos that left the library (deleted elsewhere, access withdrawn) is dropped.
        progressWatch = ObservationWatch({ [weak self] in self?.media.library.revision ?? 0 }) { [weak self] _ in
            guard let self, self.media.library.reloadCount > 0 else { return }
            self.progress.retain(Set(self.media.library.items.map(\.id)))
        }
    }

    // MARK: Cleanup scopes

    /// The photos [scope] covers right now, in library order: a month or a year of the calendar,
    /// or a book's own photos (its list for a book the user made, the current favourites for the
    /// favourites book). Nil when its book is gone.
    func scopePhotos(_ scope: CleanupScope) -> [Photo]? {
        let items = media.library.items
        guard let id = scope.bookID else { return scope.filter(items, members: nil) }
        guard let book = books.first(where: { $0.id == id }) else { return nil }
        let members: Set<String> = switch book.kind {
        case .custom: Set(store.customBooks.first { $0.id == id }?.photoIDs ?? book.photos.map(\.id))
        case .favorites: Set(items.lazy.filter(\.isFavorite).map(\.id))
        case .year, .onThisDay, .anthology: Set(book.photos.map(\.id))
        }
        return scope.filter(items, members: members)
    }

    /// The name of [scope]'s book, for "清理《旅行》".
    func bookTitle(_ scope: CleanupScope) -> String? {
        guard let id = scope.bookID else { return nil }
        return books.first { $0.id == id }?.title
    }

    /// The back pill of a scope's one-by-one wheel: "一月", "2026", the book's name.
    func wheelTitle(_ scope: CleanupScope) -> String {
        if let month = scope.month { return CalendarText.monthName(month) }
        if scope.bookID == nil, let year = scope.year { return String(year) }
        return bookTitle(scope) ?? ""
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
    func compareGroup(_ category: CleanupCategory, scope: CleanupScope, groupID: String, ids: [String]) -> SuggestedGroup? {
        guard !catalog.isGrouping else { return nil }
        let data: GroupedCleanup?
        if scope.isAll {
            data = catalog.grouped(category)
        } else {
            guard let photos = scopePhotos(scope) else { return nil }
            data = catalog.grouped(category, in: scope, photos: photos)
        }
        guard let group = data?.groups.first(where: { $0.id == groupID }),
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
