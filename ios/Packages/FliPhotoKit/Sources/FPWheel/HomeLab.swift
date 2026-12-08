#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI

/// Debug entry `-screen home` (Android `LabHome`). Callbacks are logged (subsystem app.fliphoto,
/// category lab). `-repeat N` is applied by the media source, so the shelf is already N times longer.
public struct HomeWheelLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var state = HomeWheelState()

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        HomeWheelScreen(
            books: BookShelf.build(photos: media.library.items, customBooks: store.customBooks),
            store: store,
            thumbnails: media.thumbnails,
            sensory: sensory,
            state: state,
            onOpenBook: { book, pose in Self.log.info("onOpenBook \(book.id, privacy: .public) pose=\(String(describing: pose), privacy: .public)") },
            onPickCover: { book in Self.log.info("onPickCover \(book.id, privacy: .public)") },
            onOpenTimeline: { Self.log.info("onOpenTimeline") },
            onOpenSettings: { Self.log.info("onOpenSettings") },
            onOpenCleanup: { Self.log.info("onOpenCleanup") }
        )
    }

    static let log = Logger(subsystem: "app.fliphoto", category: "lab")
}
#endif
