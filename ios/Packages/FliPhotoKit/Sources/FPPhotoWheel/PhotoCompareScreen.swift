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
    let onBack: () -> Void
    let onKeep: (Photo) -> Void

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom = ComparisonZoom()

    public init(first: Photo, second: Photo, group: SimilarGroup, media: MediaServices,
                onBack: @escaping () -> Void, onKeep: @escaping (Photo) -> Void) {
        self.first = first
        self.second = second
        self.group = group
        self.media = media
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
                        StageIconButton(systemImage: "chevron.backward", label: Text("返回", bundle: .module), action: onBack)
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
                    if let pending = [first.id, second.id].first(where: media.deleteQueue.contains) {
                        HStack {
                            Text("另一张加入待删，可撤销", bundle: .module)
                                .font(.footnote)
                                .foregroundStyle(Stage.night.ink)
                            StagePill(Text("撤销", bundle: .module), systemImage: "arrow.uturn.backward") {
                                media.deleteQueue.unmark(pending)
                            }
                            .accessibilityIdentifier("compare.undo")
                            .disabled(media.deleter.isCommitting)
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .frame(width: layout.width, height: layout.height, alignment: .top)
            }
        }
        .background(Stage.night.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.night)
        .accessibilityAction(.escape, onBack)
        .task(id: [first.id, second.id]) { _ = await media.sizes.resolveKnown([first.id, second.id]) }
    }

    private func pane(_ photo: Photo, other: Photo, leading: Bool) -> some View {
        let size = media.sizes.size(of: photo.id)
        let isPending = media.deleteQueue.contains(photo.id)
        let otherIsPending = media.deleteQueue.contains(other.id)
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
                if otherIsPending {
                    media.deleteQueue.unmark(other.id)
                } else {
                    media.deleteQueue.unmark(photo.id)
                    onKeep(photo)
                }
            }
                .accessibilityIdentifier(leading ? "compare.keep.first" : "compare.keep.second")
                .accessibilityLabel(Text("留这张，\(label)", bundle: .module))
                .accessibilityHint(otherIsPending
                    ? Text("撤销", bundle: .module)
                    : Text("另一张加入待删，可撤销", bundle: .module))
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

    func magnify(_ factor: CGFloat, from: CGPoint, to: CGPoint, in view: ComparisonImageView) {
        let current = view.displayedZoom(pose)
        let next = current.magnified(to: current.scale * factor, from: from, to: to, frame: view.fit)
        pose = normalized(next, in: view)
        refresh()
    }

    func pan(_ translation: CGPoint, in view: ComparisonImageView) {
        var next = view.displayedZoom(pose)
        next.offset.x += translation.x
        next.offset.y += translation.y
        pose = normalized(next, in: view)
        refresh()
    }

    var isZoomed: Bool { pose.scale > 1.01 }

    func zoom(to scale: CGFloat, at point: CGPoint, in view: ComparisonImageView) {
        let target = view.displayedZoom(pose).magnified(to: scale, from: point, to: point, frame: view.fit)
        settle(to: normalized(target, in: view))
    }

    func release(_ velocity: CGPoint, in view: ComparisonImageView) {
        guard !reduceMotion else { return }
        var target = view.displayedZoom(pose)
        target.offset.x += velocity.x * 0.10
        target.offset.y += velocity.y * 0.10
        settle(to: normalized(target, in: view))
    }

    private func normalized(_ zoom: DetailZoom, in view: ComparisonImageView) -> DetailZoom {
        guard view.fit.width > 0, view.fit.height > 0 else { return .init() }
        let pixels = zoom.bounded(frame: view.fit, viewport: view.bounds.size)
        return DetailZoom(scale: pixels.scale, offset: CGPoint(x: pixels.offset.x / view.fit.width,
                                                               y: pixels.offset.y / view.fit.height))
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
    private var lastAccessibleZoomPercent = 100
    private var currentScale: CGFloat = 1
    private(set) var fit = CGRect.zero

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
        let width = min(bounds.width, bounds.height * photo.aspectRatio)
        let height = width / photo.aspectRatio
        fit = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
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

    func displayedZoom(_ normalized: DetailZoom) -> DetailZoom {
        DetailZoom(scale: normalized.scale, offset: CGPoint(x: normalized.offset.x * fit.width,
                                                             y: normalized.offset.y * fit.height))
            .bounded(frame: fit, viewport: bounds.size)
    }

    func apply(_ pose: DetailZoom) {
        let visible = displayedZoom(pose)
        currentScale = visible.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bitmap.position = CGPoint(x: fit.midX + visible.offset.x, y: fit.midY + visible.offset.y)
        bitmap.setAffineTransform(CGAffineTransform(scaleX: visible.scale, y: visible.scale))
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
        let point = pinch.location(in: self)
        if pinch.state == .began {
            zoom.catchMotion()
            lastPinch = point
        } else if pinch.state == .changed || pinch.state == .ended {
            zoom.magnify(pinch.scale, from: lastPinch, to: point, in: self)
            pinch.scale = 1
            lastPinch = point
        }
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed, .ended:
            if pan.state == .began { zoom.catchMotion() }
            zoom.pan(pan.translation(in: self), in: self)
            pan.setTranslation(.zero, in: self)
            if pan.state == .ended { zoom.release(pan.velocity(in: self), in: self) }
        default: break
        }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        zoom.zoom(to: zoom.isZoomed ? 1 : DetailZoom.doubleTapScale, at: tap.location(in: self), in: self)
    }

    private func accessibleZoom(_ scale: CGFloat) -> Bool {
        zoom.zoom(to: scale, at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }
}
#endif
