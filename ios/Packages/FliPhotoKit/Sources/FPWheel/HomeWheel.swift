#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPSensory
import FPStage
import SwiftUI
import UIKit

/// Remembers the home wheel's selection across navigation (Android `HomeWheelState`). Keep one
/// in the app model, outside the route, so coming back from a book selects the same book.
@MainActor
@Observable
public final class HomeWheelState {
    /// The selected book; nil = the newest year book (first launch).
    public var selectedBookID: String?
    @ObservationIgnored weak var view: HomeWheelView?

    public init(selectedBookID: String? = nil) {
        self.selectedBookID = selectedBookID
    }

    /// Where [bookID]'s closed book is drawn right now, in window coordinates (nil when the wheel
    /// is not on screen or the book is not on it). For the home → book transition (F).
    public func bookPose(bookID: String) -> WheelItemPose? {
        guard let view, let window = view.window, let index = view.books.firstIndex(where: { $0.id == bookID }) else { return nil }
        return view.wheel.itemPose(at: index, in: window)
    }

    /// Springs the wheel to [bookID] (no-op if absent).
    public func select(bookID: String) async {
        guard let view, let index = view.books.firstIndex(where: { $0.id == bookID }) else { return }
        await view.wheel.animate(toIndex: index)
    }
}

/// The home screen: the book wheel on the paper stage, three controls (Android `HomeWheelScreen`).
///
/// Callbacks:
///  - `onOpenBook(book, pose)`: the selected book was tapped; [pose] is where its closed book is
///    drawn, in window coordinates, for the flight to the open book.
///  - `onPickCover(book)`: long press on the selected book.
///  - `onOpenTimeline` / `onOpenSettings`: the two top-right buttons. `onOpenCleanup`: the 清理 pill.
public struct HomeWheelScreen: View {
    let books: [BookCollection]
    let store: AtelierStore
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let state: HomeWheelState
    let hiddenBookID: String?
    let onOpenBook: (BookCollection, WheelItemPose) -> Void
    let onPickCover: (BookCollection) -> Void
    let onOpenTimeline: () -> Void
    let onOpenSettings: () -> Void
    let onOpenCleanup: () -> Void
    @Environment(\.stageOrientation) private var orientation

    public init(
        books: [BookCollection],
        store: AtelierStore,
        thumbnails: ThumbnailLoader,
        sensory: Sensory,
        state: HomeWheelState,
        hiddenBookID: String? = nil,
        onOpenBook: @escaping (BookCollection, WheelItemPose) -> Void,
        onPickCover: @escaping (BookCollection) -> Void,
        onOpenTimeline: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onOpenCleanup: @escaping () -> Void
    ) {
        self.books = books
        self.store = store
        self.thumbnails = thumbnails
        self.sensory = sensory
        self.state = state
        self.hiddenBookID = hiddenBookID
        self.onOpenBook = onOpenBook
        self.onPickCover = onPickCover
        self.onOpenTimeline = onOpenTimeline
        self.onOpenSettings = onOpenSettings
        self.onOpenCleanup = onOpenCleanup
    }

    public var body: some View {
        ZStack {
            HomeWheelRepresentable(screen: self, orientation: orientation)
                .ignoresSafeArea()
            if books.isEmpty {
                Text("相册里还没有照片", bundle: .module)
                    .stageText(StageType.title(size: 20), color: Stage.paper.inkSoft)
            }
            chrome
        }
        .stageAtmosphere(Stage.paper)
    }

    private var chrome: some View {
        VStack {
            HStack(spacing: 4) {
                Spacer()
                StageIconButton(systemImage: "square.grid.2x2", label: Text("全部照片", bundle: .module),
                                iconRotation: orientation.contentAngle, action: onOpenTimeline)
                StageIconButton(systemImage: "gearshape", label: Text("设置", bundle: .module),
                                iconRotation: orientation.contentAngle, action: onOpenSettings)
            }
            Spacer()
            HStack {
                Spacer()
                StagePill(Text("清理", bundle: .module), systemImage: "sparkles", action: onOpenCleanup)
                    .rotationEffect(orientation.contentAngle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

struct HomeWheelRepresentable: UIViewRepresentable {
    let screen: HomeWheelScreen
    let orientation: StageOrientation

    func makeUIView(context: Context) -> HomeWheelView {
        let view = HomeWheelView(thumbnails: screen.thumbnails, sensory: screen.sensory)
        view.update(screen: screen, orientation: orientation)
        return view
    }

    func updateUIView(_ view: HomeWheelView, context: Context) {
        view.update(screen: screen, orientation: orientation)
    }
}

/// UIKit body of the home screen: backdrop (parallax per frame) + wheel. Part A owns it.
@MainActor
final class HomeWheelView: UIView, OrbitalWheelDataSource, OrbitalWheelDelegate {
    let backdrop = PaperBackdropView(blobs: StageBlob.homeWheel)
    let wheel = OrbitalWheelView()
    private let thumbnails: ThumbnailLoader
    private let sensory: Sensory
    private(set) var books: [BookCollection] = []
    private var store: AtelierStore?
    private var state: HomeWheelState?
    private var callbacks: HomeWheelScreen?
    private var rendered: [String: CGImage] = [:]
    private var renderKeys: [String: CoverContent] = [:]

    init(thumbnails: ThumbnailLoader, sensory: Sensory) {
        self.thumbnails = thumbnails
        self.sensory = sensory
        super.init(frame: .zero)
        addSubview(backdrop)
        addSubview(wheel)
        wheel.dataSource = self
        wheel.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        wheel.frame = bounds
    }

    func update(screen: HomeWheelScreen, orientation: StageOrientation) {
        callbacks = screen
        store = screen.store
        state = screen.state
        screen.state.view = self
        wheel.orientation = orientation
        let ids = books.map(\.id)
        if ids != screen.books.map(\.id) || books != screen.books {
            books = screen.books
            let key = screen.state.selectedBookID ?? screen.books.first(where: { $0.isYearBook })?.id
            wheel.reloadData(selecting: key.map { AnyHashable($0) })
            if screen.state.selectedBookID == nil, let key, let i = books.firstIndex(where: { $0.id == key }) {
                wheel.snap(toIndex: i)
            }
        }
        wheel.hiddenIndex = screen.hiddenBookID.flatMap { id in books.firstIndex { $0.id == id } }
    }

    // MARK: Data source

    func numberOfItems(in wheel: OrbitalWheelView) -> Int { books.count }

    func wheel(_ wheel: OrbitalWheelView, keyForItemAt index: Int) -> AnyHashable { AnyHashable(books[index].id) }

    func wheel(_ wheel: OrbitalWheelView, configure slot: OrbitalWheelSlot) {
        guard books.indices.contains(slot.index), let store else { return }
        let book = books[slot.index]
        let content = CoverContent(book: book, config: store.coverConfig(for: book.id, indexHint: slot.index))
        let scale = traitCollection.displayScale
        // Label: rendered text.
        let labelSize = wheel.configuration.labelBox.size(unit: Double(wheel.unit))
        let isNumeral = Int(book.wheelLabel) != nil
        let style = isNumeral ? StageType.numeral(size: wheel.unit * 0.12) : StageType.title(size: wheel.unit * 0.075)
        let line = StageText.line(book.wheelLabel, style: style, color: Stage.paper.ink.cgColor)
        slot.labelView.layer.contents = StageRaster.image(size: labelSize, scale: scale) { ctx in
            StageText.draw(line, centeredIn: CGRect(origin: .zero, size: labelSize), context: ctx)
        }
        // Item: the closed book, rendered off the main thread once per content.
        let itemSize = wheel.configuration.itemBox.size(unit: Double(wheel.unit))
        if renderKeys[book.id] == content, let image = rendered[book.id] {
            slot.itemView.layer.contents = image
            return
        }
        slot.itemView.layer.contents = nil
        let index = slot.index
        Task { [weak self, thumbnails] in
            var photo: CGImage?
            if let p = content.photo {
                let px = CoverRenderer.photoDecodePixels
                photo = await thumbnails.image(p.id, pixelSize: CGSize(width: px, height: px))
            }
            let cover = photo
            let image = await Task.detached(priority: .userInitiated) {
                CoverRenderer.closedBook(content, photo: cover, size: itemSize, scale: scale)
            }.value
            guard let self else { return }
            self.rendered[book.id] = image
            self.renderKeys[book.id] = content
            if let slot = self.wheel.slot(at: index), slot.index == index { slot.itemView.layer.contents = image }
        }
    }

    // MARK: Delegate

    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int) {
        sensory.haptics.wheelDetent()
    }

    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int) {
        guard books.indices.contains(index) else { return }
        state?.selectedBookID = books[index].id
    }

    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double) {
        backdrop.setShift(StageBlob.homeWheelShift(position: position, width: bounds.width))
    }

    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int) {
        guard books.indices.contains(index), let window else { return }
        callbacks?.onOpenBook(books[index], wheel.itemPose(at: index, in: window))
    }

    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int) {
        guard books.indices.contains(index) else { return }
        callbacks?.onPickCover(books[index])
    }
}
#endif
