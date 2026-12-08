#if canImport(UIKit)
import FPCore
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
///  - `onOpenAllPhotos`: top-right button. `onCleanMonth(month)`: the 清理八月 pill (nil on the cover).
///  - `onSpreadPlaced(bounds)`: the spread's resting bounds, after layout and after each rotation,
///    for the home → book transition.
///
/// Sounds and haptics of page turns are the engine's own (REPORT-B §声音和触感); callers never play them.
///
/// **Placeholder**: part B replaces the body with the UIKit flip engine; the signature is final.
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
        onSpreadPlaced: @escaping (_ spreadBounds: CGRect) -> Void = { _ in }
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
    }

    private var month: MonthSpread? {
        state.currentPage > 0 && state.currentPage <= book.months.count ? book.months[state.currentPage - 1] : nil
    }

    public var body: some View {
        StageLayoutReader { layout in
            ZStack {
                PaperBackdrop()
                    .ignoresSafeArea()
                placeholderSpread(layout)
                chrome
            }
        }
        .stageAtmosphere(Stage.paper)
        .onAppear { state.pageCount = book.months.count + 1 }
    }

    private var title: String {
        book.isYearBook ? String(localized: "我的 \(book.coverTitle())", bundle: .module) : book.title
    }

    private func placeholderSpread(_ layout: StageLayout) -> some View {
        let w = layout.u(0.84), h = layout.u(0.63)
        let config = store.coverConfig(for: book.id, indexHint: bookIndexHint)
        return VStack(spacing: layout.u(0.04)) {
            Text(title).stageText(StageType.title(size: layout.u(0.05)))
            ZStack {
                RoundedRectangle(cornerRadius: layout.u(0.04))
                    .fill(month == nil ? Stage.spine(config.spineColor).color : Stage.pageFront.color)
                if let month {
                    monthGrid(month, width: w, height: h)
                } else {
                    Text(book.coverTitle(config)).stageText(StageType.numeral(size: layout.u(0.17)), color: StageColor(argb: 0xFFFF_FFFF))
                }
            }
            .frame(width: w, height: h)
            .background(GeometryReader { proxy in
                Color.clear.onAppear { onSpreadPlaced(proxy.frame(in: .global)) }
            })
            .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                let next = state.currentPage + (value.translation.width < 0 ? 1 : -1)
                Task { await state.flipTo(next) }
            })
        }
    }

    private func monthGrid(_ month: MonthSpread, width: CGFloat, height: CGFloat) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        let lead = month.firstWeekdayMondayBased
        return VStack(spacing: 4) {
            Text(month.title).stageText(StageType.title(size: height * 0.09), color: Stage.monthColor(month.month))
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(0..<(lead + month.daysInMonth), id: \.self) { cell in
                    let day = cell - lead + 1
                    if day < 1 {
                        Color.clear.frame(height: height * 0.11)
                    } else {
                        DayCell(day: day, hasPhotos: !month.photos(on: day).isEmpty, height: height * 0.11) { rect in
                            onOpenDay(month, day, rect)
                        }
                    }
                }
            }
        }
        .padding(8)
    }

    private var chrome: some View {
        VStack {
            HStack {
                StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module), action: onBack)
                Spacer()
                StageIconButton(systemImage: "square.grid.2x2", label: Text("全部照片", bundle: .module), action: onOpenAllPhotos)
            }
            Spacer()
            HStack(spacing: 12) {
                StageIconButton(systemImage: "play.fill", label: Text("自动翻页", bundle: .module)) {}
                StagePill(Text(month.map { String(localized: "清理\($0.title)", bundle: .module) } ?? String(localized: "清理相册", bundle: .module))) {
                    onCleanMonth(month)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct DayCell: View {
    let day: Int
    let hasPhotos: Bool
    let height: CGFloat
    let action: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        Text("\(day)")
            .font(.system(size: height * 0.4, weight: hasPhotos ? .bold : .regular))
            .foregroundStyle(hasPhotos ? Stage.pageInk.color : Stage.pageInk.withAlpha(0.35).color)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(hasPhotos ? Stage.favorite.withAlpha(0.18).color : .clear)
            .background(GeometryReader { proxy in
                Color.clear.onAppear { frame = proxy.frame(in: .global) }
            })
            .onTapGesture { if hasPhotos { action(frame) } }
    }
}
#endif
