#if canImport(UIKit)
import AVFoundation
import FPCore
import FPMedia
import FPPhysics
import FPStage
import UIKit

/// UIKit media surface shared by the wheel flight and the standalone detail.
@MainActor
public final class ZoomableMediaView: UIView, UIGestureRecognizerDelegate {
    public let photo: Photo
    public var dismissEnabled = true
    public var showsVideoControls = true {
        didSet { updateVideoControls() }
    }
    /// The displayed frame in window coordinates at release.
    public var onDismiss: ((CGRect) -> Void)?
    public var onSwipe: ((Bool) -> Void)?
    public var onDismissProgress: ((Double) -> Void)?
    public var onOriginalProgress: ((Double?) -> Void)?
    public private(set) var zoomScale: CGFloat = 1
    public var isZoomed: Bool { zoomScale > 1 }
    public var mediaFrame: CGRect { DetailLayout.mediaFrame(in: bounds.size, aspectRatio: photo.aspectRatio) }

    private let media: MediaServices
    private let surface = CALayer()
    private let poster = CALayer()
    private let video = AVPlayerLayer()
    private let playButton = UIButton(type: .system)
    private let scrubber = UISlider()
    private let remaining = UILabel()
    private lazy var controls = UIStackView(arrangedSubviews: [playButton, scrubber, remaining])
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var timeObserver: Any?
    private var localVideoAttempted = false
    private var cloudVideoAttempted = false
    private var cloudVideoLoading = false
    private var cloudVideoReady = false
    private var videoGeneration = 0
    private var videoToken: MediaRequestToken?
    private var playbackEnabled = true
    private var backgrounded = false
    private var wantsPlayback = true
    var allowsCloudVideo: () -> Bool = { false }

    private var screenTask: Task<Void, Never>?
    private var originalTask: Task<Void, Never>?
    private var originalGeneration = 0
    private var usesOriginal = false
    private var requestedPixels: CGSize = .zero
    private var zoom = DetailZoom()
    private var drag = CGPoint.zero
    private var panOrigin = CGPoint.zero
    private var pinchLocation = CGPoint.zero
    private var pinching = false
    private var panMode: PanMode = .swipe
    private var caughtMotion = false
    private var scrubbing = false
    private var lastRemainingSecond: Int?
    private var animation: Animation?
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame.delta) ?? false }

    private enum PanMode { case zoom, dismiss, swipe }

    private enum Animation {
        case settle(Sample, Sample, SpringCurve, Double)
        case momentum(LandingCurve, LandingCurve, Double)
        case exit(CGPoint, LandingCurve, Double, () -> Void)
    }

    private struct Sample {
        var zoom: DetailZoom
        var drag: CGPoint
    }

    public init(photo: Photo, media: MediaServices) {
        self.photo = photo
        self.media = media
        super.init(frame: .zero)
        clipsToBounds = true
        surface.masksToBounds = true
        surface.backgroundColor = Stage.night.chromeFill.cgColor
        poster.contentsGravity = .resizeAspect
        video.videoGravity = .resizeAspect
        surface.addSublayer(poster)
        layer.addSublayer(surface)
        if photo.isVideo { configureVideoControls() }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        for gesture in [pan, pinch, doubleTap] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
        isAccessibilityElement = false
        let mediaElement = UIAccessibilityElement(accessibilityContainer: self)
        mediaElement.accessibilityIdentifier = "detail.media"
        mediaElement.accessibilityLabel = photo.isVideo ? wheelString("视频") : wheelString("照片")
        mediaElement.accessibilityValue = Self.zoomAccessibilityValue(for: 1)
        mediaElement.accessibilityTraits = .image
        mediaElement.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: wheelString("切换缩放")) { [weak self] _ in
                self?.toggleZoom(at: self?.displayedFrame.center ?? .zero)
                return true
            },
        ]
        accessibilityElements = photo.isVideo ? [mediaElement, controls] : [mediaElement]
        self.mediaElement = mediaElement
        NotificationCenter.default.addObserver(self, selector: #selector(didEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private var mediaElement: UIAccessibilityElement?
    private var lastAccessibleZoomPercent = 100

    private static func zoomAccessibilityValue(for scale: CGFloat) -> String {
        String(format: "%.2fx", Double(scale))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopMotion()
            screenTask?.cancel()
            screenTask = nil
            requestedPixels = .zero
            cancelOriginal()
            releaseVideo()
        } else {
            setNeedsLayout()
            prepareVideo()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let frame = mediaFrame
        guard frame.width > 0, frame.height > 0 else { return }
        zoom = zoom.bounded(frame: frame, viewport: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.bounds = CGRect(origin: .zero, size: frame.size)
        surface.cornerRadius = min(bounds.width, bounds.height) * DetailLayout.cornerRadius
        poster.frame = surface.bounds
        if video.superlayer === surface { video.frame = surface.bounds }
        CATransaction.commit()
        applyPose()
        mediaElement?.accessibilityFrameInContainerSpace = frame
        if photo.isVideo {
            let width = min(bounds.width * 0.88, max(frame.width, stageMinimumHitTarget * 4))
            controls.frame = CGRect(x: frame.midX - width / 2, y: frame.maxY - stageMinimumHitTarget,
                                    width: width, height: stageMinimumHitTarget)
        }
        if window != nil { loadScreenImage() }
    }

    var displayedFrame: CGRect { surface.frame }

    private(set) var displayedImage: CGImage?

    func usePoster(_ image: CGImage?) {
        if displayedImage == nil { display(image) }
    }

    private func display(_ image: CGImage?) {
        displayedImage = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        poster.contents = image
        CATransaction.commit()
    }

    func setPlaybackEnabled(_ enabled: Bool) {
        playbackEnabled = enabled
        updatePlayback()
    }

    func transferVideo(to destination: CALayer) {
        guard video.superlayer === surface else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.removeFromSuperlayer()
        video.frame = destination.bounds
        destination.addSublayer(video)
        CATransaction.commit()
    }

    func restoreVideo() {
        guard player != nil, video.superlayer !== surface else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.removeFromSuperlayer()
        video.frame = surface.bounds
        surface.addSublayer(video)
        CATransaction.commit()
    }

    public func reset(animated: Bool) {
        if animated { settle(to: DetailZoom()) }
        else {
            stopMotion()
            zoom = DetailZoom()
            drag = .zero
            applyPose()
            updateOriginalRequest()
        }
    }

    public func flingOut(completion: @escaping () -> Void = {}) {
        stopMotion()
        cancelOriginal()
        setPlaybackEnabled(false)
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: Motion.transitionMin, animations: { self.alpha = 0 }) { _ in completion() }
        } else {
            let distance = max(0, bounds.height - displayedFrame.minY)
            let curve = LandingCurve(start: drag.y, distance: distance, velocity: 3 * distance / Motion.transitionMin)
            animation = .exit(drag, curve, 0, completion)
            driver.start()
        }
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if animation != nil {
            caughtMotion = true
            stopMotion()
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        releaseCatch()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        releaseCatch()
    }

    private func releaseCatch() {
        guard caughtMotion else { return }
        caughtMotion = false
        settle(to: zoom.bounded(frame: mediaFrame, viewport: bounds.size))
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let target = touch.view else { return true }
        return !photo.isVideo || !target.isDescendant(of: controls)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
            || (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: self)
        return !pinching && (isZoomed || abs(v.y) > abs(v.x))
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            caughtMotion = false
            stopMotion()
            pinching = true
            drag = .zero
            pinchLocation = pinch.location(in: self)
            pinch.scale = 1
        case .changed:
            let next = pinch.location(in: self)
            zoom = zoom.magnified(to: zoom.scale * pinch.scale, from: pinchLocation, to: next, frame: mediaFrame)
                .bounded(frame: mediaFrame, viewport: bounds.size)
            pinch.scale = 1
            pinchLocation = next
            applyPose()
            updateOriginalRequest()
        case .ended, .cancelled, .failed:
            pinching = false
            settle(to: zoom.bounded(frame: mediaFrame, viewport: bounds.size))
        default: break
        }
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard !pinching else { return }
        let point = pan.translation(in: self)
        switch pan.state {
        case .began:
            caughtMotion = false
            stopMotion()
            let velocity = pan.velocity(in: self)
            if isZoomed {
                panMode = .zoom
                panOrigin = zoom.offset
            } else {
                panMode = dismissEnabled && (velocity.y > 0 || drag.y > 0) ? .dismiss : .swipe
                panOrigin = drag
            }
        case .changed:
            switch panMode {
            case .zoom:
                zoom.offset = CGPoint(x: panOrigin.x + point.x, y: panOrigin.y + point.y)
                zoom = zoom.bounded(frame: mediaFrame, viewport: bounds.size)
            case .dismiss:
                drag = CGPoint(x: panOrigin.x + point.x, y: max(0, panOrigin.y + point.y))
            case .swipe: break
            }
            applyPose()
        case .ended:
            let velocity = pan.velocity(in: self)
            switch panMode {
            case .zoom:
                fling(velocity)
            case .dismiss:
                if DetailZoom.shouldDismiss(drag: drag.y, velocity: velocity.y, height: bounds.height), let onDismiss {
                    onDismiss(convert(displayedFrame, to: window))
                } else { settle(to: DetailZoom()) }
            case .swipe:
                if abs(point.y) > bounds.height * 0.06 || abs(velocity.y) > 900 {
                    onSwipe?(point.y == 0 ? velocity.y < 0 : point.y < 0)
                }
            }
        case .cancelled, .failed:
            settle(to: zoom.bounded(frame: mediaFrame, viewport: bounds.size))
        default: break
        }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) { toggleZoom(at: tap.location(in: self)) }

    private func toggleZoom(at point: CGPoint) {
        let target = zoom.scale > 1.05 ? 1 : DetailZoom.doubleTapScale
        let result = zoom.magnified(to: target, from: point, to: point, frame: mediaFrame)
            .bounded(frame: mediaFrame, viewport: bounds.size)
        settle(to: result)
    }

    private func spring() -> SpringCurve {
        SpringCurve(start: 0, velocity: 0, target: 1,
                    stiffness: Motion.settleStiffness, dampingRatio: Motion.settleDamping)
    }

    private func settle(to target: DetailZoom) {
        stopMotion()
        if target.scale == 1 { cancelOriginal() }
        guard target != zoom || drag != .zero else { return }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: Motion.transitionMin, options: .transitionCrossDissolve) {
                self.zoom = target
                self.drag = .zero
                self.applyPose()
            }
            updateOriginalRequest()
        } else {
            animation = .settle(Sample(zoom: zoom, drag: drag), Sample(zoom: target, drag: .zero), spring(), 0)
            driver.start()
        }
    }

    private func fling(_ velocity: CGPoint) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let decay = FlingDecay.default
        var target = zoom
        target.offset.x += decay.distance(velocity: velocity.x)
        target.offset.y += decay.distance(velocity: velocity.y)
        target = target.bounded(frame: mediaFrame, viewport: bounds.size)
        guard target != zoom else { return }
        animation = .momentum(
                              LandingCurve(start: zoom.offset.x, distance: target.offset.x - zoom.offset.x, velocity: velocity.x),
                              LandingCurve(start: zoom.offset.y, distance: target.offset.y - zoom.offset.y, velocity: velocity.y), 0)
        driver.start()
    }

    private func step(_ delta: Double) -> Bool {
        guard let current = animation else { return false }
        var crossedZoomThreshold = false
        switch current {
        case let .settle(start, end, curve, elapsed):
            let time = elapsed + delta
            let finished = curve.isFinished(at: time)
            let t = finished ? 1 : curve.value(at: time)
            let wasZoomed = isZoomed
            zoom.scale = interpolate(start.zoom.scale, end.zoom.scale, t)
            crossedZoomThreshold = !wasZoomed && isZoomed && end.zoom.scale > 1
            zoom.offset = interpolate(start.zoom.offset, end.zoom.offset, t)
            drag = interpolate(start.drag, end.drag, t)
            animation = finished ? nil : .settle(start, end, curve, time)
        case let .momentum(x, y, elapsed):
            let time = elapsed + delta
            zoom.offset = CGPoint(x: x.value(at: time), y: y.value(at: time))
            animation = x.isFinished(at: time) && y.isFinished(at: time) ? nil : .momentum(x, y, time)
        case let .exit(start, curve, elapsed, completion):
            let time = elapsed + delta
            drag = CGPoint(x: start.x, y: curve.value(at: time))
            if curve.isFinished(at: time) {
                animation = nil
                applyPose()
                completion()
                return false
            }
            animation = .exit(start, curve, time, completion)
        }
        applyPose()
        if crossedZoomThreshold || animation == nil {
            Task { [weak self] in self?.updateOriginalRequest() }
        }
        return animation != nil
    }

    private func stopMotion() {
        animation = nil
        driver.stop()
    }

    private func applyPose() {
        let frame = mediaFrame
        let progress = DetailZoom.dismissProgress(drag: drag.y, height: bounds.height)
        let reduced = UIAccessibility.isReduceMotionEnabled
        let scaling = zoom.scale * (reduced ? 1 : 1 - 0.4 * progress)
        let translation = reduced ? CGPoint.zero : drag
        zoomScale = zoom.scale
        let zoomPercent = Int((zoom.scale * 100).rounded())
        if zoomPercent != lastAccessibleZoomPercent {
            lastAccessibleZoomPercent = zoomPercent
            mediaElement?.accessibilityValue = Self.zoomAccessibilityValue(for: zoom.scale)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.position = CGPoint(x: frame.midX + zoom.offset.x + translation.x, y: frame.midY + zoom.offset.y + translation.y)
        surface.setAffineTransform(CGAffineTransform(scaleX: scaling, y: scaling))
        surface.opacity = Float(reduced ? 1 - progress : 1)
        controls.alpha = isZoomed ? 0 : 1 - progress
        CATransaction.commit()
        onDismissProgress?(progress)
    }

    private func loadScreenImage() {
        let scale = traitCollection.displayScale
        let size = CGSize(width: mediaFrame.width * scale, height: mediaFrame.height * scale)
        guard requestedPixels != size else { return }
        requestedPixels = size
        screenTask?.cancel()
        screenTask = Task { [weak self, media, id = photo.id] in
            if self?.displayedImage == nil,
               let image = await media.thumbnails.image(id, pixelSize: size, mode: .fit),
               !Task.isCancelled, self?.usesOriginal == false {
                self?.display(image)
            }
            if let result = try? await media.fullImages.screenImage(id, pixelSize: size),
               !Task.isCancelled, self?.usesOriginal == false {
                self?.display(result.image)
            }
        }
    }

    func cloudSettingChanged(_ enabled: Bool) {
        cancelOriginal()
        if !enabled, cloudVideoReady {
            releaseVideo()
            prepareVideo()
        }
        if isZoomed { updateOriginalRequest() }
    }

    private func updateOriginalRequest() {
        guard window != nil, !backgrounded else { return }
        guard isZoomed else {
            cancelOriginal()
            if cloudVideoReady {
                releaseVideo()
                prepareVideo()
            }
            return
        }
        if photo.isVideo {
            if player == nil, allowsCloudVideo() { prepareVideo(allowNetwork: true) }
            return
        }
        guard originalTask == nil, !usesOriginal else { return }
        originalGeneration += 1
        let generation = originalGeneration
        originalTask = Task { [weak self, media, id = photo.id] in
            guard !Task.isCancelled, self?.originalGeneration == generation else { return }
            self?.onOriginalProgress?(0)
            let result = try? await media.fullImages.original(id) { [weak self] progress in
                guard let self, self.originalGeneration == generation else { return }
                self.onOriginalProgress?(progress)
            }
            guard let self, !Task.isCancelled, self.originalGeneration == generation else { return }
            if let result {
                self.display(result.image)
                self.usesOriginal = result.isFullQuality
            }
            self.onOriginalProgress?(nil)
            // Leave the completed task installed until the user returns to 1×.
        }
    }

    func cancelOriginal() {
        if cloudVideoLoading {
            videoGeneration += 1
            cloudVideoLoading = false
            cloudVideoAttempted = false
            videoToken?.cancel()
            videoToken = nil
            onOriginalProgress?(nil)
        }
        guard originalTask != nil else { return }
        originalGeneration += 1
        originalTask?.cancel()
        originalTask = nil
        onOriginalProgress?(nil)
    }

    private func configureVideoControls() {
        controls.axis = .horizontal
        controls.alignment = .center
        controls.spacing = 4
        controls.isLayoutMarginsRelativeArrangement = true
        controls.layoutMargins = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 8)
        controls.backgroundColor = UIColor.black.withAlphaComponent(0.60)
        controls.layer.cornerRadius = stageMinimumHitTarget / 2
        playButton.widthAnchor.constraint(equalToConstant: stageMinimumHitTarget).isActive = true
        playButton.heightAnchor.constraint(equalToConstant: stageMinimumHitTarget).isActive = true
        playButton.addTarget(self, action: #selector(togglePlayback), for: .touchUpInside)
        playButton.tintColor = .white
        remaining.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        remaining.textColor = .white
        remaining.setContentHuggingPriority(.required, for: .horizontal)
        remaining.setContentCompressionResistancePriority(.required, for: .horizontal)
        scrubber.tintColor = .white
        scrubber.accessibilityLabel = wheelString("播放进度")
        scrubber.addTarget(self, action: #selector(beginScrub), for: .touchDown)
        scrubber.addTarget(self, action: #selector(scrub), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(endScrub), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(controls)
        updateVideoControls()
    }

    func prepareVideo(allowNetwork: Bool = false) {
        guard photo.isVideo, player == nil, !backgrounded else { return }
        if allowNetwork {
            guard !cloudVideoAttempted else { return }
            cloudVideoAttempted = true
            cloudVideoLoading = true
            videoToken?.cancel()
        } else {
            guard !localVideoAttempted, !cloudVideoLoading else { return }
            localVideoAttempted = true
        }
        videoGeneration += 1
        let generation = videoGeneration
        let progress: (@Sendable (Double) -> Void)?
        if allowNetwork {
            progress = { [weak self] value in
                Task { @MainActor in
                    guard let self, self.videoGeneration == generation, self.cloudVideoLoading else { return }
                    self.onOriginalProgress?(value)
                }
            }
        } else {
            progress = nil
        }
        videoToken = media.source.requestPlayerItem(for: photo.id, allowNetwork: allowNetwork, progress: progress) { [weak self] item, _ in
            guard let self, self.videoGeneration == generation else { return }
            if allowNetwork {
                self.cloudVideoLoading = false
                self.onOriginalProgress?(nil)
            }
            guard let item else { return }
            self.cloudVideoReady = allowNetwork
            self.installVideo(item)
        }
    }

    private func installVideo(_ item: AVPlayerItem) {
        let player = AVQueuePlayer()
        self.player = player
        looper = AVPlayerLooper(player: player, templateItem: item)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.player = player
        video.frame = surface.bounds
        surface.addSublayer(video)
        CATransaction.commit()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 8), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.updateProgress(time.seconds) }
        }
        updatePlayback()
        updateProgress(0)
    }

    private func releaseVideo() {
        videoToken?.cancel()
        videoToken = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        video.player = nil
        video.removeFromSuperlayer()
        player = nil
        videoGeneration += 1
        localVideoAttempted = false
        cloudVideoAttempted = false
        cloudVideoLoading = false
        cloudVideoReady = false
        updateVideoControls()
    }

    private func updatePlayback() {
        if wantsPlayback, playbackEnabled, !backgrounded, !scrubbing, window != nil { player?.play() }
        else { player?.pause() }
        updateVideoControls()
    }

    private func updateVideoControls() {
        guard photo.isVideo else { return }
        controls.isHidden = !showsVideoControls || player == nil
        playButton.setImage(UIImage(systemName: wantsPlayback ? "pause.fill" : "play.fill"), for: .normal)
        playButton.accessibilityLabel = wantsPlayback ? wheelString("暂停") : wheelString("播放")
    }

    private func updateProgress(_ seconds: Double) {
        guard seconds.isFinite, !scrubbing else { return }
        let itemDuration = player?.currentItem?.duration.seconds ?? 0
        let duration = itemDuration.isFinite && itemDuration > 0 ? itemDuration : photo.duration
        guard duration.isFinite, duration > 0 else { return }
        scrubber.value = Float(min(max(seconds / duration, 0), 1))
        let left = Int(max(0, ceil(duration - seconds)))
        if lastRemainingSecond != left {
            lastRemainingSecond = left
            remaining.text = StageFormat.duration(TimeInterval(left))
        }
    }

    @objc private func togglePlayback() {
        wantsPlayback.toggle()
        updatePlayback()
    }

    @objc private func beginScrub() { scrubbing = true; updatePlayback() }

    @objc private func scrub() {
        let duration = player?.currentItem?.duration.seconds ?? photo.duration
        guard duration.isFinite, duration > 0 else { return }
        player?.seek(to: CMTime(seconds: Double(scrubber.value) * duration, preferredTimescale: 600))
    }

    @objc private func endScrub() { scrubbing = false; updatePlayback() }

    @objc private func didEnterBackground() {
        backgrounded = true
        cancelOriginal()
        if photo.isVideo { releaseVideo() }
    }

    @objc private func willEnterForeground() {
        backgrounded = false
        if window != nil {
            prepareVideo()
            updateOriginalRequest()
        }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

func interpolate(_ a: CGFloat, _ b: CGFloat, _ fraction: CGFloat) -> CGFloat { a + (b - a) * fraction }

func interpolate(_ a: CGPoint, _ b: CGPoint, _ fraction: CGFloat) -> CGPoint {
    CGPoint(x: interpolate(a.x, b.x, fraction), y: interpolate(a.y, b.y, fraction))
}
#endif
