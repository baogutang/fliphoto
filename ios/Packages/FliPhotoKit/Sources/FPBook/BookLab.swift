#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI

/// Debug entry `-screen book [-book <id>] [-page N]` (Android `LabBook`). Default: the newest year
/// book, cover spread. Callbacks are logged (subsystem app.fliphoto, category lab).
public struct BookLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
    }

    public var body: some View {
        let books = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
        let index = options.string("book").flatMap { id in books.firstIndex { $0.id == id } }
            ?? books.firstIndex { $0.isYearBook } ?? 0
        if books.indices.contains(index) {
            LabBookHost(book: books[index], index: index, page: options.int("page") ?? 0,
                        store: store, media: media, sensory: sensory)
        } else {
            Text(verbatim: "no books").foregroundStyle(.secondary)
        }
    }
}

private struct LabBookHost: View {
    let book: BookCollection
    let index: Int
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var state: BookState
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")

    init(book: BookCollection, index: Int, page: Int, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.book = book
        self.index = index
        self.store = store
        self.media = media
        self.sensory = sensory
        _state = State(initialValue: BookState(bookID: book.id, initialPage: page))
    }

    var body: some View {
        BookScreen(
            book: book, bookIndexHint: index, store: store, thumbnails: media.thumbnails, sensory: sensory, state: state,
            onBack: { Self.log.info("onBack") },
            onOpenDay: { month, day, rect in
                Self.log.info("onOpenDay \(month.monthKey, privacy: .public)-\(day) photos=\(month.photos(on: day).count) bounds=\(String(describing: rect), privacy: .public)")
            },
            onOpenAllPhotos: { Self.log.info("onOpenAllPhotos") },
            onCleanMonth: { month in Self.log.info("onCleanMonth \(month?.monthKey ?? "nil", privacy: .public)") },
            onSpreadPlaced: { rect in Self.log.info("onSpreadPlaced \(String(describing: rect), privacy: .public)") }
        )
    }
}
#endif
