#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPStage
import SwiftUI
import UIKit

/// Compares two stills with one linked viewing position. The caller marks the other photo.
public struct PhotoCompareScreen: View {
    let first: Photo
    let second: Photo
    let group: SimilarGroup
    let media: MediaServices
    let navigation: PhotoDetailNavigation?
    let onBack: () -> Void
    let onKeep: (Photo) -> Void

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom = ComparisonZoom()

    public init(first: Photo, second: Photo, group: SimilarGroup, media: MediaServices,
                navigation: PhotoDetailNavigation? = nil,
                onBack: @escaping () -> Void, onKeep: @escaping (Photo) -> Void) {
        self.first = first
        self.second = second
        self.group = group
        self.media = media
        self.navigation = navigation
        self.onBack = onBack
        self.onKeep = onKeep
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(size: proxy.size).rotated(for: orientation)
            let sideBySide = Self.usesSideBySide(layout: layout, firstAspect: first.aspectRatio, secondAspect: second.aspectRatio)
            StageUpright(orientation) {
                VStack(spacing: 8) {
                    HStack {
                        StageIconButton(systemImage: "chevron.backward", label: Text("返回", bundle: .module), action: requestBack)
                            .accessibilityIdentifier("compare.back")
                        Text("对比相似照片", bundle: .module)
                            .stageScaledText(StageType.title(size: 22), color: Stage.night.ink, maximumScale: 2)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    let panels = sideBySide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
                    panels {
                        pane(first, other: second, leading: true)
                        pane(second, other: first, leading: false)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    let pending = [first.id, second.id].first(where: media.deleteQueue.contains)
                    HStack {
                        Text("另一张加入待删，可撤销", bundle: .module)
                            .font(.footnote)
                            .foregroundStyle(Stage.night.ink)
                        StagePill(Text("撤销", bundle: .module), systemImage: "arrow.uturn.backward") {
                            if let pending { media.deleteQueue.unmark(pending) }
                        }
                        .accessibilityIdentifier(pending == nil ? "compare.undo.idle" : "compare.undo")
                        .disabled(pending == nil || media.deleter.isCommitting)
                    }
                    .padding(.horizontal, 12)
                    .opacity(pending == nil ? 0 : 1)
                    .allowsHitTesting(pending != nil)
                    .accessibilityHidden(pending == nil)
                }
                .frame(width: layout.width, height: layout.height, alignment: .top)
            }
        }
        .background(Stage.night.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.night)
        .accessibilityAction(.escape, requestBack)
        .onAppear {
            navigation?.back = { [weak zoom = zoom, onBack] in
                guard let zoom else { return false }
                if !zoom.resetZoomForBack() { onBack() }
                return true
            }
        }
        .onDisappear { navigation?.back = nil }
        .task(id: [first.id, second.id]) { _ = await media.sizes.resolveKnown([first.id, second.id]) }
    }

    private func requestBack() {
        if !zoom.resetZoomForBack() { onBack() }
    }

    private func pane(_ photo: Photo, other: Photo, leading: Bool) -> some View {
        let size = media.sizes.size(of: photo.id)
        let isPending = media.deleteQueue.contains(photo.id)
        let larger = size.flatMap { bytes in media.sizes.size(of: other.id).map { bytes > $0 } } == true
        let clearer = group.sharpnessByID[photo.id].flatMap { sharpness in
            group.sharpnessByID[other.id].map { sharpness > $0 }
        } ?? (group.bestID == photo.id)
        let date = photo.date.formatted(date: .abbreviated, time: .shortened)
        let label = leading
            ? String(localized: "第一张，\(date)", bundle: .module)
            : String(localized: "第二张，\(date)", bundle: .module)
        return VStack(spacing: 3) {
            ComparisonImage(photo: photo, media: media, zoom: zoom, leading: leading, label: label,
                            reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(isPending ? 0.45 : 1)
                .overlay(alignment: .topTrailing) {
                    if isPending {
                        Text("待删", bundle: .module)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Stage.delete.color, in: .capsule)
                            .padding(6)
                            .accessibilityIdentifier(leading ? "compare.pending.first" : "compare.pending.second")
                            .allowsHitTesting(false)
                    }
                }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { facts(photo, bytes: size, clearer: clearer, larger: larger) }
                VStack(spacing: 2) { facts(photo, bytes: size, clearer: clearer, larger: larger) }
            }
            .stageScaledText(StageType.body(size: 13), color: Stage.night.ink, maximumScale: 2)
            .accessibilityElement(children: .combine)
            StagePill(Text("留这张", bundle: .module), systemImage: "checkmark") {
                onKeep(photo)
            }
                .accessibilityIdentifier(leading ? "compare.keep.first" : "compare.keep.second")
                .accessibilityLabel(Text("留这张，\(label)", bundle: .module))
                .accessibilityHint(Text("另一张加入待删，可撤销", bundle: .module))
                .disabled(media.deleter.isCommitting)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func facts(_ photo: Photo, bytes: Int64?, clearer: Bool, larger: Bool) -> some View {
        Text("分辨率 \(photo.pixelWidth) × \(photo.pixelHeight)", bundle: .module)
        if let bytes { Text(verbatim: StageFormat.bytes(bytes, decimal: true)) }
        if clearer { Text("更清晰", bundle: .module).bold() }
        if larger { Text("文件更大", bundle: .module).bold() }
    }

    private static func usesSideBySide(layout: StageLayout, firstAspect: Double, secondAspect: Double) -> Bool {
        if layout.sizeClass == .phone { return layout.width > layout.height }
        let chromeHeight: CGFloat = 148
        let horizontalPane = CGSize(width: max(1, (layout.width - 36) / 2), height: max(1, layout.height - chromeHeight))
        let verticalPane = CGSize(width: max(1, layout.width - 24), height: max(1, (layout.height - chromeHeight - 80) / 2))
        func fittedArea(_ aspect: Double, in pane: CGSize) -> CGFloat {
            let a = max(0.2, CGFloat(aspect))
            let w = min(pane.width, pane.height * a)
            return w * (w / a)
        }
        let horizontalArea = fittedArea(firstAspect, in: horizontalPane) + fittedArea(secondAspect, in: horizontalPane)
        let verticalArea = fittedArea(firstAspect, in: verticalPane) + fittedArea(secondAspect, in: verticalPane)
        return horizontalArea >= verticalArea
    }
}

/// A whole group side by side, two photos at a time (Android `GroupCompareScreen`): each pane steps
/// through the group on its own (‹ ›, never onto the photo the other pane shows), zoom and pan stay
/// in step across both panes and across steps, and each photo can be switched between 留着 and 待删
/// right here through [onToggle].
public struct GroupCompareScreen: View {
    let photos: [Photo]
    let bestID: String
    let bestIsSharpest: Bool
    let title: Text
    let media: MediaServices
    let navigation: PhotoDetailNavigation?
    let onToggle: (Photo) -> Void
    let onBack: () -> Void

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom = ComparisonZoom()
    @State private var first: Int
    @State private var second: Int

    public init(photos: [Photo], bestID: String, bestIsSharpest: Bool, title: Text, media: MediaServices,
                navigation: PhotoDetailNavigation? = nil, onToggle: @escaping (Photo) -> Void,
                onBack: @escaping () -> Void) {
        self.photos = photos
        self.bestID = bestID
        self.bestIsSharpest = bestIsSharpest
        self.title = title
        self.media = media
        self.navigation = navigation
        self.onToggle = onToggle
        self.onBack = onBack
        let start = photos.firstIndex { $0.id == bestID } ?? 0
        _first = State(initialValue: start)
        _second = State(initialValue: start == 0 ? min(1, max(0, photos.count - 1)) : 0)
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(size: proxy.size).rotated(for: orientation)
            StageUpright(orientation) {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        StageIconButton(systemImage: "chevron.backward", label: Text("返回", bundle: .module), action: requestBack)
                            .accessibilityIdentifier("compare.back")
                        title
                            .stageScaledText(StageType.title(size: 20), color: Stage.night.ink, maximumScale: 2)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    if photos.count >= 2 {
                        let a = photos[min(max(first, 0), photos.count - 1)]
                        let b = photos[min(max(second, 0), photos.count - 1)]
                        let sideBySide = Self.usesSideBySide(layout: layout)
                        let panels = sideBySide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
                        panels {
                            pane(a, other: b, index: first, leading: true) { first = step(first, other: second, by: $0) }
                            pane(b, other: a, index: second, leading: false) { second = step(second, other: first, by: $0) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                    }
                }
                .frame(width: layout.width, height: layout.height, alignment: .top)
            }
        }
        .background(Stage.night.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.night)
        .accessibilityAction(.escape, requestBack)
        .onAppear {
            navigation?.back = { [weak zoom = zoom, onBack] in
                guard let zoom else { return false }
                if !zoom.resetZoomForBack() { onBack() }
                return true
            }
        }
        .onDisappear { navigation?.back = nil }
        .task(id: photos.map(\.id)) { _ = await media.sizes.resolveKnown(photos.map(\.id)) }
    }

    private func requestBack() {
        if !zoom.resetZoomForBack() { onBack() }
    }

    /// The next photo for a pane in direction [by], skipping the one the other pane shows.
    private func step(_ from: Int, other: Int, by: Int) -> Int {
        let count = photos.count
        guard count > 2 else { return from }
        var index = from
        for _ in 0..<count {
            index = (index + by + count) % count
            if index != other { return index }
        }
        return from
    }

    private func pane(_ photo: Photo, other: Photo, index: Int, leading: Bool, move: @escaping (Int) -> Void) -> some View {
        let pending = media.deleteQueue.contains(photo.id)
        let size = media.sizes.size(of: photo.id)
        let otherSize = media.sizes.size(of: other.id)
        let larger = size.flatMap { bytes in otherSize.map { bytes > $0 } } == true
        let date = photo.date.formatted(date: .abbreviated, time: .shortened)
        let label = leading
            ? String(localized: "第一张，\(date)", bundle: .module)
            : String(localized: "第二张，\(date)", bundle: .module)
        let slot = leading ? "first" : "second"
        let canStep = photos.count > 2
        return VStack(spacing: 4) {
            ComparisonImage(photo: photo, media: media, zoom: zoom, leading: leading, label: label,
                            reduceMotion: reduceMotion)
                .id(photo.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(pending ? 0.45 : 1)
                .overlay(alignment: .topTrailing) {
                    if pending {
                        Text("待删", bundle: .module)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Stage.delete.color, in: .capsule)
                            .padding(6)
                            .accessibilityIdentifier("compare.pending.\(slot)")
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 0) {
                StageIconButton(systemImage: "chevron.left", label: Text("上一张", bundle: .module), size: 40) { move(-1) }
                    .opacity(canStep ? 1 : 0.3)
                    .disabled(!canStep)
                    .accessibilityIdentifier("compare.previous.\(slot)")
                VStack(spacing: 1) {
                    Text(verbatim: footer(photo, index: index, size: size))
                        .stageScaledText(StageType.body(size: 13), color: Stage.night.ink, maximumScale: 1.6)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    let tags = tags(photo, larger: larger)
                    if !tags.isEmpty {
                        Text(verbatim: tags)
                            .stageScaledText(StageType.title(size: 12), color: Stage.night.ink, maximumScale: 1.6)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 2)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("compare.facts.\(slot)")
                StageIconButton(systemImage: "chevron.right", label: Text("下一张", bundle: .module), size: 40) { move(1) }
                    .opacity(canStep ? 1 : 0.3)
                    .disabled(!canStep)
                    .accessibilityIdentifier("compare.next.\(slot)")
                HStack(spacing: 0) {
                    segment(Text("留着", bundle: .module), selected: !pending, fill: StageColor.white, ink: Stage.night.bg,
                            identifier: "compare.keep.\(slot)") { if pending { onToggle(photo) } }
                    segment(Text("待删", bundle: .module), selected: pending, fill: Stage.delete, ink: StageColor.white,
                            identifier: "compare.mark.\(slot)") { if !pending { onToggle(photo) } }
                }
                .background(Stage.night.chromeFill.color, in: .capsule)
                .padding(.leading, 6)
                .disabled(media.deleter.isCommitting)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func segment(_ text: Text, selected: Bool, fill: StageColor, ink: StageColor, identifier: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            text
                .stageScaledText(StageType.title(size: 14), color: selected ? ink : Stage.night.inkSoft, maximumScale: 1.4)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Capsule().fill(selected ? fill.color : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(StagePressStyle(pressedScale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func footer(_ photo: Photo, index: Int, size: Int64?) -> String {
        let position = "\((index + 1).formatted()) / \(photos.count.formatted())"
        guard let size else { return position }
        return position + " · " + StageFormat.bytes(size, decimal: true)
    }

    private func tags(_ photo: Photo, larger: Bool) -> String {
        var parts: [String] = []
        if photo.id == bestID {
            parts.append(bestIsSharpest ? wheelString("最清晰") : wheelString("建议保留"))
        }
        if larger { parts.append(wheelString("文件更大")) }
        return parts.joined(separator: " · ")
    }

    private static func usesSideBySide(layout: StageLayout) -> Bool {
        layout.width > layout.height
    }
}

private struct ComparisonImage: UIViewRepresentable {
    let photo: Photo
    let media: MediaServices
    let zoom: ComparisonZoom
    let leading: Bool
    let label: String
    let reduceMotion: Bool

    func makeUIView(context: Context) -> ComparisonImageView {
        ComparisonImageView(photo: photo, media: media, zoom: zoom, leading: leading)
    }

    func updateUIView(_ view: ComparisonImageView, context: Context) {
        view.accessibilityLabel = label
        zoom.reduceMotion = reduceMotion
    }

    static func dismantleUIView(_ view: ComparisonImageView, coordinator: ()) { view.cancelLoad() }
}

/// Both panes use the same scale and normalized translation. Only image layer poses change on
/// gestures and animation frames. The fit frames and local bitmaps are prepared on layout/load.
@MainActor
private final class ComparisonZoom {
    private weak var first: ComparisonImageView?
    private weak var second: ComparisonImageView?
    private var pose = DetailZoom()
    private let viewport = DetailZoom.comparisonViewport
    private var frame: CGRect {
        DetailZoom.comparisonFrame(first: first?.fittedFraction ?? .zero, second: second?.fittedFraction ?? .zero)
    }
    private var flight: (from: DetailZoom, to: DetailZoom, curve: SpringCurve, elapsed: Double)?
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame.delta) ?? false }
    var reduceMotion = false

    func attach(_ view: ComparisonImageView, leading: Bool) {
        if leading { first = view } else { second = view }
    }

    func catchMotion() {
        flight = nil
        driver.stop()
    }

    func refresh() {
        first?.apply(pose)
        second?.apply(pose)
    }

    func magnify(_ factor: CGFloat, from: CGPoint, to: CGPoint) {
        pose = pose.magnified(to: pose.scale * factor, from: from, to: to, frame: frame)
        refresh()
    }

    func pan(_ translation: CGPoint) {
        pose = pose.panned(by: translation, frame: frame, viewport: viewport)
        refresh()
    }

    var isZoomed: Bool { pose.scale > 1 }

    func doubleTap(at point: CGPoint) {
        settle(to: pose.doubleTapped(at: point, frame: frame, viewport: viewport))
    }

    func zoom(to scale: CGFloat) {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let target = pose.magnified(to: scale, from: center, to: center, frame: frame)
        settle(to: target.bounded(frame: frame, viewport: viewport))
    }

    func releasePinch(at focus: CGPoint) {
        settle(to: pose.settled(at: focus, frame: frame, viewport: viewport))
    }

    func releasePan(_ velocity: CGPoint) {
        let bounded = pose.bounded(frame: frame, viewport: viewport)
        if reduceMotion || bounded != pose {
            settle(to: bounded)
            return
        }
        var target = pose
        target.offset.x += velocity.x * 0.10
        target.offset.y += velocity.y * 0.10
        settle(to: target.bounded(frame: frame, viewport: viewport))
    }

    func resetZoomForBack() -> Bool {
        guard pose != DetailZoom() || flight != nil else { return false }
        if flight?.to != DetailZoom() { settle(to: DetailZoom()) }
        return true
    }

    private func settle(to target: DetailZoom) {
        catchMotion()
        guard target != pose else { return }
        if reduceMotion {
            pose = target
            refresh()
        } else {
            flight = (pose, target, SpringCurve(start: 0, velocity: 0, target: 1,
                                                 stiffness: Motion.settleStiffness, dampingRatio: Motion.settleDamping), 0)
            driver.start()
        }
    }

    private func step(_ delta: Double) -> Bool {
        guard var flight else { return false }
        flight.elapsed += delta
        let finished = flight.curve.isFinished(at: flight.elapsed)
        let progress = CGFloat(flight.curve.value(at: flight.elapsed))
        pose = finished ? flight.to : DetailZoom(scale: interpolate(flight.from.scale, flight.to.scale, progress),
                                                  offset: interpolate(flight.from.offset, flight.to.offset, progress))
        self.flight = finished ? nil : flight
        refresh()
        return !finished
    }
}

@MainActor
private final class ComparisonImageView: UIView {
    let photo: Photo
    let media: MediaServices
    let zoom: ComparisonZoom
    private let bitmap = CALayer()
    private let unavailable = UILabel()
    private var load: Task<Void, Never>?
    private var requested = false
    private var lastPinch = CGPoint.zero
    private var pinching = false
    private var lastPanTranslation = CGPoint.zero
    private var lastWheelTranslation = CGPoint.zero
    private var scrollFilter = ScrollSequenceFilter()
    private var lastAccessibleZoomPercent = 100
    private var currentScale: CGFloat = 1
    private var fit = CGRect.zero

    var fittedFraction: CGSize {
        guard !bounds.isEmpty else { return .zero }
        return CGSize(width: fit.width / bounds.width, height: fit.height / bounds.height)
    }

    init(photo: Photo, media: MediaServices, zoom: ComparisonZoom, leading: Bool) {
        self.photo = photo
        self.media = media
        self.zoom = zoom
        super.init(frame: .zero)
        zoom.attach(self, leading: leading)
        accessibilityIdentifier = leading ? "compare.first" : "compare.second"
        clipsToBounds = true
        backgroundColor = .clear
        layer.cornerRadius = 8
        bitmap.contentsGravity = .resizeAspect
        bitmap.cornerRadius = 8
        bitmap.masksToBounds = true
        layer.addSublayer(bitmap)
        unavailable.text = wheelString("本机没有可显示的图像")
        unavailable.textAlignment = .center
        unavailable.numberOfLines = 0
        unavailable.font = UIFont.preferredFont(forTextStyle: .footnote)
        unavailable.adjustsFontForContentSizeCategory = true
        unavailable.textColor = .white
        unavailable.isHidden = true
        addSubview(unavailable)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        // Trackpad two-finger swipes and mouse wheel notches pan both zoomed photos.
        pan.allowedScrollTypesMask = .continuous
        let wheel = UIPanGestureRecognizer.scrollOnly(.discrete, target: self, action: #selector(wheeled(_:)))
        addGestureRecognizer(wheel)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(pinch)
        addGestureRecognizer(pan)
        addGestureRecognizer(tap)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityValue = String(format: "%.2fx", 1.0)
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: wheelString("放大两张照片")) { [weak self] _ in self?.accessibleZoom(2.5) ?? false },
            UIAccessibilityCustomAction(name: wheelString("还原两张照片大小")) { [weak self] _ in self?.accessibleZoom(1) ?? false }
        ]
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        fit = DetailLayout.mediaFrame(in: bounds.size, aspectRatio: photo.aspectRatio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bitmap.bounds = CGRect(origin: .zero, size: fit.size)
        CATransaction.commit()
        unavailable.frame = bounds.insetBy(dx: 8, dy: 4)
        zoom.refresh()
        requestImage()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelLoad() } else { requestImage() }
    }

    private func requestImage() {
        guard window != nil, !requested, !fit.isEmpty else { return }
        requested = true
        load = Task { [weak self, media, photo] in
            let result = try? await media.fullImages.screenImage(photo.id, pixelSize: CGSize(width: 3072, height: 3072))
            guard !Task.isCancelled else { return }
            let image: CGImage?
            if let result {
                image = result.image
            } else {
                image = await media.thumbnails.image(photo.id, pixelSize: CGSize(width: 1024, height: 1024), mode: .fit)
            }
            guard let self, !Task.isCancelled else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.bitmap.contents = image
            CATransaction.commit()
            self.unavailable.isHidden = image != nil
            self.updateAccessibilityValue(force: true)
            self.load = nil
        }
    }

    func cancelLoad() {
        if load != nil { requested = false }
        load?.cancel()
        load = nil
        zoom.catchMotion()
    }

    func apply(_ pose: DetailZoom) {
        currentScale = pose.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bitmap.position = CGPoint(x: fit.midX + pose.offset.x * bounds.width, y: fit.midY + pose.offset.y * bounds.height)
        bitmap.setAffineTransform(CGAffineTransform(scaleX: pose.scale, y: pose.scale))
        CATransaction.commit()
        updateAccessibilityValue(force: false)
    }

    private func updateAccessibilityValue(force: Bool) {
        if !unavailable.isHidden {
            accessibilityValue = unavailable.text
            return
        }
        let zoomPercent = Int((currentScale * 100).rounded())
        if force || zoomPercent != lastAccessibleZoomPercent {
            lastAccessibleZoomPercent = zoomPercent
            accessibilityValue = String(format: "%.2fx", Double(currentScale))
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !(gestureRecognizer is UIPanGestureRecognizer) || zoom.isZoomed
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            zoom.catchMotion()
            pinching = true
            lastPinch = fraction(pinch.location(in: self))
            pinch.scale = 1
        case .changed:
            // A trackpad pinch carries no touches; a finger pinch that lost a finger is ignored.
            guard pinching, pinch.numberOfTouches != 1 else { return }
            let point = fraction(pinch.location(in: self))
            zoom.magnify(pinch.scale, from: lastPinch, to: point)
            pinch.scale = 1
            lastPinch = point
        case .ended, .cancelled, .failed:
            guard pinching else { return }
            pinching = false
            zoom.releasePinch(at: lastPinch)
        default: break
        }
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard pan.admit(&scrollFilter, axis: nil) else { return }
        switch pan.state {
        case .began, .changed, .ended:
            if pan.state == .began {
                zoom.catchMotion()
                lastPanTranslation = .zero
            }
            let translation = pan.translation(in: self)
            let delta = CGPoint(x: translation.x - lastPanTranslation.x, y: translation.y - lastPanTranslation.y)
            zoom.pan(fraction(delta))
            lastPanTranslation = translation
            if pan.state == .ended { zoom.releasePan(fraction(pan.velocity(in: self))) }
        case .cancelled, .failed: zoom.releasePan(.zero)
        default: break
        }
    }

    @objc private func wheeled(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed:
            let translation = pan.translation(in: self)
            let delta = CGPoint(x: translation.x - lastWheelTranslation.x, y: translation.y - lastWheelTranslation.y)
            lastWheelTranslation = translation
            if pan.state == .began { zoom.catchMotion() }
            zoom.pan(fraction(delta))
        default:
            lastWheelTranslation = .zero
            zoom.releasePan(.zero)
        }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        zoom.doubleTap(at: fraction(tap.location(in: self)))
    }

    private func accessibleZoom(_ scale: CGFloat) -> Bool {
        zoom.zoom(to: scale)
        return true
    }

    private func fraction(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / max(1, bounds.width), y: point.y / max(1, bounds.height))
    }
}
#endif
