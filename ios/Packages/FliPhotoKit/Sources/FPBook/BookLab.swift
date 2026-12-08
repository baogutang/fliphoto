#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import os
import SwiftUI
import UIKit

/// Debug entry `-screen book [-book <id>] [-page N] [-month N] [-jump N] [-riffle N]
/// [-autoflip N] [-wait ms] [-frames 1] [-spreadbox 1]`.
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
            let book = books[index]
            let monthPage = options.int("month").flatMap { month in book.months.firstIndex { $0.month == month } }
                .map { $0 + 1 }
            LabBookHost(book: book, index: index, page: options.int("page") ?? monthPage ?? 0,
                        options: options, store: store, media: media, sensory: sensory)
                .id(book.id)
        } else {
            Text("没有相册", bundle: .module).foregroundStyle(.secondary)
        }
    }
}

private struct LabBookHost: View {
    let book: BookCollection
    let index: Int
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var state: BookState
    @State private var spreadBounds: CGRect?
    @State private var cellBounds: CGRect?
    private static let log = Logger(subsystem: "app.fliphoto", category: "lab")

    init(book: BookCollection, index: Int, page: Int, options: LaunchOptions,
         store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.book = book
        self.index = index
        self.options = options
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
                cellBounds = rect
            },
            onOpenAllPhotos: { Self.log.info("onOpenAllPhotos") },
            onCleanMonth: { month in Self.log.info("onCleanMonth \(month?.monthKey ?? "nil", privacy: .public)") },
            onSpreadPlaced: { rect in
                Self.log.info("onSpreadPlaced \(String(describing: rect), privacy: .public)")
                if spreadBounds != rect { cellBounds = nil }
                spreadBounds = rect
            }
        )
        .environment(\.bookFrames, options.bool("frames") == true)
        .overlay {
            if options.bool("spreadbox") == true || cellBounds != nil {
                LabBounds(spread: options.bool("spreadbox") == true ? spreadBounds : nil, cell: cellBounds)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .task(id: spreadBounds != nil) { if spreadBounds != nil { await runScript() } }
    }

    private func runScript() async {
        let jump = options.int("jump")
        let riffle = options.int("riffle")
        let autoflip = min(max(options.int("autoflip") ?? 0, 0), 60)
        guard jump != nil || riffle != nil || autoflip > 0 else { return }
        do {
            try await Task.sleep(for: .milliseconds(min(max(options.int("wait") ?? 650, 0), 60_000)))
            if let jump { await state.flipTo(jump) }
            if let riffle, !Task.isCancelled {
                let delta = min(max(riffle, -state.pageCount), state.pageCount)
                await state.flipTo(state.currentPage + delta)
            }
            for _ in 0..<autoflip {
                try Task.checkCancellation()
                let clock = ContinuousClock()
                let deadline = clock.now + .milliseconds(2200)
                await state.flipTo((state.currentPage + 1) % max(state.pageCount, 1))
                try await clock.sleep(until: deadline)
            }
        } catch { }
    }
}

private struct LabBounds: UIViewRepresentable {
    var spread: CGRect?
    var cell: CGRect?

    func makeUIView(context: Context) -> BoundsView { BoundsView() }

    func updateUIView(_ view: BoundsView, context: Context) {
        view.spread = spread
        view.cell = cell
        view.setNeedsLayout()
    }

    final class BoundsView: UIView {
        var spread: CGRect?
        var cell: CGRect?
        private let spreadLayer = CALayer()
        private let cellLayer = CALayer()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            spreadLayer.borderColor = UIColor.systemIndigo.cgColor
            cellLayer.borderColor = UIColor.systemGreen.cgColor
            for box in [spreadLayer, cellLayer] {
                box.borderWidth = 1
                layer.addSublayer(box)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (box, rect) in [(spreadLayer, spread), (cellLayer, cell)] {
                box.opacity = rect == nil ? 0 : 1
                if let rect { box.frame = convert(rect, from: window) }
            }
            CATransaction.commit()
        }
    }
}
#endif
