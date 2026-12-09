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
    public var selectedBookID: String? {
        didSet { currentBookID = selectedBookID }
    }
    @ObservationIgnored fileprivate var currentBookID: String?
    @ObservationIgnored weak var view: HomeWheelView?

    public func refreshWindowInsets() { view?.setNeedsLayout() }

    public init(selectedBookID: String? = nil) {
        self.selectedBookID = selectedBookID
        currentBookID = selectedBookID
    }

    /// Where [bookID]'s closed book is drawn right now, in window coordinates (nil when the wheel
    /// is not on screen or the book is not on it). For the home → book transition (F).
    public func bookPose(bookID: String) -> WheelItemPose? {
        guard let view, let window = view.window, view.wheel.unit > 0,
              let index = view.index(for: bookID) else { return nil }
        return view.wheel.itemPose(at: index, in: window)
    }

    /// The same raster currently visible on the wheel, for the root's flight layer.
    public func bookArtwork(bookID: String) -> CGImage? {
        guard let view, let index = view.index(for: bookID),
              let slot = view.wheel.slot(at: index) else { return nil }
        return view.displayedCovers[ObjectIdentifier(slot)]
    }

    /// Called inside the root's disabled-actions transaction.
    public func presentDeparture(bookID: String?, offset: CGVector = .zero, opacity: Float = 1) {
        guard let view else { return }
        view.flightBookID = bookID
        view.wheel.layer.setAffineTransform(CGAffineTransform(translationX: offset.dx, y: offset.dy))
        view.wheel.layer.opacity = opacity
    }

    /// Hardware keyboard: turn the wheel one book (-1 = newer, +1 = older).
    public func step(by delta: Int) {
        view?.wheel.step(by: delta)
    }

    /// Space / Return: open the selected book, as a tap on it does. False when it cannot open now.
    public func openSelected() -> Bool {
        view?.openSelectedBook() ?? false
    }

    public func stopScrolling() {
        guard let wheel = view?.wheel, wheel.isMoving else { return }
        wheel.snap(toIndex: wheel.nearestIndex)
    }

    /// Springs the wheel to [bookID] (no-op if absent).
    public func select(bookID: String) async {
        guard let view, let index = view.index(for: bookID) else { return }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var labTrace: HomeWheelTrace?
    var labStartID: String?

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
        let _ = labTrace?.recordBody()
        GeometryReader { proxy in
            let insets = StageInsets(proxy.safeAreaInsets)
            let layout = StageLayout(
                size: CGSize(width: proxy.size.width + insets.left + insets.right,
                             height: proxy.size.height + insets.top + insets.bottom),
                safeArea: insets
            )
            ZStack {
                StageLayoutReader { _ in
                    HomeWheelRepresentable(screen: self, orientation: orientation, reduceMotion: reduceMotion)
                }
                if books.isEmpty {
                    StageUpright(orientation) {
                        Text("相册里还没有照片", bundle: .module)
                            .stageScaledText(StageType.title(size: 17), color: Stage.paper.inkSoft, maximumScale: 2)
                            .multilineTextAlignment(.center)
                            .padding(HomeWheelLayout.chromeInset(for: layout))
                    }
                    .allowsHitTesting(false)
                }
                chrome(layout: layout)
            }
        }
        .stageAtmosphere(Stage.paper)
    }

    private func chrome(layout: StageLayout) -> some View {
        let inset = HomeWheelLayout.chromeInset(for: layout)
        let iconRotation = orientation.contentAngle
        return Color.clear
            .allowsHitTesting(false)
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 8) {
                    StageIconButton(systemImage: "photo.on.rectangle", label: Text("全部照片", bundle: .module),
                                    iconRotation: iconRotation, action: onOpenTimeline)
                        .accessibilityIdentifier("home.timeline")
                    StageIconButton(systemImage: "gearshape", label: Text("设置", bundle: .module),
                                    iconRotation: iconRotation, action: onOpenSettings)
                        .accessibilityIdentifier("home.settings")
                }
                .padding(.trailing, inset)
                .padding(.top, 8)
            }
            .overlay(alignment: .bottomTrailing) {
                RotatedChrome(rotated: orientation.isLandscape) {
                    StagePill(Text("清理", bundle: .module), systemImage: "sparkles", action: onOpenCleanup)
                        .accessibilityIdentifier("home.cleanup")
                        .fixedSize(horizontal: true, vertical: false)
                        .rotationEffect(iconRotation)
                }
                .padding(.trailing, orientation.isLandscape ? min(12, inset) : inset)
                .padding(.bottom, orientation.isLandscape ? 8 : 12)
            }
    }
}

private struct RotatedChrome: Layout {
    var rotated: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        guard rotated else { return child.sizeThatFits(proposal) }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.height, height: proposal.width))
        return CGSize(width: size.height, height: size.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        child.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(size))
    }
}

private struct HomeWheelRepresentable: UIViewRepresentable {
    let screen: HomeWheelScreen
    let orientation: StageOrientation
    let reduceMotion: Bool

    func makeUIView(context: Context) -> HomeWheelView {
        HomeWheelView(thumbnails: screen.thumbnails, sensory: screen.sensory)
    }

    func updateUIView(_ view: HomeWheelView, context: Context) {
        view.update(screen: screen, orientation: orientation, reduceMotion: reduceMotion)
    }

    static func dismantleUIView(_ view: HomeWheelView, coordinator: ()) {
        view.detach()
    }
}

@MainActor
final class HomeWheelView: UIView, OrbitalWheelDataSource, OrbitalWheelDelegate {
    let backdrop = PaperBackdropView(blobs: StageBlob.homeWheel)
    let wheel = OrbitalWheelView(configuration: .init(pointerColor: Stage.paper.ink.withAlpha(0.82)))
    private let safeMask = CALayer()
    private var sensory: Sensory
    private var artwork: HomeArtworkLoader
    private var books: [BookCollection] = []
    private var indicesByID: [String: Int] = [:]
    private var keys: [HomeArtworkKey] = []
    private var store: AtelierStore?
    private var coverWatch: ObservationWatch<[String: BookCoverConfig]>?
    private var state: HomeWheelState?
    private var callbacks: HomeWheelScreen?
    private var sizeKey: ArtworkSize?
    private var prefetchScheduled = false
    fileprivate var displayedCovers: [ObjectIdentifier: CGImage] = [:]
    var flightBookID: String? {
        didSet { if oldValue != flightBookID { updateHiddenBook() } }
    }

    private func updateHiddenBook() {
        wheel.hiddenIndex = (flightBookID ?? callbacks?.hiddenBookID).flatMap { indicesByID[$0] }
    }

    init(thumbnails: ThumbnailLoader, sensory: Sensory) {
        self.sensory = sensory
        artwork = HomeArtworkLoader(thumbnails: thumbnails)
        super.init(frame: .zero)
        backgroundColor = Stage.paper.bg.uiColor
        clipsToBounds = true
        addSubview(backdrop)
        addSubview(wheel)
        safeMask.backgroundColor = StageColor.black.cgColor
        wheel.layer.mask = safeMask
        wheel.dataSource = self
        wheel.delegate = self
        updateArtworkDelivery()
        accessibilityIdentifier = "home.wheel"
        accessibilityLabel = String(localized: "相册书转盘", bundle: .module)
        accessibilityTraits = [.adjustable, .button]
        accessibilityHint = String(localized: "上下轻扫切换书本，轻点两下打开", bundle: .module)
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "更换封面", bundle: .module)) { [weak self] _ in
                self?.performFocusedAction(pickingCover: true) ?? false
            }
        ]
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitDisplayScale.self]) {
            (view: HomeWheelView, _: UITraitCollection) in view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func index(for bookID: String) -> Int? { indicesByID[bookID] }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = StageLayout(size: bounds.size)
        backdrop.frame = bounds
        wheel.unitOverride = HomeWheelLayout.wheelUnit(for: layout)
        wheel.bounds = CGRect(origin: .zero, size: bounds.size)
        wheel.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let safeRect = window.map { window in
            if bounds.size == window.bounds.size { return bounds.inset(by: window.safeAreaInsets) }
            return convert(window.safeAreaLayoutGuide.layoutFrame, from: window).intersection(bounds)
        } ?? bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        safeMask.frame = safeRect.isNull ? .zero : safeRect
        CATransaction.commit()
        if rebuildArtworkKeys() { wheel.reloadData() }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            setNeedsLayout()
            sensory.haptics.prepare()
            schedulePrefetch()
        } else {
            artwork.update([])
        }
    }

    func update(screen: HomeWheelScreen, orientation: StageOrientation, reduceMotion: Bool) {
        let changedStart = callbacks?.labStartID != screen.labStartID
        callbacks = screen
        sensory = screen.sensory
        wheel.frameObserver = screen.labTrace.map { trace in { [weak trace] frame in trace?.recordFrame(frame) } }
        let changedState = state !== screen.state
        if state?.view === self { state?.view = nil }
        state = screen.state
        screen.state.view = self

        let changedLoader = artwork.thumbnails !== screen.thumbnails
        if changedLoader {
            artwork.update([])
            artwork = HomeArtworkLoader(thumbnails: screen.thumbnails)
            updateArtworkDelivery()
        }
        let changedStore = store !== screen.store
        if changedStore {
            let store = screen.store
            self.store = store
            coverWatch?.cancel()
            coverWatch = ObservationWatch({ store.coverConfigs }) { [weak self] _ in
                guard let self else { return }
                self.rebuildArtworkKeys(force: true)
                for index in self.keys.indices {
                    if let slot = self.wheel.slot(at: index) { self.wheel(self.wheel, configure: slot) }
                }
                self.refreshAccessibility()
            }
        }
        wheel.reducesMotion = reduceMotion
        wheel.orientation = orientation
        let changedBooks = books != screen.books
        if changedBooks {
            books = screen.books
            indicesByID.removeAll(keepingCapacity: true)
            for (index, book) in books.enumerated() { indicesByID[book.id] = index }
        }
        if changedBooks || changedStore || changedLoader || changedState || changedStart {
            rebuildArtworkKeys(force: true)
            let start = changedStart ? screen.labStartID : nil
            let selected = HomeWheelLayout.selection(in: books, preferredID: start ?? screen.state.currentBookID)
            wheel.reloadData(selecting: selected.map { AnyHashable(books[$0].id) })
            publishInitialSelection()
        }
        updateHiddenBook()
        refreshAccessibility()
    }

    func detach() {
        if state?.view === self { state?.view = nil }
        state = nil
        callbacks = nil
        coverWatch?.cancel()
        coverWatch = nil
        store = nil
        artwork.update([])
    }

    /// Publish initial and reloaded selections after the representable update has completed.
    private func publishInitialSelection() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.publishSelection(self.wheel.nearestIndex)
        }
    }

    private func publishSelection(_ index: Int) {
        guard books.indices.contains(index) else { return }
        let id = books[index].id
        if let state, state.currentBookID != id { state.selectedBookID = id }
    }

    // MARK: Artwork

    private struct ArtworkSize: Equatable {
        let unit: CGFloat
        let scale: CGFloat
        let contentSize: UIContentSizeCategory
    }

    @discardableResult
    private func rebuildArtworkKeys(force: Bool = false) -> Bool {
        let unit = wheel.unit
        guard unit > 0, let store else { return false }
        let size = ArtworkSize(unit: unit, scale: max(1, traitCollection.displayScale),
                               contentSize: traitCollection.preferredContentSizeCategory)
        guard sizeKey != size || force else { return false }
        sizeKey = size
        let itemSize = wheel.configuration.itemBox.size(unit: Double(unit))
        let labelSize = wheel.configuration.labelBox.size(unit: Double(unit))
        let metrics = UIFontMetrics(forTextStyle: .title2)
        let scale = size.scale * max(wheel.configuration.geometry.focusedItemScale,
                                     wheel.configuration.geometry.focusedLabelScale)
        keys = books.enumerated().map { index, book in
            let label = Self.wheelLabel(for: book)
            let baseSize = unit * (Int(label) != nil ? 0.092 : 0.075)
            let font = metrics.scaledValue(for: baseSize, compatibleWith: traitCollection)
            return HomeArtworkKey(bookID: book.id, loaderID: ObjectIdentifier(artwork.thumbnails),
                                  cover: CoverContent(book: book, config: store.coverConfig(for: book.id, indexHint: index)),
                                  label: label, itemSize: itemSize, labelSize: labelSize, scale: scale, labelFontSize: font)
        }
        schedulePrefetch()
        return true
    }

    private static func wheelLabel(for book: BookCollection) -> String {
        switch (book.kind, book.wheelLabel) {
        case (.onThisDay, "今日"): return String(localized: "今日", bundle: .module)
        case (.favorites, "收藏"): return String(localized: "收藏", bundle: .module)
        case (.anthology, "全部"): return String(localized: "全部", bundle: .module)
        default: return book.wheelLabel
        }
    }

    private func schedulePrefetch() {
        guard !prefetchScheduled else { return }
        prefetchScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.prefetchScheduled = false
            guard self.window != nil, !self.keys.isEmpty, self.callbacks != nil else { return }
            let center = self.wheel.nearestIndex
            let radius = self.wheel.configuration.geometry.visibleRadius + 3
            let lower = max(0, center - radius), upper = min(self.keys.count - 1, center + radius)
            guard lower <= upper else { return }
            let order = (lower...upper).sorted { (abs($0 - center), $0) < (abs($1 - center), $1) }
            self.artwork.update(order.map { self.keys[$0] })
        }
    }

    private func updateArtworkDelivery() {
        artwork.onDelivery = { [weak self] key, image in
            guard let self, let index = self.index(for: key.bookID),
                  self.keys.indices.contains(index), self.keys[index] == key,
                  let slot = self.wheel.slot(at: index), slot.content as? HomeArtworkKey == key else { return }
            self.bind(image, to: slot, scale: key.scale)
        }
    }

    private func bind(_ image: HomeArtwork?, to slot: OrbitalWheelSlot, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayedCovers[ObjectIdentifier(slot)] = image?.cover
        slot.labelView.layer.contentsScale = scale
        slot.itemView.layer.contentsScale = scale
        slot.labelView.layer.contents = image?.label
        slot.itemView.layer.contents = image?.cover
        CATransaction.commit()
    }

    // MARK: Wheel data and events

    func numberOfItems(in wheel: OrbitalWheelView) -> Int { books.count }
    func wheel(_ wheel: OrbitalWheelView, keyForItemAt index: Int) -> AnyHashable { AnyHashable(books[index].id) }

    func wheel(_ wheel: OrbitalWheelView, configure slot: OrbitalWheelSlot) {
        guard keys.indices.contains(slot.index) else {
            slot.content = nil
            bind(nil, to: slot, scale: traitCollection.displayScale)
            return
        }
        let key = keys[slot.index]
        let oldKey = slot.content as? HomeArtworkKey
        guard oldKey != key else { return }
        slot.content = key
        if let image = artwork.cached(key) {
            bind(image, to: slot, scale: key.scale)
        } else {
            artwork.allowRetry(key)
            if oldKey?.bookID != key.bookID || oldKey?.loaderID != key.loaderID {
                bind(nil, to: slot, scale: key.scale)
            }
        }
        schedulePrefetch()
    }

    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int) {
        sensory.haptics.wheelDetent()
        publishSelection(index)
        refreshAccessibility()
        schedulePrefetch()
        callbacks?.labTrace?.recordDetent(index)
    }

    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int) {
        publishSelection(index)
        refreshAccessibility()
        callbacks?.labTrace?.recordRest(index)
    }

    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double) {
        if wheel.isMoving { callbacks?.labTrace?.recordMovement() }
        backdrop.setShift(wheel.reducesMotion ? .zero : StageBlob.homeWheelShift(position: position, width: wheel.unit))
    }

    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int) {
        guard books.indices.contains(index), let window, index != wheel.hiddenIndex else { return }
        callbacks?.onOpenBook(books[index], wheel.itemPose(at: index, in: window))
    }

    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int) {
        guard books.indices.contains(index), index != wheel.hiddenIndex else { return }
        sensory.haptics.tapClick()
        callbacks?.onPickCover(books[index])
    }

    // MARK: VoiceOver

    private func refreshAccessibility() {
        let index = wheel.nearestIndex
        isAccessibilityElement = books.indices.contains(index) && index != wheel.hiddenIndex
        guard isAccessibilityElement else { return }
        let book = books[index]
        accessibilityLabel = String(localized: "相册书转盘", bundle: .module)
        let title = keys.indices.contains(index) ? keys[index].cover.title : book.title
        accessibilityValue = book.year.map(String.init) ?? title
    }

    override func accessibilityActivate() -> Bool { performFocusedAction(pickingCover: false) }

    func openSelectedBook() -> Bool { performFocusedAction(pickingCover: false) }
    override func accessibilityIncrement() { adjust(by: 1) }
    override func accessibilityDecrement() { adjust(by: -1) }

    private func adjust(by delta: Int) {
        let index = wheel.nearestIndex + delta
        guard books.indices.contains(index) else { return }
        Task { await wheel.animate(toIndex: index) }
    }

    private func performFocusedAction(pickingCover: Bool) -> Bool {
        let index = wheel.nearestIndex
        guard books.indices.contains(index), index != wheel.hiddenIndex, !wheel.isMoving, window != nil else { return false }
        if pickingCover { self.wheel(wheel, didLongPressSelected: index) }
        else { self.wheel(wheel, didTapSelected: index) }
        return true
    }
}
#endif
