#if canImport(UIKit)
import FPCore
import os
import UIKit
import FPMedia
import FPSensory
import FPStage
import SwiftUI

/// The open book: a landscape month-calendar spread floating on the paper stage, turned page by
/// page with the finger (Android `BookScreen`, REPORT-B).
///
/// Callbacks (all coordinates in the window):
///  - `onBack`: the back button (and, wired by F, the edge-swipe back).
///  - `onOpenDay(month, day, cellBounds)`: a day cell with photos was tapped; [cellBounds] is the
///    cell's bounding box with perspective applied.
///  - `onOpenAllPhotos`: top-right button (bursts the book into the photo grid).
///    `onCleanMonth(month)`: the 清理八月 pill (nil on the cover).
///  - `onSpreadPlaced(bounds)`: the spread's resting bounds, after layout and after each rotation,
///    for the home → book transition.
///
/// Sounds and haptics of page turns are the engine's own (REPORT-B §声音和触感); callers never play them.
///
public struct BookScreen: View {
    let book: BookCollection
    let bookIndexHint: Int
    let store: AtelierStore
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let state: BookState
    let onBack: () -> Void
    let onOpenDay: (MonthSpread, Int, CGRect) -> Void
    let onOpenAllPhotos: () -> Void
    let onCleanMonth: (MonthSpread?) -> Void
    let showsBackdrop: Bool
    let onInteraction: () -> Void
    let onSpreadPlaced: (CGRect) -> Void

    public init(
        book: BookCollection,
        bookIndexHint: Int,
        store: AtelierStore,
        thumbnails: ThumbnailLoader,
        sensory: Sensory,
        state: BookState,
        onBack: @escaping () -> Void,
        onOpenDay: @escaping (_ month: MonthSpread, _ day: Int, _ cellBounds: CGRect) -> Void,
        onOpenAllPhotos: @escaping () -> Void,
        onCleanMonth: @escaping (_ month: MonthSpread?) -> Void,
        onSpreadPlaced: @escaping (_ spreadBounds: CGRect) -> Void = { _ in },
        showsBackdrop: Bool = true,
        onInteraction: @escaping () -> Void = {}
    ) {
        self.book = book
        self.bookIndexHint = bookIndexHint
        self.store = store
        self.thumbnails = thumbnails
        self.sensory = sensory
        self.state = state
        self.onBack = onBack
        self.onOpenDay = onOpenDay
        self.onOpenAllPhotos = onOpenAllPhotos
        self.onCleanMonth = onCleanMonth
        self.onSpreadPlaced = onSpreadPlaced
        self.showsBackdrop = showsBackdrop
        self.onInteraction = onInteraction
    }

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.locale) private var locale
    @Environment(\.bookFrames) private var frames
    @ScaledMetric(relativeTo: .body) private var textScale = 1.0
    @State private var controls = BookControls()
    @State private var date = Date()

    private var title: String {
        book.isYearBook ? String(localized: "我的 \(book.coverTitle())", bundle: .module) : book.title
    }

    public var body: some View {
        let _ = logBody()
        let content = BookContent(book: book, config: store.coverConfig(for: book.id, indexHint: bookIndexHint),
                                  dayCovers: store.dayCovers)
        StageLayoutReader { layout in
            let metrics = BookLayout(stage: layout)
            ZStack {
                if showsBackdrop {
                    PaperBackdrop()
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                BookSurface(state: state, thumbnails: thumbnails, sensory: sensory, controls: controls,
                            configuration: BookEngineView.Configuration(
                                content: content, layout: metrics, orientation: orientation, displayScale: displayScale,
                                textScale: min(textScale, 1.45), reduced: reduced, locale: locale,
                                today: PhotoCalendar.current.calendar.dateComponents([.year, .month, .day], from: date),
                                title: title, frames: frames),
                            openDay: onOpenDay, placed: onSpreadPlaced, interacted: onInteraction)
                    .id(state.bookID)
                BookChrome(content: content, controls: controls, layout: metrics, orientation: orientation,
                           onBack: onBack, onOpenAllPhotos: onOpenAllPhotos, onCleanMonth: onCleanMonth, onInteraction: onInteraction)
            }
        }
        .stageAtmosphere(Stage.paper)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in date = Date() }
    }

    private func logBody() {
        if frames { Self.log.info("BookScreen.body") }
    }

    private static let log = Logger(subsystem: "app.fliphoto", category: "book")
}

@MainActor @Observable
private final class BookControls {
    @ObservationIgnored weak var engine: BookEngineView?
    var page = 0
    var playing = false
}

private struct BookSurface: UIViewRepresentable {
    let state: BookState
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let controls: BookControls
    let configuration: BookEngineView.Configuration
    let openDay: (MonthSpread, Int, CGRect) -> Void
    let placed: (CGRect) -> Void
    let interacted: () -> Void

    func makeUIView(context: Context) -> BookEngineView {
        let view = BookEngineView(state: state, thumbnails: thumbnails, sensory: sensory)
        controls.engine = view
        return view
    }

    func updateUIView(_ view: BookEngineView, context: Context) {
        view.update(configuration, callbacks: BookEngineView.Callbacks(openDay: openDay, placed: placed, interacted: interacted,
            settled: { if controls.page != $0 { controls.page = $0 } },
            playing: { if controls.playing != $0 { controls.playing = $0 } }))
    }

    static func dismantleUIView(_ view: BookEngineView, coordinator: ()) { view.detach() }
}

private struct BookChrome: View {
    let content: BookContent
    let controls: BookControls
    let layout: BookLayout
    let orientation: StageOrientation
    let onBack: () -> Void
    let onOpenAllPhotos: () -> Void
    let onCleanMonth: (MonthSpread?) -> Void
    let onInteraction: () -> Void

    var body: some View {
        let safe = layout.stage.safeArea
        let margin = layout.chromeInset
        let month = content.month(at: controls.page)
        let capsuleWidth = layout.chromePillWidth
        // Preserve the control centers across phone orientation changes and reserve the pill's
        // rotated footprint above the home indicator.
        let bottomReserve = (capsuleWidth - stageMinimumHitTarget) / 2
        VStack {
            HStack {
                StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module),
                                iconRotation: orientation.contentAngle) {
                    controls.engine?.stopAutoplay()
                    onBack()
                }
                .accessibilityIdentifier("book.back")
                Spacer()
                StageIconButton(systemImage: "square.grid.3x3", label: Text("展开成网格", bundle: .module),
                                iconRotation: orientation.contentAngle) {
                    controls.engine?.stopAutoplay()
                    onOpenAllPhotos()
                }
                .accessibilityIdentifier("book.allphotos")
            }
            Spacer()
            HStack(spacing: max(8, margin * 0.75)) {
                StageIconButton(systemImage: controls.playing ? "pause.fill" : "play.fill", label: playLabel,
                                iconRotation: orientation.contentAngle) {
                    onInteraction()
                    controls.engine?.toggleAutoplay()
                }
                .accessibilityIdentifier("book.play")
                .disabled(content.book.months.isEmpty)
                StagePill(cleanLabel(month), systemImage: "sparkles") {
                    controls.engine?.stopAutoplay()
                    onCleanMonth(month)
                }
                .accessibilityIdentifier("book.clean")
                .fixedSize(horizontal: true, vertical: false)
                .rotationEffect(orientation.contentAngle)
            }
            .padding(.bottom, layout.stage.sizeClass == .phone && !layout.stage.isLandscapeWindow ? bottomReserve : 0)
        }
        .padding(.top, safe.top + margin * 0.55)
        .padding(.bottom, safe.bottom + margin)
        .padding(.leading, safe.left + margin)
        .padding(.trailing, safe.right + margin)
    }

    private var playLabel: Text {
        if controls.playing { Text("停止自动翻页", bundle: .module) }
        else { Text("自动翻页", bundle: .module) }
    }

    /// "清理八月" on a month; on the cover the whole book: "清理 2026 年" or "清理《旅行》".
    private func cleanLabel(_ month: MonthSpread?) -> Text {
        let book = content.book
        if let month { return Text("清理\(month.title)", bundle: .module) }
        if book.kind == .year, let year = book.year { return Text("清理 \(String(year)) 年", bundle: .module) }
        return Text("清理《\(book.title)》", bundle: .module)
    }
}

extension EnvironmentValues {
    @Entry var bookFrames = false
}
#endif
