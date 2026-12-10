#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI

/// Debug entry `-screen wheel [-month N] [-start <id>] [-mode clean]` (Android `LabPhotoWheel`).
/// Default scope: the newest year book, viewed; `-mode clean` gives the cleanup wheel's buttons.
/// 移到最近删除 is logged only; the system is never asked.
public struct PhotoWheelLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var similar: (any SimilarIndexing)?
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        let books = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
        let start = options.string("start")
        let requestedBook = options["book"].flatMap { id in books.first { $0.id == id } }
        let book = requestedBook
            ?? start.flatMap { id in books.first { $0.isYearBook && $0.photos.contains { $0.id == id } } }
            ?? books.first { $0.isYearBook }
        let month = options.int("month").flatMap { number in
            let requested = book?.months.first { $0.month == number }
            if requestedBook != nil || !media.isDemo || requested?.photos.isEmpty == false { return requested }
            return books.lazy.filter(\.isYearBook).flatMap(\.months)
                .first { $0.month == number && !$0.photos.isEmpty }
        }
        let stressTest = month == nil && (options.int("repeat") ?? 1) > 1
        let request = PhotoWheelRequest(
            items: month?.photos ?? (stressTest ? media.library.items : book?.photos ?? []),
            startPhotoID: start,
            scopeTitle: month?.title ?? (stressTest ? wheelString("全部照片") : book?.coverTitle() ?? ""),
            monthKey: month?.monthKey,
            deleteSession: options.string("mode") == "clean" ? .cleanupCategory(.all) : .standalone
        )
        ZStack {
            Stage.night.bg.color.ignoresSafeArea()
            if let similar {
                PhotoWheelScreen(request: request, store: store, media: media, sensory: sensory, similar: similar,
                                 onBack: { Self.log.info("onBack") },
                                 onReview: { Self.log.info("onReview pending=\(media.deleteQueue.count)") })
            }
        }
        .environment(\.photoWheelDiagnostics, PhotoWheelDiagnostics(
            frames: options.bool("frames") == true,
            similarity: options.bool("similar") ?? !stressTest
        ))
        .task {
            if similar == nil {
                similar = media.isDemo ? DemoSimilarIndex() : VisionSimilarIndex(thumbnails: media.thumbnails)
            }
        }
    }
}

/// Debug entry `-screen detail [-video 1] [-id <photo id>]` (Android `LabDetail`): the whole-screen
/// detail of the newest photo (or video).
public struct PhotoDetailLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var showingDetail = true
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
        let id = options["id"] ?? options["start"]
        let photo = id.flatMap { media.library.photo(id: $0) } ?? items.first { $0.isVideo == wantVideo } ?? items.first
        if let photo, showingDetail {
            PhotoDetailScreen(photo: photo, store: store, media: media, sensory: sensory,
                              isMarkedForDelete: media.deleteQueue.contains(photo.id),
                              onDismiss: { showingDetail = false; Self.log.info("onDismiss") },
                              onKeep: { showingDetail = false; Self.log.info("onKeep") },
                              onDelete: {
                                  if media.deleteQueue.contains(photo.id) { media.deleteQueue.unmark(photo.id) } else { media.deleteQueue.mark(photo) }
                                  Self.log.info("onDelete pending=\(media.deleteQueue.count)")
                              })
        } else if photo != nil {
            ZStack {
                Stage.night.bg.color.ignoresSafeArea()
                StagePill(Text("打开详情", bundle: .module)) { showingDetail = true }
            }
            .stageAtmosphere(Stage.night)
        } else {
            Stage.night.bg.color.ignoresSafeArea()
        }
    }
}
#endif
