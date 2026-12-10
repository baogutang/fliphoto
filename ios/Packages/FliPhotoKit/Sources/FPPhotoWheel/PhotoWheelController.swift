#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPSensory
import FPStage
import FPWheel
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct WheelComparison: Hashable {
    let first: Photo
    let second: Photo
    let group: SimilarGroup
}

@MainActor
final class PhotoWheelController: UIViewController, OrbitalWheelDataSource, OrbitalWheelDelegate, UIGestureRecognizerDelegate {
    private let store: AtelierStore
    private let media: MediaServices
    private let sensory: Sensory
    private let controls: PhotoWheelControls
    private let wheel = OrbitalWheelView(configuration: .init(
        itemBox: PhotoWheelLogic.box, labelBox: .init(width: 0.29, height: 0.18),
        pointerColor: Stage.night.ink, rasterizesItems: false
    ))
    private let glow = CAGradientLayer()
    private let trash = CALayer()
    private let keep = CALayer()
    private let flying = CALayer()
    private let flyingImage = CALayer()
    private let flyingBadges = CALayer()
    private let tint = CALayer()
    private let interaction = UIButton(type: .custom)
    private let swipe = UIPanGestureRecognizer()
    private let reducedPan = UIPanGestureRecognizer()
    private let reducedTap = UITapGestureRecognizer()
    private let touchObserver = CardTouchObserver()
    private var swipeFilter = ScrollSequenceFilter()
    private var reducedFilter = ScrollSequenceFilter()
    private var caughtReturn = false
    private var reducedIndex = 0
    private var layout = StageLayout(size: .zero)
    private var orientation: StageOrientation = .portrait
    private var reduceMotion = false
    private var orientationTask: Task<Void, Never>?

    private struct Dataset: Equatable {
        var request: PhotoWheelRequest
        var revision: Int
        var pending: Set<String>
        var order: PhotoWheelOrder
        var sortSizes: [String: Int64]
        var sortGroups: [String: SimilarGroup]
    }

    private var dataset: Dataset?
    private var deferredDataset: Dataset?
    /// False on a viewing wheel: no swipe picks or keeps, no comparison; the detail deletes one
    /// photo through [onDeleteNow] instead of picking it.
    var decides = true
    /// Each 留着 / 待删 decided here (the cleanup progress), and each one taken back.
    var onDecided: (Photo) -> Void = { _ in }
    var onUndone: (Photo) -> Void = { _ in }
    var onDeleteNow: (Photo) -> Void = { _ in }
    private var source: [Photo] = []
    private var items: [Photo] = []
    private var indices: [String: Int] = [:]
    private var dates: [String: DateParts] = [:]
    private var automaticCovers: [String: String] = [:]
    private var covers: [String: String] = [:]
    private var groups: [String: SimilarGroup] = [:]
    private var hasHadItems = false
    private var orderedSource: [Photo] = []
    private var prefetchIndex: Int?
    private var prefetchIDs: Set<String> = []
    private var prefetchSize: CGSize = .zero
    private var prepared: [String: WheelCardArtwork] = [:]
    private var artworkPool: [WheelCardArtwork] = []
    private var accessCounter = 0
    private var refreshQueued = false
    private var sizeTasks: [String: Task<Void, Never>] = [:]
    private var sizeUnavailable: Set<String> = []
    private var frameCount = 0
    private var longestInterval: Double = 0
    private var previousFrame: CFTimeInterval?
    var diagnostics = PhotoWheelDiagnostics()

    private enum Phase { case idle, dragging, returning, deleting, restoring, opening, open, closing }
    private enum DetailExit { case back, keep }
    private var phase: Phase = .idle
    private var detail: PhotoDetailController?
    private var lifted: Photo?
    private var liftStart: CardPose?
    private var dragOffset: CGFloat = 0
    private var dragStart: CGFloat = 0
    private var deletionClick = false
    private var keepClick = false
    private var detailExit: DetailExit = .back
    private var currentPose: CardPose?
    private var flight: Flight?
    private var flightGeneration = 0
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame.delta) ?? false }

    private struct DateParts {
        var label: String
        var key: String
    }

    private struct CardPose {
        var center: CGPoint
        var size: CGSize
        var rotation: CGFloat
        var cornerRadius: CGFloat = 0
        var badges: CGFloat = 1
        var tint: CGFloat = 0
        var keepMark: CGFloat = 0
        var glow: CGFloat = 0
        var orbit: CGFloat = 1
        var alpha: CGFloat = 1

        init(_ pose: WheelItemPose) {
            center = pose.center
            size = CGSize(width: pose.size.width * pose.scale, height: pose.size.height * pose.scale)
            rotation = pose.rotation
        }

        func mixed(with end: Self, at t: CGFloat, stationary: Bool) -> Self {
            var sample = end
            if !stationary {
                sample.center = interpolate(center, end.center, t)
                sample.size = CGSize(width: interpolate(size.width, end.size.width, t),
                                     height: interpolate(size.height, end.size.height, t))
                let turn = atan2(sin(end.rotation - rotation), cos(end.rotation - rotation))
                sample.rotation = rotation + turn * t
            }
            let progress = min(max(t, 0), 1)
            sample.cornerRadius = interpolate(cornerRadius, end.cornerRadius, progress)
            sample.badges = interpolate(badges, end.badges, progress)
            sample.tint = interpolate(tint, end.tint, progress)
            sample.keepMark = interpolate(keepMark, end.keepMark, progress)
            sample.glow = interpolate(glow, end.glow, progress)
            sample.orbit = interpolate(orbit, end.orbit, progress)
            sample.alpha = interpolate(stationary ? 0 : alpha, end.alpha, progress)
            return sample
        }
    }

    private struct Flight {
        var start: CardPose
        var end: CardPose
        var curve: any MotionCurve
        var elapsed: Double = 0
        var updatesTarget = false
    }

    init(store: AtelierStore, media: MediaServices, sensory: Sensory, controls: PhotoWheelControls) {
        self.store = store
        self.media = media
        self.sensory = sensory
        self.controls = controls
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        wheel.dataSource = self
        wheel.delegate = self
        view.addSubview(wheel)
        view.layer.addSublayer(glow)
        view.layer.addSublayer(trash)
        view.layer.addSublayer(keep)
        view.layer.addSublayer(flying)
        view.addSubview(interaction)
        interaction.accessibilityLabel = wheelString("反向转场")
        interaction.addTarget(self, action: #selector(reverseDetail), for: .touchUpInside)
        interaction.isHidden = true

        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.colors = [UIColor.clear.cgColor, UIColor(red: 0.56, green: 0.10, blue: 0.08, alpha: 0.35).cgColor,
                       UIColor(red: 0.56, green: 0.10, blue: 0.08, alpha: 0.80).cgColor]
        glow.locations = [0, 0.55, 1]
        let symbols = UIImage.SymbolConfiguration(pointSize: 38, weight: .medium)
        trash.contents = UIImage(systemName: "trash", withConfiguration: symbols)?
            .withTintColor(.white, renderingMode: .alwaysOriginal).cgImage
        keep.contents = UIImage(systemName: "checkmark", withConfiguration: symbols)?
            .withTintColor(.white, renderingMode: .alwaysOriginal).cgImage
        trash.contentsGravity = .resizeAspect
        keep.contentsGravity = .resizeAspect
        flying.backgroundColor = Stage.night.chromeFill.cgColor
        flying.masksToBounds = true
        flyingImage.contentsGravity = .resizeAspect
        tint.backgroundColor = Stage.delete.cgColor
        flying.addSublayer(flyingImage)
        flying.addSublayer(flyingBadges)
        flying.addSublayer(tint)
        clearFlight()

        swipe.addTarget(self, action: #selector(swiped(_:)))
        swipe.maximumNumberOfTouches = 1
        // Trackpad: a two-finger sideways swipe over the selected card lifts it like a finger.
        swipe.allowedScrollTypesMask = .continuous
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
        touchObserver.cancelsTouchesInView = false
        touchObserver.onDown = { [weak self] point in
            guard let self, self.phase == .returning, self.hitSelected(point) else { return }
            self.caughtReturn = true
            self.stopFlight()
        }
        touchObserver.onUp = { [weak self] in
            guard let self, self.caughtReturn else { return }
            self.caughtReturn = false
            if self.phase == .returning { self.returnCard(velocity: 0) }
        }
        view.addGestureRecognizer(touchObserver)
        wheel.panRecognizer.require(toFail: swipe)
        wheel.tapRecognizer.require(toFail: swipe)
        wheel.longPressRecognizer.require(toFail: swipe)
        wheel.onStep = { [weak self] step in self?.stepSelection(by: step) }
        reducedPan.addTarget(self, action: #selector(reducedPanned(_:)))
        reducedPan.maximumNumberOfTouches = 1
        reducedPan.allowedScrollTypesMask = .continuous
        reducedPan.delegate = self
        reducedPan.isEnabled = false
        reducedPan.require(toFail: swipe)
        view.addGestureRecognizer(reducedPan)
        reducedTap.addTarget(self, action: #selector(reducedTapped(_:)))
        reducedTap.isEnabled = false
        reducedTap.require(toFail: swipe)
        view.addGestureRecognizer(reducedTap)
        let element = WheelAccessibilityElement(accessibilityContainer: wheel)
        element.accessibilityIdentifier = "wheel.card"
        element.accessibilityLabel = wheelString("照片转盘")
        element.accessibilityTraits = [.adjustable, .button]
        element.owner = self
        wheel.isAccessibilityElement = false
        wheel.accessibilityElements = [element]
        accessibilityItem = element
        // More than two visible windows of artwork, without retaining the entire library.
        artworkPool = (0..<24).map { _ in WheelCardArtwork() }
    }

    private var accessibilityItem: WheelAccessibilityElement?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        wheel.frame = view.bounds
        if let detail {
            let resized = detail.view.bounds.size != view.bounds.size
            detail.view.frame = view.bounds
            if resized, phase == .opening {
                detail.view.layoutIfNeeded()
                retarget(to: detailTarget(detail))
            }
        }
        interaction.frame = view.bounds
        let unit = wheelUnit
        let stageOriginX = (view.bounds.width - unit) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = CGRect(x: view.bounds.width - unit * 0.46, y: 0, width: unit * 0.46, height: view.bounds.height)
        let side = unit * 0.072
        let mark = CGRect(x: stageOriginX + unit * 0.915 - side / 2, y: view.bounds.midY - side / 2, width: side, height: side)
        trash.frame = mark
        keep.frame = mark
        trash.setAffineTransform(CGAffineTransform(rotationAngle: orientation.contentRotation))
        keep.setAffineTransform(CGAffineTransform(rotationAngle: orientation.contentRotation))
        CATransaction.commit()
        publishSafeInsets()
        queueRefresh()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        publishSafeInsets()
    }

    private var wheelUnit: CGFloat {
        guard layout.sizeClass != .phone else { return layout.unit }
        return min(layout.width * 0.92, layout.height / 1.55)
    }

    private func publishSafeInsets() {
        guard viewIfLoaded?.window != nil else { return }
        updateAccessibilityFrame()
        Task { [weak self] in
            guard let self else { return }
            let insets = self.layout.protectingWindowInsets(in: self.view).safeArea
            if self.controls.safeInsets != insets { self.controls.safeInsets = insets }
        }
    }

    private func updateAccessibilityFrame() {
        guard let accessibilityItem, viewIfLoaded != nil else { return }
        if selectedPhoto != nil, wheel.unit > 0 {
            let pose = cardPose(at: wheel.nearestIndex)
            let rotated = CGRect(x: -pose.size.width / 2, y: -pose.size.height / 2,
                                 width: pose.size.width, height: pose.size.height)
                .applying(CGAffineTransform(rotationAngle: pose.rotation))
            let frame = CGRect(x: pose.center.x + rotated.minX,
                               y: pose.center.y + rotated.minY,
                               width: rotated.width,
                               height: rotated.height)
            accessibilityItem.accessibilityFrameInContainerSpace = view.convert(frame, to: wheel)
        } else {
            accessibilityItem.accessibilityFrameInContainerSpace = layout.protectingWindowInsets(in: view).safeRect
        }
    }

    func place(layout: StageLayout, orientation: StageOrientation, reduceMotion: Bool) {
        loadViewIfNeeded()
        let changedLayout = self.layout != layout
        let turned = self.orientation != orientation
        let changedMotion = self.reduceMotion != reduceMotion
        self.layout = layout
        self.orientation = orientation
        self.reduceMotion = reduceMotion
        let isPhonePortrait = UIDevice.current.userInterfaceIdiom == .phone
            && orientation == .portrait && !layout.isLandscapeWindow && layout.sizeClass == .phone
        let focusScale = isPhonePortrait ? 1.14 : WheelGeometry.standard.focusedItemScale
        if wheel.configuration.geometry.focusedItemScale != focusScale {
            wheel.configuration.geometry.focusedItemScale = focusScale
        }
        let targetUnit = wheelUnit
        if wheel.unitOverride != targetUnit { wheel.unitOverride = targetUnit }
        if changedMotion {
            orientationTask?.cancel()
            if !reduceMotion, phase == .idle { wheel.alpha = 1 }
            updateInteraction()
        }
        if turned {
            orientationTask?.cancel()
            if reduceMotion, phase == .idle {
                UIView.animate(withDuration: Motion.transitionMin, animations: { self.wheel.alpha = 0 }) { [weak self] _ in
                    guard let self, self.orientation == orientation, self.reduceMotion else { return }
                    self.wheel.orientation = orientation
                    self.orientationTask = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(SpringParameters.rotation.settlingTime()))
                        guard let self, !Task.isCancelled, self.phase == .idle else { return }
                        UIView.animate(withDuration: Motion.transitionMin) { self.wheel.alpha = 1 }
                    }
                }
            } else {
                wheel.orientation = orientation
            }
        }
        if changedLayout || turned { view.setNeedsLayout() }
        detail?.place(layout: layout, orientation: orientation, reduceMotion: reduceMotion, immediately: phase != .open && turned)
        if changedLayout || turned {
            if phase == .opening, let detail { retarget(to: detailTarget(detail)) }
            if phase == .closing, let index = lifted.flatMap({ indices[$0.id] }) { retarget(to: cardPose(at: index)) }
        }
    }

    func update(request: PhotoWheelRequest, revision: Int, pending: Set<String>, order: PhotoWheelOrder,
                sortSizes: [String: Int64], sortGroups: [String: SimilarGroup]) {
        loadViewIfNeeded()
        let next = Dataset(request: request, revision: revision, pending: pending, order: order,
                           sortSizes: order == .newestFirst || order == .oldestFirst ? [:] : sortSizes,
                           sortGroups: sortGroups)
        guard next != dataset else { deferredDataset = nil; return }
        if phase != .idle || wheel.isMoving || controls.comparison != nil {
            deferredDataset = next
        } else {
            apply(next)
        }
    }

    func setDecorations(covers: [String: String], groups: [String: SimilarGroup]) {
        guard covers != self.covers || groups != self.groups else { return }
        self.covers = covers
        self.groups = groups
        queueRefresh()
    }

    private func apply(_ next: Dataset, selecting explicitID: String? = nil, animatingEdit: Bool = false) {
        let previous = dataset
        let selected = explicitID ?? selectedPhoto?.id ?? next.request.startPhotoID
        let sourceChanged = previous?.request != next.request || previous?.revision != next.revision
        dataset = next
        deferredDataset = nil
        if sourceChanged {
            sizeUnavailable.removeAll(keepingCapacity: true)
            let library = media.library
            let hasLoaded = library.reloadCount > 0
            source = next.request.items.compactMap { photo in
                library.photo(id: photo.id) ?? (hasLoaded ? nil : photo)
            }
            buildDates()
        }
        let sortChanged = previous?.order != next.order || previous?.sortSizes != next.sortSizes
            || previous?.sortGroups != next.sortGroups
        if sourceChanged || sortChanged {
            orderedSource = next.order.sorted(source, sizes: next.sortSizes, groups: next.sortGroups)
        }
        let updated = orderedSource.filter { !next.pending.contains($0.id) }
        let animateReorder = previous != nil && (sortChanged || animatingEdit) && !reduceMotion
            && updated.map(\.id) != items.map(\.id)
        items = updated
        prefetchIndex = nil
        indices.removeAll(keepingCapacity: true)
        for (index, photo) in items.enumerated() { indices[photo.id] = index }
        wheel.reloadData(selecting: selected.map(AnyHashable.init), animatingReorder: animateReorder)
        hasHadItems = hasHadItems || !items.isEmpty || !source.isEmpty
        updateControls()
        queueRefresh()
    }

    private func buildDates() {
        dates.removeAll(keepingCapacity: true)
        automaticCovers.removeAll(keepingCapacity: true)
        var picks: [String: Photo] = [:]
        let calendar = PhotoCalendar.current
        for photo in source {
            let day = calendar.ymd(photo.date)
            let key = AtelierStore.dayKey(year: day.year, month: day.month, day: day.day)
            dates[photo.id] = DateParts(label: StageFormat.monthDot(month: day.month, day: day.day), key: key)
            if let prior = picks[key] {
                if prior.isScreenshot != photo.isScreenshot ? !photo.isScreenshot : photo.date < prior.date {
                    picks[key] = photo
                }
            } else {
                picks[key] = photo
            }
        }
        automaticCovers = picks.mapValues(\.id)
    }

    private func updateControls() {
        // Representable updates can invoke this synchronously. Publish on the next actor turn.
        Task { [weak self] in
            guard let self else { return }
            let empty = self.items.isEmpty
            self.controls.empty = empty
            self.controls.cleared = empty && self.hasHadItems
            self.controls.detailVisible = self.phase == .opening || self.phase == .open || self.phase == .closing
        }
        refreshAccessibility()
    }

    private var selectedPhoto: Photo? { items.indices.contains(wheel.nearestIndex) ? items[wheel.nearestIndex] : nil }

    func numberOfItems(in wheel: OrbitalWheelView) -> Int { items.count }

    func wheel(_ wheel: OrbitalWheelView, keyForItemAt index: Int) -> AnyHashable { items[index].id }

    func wheel(_ wheel: OrbitalWheelView, configure slot: OrbitalWheelSlot) {
        let photo = items[slot.index]
        accessCounter += 1
        let artwork: WheelCardArtwork
        if let cached = prepared[photo.id] {
            artwork = cached
        } else {
            // Pin the previous and current visible windows through a reload. All layers were
            // created before the wheel started moving.
            guard let oldest = artworkPool.min(by: { $0.lastUse < $1.lastUse }) else { return }
            if let id = oldest.photo?.id { prepared[id] = nil }
            artwork = oldest
            prepared[photo.id] = artwork
        }
        artwork.lastUse = accessCounter
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let previous = slot.content as? WheelCardArtwork, previous !== artwork {
            if previous.card.superlayer === slot.itemView.layer { previous.card.removeFromSuperlayer() }
            if previous.label.superlayer === slot.labelView.layer { previous.label.removeFromSuperlayer() }
        }
        artwork.assign(photo)
        artwork.attach(cardParent: slot.itemView.layer, labelParent: slot.labelView.layer)
        slot.content = artwork
        CATransaction.commit()
        queueRefresh()
    }

    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int) {
        if phase == .idle { sensory.haptics.wheelDetent() }
        refreshAccessibility()
    }

    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int) {
        if diagnostics.frames, frameCount > 0 {
            PhotoWheelDiagnostics.log.info("wheel frames=\(self.frameCount) maxIntervalMs=\(self.longestInterval * 1000) items=\(self.items.count)")
        }
        frameCount = 0
        longestInterval = 0
        previousFrame = nil
        refreshAccessibility()
        Task { [weak self] in self?.applyDeferredIfIdle() }
    }

    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double) {
        guard diagnostics.frames else { return }
        let now = CACurrentMediaTime()
        if let previousFrame { longestInterval = max(longestInterval, now - previousFrame) }
        previousFrame = now
        frameCount += 1
    }

    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int) {
        if let label = wheel.slot(at: index)?.labelView,
           label.bounds.contains(wheel.tapRecognizer.location(in: label)), openComparison() { return }
        openDetail(at: index)
    }

    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int) { openDetail(at: index) }

    private func applyDeferredIfIdle() {
        guard phase == .idle, !wheel.isMoving, controls.comparison == nil, let next = deferredDataset else { return }
        apply(next)
    }

    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        Task { [weak self] in
            guard let self else { return }
            self.refreshQueued = false
            self.prepareVisible()
        }
    }

    private func prepareVisible() {
        guard !items.isEmpty, wheel.unit > 0 else { return }
        let radius = wheel.configuration.geometry.visibleRadius + 1
        let low = max(0, wheel.nearestIndex - radius)
        let high = min(items.count - 1, wheel.nearestIndex + radius)
        let scale = view.traitCollection.displayScale
        let labelSize = wheel.configuration.labelBox.size(unit: wheel.unit)
        prefetch(around: wheel.nearestIndex, scale: scale)
        for index in low...high {
            guard let slot = wheel.slot(at: index), let art = slot.content as? WheelCardArtwork else { continue }
            let photo = items[index]
            guard art.photo?.id == photo.id, let date = dates[photo.id] else { continue }
            let group = groups[photo.id]
            let bytes = media.sizes.size(of: photo.id)
            let secondary: String
            if let bytes {
                secondary = StageFormat.bytes(bytes, decimal: true)
            } else {
                secondary = sizeUnavailable.contains(photo.id) ? wheelString("大小未知") : wheelString("计算中")
                resolveSize(photo.id)
            }
            let comparable = comparison(for: photo) != nil
            let comparisonLabel = comparable
                ? String(localized: "对比 \(group?.ids.count ?? 2) 张相似照片", bundle: .module) : nil
            let isCover = (covers[date.key] ?? automaticCovers[date.key]) == photo.id
            art.prepare(unit: wheel.unit, scale: scale, focusedScale: wheel.configuration.geometry.focusedItemScale,
                        labelSize: labelSize, metadata: .init(
                date: date.label, secondary: secondary, comparison: comparisonLabel, cover: isCover ? wheelString("封面") : nil,
                star: photo.isFavorite || group?.bestID == photo.id,
                duration: photo.isVideo && photo.duration.isFinite && photo.duration < Double(Int.max) ? StageFormat.duration(photo.duration) : nil
            ), thumbnails: media.thumbnails)
        }
        refreshAccessibility()
    }

    private func prefetch(around index: Int, scale: CGFloat) {
        let focusScale = wheel.configuration.geometry.focusedItemScale
        let size = CGSize(width: wheel.unit * PhotoWheelLogic.box.width * scale * focusScale,
                          height: wheel.unit * PhotoWheelLogic.box.height * scale * focusScale)
        let changedSize = ThumbnailSize.bucket(for: prefetchSize) != ThumbnailSize.bucket(for: size)
        if let prefetchIndex, abs(index - prefetchIndex) < 3, !changedSize { return }
        let start = max(0, index - 9)
        let end = min(items.count - 1, index + 9)
        let ids = Set(items[start...end].map(\.id))
        if changedSize {
            media.thumbnails.cancelPrefetch(Array(prefetchIDs), pixelSize: prefetchSize, mode: .fit)
            prefetchIDs = []
        }
        let removed = prefetchIDs.subtracting(ids)
        let added = ids.subtracting(prefetchIDs)
        if !removed.isEmpty { media.thumbnails.cancelPrefetch(Array(removed), pixelSize: size, mode: .fit) }
        if !added.isEmpty { media.thumbnails.prefetch(Array(added), pixelSize: size, mode: .fit) }
        prefetchIndex = index
        prefetchSize = size
        prefetchIDs = ids
    }

    private func resolveSize(_ id: String) {
        guard sizeTasks[id] == nil, !sizeUnavailable.contains(id) else { return }
        sizeTasks[id] = Task { [weak self, media] in
            let bytes = await media.sizes.resolve(id)
            guard let self, !Task.isCancelled else { return }
            self.sizeTasks[id] = nil
            if bytes == nil { self.sizeUnavailable.insert(id) }
            self.queueRefresh()
        }
    }

    private func refreshAccessibility() {
        guard let accessibilityItem else { return }
        updateAccessibilityFrame()
        let pendingCount = media.deleteQueue.count
        let pendingText = String(localized: "待删 \(pendingCount) 项", bundle: .module)
        guard let photo = selectedPhoto else {
            accessibilityItem.accessibilityValue = "0/0, \(pendingText), \(wheelString("没有可浏览的照片"))"
            accessibilityItem.accessibilityCustomActions = []
            return
        }
        var facts = [
            "\(wheel.nearestIndex + 1)/\(items.count)",
            pendingText,
            photo.date.formatted(date: .abbreviated, time: .omitted),
        ]
        facts.append(photo.isVideo ? wheelString("视频") : wheelString("照片"))
        if let group = groups[photo.id] {
            facts.append(String(localized: "\(group.ids.count) 张相似", bundle: .module))
        }
        if let size = media.sizes.size(of: photo.id) {
            facts.append(StageFormat.bytes(size, decimal: true))
        }
        if photo.isFavorite { facts.append(wheelString("收藏")) }
        if groups[photo.id]?.bestID == photo.id { facts.append(wheelString("组内最清晰")) }
        if photo.isVideo, photo.duration.isFinite, photo.duration < Double(Int.max) {
            facts.append(StageFormat.duration(photo.duration))
        }
        if let day = dates[photo.id], (covers[day.key] ?? automaticCovers[day.key]) == photo.id {
            facts.append(wheelString("封面"))
        }
        accessibilityItem.accessibilityValue = facts.joined(separator: ", ")
        var actions = [
            UIAccessibilityCustomAction(name: wheelString("打开详情")) { [weak self] _ in self?.accessibilityOpen() ?? false },
        ]
        if decides {
            actions.append(UIAccessibilityCustomAction(name: wheelString("标记待删")) { [weak self] _ in
                guard let self, self.liftSelected() else { return false }
                self.deleteLifted(velocity: 0)
                return true
            })
        }
        if decides, comparison(for: photo) != nil {
            actions.append(UIAccessibilityCustomAction(name: wheelString("对比相似照片")) { [weak self] _ in
                self?.openComparison() ?? false
            })
        }
        accessibilityItem.accessibilityCustomActions = actions
    }

    private func comparison(for photo: Photo) -> WheelComparison? {
        guard let group = groups[photo.id] else { return nil }
        let peerID = group.bestID != photo.id && indices[group.bestID] != nil
            ? group.bestID : group.ids.first { $0 != photo.id && indices[$0] != nil }
        guard let peerID, let index = indices[peerID] else { return nil }
        return WheelComparison(first: photo, second: items[index], group: group)
    }

    private func openComparison() -> Bool {
        guard decides, phase == .idle, !wheel.isMoving, !media.deleter.isCommitting,
              let selectedPhoto, let pair = comparison(for: selectedPhoto) else { return false }
        controls.comparison = pair
        return true
    }

    func closeComparison() {
        let pair = controls.comparison
        controls.comparison = nil
        guard let pair, var next = deferredDataset ?? dataset else { return }
        let pending = media.deleteQueue.pendingIDs
        let kept = pending.contains(pair.first.id) ? pair.second.id :
            (pending.contains(pair.second.id) ? pair.first.id : nil)
        next.pending = pending
        if next != dataset { apply(next, selecting: kept, animatingEdit: kept != nil) }
    }

    func keepCompared(_ kept: Photo) {
        guard let pair = controls.comparison, !media.deleter.isCommitting,
              kept.id == pair.first.id || kept.id == pair.second.id else { return }
        let other = kept.id == pair.first.id ? pair.second : pair.first
        guard let photo = media.library.photo(id: other.id),
              media.library.photo(id: kept.id) != nil else { closeComparison(); return }
        media.deleteQueue.unmark(kept.id)
        onDecided(kept)
        guard !media.deleteQueue.contains(photo.id) else { return }
        media.deleteQueue.mark(photo, source: dataset?.request.cleanupSource ?? .oneByOne)
        controls.ownMarks.append(photo.id)
        onDecided(photo)
        sensory.sound.playDelete()
        sensory.haptics.bookThud(heavy: true)
    }

    fileprivate func accessibilityOpen() -> Bool {
        guard phase == .idle, selectedPhoto != nil else { return false }
        openDetail(at: wheel.nearestIndex)
        return true
    }

    fileprivate func accessibilityStep(_ offset: Int) { advance(to: wheel.nearestIndex + offset) }

    /// Space / Return: open the selected photo, as a tap on it does.
    func openSelected() -> Bool { accessibilityOpen() }

    /// Keyboard arrows and mouse wheel notches: one photo per step, adding up while the wheel moves.
    func stepSelection(by delta: Int) {
        guard phase == .idle, !items.isEmpty, delta != 0 else { return }
        if reduceMotion || UIAccessibility.isVoiceOverRunning {
            let offset: Int = delta > 0 ? 1 : -1
            advance(to: wheel.restingIndex + offset)
        } else {
            wheel.step(by: delta)
        }
    }

    private func advance(to index: Int) {
        guard !items.isEmpty else { return }
        let destination = min(max(index, 0), items.count - 1)
        if reduceMotion || UIAccessibility.isVoiceOverRunning {
            UIView.transition(with: wheel, duration: Motion.transitionMin, options: .transitionCrossDissolve) {
                self.wheel.snap(toIndex: destination)
            }
            sensory.haptics.wheelDetent()
            refreshAccessibility()
        } else {
            Task { [weak self] in await self?.wheel.animate(toIndex: destination) }
        }
    }

    private func cardPose(at index: Int) -> CardPose {
        let source = wheel.itemPose(at: index, in: view)
        let size = PhotoWheelLogic.cardSize(aspect: items[index].aspectRatio, unit: wheel.unit)
        var pose = CardPose(WheelItemPose(center: source.center, rotation: source.rotation, scale: source.scale, size: size))
        pose.cornerRadius = wheel.unit * 0.03 * source.scale
        return pose
    }

    private func hitSelected(_ point: CGPoint) -> Bool {
        guard selectedPhoto != nil else { return false }
        if phase == .returning { return flying.frame.contains(point) }
        let index = wheel.nearestIndex
        if let slot = wheel.slot(at: index) {
            let size = PhotoWheelLogic.cardSize(aspect: items[index].aspectRatio, unit: wheel.unit)
            let box = wheel.configuration.itemBox.size(unit: wheel.unit)
            let card = CGRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2,
                              width: size.width, height: size.height)
            return card.contains(slot.itemView.convert(point, from: view))
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === reducedPan {
            let velocity = reducedPan.velocity(in: view)
            return phase == .idle && abs(velocity.y) > abs(velocity.x)
        }
        if gestureRecognizer === swipe {
            let velocity = swipe.velocity(in: view)
            let translation = swipe.translation(in: view)
            let point = swipe.location(in: view)
            let origin = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
            // Viewing: a sideways swipe (or a two-finger trackpad swipe) neither keeps nor picks.
            return decides && (phase == .returning || (phase == .idle && !wheel.isMoving))
                && abs(velocity.x) > abs(velocity.y) && hitSelected(origin)
        }
        return phase == .idle
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view !== interaction && phase != .open && phase != .opening && phase != .closing
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        // Scroll events have no touch to filter; the open detail owns the trackpad.
        event.type != .scroll || (phase != .open && phase != .opening && phase != .closing)
    }

    @objc private func reducedPanned(_ pan: UIPanGestureRecognizer) {
        guard pan.admit(&reducedFilter, axis: .vertical) else { return }
        if pan.state == .began {
            reducedIndex = wheel.nearestIndex
        } else if pan.state == .ended {
            let travel = -pan.translation(in: view).y / max(wheel.pitch, 1)
            let distance = abs(travel) >= 0.5 ? Int(travel.rounded()) : (travel >= 0 ? 1 : -1)
            advance(to: reducedIndex + distance)
        }
    }

    @objc private func reducedTapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: view)
        if hitSelected(point) {
            openDetail(at: wheel.nearestIndex)
            return
        }
        let focus = wheel.nearestIndex
        for distance in 0...wheel.configuration.geometry.visibleRadius {
            for index in [focus - distance, focus + distance] {
                guard let slot = wheel.slot(at: index) else { continue }
                let card = (slot.content as? WheelCardArtwork)?.card.frame
                let itemPoint = slot.itemView.convert(point, from: view)
                let labelPoint = slot.labelView.convert(point, from: view)
                if card?.contains(itemPoint) == true || slot.labelView.bounds.contains(labelPoint) {
                    if index == focus {
                        if !slot.labelView.bounds.contains(labelPoint) || !openComparison() { openDetail(at: focus) }
                    }
                    else { advance(to: index) }
                    return
                }
            }
        }
    }

    @objc private func swiped(_ pan: UIPanGestureRecognizer) {
        guard pan.admit(&swipeFilter, axis: .horizontal) else { return }
        switch pan.state {
        case .began:
            if phase == .returning {
                if let liftStart, let currentPose, !reduceMotion { dragOffset = currentPose.center.x - liftStart.center.x }
                stopFlight()
                caughtReturn = false
            } else if !liftSelected() { return }
            phase = .dragging
            updateInteraction()
            dragStart = PhotoWheelLogic.rawSwipe(dragOffset, unit: wheel.unit)
            sensory.haptics.prepare()
            drawDrag(translation: pan.translation(in: view).x)
        case .changed:
            if phase == .dragging { drawDrag(translation: pan.translation(in: view).x) }
        case .ended:
            guard phase == .dragging else { return }
            let velocity = pan.velocity(in: view).x
            switch PhotoWheelLogic.release(offset: dragOffset, velocity: velocity, unit: wheel.unit) {
            case .delete: deleteLifted(velocity: velocity)
            case .keep:
                let next = wheel.nearestIndex + 1
                returnCard(velocity: velocity, then: .keep, next: next)
            case .restore: returnCard(velocity: velocity)
            }
        case .failed, .cancelled:
            if phase == .dragging { returnCard(velocity: 0) }
        default: break
        }
    }

    private func liftSelected() -> Bool {
        guard let photo = selectedPhoto, phase == .idle else { return false }
        let index = wheel.nearestIndex
        let pose = cardPose(at: index)
        lifted = photo
        liftStart = pose
        dragOffset = 0
        deletionClick = false
        keepClick = false
        installFlight(for: photo, pose: pose)
        wheel.hiddenIndex = index
        return true
    }

    private func drawDrag(translation: CGFloat) {
        guard var pose = liftStart else { return }
        let raw = dragStart + translation
        let limit = max(1, wheel.unit * 0.20)
        dragOffset = PhotoWheelLogic.displayedSwipe(raw, unit: wheel.unit)
        let armed = PhotoWheelLogic.isDeleteArmed(offset: dragOffset, unit: wheel.unit)
        if armed && !deletionClick {
            deletionClick = true
            sensory.haptics.tapClick()
        }
        if dragOffset < -0.10 * wheel.unit, !keepClick {
            keepClick = true
            sensory.haptics.wheelDetent(intensity: 0.7)
        }
        let progress = min(max(dragOffset / max(wheel.unit * 0.40, 1), 0), 1)
        pose.center.x += reduceMotion ? 0 : dragOffset
        pose.rotation += reduceMotion ? 0 : progress * 14 * .pi / 180
        pose.tint = progress * 0.48
        pose.glow = progress
        pose.keepMark = dragOffset < 0 ? min(abs(dragOffset) / limit, 1) : 0
        draw(pose)
    }

    private var nextAfterReturn: Int?

    private func returnCard(velocity: CGFloat, then action: DetailExit = .back, next: Int = 0) {
        guard let start = currentPose, let end = liftStart else { return }
        nextAfterReturn = action == .keep ? next : nil
        phase = .returning
        let distance = end.center.x - start.center.x
        startFlight(from: start, to: end, curve: spring(velocity: distance == 0 ? 0 : velocity / distance))
    }

    private func deleteLifted(velocity: CGFloat) {
        guard let start = currentPose else { return }
        phase = .deleting
        updateInteraction()
        var end = start
        end.center.x = view.bounds.maxX + max(start.size.width, start.size.height)
        end.rotation += .pi / 12
        end.glow = 0
        end.orbit = 1
        end.alpha = 0
        let distance = max(end.center.x - start.center.x, 1)
        let flightSpeed = max(velocity, 3 * distance / Motion.transitionMin)
        startFlight(from: start, to: end, curve: LandingCurve(start: 0, distance: 1, velocity: flightSpeed / distance))
    }

    private func commitLifted() {
        guard let photo = lifted, let index = indices[photo.id], var next = dataset,
              media.library.reloadCount == 0 || media.library.photo(id: photo.id) != nil else { return }
        wheel.hiddenIndex = nil
        media.deleteQueue.mark(photo, source: next.request.cleanupSource)
        controls.ownMarks.append(photo.id)
        onDecided(photo)
        sensory.sound.playDelete()
        sensory.haptics.bookThud(heavy: true)
        next.pending = media.deleteQueue.pendingIDs
        let deferred = deferredDataset
        let replacement = items.indices.contains(index + 1) ? items[index + 1].id :
            (index > 0 ? items[index - 1].id : nil)
        apply(next, selecting: replacement)
        deferredDataset = deferred.map { value in
            var updated = value
            updated.pending = next.pending
            return updated
        }
        if !reduceMotion, let shift = PhotoWheelLogic.removalShift(at: index, remaining: items.count) {
            wheel.animateShift(fromIndex: shift.from, initialShift: shift.amount)
        }
    }

    /// 留着: the left swipe as a button; the next photo comes up.
    func keepSelected() {
        guard decides, phase == .idle, let photo = selectedPhoto else { return }
        onDecided(photo)
        sensory.haptics.wheelDetent(intensity: 0.7)
        advance(to: wheel.nearestIndex + 1)
    }

    /// 待删: the right swipe as a button.
    func deleteSelected() {
        guard decides, liftSelected() else { return }
        deleteLifted(velocity: 0)
    }

    /// Takes back the last mark made on this wheel (marks made on other pages are left alone).
    func undo() {
        if phase == .deleting { finishPendingFlight() }
        guard phase == .idle || phase == .returning else { return }
        if phase == .returning { finishFlight() }
        let queue = media.deleteQueue
        var restored: Photo?
        while restored == nil, let id = controls.ownMarks.popLast() {
            guard queue.contains(id), let photo = queue.pending.last(where: { $0.id == id }) else { continue }
            queue.unmark(id)
            restored = photo
        }
        guard let restored, var next = dataset else { return }
        onUndone(restored)
        let indexBefore = wheel.nearestIndex
        let previousID = selectedPhoto?.id
        next.pending = media.deleteQueue.pendingIDs
        apply(next, selecting: previousID ?? restored.id)
        guard let index = indices[restored.id] else { return }
        sensory.haptics.tapClick()
        if reduceMotion {
            advance(to: index)
            return
        }
        if index == indexBefore {
            wheel.snap(toIndex: index)
            wheel.animateShift(fromIndex: index + 1, initialShift: -1)
            flyRestored(restored, index: index)
        } else {
            Task { [weak self] in
                guard let self else { return }
                await self.wheel.animate(toIndex: index)
                guard self.phase == .idle, self.selectedPhoto?.id == restored.id else { return }
                self.flyRestored(restored, index: self.wheel.nearestIndex)
            }
        }
    }

    private func flyRestored(_ restored: Photo, index: Int) {
        let end = cardPose(at: index)
        var start = end
        start.center.x = view.bounds.maxX + end.size.width / 2
        lifted = restored
        phase = .restoring
        installFlight(for: restored, pose: start)
        wheel.hiddenIndex = index
        updateInteraction()
        startFlight(from: start, to: end, curve: spring(), updatesTarget: true)
    }

    private func openDetail(at index: Int) {
        guard phase == .idle, items.indices.contains(index), index == wheel.nearestIndex, liftSelected(), let photo = lifted,
              let start = currentPose else { return }
        sensory.haptics.tapClick()
        // Cleaning, the wheel only picks: its detail's red button reads "待删". Viewing, the detail has
        // no 留着 and its delete moves that one photo to Recently Deleted (the system confirms).
        let controller = PhotoDetailController(photo: photo, store: store, media: media, sensory: sensory,
                                               commitsDeletion: !decides, pickWording: decides, offersKeep: decides)
        if let poster = controller.mediaView.beginPosterFlight(with: prepared[photo.id]?.image) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            flyingImage.contents = poster
            CATransaction.commit()
        }
        detail = controller
        phase = .opening
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.alpha = 0
        controller.view.isUserInteractionEnabled = false
        controller.view.accessibilityElementsHidden = true
        view.insertSubview(controller.view, aboveSubview: wheel)
        // The flight and interaction button always sit above the detail surface.
        for layer in [glow, trash, keep, flying] {
            layer.removeFromSuperlayer()
            view.layer.insertSublayer(layer, below: interaction.layer)
        }
        controller.didMove(toParent: self)
        controller.place(layout: layout, orientation: orientation, reduceMotion: reduceMotion, immediately: true)
        controller.mediaView.setPlaybackEnabled(false)
        controller.mediaView.prepareVideo()
        controller.onClose = { [weak self] _ in self?.closeDetail() }
        controller.onKeep = { [weak self] in self?.closeDetail(after: .keep) }
        controller.onDelete = { [weak self] in
            guard let self else { return }
            if self.decides {
                self.deleteFromDetail()
            } else if self.phase == .open, !self.media.deleter.isCommitting {
                self.sensory.haptics.tapClick()
                self.closeDetail()
                self.onDeleteNow(photo)
            }
        }
        controller.onDragProgress = { [weak self] progress in
            guard let self, self.phase == .open else { return }
            self.wheel.alpha = progress
        }
        updateInteraction()
        updateControls()
        startFlight(from: start, to: detailTarget(controller), curve: spring())
    }

    private func detailTarget(_ detail: PhotoDetailController) -> CardPose {
        var pose = CardPose(detail.targetPose())
        pose.badges = 0
        pose.orbit = 0
        return pose
    }

    private func liftFromDetail(_ detail: PhotoDetailController) -> CardPose {
        var start = CardPose(detail.displayedPose())
        start.badges = 0
        start.orbit = wheel.alpha
        installFlight(for: detail.photo, pose: start, image: detail.mediaView.displayedImage)
        detail.mediaView.transferVideo(to: flying)
        detail.mediaView.cancelOriginal()
        detail.view.alpha = 0
        detail.view.isUserInteractionEnabled = false
        detail.view.accessibilityElementsHidden = true
        detail.cancelShare()
        return start
    }

    private func closeDetail(after action: DetailExit = .back) {
        guard let detail, let index = indices[detail.photo.id], phase == .open || phase == .opening else { return }
        let start: CardPose
        if phase == .open { start = liftFromDetail(detail) }
        else if let currentPose { start = currentPose }
        else { return }
        detailExit = action
        phase = .closing
        updateInteraction()
        startFlight(from: start, to: cardPose(at: index), curve: spring(), updatesTarget: true)
    }

    private func deleteFromDetail() {
        guard phase == .open, let detail else { return }
        _ = liftFromDetail(detail)
        deleteLifted(velocity: 0)
        updateControls()
    }

    @objc private func reverseDetail() {
        if phase == .opening { closeDetail() }
        else if phase == .closing, let currentPose, let detail {
            phase = .opening
            updateInteraction()
            startFlight(from: currentPose, to: detailTarget(detail), curve: spring())
        }
    }

    private func installFlight(for photo: Photo, pose: CardPose, image: CGImage? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flying.bounds = CGRect(origin: .zero, size: pose.size)
        flyingImage.frame = flying.bounds
        flyingImage.contents = image ?? prepared[photo.id]?.image
        flyingBadges.frame = flying.bounds
        flyingBadges.contents = prepared[photo.id]?.badges.contents
        tint.frame = flying.bounds
        CATransaction.commit()
        draw(pose)
    }

    private func spring(velocity: Double = 0) -> SpringCurve {
        SpringCurve(start: 0, velocity: velocity, target: 1,
                    stiffness: Motion.settleStiffness, dampingRatio: Motion.settleDamping)
    }

    private func startFlight(from start: CardPose, to end: CardPose, curve: any MotionCurve, updatesTarget: Bool = false) {
        flightGeneration += 1
        let curve = reduceMotion ? LandingCurve(start: 0, distance: 1, velocity: 3 / Motion.transitionMin) : curve
        flight = Flight(start: start, end: end, curve: curve, updatesTarget: updatesTarget)
        draw(start.mixed(with: end, at: 0, stationary: reduceMotion))
        if reduceMotion, phase == .opening || phase == .closing { detail?.view.alpha = phase == .closing ? 1 : 0 }
        driver.start()
    }

    private func retarget(to end: CardPose) {
        guard let currentPose, let flight else { return }
        startFlight(from: currentPose, to: end, curve: flight.curve, updatesTarget: flight.updatesTarget)
    }

    private func step(_ delta: Double) -> Bool {
        guard var flight else { return false }
        flight.elapsed += delta
        if flight.updatesTarget, let index = lifted.flatMap({ indices[$0.id] }) { flight.end = cardPose(at: index) }
        let finished = flight.curve.isFinished(at: flight.elapsed)
        let progress = finished ? 1 : flight.curve.value(at: flight.elapsed)
        if reduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let fraction = min(max(progress, 0), 1)
            if phase == .opening || phase == .closing {
                let detailOpacity = phase == .opening ? fraction : 1 - fraction
                detail?.view.alpha = detailOpacity
                wheel.alpha = 1 - detailOpacity
                flying.opacity = 0
            } else if phase == .deleting {
                flying.opacity = Float(1 - fraction)
                glow.opacity = Float(flight.start.glow * (1 - fraction))
                trash.opacity = glow.opacity
            } else {
                draw(flight.start.mixed(with: flight.end, at: fraction, stationary: true))
            }
            CATransaction.commit()
        } else {
            draw(flight.start.mixed(with: flight.end, at: progress, stationary: false))
        }
        self.flight = flight
        if finished {
            let generation = flightGeneration
            Task { [weak self] in
                guard let self, self.flightGeneration == generation else { return }
                self.finishFlight()
            }
        }
        return !finished
    }

    private func draw(_ pose: CardPose) {
        currentPose = pose
        let size = flying.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scaleX = pose.size.width / size.width
        let scaleY = pose.size.height / size.height
        flying.cornerRadius = pose.cornerRadius / max(scaleX, scaleY, .leastNonzeroMagnitude)
        flying.position = pose.center
        flying.setAffineTransform(CGAffineTransform(rotationAngle: pose.rotation)
            .scaledBy(x: scaleX, y: scaleY))
        flying.opacity = Float(pose.alpha)
        flyingBadges.opacity = Float(pose.badges)
        tint.opacity = Float(pose.tint)
        glow.opacity = Float(pose.glow)
        trash.opacity = Float(min(pose.glow * 2, 1))
        keep.opacity = Float(pose.keepMark)
        wheel.alpha = pose.orbit
        CATransaction.commit()
    }

    private func stopFlight() {
        flightGeneration += 1
        driver.stop()
        flight = nil
    }

    private func clearFlight() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flying.opacity = 0
        flyingImage.contents = nil
        flyingBadges.contents = nil
        glow.opacity = 0
        trash.opacity = 0
        keep.opacity = 0
        CATransaction.commit()
        currentPose = nil
    }

    private func finishFlight() {
        stopFlight()
        let completed = phase
        if completed == .opening, let detail {
            phase = .open
            wheel.alpha = 0
            clearFlight()
            detail.mediaView.restoreVideo()
            detail.view.alpha = 1
            detail.view.isUserInteractionEnabled = true
            detail.view.accessibilityElementsHidden = false
            detail.mediaView.reset(animated: false)
            detail.mediaView.setPlaybackEnabled(true)
            detail.mediaView.finishPosterFlight()
            detail.revealChrome()
            if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        } else {
            if completed == .deleting { commitLifted() }
            let next = completed == .returning ? nextAfterReturn :
                (completed == .closing && detailExit == .keep ? wheel.nearestIndex + 1 : nil)
            nextAfterReturn = nil
            // A left swipe or the detail's 留着: kept.
            if next != nil, let kept = lifted { onDecided(kept) }
            phase = .idle
            if let detail {
                detail.cancelShare()
                detail.willMove(toParent: nil)
                detail.view.removeFromSuperview()
                detail.removeFromParent()
                self.detail = nil
            }
            wheel.hiddenIndex = nil
            wheel.alpha = 1
            clearFlight()
            lifted = nil
            liftStart = nil
            if let next { advance(to: next) }
            applyDeferredIfIdle()
            if completed == .closing, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: accessibilityItem)
            }
        }
        updateInteraction()
        updateControls()
    }

    private func updateInteraction() {
        let allowsWheel = phase == .idle
        wheel.panRecognizer.isEnabled = allowsWheel && !reduceMotion
        wheel.tapRecognizer.isEnabled = phase == .idle && !reduceMotion
        wheel.longPressRecognizer.isEnabled = phase == .idle && !reduceMotion
        reducedPan.isEnabled = allowsWheel && reduceMotion
        reducedTap.isEnabled = phase == .idle && reduceMotion
        wheel.stepRecognizer.isEnabled = allowsWheel
        interaction.isHidden = phase != .opening && phase != .closing
        wheel.accessibilityElementsHidden = !allowsWheel
    }

    func handleDetailBack() -> Bool {
        switch phase {
        case .opening: closeDetail()
        case .open: _ = detail?.accessibilityPerformEscape()
        case .closing: break
        default: return false
        }
        return true
    }

    func prepareToLeave() {
        finishPendingFlight()
        if phase == .returning { finishFlight() }
        if wheel.isMoving { wheel.snap(toIndex: wheel.nearestIndex) }
    }

    func finishPendingFlight() {
        if phase == .deleting { finishFlight() }
    }

    func tearDown() {
        stopFlight()
        orientationTask?.cancel()
        detail?.cancelShare()
        if !prefetchIDs.isEmpty { media.thumbnails.cancelPrefetch(Array(prefetchIDs), pixelSize: prefetchSize, mode: .fit) }
        sizeTasks.values.forEach { $0.cancel() }
        sizeTasks.removeAll()
    }
}

/// Observes contact without claiming it, so a returning card can stop before pan slop.
private final class CardTouchObserver: UIGestureRecognizer {
    var onDown: ((CGPoint) -> Void)?
    var onUp: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onDown?(touch.location(in: view)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        onUp?()
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        onUp?()
        state = .failed
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

private final class WheelAccessibilityElement: UIAccessibilityElement {
    weak var owner: PhotoWheelController?
    override func accessibilityActivate() -> Bool { owner?.accessibilityOpen() ?? false }
    override func accessibilityIncrement() { owner?.accessibilityStep(1) }
    override func accessibilityDecrement() { owner?.accessibilityStep(-1) }
}
#endif
