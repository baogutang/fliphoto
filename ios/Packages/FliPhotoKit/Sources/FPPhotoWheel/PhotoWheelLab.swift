#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI

/// Debug entry `-screen wheel [-month N] [-start <id>]` (Android `LabPhotoWheel`). Default scope:
/// the newest year book. 移到最近删除 is logged only; the system is never asked.
public struct PhotoWheelLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var similar: VisionSimilarIndex?
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        let books = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
        let book = books.first { $0.isYearBook }
        let month = options.int("month").flatMap { m in book?.months.first { $0.month == m } }
        let request = PhotoWheelRequest(
            items: month?.photos ?? book?.photos ?? [],
            startPhotoID: options.string("start"),
            scopeTitle: month?.title ?? book?.coverTitle() ?? "",
            monthKey: month?.monthKey
        )
        Group {
            if let similar {
                PhotoWheelScreen(request: request, store: store, media: media, sensory: sensory, similar: similar,
                                 onBack: { Self.log.info("onBack") },
                                 onCommitDeletes: { Self.log.info("onCommitDeletes pending=\(media.deleteQueue.count)") })
            }
        }
        .onAppear { if similar == nil { similar = VisionSimilarIndex(thumbnails: media.thumbnails) } }
    }
}

/// Debug entry `-screen detail [-video 1] [-id <photo id>]` (Android `LabDetail`): the whole-screen
/// detail of the newest photo (or video).
public struct PhotoDetailLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        let items = media.library.items
        let wantVideo = options.bool("video") ?? false
        let photo = options.string("id").flatMap { media.library.photo(id: $0) } ?? items.first { $0.isVideo == wantVideo } ?? items.first
        if let photo {
            PhotoDetailScreen(photo: photo, store: store, media: media, sensory: sensory,
                              isMarkedForDelete: media.deleteQueue.contains(photo.id),
                              onDismiss: { Self.log.info("onDismiss") },
                              onKeep: { Self.log.info("onKeep") },
                              onDelete: {
                                  if media.deleteQueue.contains(photo.id) { media.deleteQueue.unmark(photo.id) } else { media.deleteQueue.mark(photo) }
                                  Self.log.info("onDelete pending=\(media.deleteQueue.count)")
                              })
        }
    }
}
#endif
