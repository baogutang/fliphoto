import FPBook
import FPCore
import FPMedia
import FPPhotoWheel
import FPSensory
import FPStage
import FPWheel
import Observation
import os
import SwiftUI
import UIKit

/// Where the app is. Home is the root and not a route. Integration (F) adds the transitions.
enum Route: Hashable {
    case book(String)
    case photoWheel(PhotoWheelRequest)
    case timeline
    case detail(String)
    case settings
    case coverPicker(String)
}

/// App-wide state, made once (Android `MainActivity` + `AppState`): the store, the media services,
/// sensory, the stage orientation, the navigation stack and the per-book states.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel(options: .current)

    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let orientation: StageOrientationController
    let home = HomeWheelState()
    let similar: VisionSimilarIndex
    var path: [Route] = []
    @ObservationIgnored private var bookStates: [String: BookState] = [:]
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private var shelfKey: ShelfKey?
    @ObservationIgnored private var shelfCache: [BookCollection] = []
    @ObservationIgnored private var started = false

    static let log = Logger(subsystem: "app.fliphoto", category: "app")

    init(options: LaunchOptions) {
        self.options = options
        store = AtelierStore.live()
        media = MediaServices.make(options: options, store: store)
        sensory = Sensory.live()
        orientation = StageOrientationController(forced: options.orient.flatMap(StageOrientation.init(launchValue:)))
        similar = VisionSimilarIndex(thumbnails: media.thumbnails)
        _ = StageType.registerFonts()
    }

    // MARK: Library

    /// The shelf, rebuilt only when the library or the custom books change.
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
        sensory.apply(soundEnabled: store.soundEnabled, hapticsEnabled: store.hapticsEnabled)
        media.library.refreshAccess()
        // Labs other than the onboarding pages read the library, so they ask right away.
        if media.library.access == .notDetermined, let screen = options.screen, !["permission", "empty", "stage", "sound"].contains(screen) {
            _ = await media.library.requestAccess()
        }
        if media.library.access.canRead { await media.library.reload() }
    }

    func requestAccess() async {
        if await media.library.requestAccess() != .notDetermined, media.library.access.canRead {
            await media.library.reload()
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Limited access: let the user change which photos FliPhoto sees.
    func presentLimitedPicker() {
        guard let source = media.source as? PhotoKitSource, let controller = topViewController() else { return }
        Task {
            await source.presentLimitedLibraryPicker(from: controller)
            await media.library.reload()
        }
    }

    // MARK: Navigation

    func push(_ route: Route) { path.append(route) }

    func pop() { _ = path.popLast() }

    func bookState(for bookID: String) -> BookState {
        if let s = bookStates[bookID] { return s }
        let s = BookState(bookID: bookID)
        bookStates[bookID] = s
        return s
    }

    /// The pending deletes go to the system confirmation (Recently Deleted). Runs here, at the
    /// root, because the photo wheel calls it right before leaving.
    func commitDeletes(monthKey: String?) {
        Task {
            do {
                if let result = try await media.deleter.commit(monthKey: monthKey) {
                    Self.log.info("deleted \(result.count) items, \(result.bytes) bytes")
                }
            } catch {
                Self.log.error("delete failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Scene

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

    private func topViewController() -> UIViewController? {
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private struct ShelfKey: Equatable {
        var revision: Int
        var custom: [CustomBookRecord]
    }
}
