#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI

/// Debug entries of the secondary pages (Android `LabPicker`, `LabMisc`):
/// `-screen picker [-book <id>]`, `-screen settings`, `-screen timeline`,
/// `-screen permission [-denied 1]`, `-screen empty`. Callbacks are logged.
public struct PagesLab: View {
    let page: String
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")
    @State private var pickerVisit = 0

    public init(page: String, options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.page = page
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        switch page {
        case "picker":
            let books = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
            let index = options.string("book").flatMap { id in books.firstIndex { $0.id == id } } ?? books.firstIndex { $0.isYearBook } ?? 0
            if books.indices.contains(index) {
                let book = books[index]
                CoverPickerScreen(book: book, bookIndexHint: index, store: store, thumbnails: media.thumbnails,
                                  sensory: sensory) {
                    let cover = store.coverConfig(for: book.id, indexHint: index)
                    Self.log.info("onDone book=\(book.id, privacy: .public) spine=\(cover.spineColor.rawValue, privacy: .public) photo=\(cover.customPhotoID ?? "automatic", privacy: .public)")
                    pickerVisit += 1
                }
                .id(pickerVisit)
            } else if !media.library.isLoading {
                EmptyLibraryScreen(access: media.library.access)
            }
        case "settings":
            SettingsScreen(store: store, library: media.library, thumbnails: media.thumbnails, appVersion: "lab",
                           onBack: { Self.log.info("onBack") }, onManageLimitedAccess: { Self.log.info("onManageLimitedAccess") })
        case "timeline":
            TimelineScreen(photos: media.library.items, thumbnails: media.thumbnails, onBack: { Self.log.info("onBack") },
                           onOpenPhoto: { photo, rect in Self.log.info("onOpenPhoto \(photo.id, privacy: .public) \(String(describing: rect), privacy: .public)") })
        case "permission":
            PermissionScreen(access: permissionState,
                             onRequest: { Self.log.info("onRequest") }, onOpenSettings: { Self.log.info("onOpenSettings") })
        default:
            EmptyLibraryScreen(access: (options.bool("limited") ?? false) ? .limited : .full,
                               onChooseMore: { Self.log.info("onChooseMore") })
        }
    }

    private var permissionState: LibraryAccess {
        if options.bool("restricted") == true { return .restricted }
        if options.bool("denied") == true { return .denied }
        return .notDetermined
    }
}
#endif
