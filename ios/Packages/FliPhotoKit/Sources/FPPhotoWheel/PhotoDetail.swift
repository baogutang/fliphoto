#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPPhysics
import FPStage
import Observation
import SwiftUI
import UIKit

func wheelString(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

public struct DetailTopInfo: View {
    let photo: Photo
    let byteSize: Int64?
    let isCover: Bool
    let originalProgress: Double?
    let onToggleCover: () -> Void
    let onInfo: () -> Void

    public init(photo: Photo, byteSize: Int64?, isCover: Bool, originalProgress: Double? = nil,
                onToggleCover: @escaping () -> Void, onInfo: @escaping () -> Void = {}) {
        self.photo = photo
        self.byteSize = byteSize
        self.isCover = isCover
        self.originalProgress = originalProgress
        self.onToggleCover = onToggleCover
        self.onInfo = onInfo
    }

    public var body: some View {
        let date = PhotoCalendar.current.ymd(photo.date)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: StageFormat.monthDot(month: date.month, day: date.day))
                    .stageScaledText(StageType.numeral(size: 34), maximumScale: 1.25)
                    .foregroundStyle(Stage.night.ink)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .accessibilityLabel(Text(photo.date, format: .dateTime.year().month().day()))
                if let originalProgress {
                    ProgressView(value: originalProgress)
                        .tint(.white)
                        .accessibilityLabel(Text("原图下载进度", bundle: .module))
                        .frame(maxWidth: 90)
                }
            }
            StageIconButton(systemImage: "info.circle", label: Text("拍摄参数", bundle: .module), size: 34, fill: .clear, action: onInfo)
                .accessibilityIdentifier("detail.info")
                .accessibilityValue(byteSize.map(StageFormat.bytes) ?? "")
            if let byteSize {
                Button(action: onInfo) {
                    Text(verbatim: StageFormat.bytes(byteSize))
                        .stageScaledText(StageType.body(size: 12), maximumScale: 1.3)
                        .foregroundStyle(Stage.night.inkSoft)
                        .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(minHeight: stageMinimumHitTarget)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            StageIconButton(systemImage: isCover ? "bookmark.fill" : "bookmark",
                            label: isCover ? Text("取消封面", bundle: .module) : Text("设为封面", bundle: .module),
                            size: 34, tint: isCover ? Stage.favorite : nil, fill: .clear, action: onToggleCover)
                .accessibilityIdentifier("detail.cover")
        }
    }
}

public struct DetailActionBar: View {
    let isFavorite: Bool
    let isMarkedForDelete: Bool
    let commitsDeletion: Bool
    let pickWording: Bool
    let offersKeep: Bool
    let onFavorite: () -> Void
    let onShare: () -> Void
    let onKeep: () -> Void
    let onDelete: () -> Void

    /// With [pickWording] (opened from cleanup, where the red button only picks) it reads
    /// "待删" / "取消待删". Without [offersKeep] (a photo opened just to look at it: the timeline, a
    /// day of the calendar) there is no "留着": favourite, share and delete only.
    public init(isFavorite: Bool, isMarkedForDelete: Bool, onFavorite: @escaping () -> Void,
                onShare: @escaping () -> Void, onKeep: @escaping () -> Void, onDelete: @escaping () -> Void,
                commitsDeletion: Bool = false, pickWording: Bool = false, offersKeep: Bool = true) {
        self.isFavorite = isFavorite
        self.isMarkedForDelete = isMarkedForDelete
        self.commitsDeletion = commitsDeletion
        self.pickWording = pickWording
        self.offersKeep = offersKeep
        self.onFavorite = onFavorite
        self.onShare = onShare
        self.onKeep = onKeep
        self.onDelete = onDelete
    }

    public var body: some View {
        HStack(spacing: 6) {
            StageIconButton(systemImage: isFavorite ? "heart.fill" : "heart",
                            label: isFavorite ? Text("取消收藏", bundle: .module) : Text("收藏", bundle: .module),
                            tint: isFavorite ? Stage.favorite : nil, fill: .clear, action: onFavorite)
                .accessibilityIdentifier("detail.favorite")
            StageIconButton(systemImage: "square.and.arrow.up", label: Text("分享", bundle: .module), fill: .clear, action: onShare)
                .accessibilityIdentifier("detail.share")
            if offersKeep {
                ViewThatFits(in: .horizontal) {
                    StagePill(Text("留着", bundle: .module), fill: Stage.keep, action: onKeep).fixedSize()
                    StageIconButton(systemImage: "checkmark", label: Text("留着", bundle: .module), fill: Stage.keep, action: onKeep)
                }
                .accessibilityIdentifier("detail.keep")
            }
            ViewThatFits(in: .horizontal) {
                StagePill(deleteLabel, fill: isMarkedForDelete ? nil : Stage.delete, action: onDelete).fixedSize()
                StageIconButton(systemImage: isMarkedForDelete ? "arrow.uturn.backward" : "trash",
                                label: deleteLabel, fill: isMarkedForDelete ? nil : Stage.delete, action: onDelete)
            }
            .accessibilityIdentifier("detail.delete")
        }
    }

    private var deleteLabel: Text {
        if pickWording && isMarkedForDelete { Text("取消待删", bundle: .module) }
        else if pickWording { Text("待删", bundle: .module) }
        else if isMarkedForDelete { Text("撤销删除", bundle: .module) }
        else if commitsDeletion { Text("移到最近删除", bundle: .module) }
        else { Text("删除", bundle: .module) }
    }
}

public struct DetailInfoCard: View {
    let details: PhotoDetails?

    public init(details: PhotoDetails?) { self.details = details }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("拍摄参数", bundle: .module).font(.headline)
            if let details {
                if let camera = details.cameraModel ?? details.cameraMake { Text(verbatim: camera) }
                if let lens = details.lensModel { Text(verbatim: lens) }
                if details.pixelWidth > 0, details.pixelHeight > 0 {
                    Text(verbatim: "\(details.pixelWidth) × \(details.pixelHeight)")
                }
                if let focal = details.focalLength { Text("\(focal, specifier: "%.1f") 毫米", bundle: .module) }
                if let focal35 = details.focalLength35mm { Text("等效 \(focal35) 毫米", bundle: .module) }
                if let aperture = details.aperture { Text(verbatim: "ƒ/\(aperture.formatted(.number.precision(.fractionLength(0...1))))") }
                if let seconds = details.exposureTime, seconds.isFinite, seconds > 0 {
                    Text(verbatim: seconds < 1 ? "1/\((1 / seconds).formatted(.number.precision(.fractionLength(0)))) s" : "\(seconds.formatted()) s")
                }
                if let iso = details.iso { Text(verbatim: "ISO \(iso)") }
                if let duration = details.duration, duration.isFinite, duration < Double(Int.max) { Text(verbatim: StageFormat.duration(duration)) }
                if let name = details.fileName { Text(verbatim: name) }
            } else {
                Text("没有可用的拍摄参数", bundle: .module)
            }
        }
        .font(.callout)
        .foregroundStyle(Stage.night.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lets a route's edge gesture use the same back action as its media screen.
@MainActor
public final class PhotoDetailNavigation {
    var back: (() -> Bool)?

    public init() {}

    public func goBack() -> Bool { back?() ?? false }
}

public struct PhotoDetailScreen: View {
    let photo: Photo
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let isMarkedForDelete: Bool
    let commitsDeletion: Bool
    let pickWording: Bool
    let offersKeep: Bool
    let onDismiss: () -> Void
    let onKeep: () -> Void
    let onDelete: () -> Void
    let navigation: PhotoDetailNavigation?

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(photo: Photo, store: AtelierStore, media: MediaServices, sensory: Sensory, isMarkedForDelete: Bool,
                onDismiss: @escaping () -> Void, onKeep: @escaping () -> Void, onDelete: @escaping () -> Void,
                commitsDeletion: Bool = false, pickWording: Bool = false, offersKeep: Bool = true,
                navigation: PhotoDetailNavigation? = nil) {
        self.photo = photo
        self.store = store
        self.media = media
        self.sensory = sensory
        self.isMarkedForDelete = isMarkedForDelete
        self.commitsDeletion = commitsDeletion
        self.pickWording = pickWording
        self.offersKeep = offersKeep
        self.onDismiss = onDismiss
        self.onKeep = onKeep
        self.onDelete = onDelete
        self.navigation = navigation
    }

    public var body: some View {
        StageLayoutReader { layout in
            DetailRepresentable(screen: self, layout: layout, orientation: orientation, reduceMotion: reduceMotion)
                .id(photo.id)
        }
    }
}

private struct DetailRepresentable: UIViewControllerRepresentable {
    let screen: PhotoDetailScreen
    let layout: StageLayout
    let orientation: StageOrientation
    let reduceMotion: Bool

    func makeUIViewController(context: Context) -> PhotoDetailController {
        PhotoDetailController(photo: screen.photo, store: screen.store, media: screen.media, sensory: screen.sensory,
                              commitsDeletion: screen.commitsDeletion, pickWording: screen.pickWording,
                              offersKeep: screen.offersKeep)
    }

    func updateUIViewController(_ controller: PhotoDetailController, context: Context) {
        screen.navigation?.back = { [weak controller] in
            guard let controller, controller.viewIfLoaded?.window != nil else { return false }
            return controller.accessibilityPerformEscape()
        }
        controller.chromeState.marked = screen.isMarkedForDelete
        controller.onClose = { [weak controller] fromDrag in
            if fromDrag { controller?.mediaView.flingOut(completion: screen.onDismiss) }
            else {
                controller?.mediaView.cancelOriginal()
                screen.onDismiss()
            }
        }
        controller.onKeep = { [weak controller] in
            controller?.mediaView.cancelOriginal()
            screen.onKeep()
        }
        controller.onDelete = {
            guard !screen.media.deleter.isCommitting else { return }
            let wasMarked = screen.media.deleteQueue.contains(screen.photo.id)
            screen.onDelete()
            if !wasMarked, screen.media.deleteQueue.contains(screen.photo.id) {
                screen.sensory.sound.playDelete()
                screen.sensory.haptics.bookThud(heavy: true)
            }
        }
        controller.place(layout: layout, orientation: orientation, reduceMotion: reduceMotion)
    }

    static func dismantleUIViewController(_ controller: PhotoDetailController, coordinator: ()) {
        controller.cancelShare()
        controller.mediaView.cancelOriginal()
    }
}

@MainActor @Observable
final class DetailChromeState {
    var marked = false
    var originalProgress: Double?
    var infoVisible = false
    var sharing = false
    var error: String?
}

@MainActor
final class PhotoDetailController: UIViewController {
    let photo: Photo
    let mediaView: ZoomableMediaView
    let chromeState = DetailChromeState()
    var onClose: (Bool) -> Void = { _ in }
    var onKeep: () -> Void = {}
    var onDelete: () -> Void = {}
    var onDragProgress: ((Double) -> Void)?
    var reduceMotion = false
    private let store: AtelierStore
    private let media: MediaServices
    private let sensory: Sensory
    private let commitsDeletion: Bool
    private let pickWording: Bool
    private let offersKeep: Bool
    private let upright = DetailHitView()
    private let black = UIView()
    private var layout = StageLayout(size: .zero)
    private var orientation: StageOrientation = .portrait
    private var chromeVisible = true
    private var chromeDragProgress: CGFloat = 0
    private var elapsed: Double = 0
    private var rotation = SpringValue(0, spring: .rotation)
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.rotate(delta: frame.delta) ?? false }
    private lazy var chrome = UIHostingController(rootView: DetailChrome(
        photo: photo, store: store, media: media, state: chromeState, commitsDeletion: commitsDeletion,
        pickWording: pickWording, offersKeep: offersKeep,
        onClose: { [weak self] in self?.close(fromDrag: false) },
        onCloudSettingChanged: { [weak self] enabled in self?.mediaView.cloudSettingChanged(enabled) },
        onInfo: { [weak self] in
            guard let self else { return }
            self.showInfo(!self.chromeState.infoVisible)
        },
        onFavorite: { [weak self] in self?.favorite() },
        onShare: { [weak self] in self?.share() },
        onKeep: { [weak self] in self?.onKeep() },
        onDelete: { [weak self] in self?.onDelete() }
    ))
    private var export: MediaRequestToken?
    private var shareGeneration = 0
    private var updatingFavorite = false

    init(photo: Photo, store: AtelierStore, media: MediaServices, sensory: Sensory, commitsDeletion: Bool = false,
         pickWording: Bool = false, offersKeep: Bool = true) {
        self.photo = photo
        self.store = store
        self.media = media
        self.sensory = sensory
        self.commitsDeletion = commitsDeletion
        self.pickWording = pickWording
        self.offersKeep = offersKeep
        mediaView = ZoomableMediaView(photo: photo, media: media)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        black.backgroundColor = .black
        view.addSubview(black)
        view.addSubview(upright)
        upright.addSubview(mediaView)
        addChild(chrome)
        chrome.safeAreaRegions = []
        chrome.view.backgroundColor = .clear
        upright.addSubview(chrome.view)
        chrome.didMove(toParent: self)
        // The hosting view fills the detail, but only the actual chrome should intercept touches.
        chrome.view.accessibilityViewIsModal = false
        upright.media = mediaView
        upright.chromeContains = { [weak self] point in
            guard let self, self.chromeVisible else { return false }
            let layout = DetailLayout.Chrome(safe: self.chrome.view.frame, isVideo: self.photo.isVideo)
            let half = stageMinimumHitTarget / 2 + 4
            let actionRow = CGRect(x: layout.safe.midX - layout.actionWidth / 2, y: layout.bottom - half,
                                   width: layout.actionWidth, height: 2 * half)
            return (abs(point.y - layout.top) <= half && self.chrome.view.frame.contains(point))
                || actionRow.contains(point)
                || (self.chromeState.infoVisible && layout.infoCard.contains(point))
        }
        mediaView.onTap = { [weak self] in self?.tapMedia() }
        mediaView.onDismiss = { [weak self] _ in self?.close(fromDrag: true) }
        mediaView.onSwipe = { [weak self] up in self?.showInfo(up) }
        mediaView.onOriginalProgress = { [weak self] progress in self?.chromeState.originalProgress = progress }
        mediaView.onDismissProgress = { [weak self] progress in
            guard let self, self.chromeDragProgress != CGFloat(progress) else { return }
            self.black.alpha = 1 - progress
            self.chromeDragProgress = CGFloat(progress)
            self.applyChromeOpacity()
            self.onDragProgress?(progress)
        }
        mediaView.allowsCloudVideo = { [weak store] in store?.iCloudOriginalsEnabled == true }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        black.frame = view.bounds
        layoutContent()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutContent()
    }

    override func accessibilityPerformEscape() -> Bool { close(fromDrag: false); return true }

    func place(layout: StageLayout, orientation: StageOrientation, reduceMotion: Bool, immediately: Bool = false) {
        let first = self.layout.size == .zero
        let turn = orientation != self.orientation
        let resized = self.layout != layout
        self.layout = layout
        self.orientation = orientation
        self.reduceMotion = reduceMotion
        loadViewIfNeeded()
        guard resized || turn || immediately else { return }
        if turn, reduceMotion, !first, !immediately {
            driver.stop()
            UIView.transition(with: upright, duration: Motion.transitionMin, options: .transitionCrossDissolve) {
                self.rotation.snap(to: orientation.contentRotation)
                self.layoutContent()
            }
            return
        }
        if turn || immediately {
            if first || immediately {
                driver.stop()
                rotation.snap(to: orientation.contentRotation)
            } else {
                rotation.retarget(to: orientation.contentRotation, at: elapsed)
                driver.start()
            }
        }
        layoutContent()
    }

    private func layoutContent() {
        guard !view.bounds.isEmpty else { return }
        let full = StageLayout(size: view.bounds.size, safeArea: layout.safeArea)
        let content = full.protectingWindowInsets(in: view).rotated(for: orientation)
        upright.bounds = content.bounds
        upright.center = view.bounds.center
        mediaView.frame = upright.bounds
        mediaView.chromeSafeRect = content.safeRect
        mediaView.chromeOrientation = orientation
        chrome.view.frame = content.safeRect
        mediaView.layoutIfNeeded()
        applyRotation()
    }

    private func rotate(delta: Double) -> Bool {
        elapsed += delta
        applyRotation()
        return !rotation.isSettled(at: elapsed)
    }

    private func applyRotation() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        upright.transform = CGAffineTransform(rotationAngle: rotation.value(at: elapsed))
        CATransaction.commit()
    }

    func targetPose() -> WheelItemPose {
        let window = view.bounds.size
        let size = DetailLayout.contentSize(window: window, orientation: orientation)
        let frame = DetailLayout.mediaFrame(in: size, aspectRatio: photo.aspectRatio)
        return DetailLayout.screenPose(of: frame, window: window, orientation: orientation)
            .offsetBy(dx: view.bounds.minX, dy: view.bounds.minY)
    }

    func displayedPose() -> WheelItemPose {
        let rect = mediaView.displayedFrame
        return WheelItemPose(center: mediaView.convert(rect.center, to: view),
                             rotation: rotation.value(at: elapsed), scale: 1, size: rect.size)
    }

    func revealChrome() {
        black.alpha = 1
        chrome.view.alpha = 0
        mediaView.setChromeOpacity(0)
        UIView.animate(withDuration: Motion.transitionMin) { self.applyChromeOpacity() }
    }

    func cancelShare() {
        shareGeneration += 1
        export?.cancel()
        export = nil
        chromeState.sharing = false
    }

    private func close(fromDrag: Bool) {
        let hadInfo = chromeState.infoVisible
        if hadInfo { showInfo(false) }
        if mediaView.resetZoomForBack() { return }
        if hadInfo { mediaView.reset(animated: true) }
        else { onClose(fromDrag) }
    }

    private func tapMedia() {
        if chromeState.infoVisible { showInfo(false) }
        else { setChromeVisible(!chromeVisible) }
    }

    private func setChromeVisible(_ visible: Bool) {
        guard visible != chromeVisible else { return }
        chromeVisible = visible
        chrome.view.accessibilityElementsHidden = !visible
        mediaView.chromeInteractive = visible
        if reduceMotion { applyChromeOpacity() }
        else {
            UIView.animate(withDuration: visible ? 0.18 : 0.16,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.applyChromeOpacity()
            }
        }
    }

    private func applyChromeOpacity() {
        let opacity = chromeVisible ? 1 - chromeDragProgress : 0
        chrome.view.alpha = opacity
        mediaView.setChromeOpacity(opacity)
    }

    private func showInfo(_ show: Bool) {
        if show { setChromeVisible(true) }
        chromeState.infoVisible = show
        mediaView.dismissEnabled = !show
    }

    private func favorite() {
        guard !updatingFavorite else { return }
        updatingFavorite = true
        Task { [weak self] in
            guard let self else { return }
            defer { updatingFavorite = false }
            do {
                try await media.library.toggleFavorite(photo.id)
                sensory.haptics.tapClick()
            } catch { chromeState.error = wheelString("无法更新收藏") }
        }
    }

    private func share() {
        guard !chromeState.sharing, presentedViewController == nil else { return }
        chromeState.sharing = true
        shareGeneration += 1
        let generation = shareGeneration
        export = media.source.exportFile(for: photo.id, allowNetwork: false, progress: nil) { [weak self] result in
            Task { @MainActor in
                guard let self, self.shareGeneration == generation, self.viewIfLoaded?.window != nil else {
                    if case let .success(file) = result { file.discard() }
                    return
                }
                self.export = nil
                self.chromeState.sharing = false
                switch result {
                case .failure:
                    self.chromeState.error = wheelString("无法分享这项内容")
                case let .success(file):
                    let activity = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
                    activity.popoverPresentationController?.sourceView = self.view
                    activity.popoverPresentationController?.sourceRect = self.view.bounds.insetBy(
                        dx: self.view.bounds.width / 3, dy: self.view.bounds.height / 3)
                    activity.completionWithItemsHandler = { _, _, _, _ in file.discard() }
                    self.present(activity, animated: true)
                }
            }
        }
    }
}

extension StageLayout {
    /// Hosting controllers can have zero safe-area insets when SwiftUI places them edge to edge.
    @MainActor func protectingWindowInsets(in view: UIView) -> Self {
        guard let window = view.window else { return self }
        // An edge-to-edge view may be sitting off screen inside a push transition (its ancestor is
        // translated), which would skew a window-to-view conversion. Use the window's insets directly.
        let safe = view.bounds.size == window.bounds.size
            ? window.bounds.inset(by: window.safeAreaInsets)
            : view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
        return Self(size: size, safeArea: StageInsets(
            top: max(safeArea.top, safe.minY),
            left: max(safeArea.left, safe.minX),
            bottom: max(safeArea.bottom, height - safe.maxY),
            right: max(safeArea.right, width - safe.maxX)
        ))
    }
}

private final class DetailHitView: UIView {
    weak var media: ZoomableMediaView?
    var chromeContains: ((CGPoint) -> Bool)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) else { return nil }
        if chromeContains?(point) == true { return super.hitTest(point, with: event) }
        guard let media else { return nil }
        return media.hitTest(media.convert(point, from: self), with: event)
    }
}

private struct DetailChrome: View {
    let photo: Photo
    let store: AtelierStore
    let media: MediaServices
    let state: DetailChromeState
    let commitsDeletion: Bool
    let pickWording: Bool
    let offersKeep: Bool
    let onClose: () -> Void
    let onCloudSettingChanged: (Bool) -> Void
    let onInfo: () -> Void
    let onFavorite: () -> Void
    let onShare: () -> Void
    let onKeep: () -> Void
    let onDelete: () -> Void
    @State private var details: PhotoDetails?
    @State private var hasLoadedDetails = false

    private var day: (year: Int, month: Int, day: Int) { PhotoCalendar.current.ymd(photo.date) }

    private var isCover: Bool {
        store.dayCoverPhotoID(year: day.year, month: day.month, day: day.day) == photo.id
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let current = media.library.photo(id: photo.id) ?? photo
            let layout = DetailLayout.Chrome(safe: CGRect(origin: .zero, size: size), isVideo: photo.isVideo)
            let center = size.width / 2
            ZStack {
                HStack(spacing: 4) {
                    StageIconButton(systemImage: "chevron.backward", label: Text("返回", bundle: .module),
                                    size: 34, fill: .clear, action: onClose)
                        .accessibilityIdentifier("detail.back")
                    Spacer(minLength: 0)
                    DetailTopInfo(photo: current, byteSize: media.sizes.size(of: photo.id), isCover: isCover,
                                  originalProgress: state.originalProgress, onToggleCover: toggleCover,
                                  onInfo: onInfo)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, layout.margin)
                .position(x: center, y: layout.top)

                if state.infoVisible {
                    ScrollView {
                        if hasLoadedDetails { DetailInfoCard(details: details) }
                        else { ProgressView().tint(.white).accessibilityLabel(Text("正在读取", bundle: .module)) }
                    }
                    .padding(14)
                    .frame(width: layout.infoCard.width, height: layout.infoCard.height)
                    .background(Stage.night.chromeFill.color, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onInfo)
                    .position(x: center, y: layout.infoCard.midY)
                }

                DetailActionBar(isFavorite: current.isFavorite, isMarkedForDelete: state.marked,
                                onFavorite: onFavorite, onShare: onShare, onKeep: onKeep, onDelete: onDelete,
                                commitsDeletion: commitsDeletion, pickWording: pickWording, offersKeep: offersKeep)
                    .disabled(commitsDeletion && media.deleter.isCommitting)
                    .frame(maxWidth: layout.actionWidth)
                    .position(x: center, y: layout.bottom)

                if state.sharing {
                    ProgressView()
                        .tint(.white)
                        .accessibilityLabel(Text("正在准备分享", bundle: .module))
                        .position(x: center, y: size.height / 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .stageAtmosphere(Stage.night)
        .preferredColorScheme(.dark)
        .task(id: photo.id) { await media.sizes.resolve(photo.id) }
        .onChange(of: store.iCloudOriginalsEnabled) { _, enabled in onCloudSettingChanged(enabled) }
        .task(id: state.infoVisible) {
            guard state.infoVisible, !hasLoadedDetails else { return }
            let result = await media.source.details(for: photo.id)
            guard !Task.isCancelled else { return }
            details = result
            hasLoadedDetails = true
        }
        .alert(Text("操作未完成", bundle: .module), isPresented: Binding(
            get: { state.error != nil }, set: { if !$0 { state.error = nil } }
        )) {
            Button { state.error = nil } label: { Text("好", bundle: .module) }
        } message: {
            Text(verbatim: state.error ?? "")
        }
    }

    private func toggleCover() {
        if isCover { store.clearDayCoverPhoto(year: day.year, month: day.month, day: day.day) }
        else { store.setDayCoverPhoto(year: day.year, month: day.month, day: day.day, photoID: photo.id) }
    }
}
#endif
