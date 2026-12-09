#if canImport(UIKit)
import FPPhysics
import FPStage
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// One recycled place on the wheel: an item box and a label box that the engine moves every frame.
/// The data source puts its own content into ``itemView`` / ``labelView`` (layers with pre-rendered
/// `contents` are best) and may keep it in ``content`` for reuse.
@MainActor
public final class OrbitalWheelSlot {
    /// Sized to the item box; moved, turned and scaled by the engine. Do not set its frame or transform.
    public let itemView = UIView()
    /// Sized to the label box; moved, turned, scaled and faded by the engine.
    public let labelView = UIView()
    /// Free storage for the data source (its content views / layers).
    public var content: AnyObject?
    fileprivate var key: AnyHashable?
    fileprivate var reorderOrigin: Double?
    fileprivate var entering = false
    fileprivate var departing = false
    public internal(set) var index: Int = -1
    public internal(set) var isSelected = false
    /// `displayIndex(index) − position`, updated every frame before `wheel(_:didUpdate:)`.
    public internal(set) var distance: Double = 0

    init() {
        itemView.isUserInteractionEnabled = false
        labelView.isUserInteractionEnabled = false
    }
}

@MainActor
public protocol OrbitalWheelDataSource: AnyObject {
    func numberOfItems(in wheel: OrbitalWheelView) -> Int
    /// Stable identity of the item at [index]; the selection follows it across ``OrbitalWheelView/reloadData(selecting:)``.
    func wheel(_ wheel: OrbitalWheelView, keyForItemAt index: Int) -> AnyHashable
    /// Fill [slot] for its current ``OrbitalWheelSlot/index``. Called when a slot gets an index and
    /// again when its ``OrbitalWheelSlot/isSelected`` changes. Never per frame.
    func wheel(_ wheel: OrbitalWheelView, configure slot: OrbitalWheelSlot)
}

@MainActor
public protocol OrbitalWheelDelegate: AnyObject {
    /// The nearest index changed (once per item passed; drive `wheelDetent` haptics from here).
    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int)
    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int)
    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int)
    /// Every frame the wheel moves, after poses are applied. Keep it cheap (per-frame effects only).
    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double)
    /// Motion ended on [index].
    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int)
}

public extension OrbitalWheelDelegate {
    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int) {}
    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int) {}
    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int) {}
    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double) {}
    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int) {}
}

/// The big wheel (home book wheel, photo wheel): items on one ring, labels on another, a ▶ pointer.
/// Port of Android `OrbitalWheel` as a UIKit engine view (see ARCHITECTURE.md §逐帧引擎规则).
///
/// - Vertical drags move it 1:1 (`pitch = R·sin(spacing)` points per item); release flies a
///   snapping fling; a touch during motion catches it in place; past the ends it rubber-bands.
/// - Horizontal drags are left alone (the photo wheel's right-drag delete is the caller's): the
///   pan recognizer only begins when the motion is mostly vertical.
/// - Only `visibleRadius` items each side of the focus have slots; slots are recycled.
/// - Each frame sets `center` / `bounds` / `transform` of the slots inside a transaction without
///   implicit animations. Nothing is laid out or drawn per frame.
///
/// Part A owns this engine; the public surface below is the contract parts D and F build on.
@MainActor
public final class OrbitalWheelView: UIView {

    public struct Configuration: Sendable, Hashable {
        public var geometry: WheelGeometry
        /// Item box (× layout unit). Home: 0.41 × 0.50.
        public var itemBox: WheelItemBox
        /// Label box (× layout unit), centred on the label ring.
        public var labelBox: WheelItemBox
        public var showsPointer: Bool
        public var pointerColor: StageColor
        /// `shouldRasterize` on item views (Android `cacheLayers`). Off for video items.
        public var rasterizesItems: Bool

        public init(
            geometry: WheelGeometry = .standard,
            itemBox: WheelItemBox = .closedBook,
            labelBox: WheelItemBox = WheelItemBox(width: 0.40, height: 0.18),
            showsPointer: Bool = true,
            pointerColor: StageColor = Stage.paper.ink,
            rasterizesItems: Bool = false
        ) {
            self.geometry = geometry
            self.itemBox = itemBox
            self.labelBox = labelBox
            self.showsPointer = showsPointer
            self.pointerColor = pointerColor
            self.rasterizesItems = rasterizesItems
        }
    }

    public weak var dataSource: (any OrbitalWheelDataSource)?
    public weak var delegate: (any OrbitalWheelDelegate)?

    public var configuration: Configuration {
        didSet { if configuration != oldValue { setNeedsLayout() } }
    }

    /// Landscape content rotation; items and labels turn upright around their own centres.
    public var orientation: StageOrientation = .portrait {
        didSet {
            guard orientation != oldValue else { return }
            if window == nil {
                contentRotation.snap(to: orientation.contentRotation)
            } else if reducesMotion {
                pendingRotation = orientation.contentRotation
                beginFade()
            } else {
                contentRotation.retarget(to: orientation.contentRotation, at: clock)
                startDriver()
            }
        }
    }

    /// An index whose item is drawn invisible (a transition is showing it elsewhere).
    public var hiddenIndex: Int? {
        didSet { if hiddenIndex != oldValue { applyPoses() } }
    }

    /// Layout unit override; nil = `StageLayout(size: bounds.size).unit`.
    public var unitOverride: CGFloat? {
        didSet { if unitOverride != oldValue { setNeedsLayout() } }
    }

    public let panRecognizer = UIPanGestureRecognizer()
    public let tapRecognizer = UITapGestureRecognizer()
    public let longPressRecognizer = UILongPressGestureRecognizer()
    /// Mouse wheel notches (discrete scrolls). Each notch calls ``onStep``, or ``step(by:)`` when unset.
    public let stepRecognizer = UIPanGestureRecognizer.scrollOnly(.discrete, target: nil, action: nil)
    /// Replaces the default one-notch-one-item move (the photo wheel routes it through its own rules).
    public var onStep: ((Int) -> Void)?

    var frameObserver: ((DisplayFrame) -> Void)?
    var reducesMotion: Bool {
        didSet {
            guard reducesMotion != oldValue else { return }
            finishReorder()
            let target = pendingIndex ?? motion.animationTarget
            fade = nil
            pendingIndex = nil
            pendingRotation = nil
            contentRotation.snap(to: orientation.contentRotation)
            if let target { motion.snap(to: target) }
            afterMotion()
            finishIfResting()
        }
    }

    private var motion = WheelMotion(itemCount: 0)
    private var slotWindow = WheelSlotWindow()
    private var pool: [OrbitalWheelSlot] = []
    private var activeRange = 0..<0
    private var slotSelection: Int?
    private var lastDetent = 0
    private var dataRevision = 0
    private var laidOutConfiguration: Configuration?
    private var itemSize = CGSize.zero
    private var labelSize = CGSize.zero
    private var displayScale: CGFloat = 1
    private var caughtByTouch = false
    private var pressedKey: AnyHashable?
    private var lastPanTranslation: CGFloat = 0
    private var scrollFilter = ScrollSequenceFilter()
    private var stepper = ScrollStepper()
    private var lastStepTranslation = CGPoint.zero
    private let touchObserver = WheelTouchObserver()
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.tick(frame) ?? false }
    private var clock: CFTimeInterval = 0
    private var contentRotation = SpringValue(0, spring: .rotation)
    private var fade: WheelFade?
    private var reorderSpring = SpringValue(1)
    private var reorderStart: Double?
    private var pendingIndex: Int?
    private var pendingRotation: Double?
    private var needsSettleEvent = false
    private var operation = 0
    private var waiter: CheckedContinuation<Void, Never>?
    private let pointerLayer = CAShapeLayer()

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        reducesMotion = UIAccessibility.isReduceMotionEnabled
        super.init(frame: .zero)
        layer.addSublayer(pointerLayer)
        pointerLayer.zPosition = 20
        panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        panRecognizer.maximumNumberOfTouches = 1
        // A two-finger trackpad swipe drives the same drag, fling and snapping as a finger.
        panRecognizer.allowedScrollTypesMask = .continuous
        stepRecognizer.addTarget(self, action: #selector(handleStep(_:)))
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        longPressRecognizer.addTarget(self, action: #selector(handleLongPress(_:)))
        longPressRecognizer.minimumPressDuration = 0.5
        tapRecognizer.require(toFail: longPressRecognizer)
        touchObserver.cancelsTouchesInView = false
        touchObserver.delaysTouchesBegan = false
        touchObserver.delaysTouchesEnded = false
        touchObserver.onDown = { [weak self] point in self?.touchDown(at: point) }
        touchObserver.onUp = { [weak self] in self?.touchUp() }
        addGestureRecognizer(touchObserver)
        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(tapRecognizer)
        addGestureRecognizer(longPressRecognizer)
        addGestureRecognizer(stepRecognizer)
        isAccessibilityElement = false
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: OrbitalWheelView, _: UITraitCollection) in
            view.setNeedsLayout()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Public state

    /// Fractional index currently shown. Read it in the delegate's frame callback.
    public var position: Double { motion.shown }
    public var nearestIndex: Int { motion.nearestIndex }
    public var isMoving: Bool { motion.isMoving || fade != nil || reorderStart != nil }
    public var itemCount: Int { motion.itemCount }
    public var unit: CGFloat { unitOverride ?? StageLayout(size: bounds.size).unit }
    public var pitch: CGFloat { configuration.geometry.pitch(unit: Double(unit)) }

    public func slot(at index: Int) -> OrbitalWheelSlot? {
        guard index >= 0 else { return nil }
        return pool.first { $0.index == index }
    }

    /// Pose in this view's coordinates, including the individual landscape rotation.
    public func itemPose(at index: Int) -> WheelItemPose {
        let u = Double(unit)
        let distance = drawingDistance(for: index)
        return configuration.geometry.itemPose(distance, unit: u, height: Double(bounds.height),
                                               size: configuration.itemBox.size(unit: u),
                                               extraRotation: contentRotation.value(at: clock))
            .offsetBy(dx: Double(stageOriginX), dy: 0)
    }

    /// Pose in the supplied space (normally the wheel's window). The destination's axes and
    /// scale are included, so a transformed transition overlay can use the pose directly.
    public func itemPose(at index: Int, in space: UICoordinateSpace) -> WheelItemPose {
        let pose = itemPose(at: index)
        let center = convert(pose.center, to: space)
        let axis = CGPoint(x: pose.center.x + 1, y: pose.center.y)
        let end = convert(axis, to: space)
        let dx = end.x - center.x, dy = end.y - center.y
        return WheelItemPose(center: center, rotation: pose.rotation + atan2(dy, dx),
                             scale: pose.scale * hypot(dx, dy), size: pose.size)
    }

    // MARK: Data and control

    /// Reconfigures the visible slots. If a key is supplied, it remains selected after a list edit.
    /// Visible keys retain their slot contents even when their indices change.
    public func reloadData(selecting key: AnyHashable? = nil, animatingReorder: Bool = false) {
        finishReorder()
        let animate = animatingReorder && !reducesMotion && window != nil && activeRange.count > 1
        let previousPosition = position
        let previousRange = activeRange
        dataRevision &+= 1
        let count = max(0, dataSource?.numberOfItems(in: self) ?? 0)
        var keep: Int?
        if let key, let dataSource {
            keep = (0..<count).first { dataSource.wheel(self, keyForItemAt: $0) == key }
        }
        if keep != nil || count == 0 {
            pendingIndex = nil
            needsSettleEvent = false
            resumeWaiter()
        } else if let pendingIndex {
            self.pendingIndex = min(pendingIndex, count - 1)
        }
        motion.setItemCount(count, keepIndex: keep)
        lastDetent = motion.nearestIndex
        slotWindow.reset()
        prepareSlots(reserving: animate ? previousRange.count : 0)
        if animate {
            reorderSpring = SpringValue(0)
            reorderSpring.retarget(to: 1, at: 0)
            reorderStart = clock
            needsSettleEvent = true
            for slot in pool where slot.index >= 0 {
                slot.reorderOrigin = Double(slot.index) - previousPosition
            }
        }
        syncSlots(reloading: true)
        applyPoses()
        if animate { startDriver() }
        updatePointer()
        delegate?.wheel(self, didUpdate: motion.shown)
    }

    /// Returns when this move settles or is interrupted by touch, cancellation or another move.
    public func animate(toIndex index: Int) async {
        guard !Task.isCancelled, itemCount > 0, motion.phase != .dragging else { return }
        resumeWaiter()
        operation &+= 1
        let currentOperation = operation
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiter = continuation
                move(to: index)
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, self.operation == currentOperation, self.waiter != nil else { return }
                self.resumeWaiter()
                self.pendingIndex = nil
                self.motion.settle()
                self.finishIfResting()
            }
        }
    }

    /// Moves one item per call from where the wheel is heading (keyboard, mouse wheel), so quick
    /// repeats add up instead of restarting from the item currently passing the pointer.
    public func step(by delta: Int) {
        guard itemCount > 0, delta != 0, motion.phase != .dragging else { return }
        let base: Int = restingIndex
        let offset: Int = delta > 0 ? 1 : -1
        let target: Int = min(max(base + offset, 0), itemCount - 1)
        guard target != base else { return }
        resumeWaiter()
        operation &+= 1
        move(to: target)
    }

    /// The index the wheel comes to rest on if nothing else happens.
    public var restingIndex: Int { pendingIndex ?? motion.animationTarget ?? nearestIndex }

    /// Stops the current move and jumps directly to an index, without emitting detents.
    public func snap(toIndex index: Int) {
        finishReorder()
        dataRevision &+= 1
        pendingIndex = nil
        if pendingRotation == nil { fade = nil }
        needsSettleEvent = false
        motion.snap(to: index)
        lastDetent = motion.nearestIndex
        resumeWaiter()
        afterMotion()
        finishIfResting()
    }

    /// Items at and after the index spring back from an offset measured in items.
    /// Apply in the same update as `reloadData(selecting:)` so the shift is visible immediately.
    public func animateShift(fromIndex: Int, initialShift: Double) {
        guard fromIndex < itemCount, initialShift != 0, initialShift.isFinite else { return }
        needsSettleEvent = true
        if reducesMotion {
            if fade == nil { fade = WheelFade(fadingInFrom: 0) }
        } else {
            motion.animateShift(from: fromIndex, initialShift: initialShift)
        }
        syncSlots()
        applyPoses()
        startDriver()
    }

    // MARK: Layout and reuse

    private var stageOriginX: CGFloat { (bounds.width - unit) / 2 }
    private var slotRadius: Int { min(max(0, configuration.geometry.visibleRadius), itemCount) + 1 }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let newItemSize = configuration.itemBox.size(unit: Double(unit))
        let newLabelSize = configuration.labelBox.size(unit: Double(unit))
        let scale = traitCollection.displayScale
        let needsContent = configuration != laidOutConfiguration || newItemSize != itemSize
            || newLabelSize != labelSize || scale != displayScale
        itemSize = newItemSize
        labelSize = newLabelSize
        displayScale = scale
        prepareSlots()
        if needsContent {
            laidOutConfiguration = configuration
            for slot in pool { sizeSlot(slot) }
        }
        syncSlots(reloading: needsContent)
        applyPoses()
        updatePointer()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            setNeedsLayout()
        } else {
            driver.stop()
            finishReorder()
            motion.snap(to: motion.nearestIndex)
            contentRotation.snap(to: orientation.contentRotation)
            pendingIndex = nil
            pendingRotation = nil
            fade = nil
            needsSettleEvent = false
            resumeWaiter()
        }
    }

    private func prepareSlots(reserving departures: Int = 0) {
        guard bounds.width > 0, unit > 0 else { return }
        let capacity = min(itemCount, slotRadius * 2 + 2) + departures
        while pool.count < capacity {
            let slot = OrbitalWheelSlot()
            pool.append(slot)
            sizeSlot(slot)
            recycle(slot)
            addSubview(slot.labelView)
            addSubview(slot.itemView)
        }
    }

    private func sizeSlot(_ slot: OrbitalWheelSlot) {
        slot.itemView.bounds = CGRect(origin: .zero, size: itemSize)
        slot.labelView.bounds = CGRect(origin: .zero, size: labelSize)
        slot.itemView.layer.shouldRasterize = configuration.rasterizesItems
        slot.itemView.layer.rasterizationScale = displayScale
    }

    private func syncSlots(reloading: Bool = false) {
        guard itemSize.width > 0 else { return }
        guard let dataSource else {
            for slot in pool where slot.index >= 0 { recycle(slot) }
            activeRange = 0..<0
            slotSelection = nil
            return
        }
        let wanted = slotWindow.indices(position: reducesMotion ? Double(nearestIndex) : motion.shown,
                                        count: itemCount, radius: slotRadius)
        let selection = itemCount > 0 ? nearestIndex : nil
        guard reloading || wanted != activeRange || selection != slotSelection else { return }
        let previousRange = activeRange
        activeRange = wanted
        slotSelection = selection
        if reloading {
            // This runs on data or layout changes. Reassociate existing views by their keys
            // before assigning any spare slot, including when the entire index range changed.
            for slot in pool where !slot.departing { slot.index = -1 }
            for index in wanted {
                let key = dataSource.wheel(self, keyForItemAt: index)
                pool.first { $0.index < 0 && !$0.departing && $0.key == key }?.index = index
            }
            for slot in pool where slot.index < 0 && slot.key != nil && !slot.departing {
                if slot.reorderOrigin != nil {
                    slot.departing = true
                } else {
                    recycle(slot)
                }
            }
        } else if wanted != previousRange {
            for slot in pool where slot.index >= 0 && !wanted.contains(slot.index) { recycle(slot) }
        }
        for index in wanted {
            let selected = index == selection
            if let slot = slot(at: index) {
                guard reloading || selected != slot.isSelected else { continue }
                slot.isSelected = selected
                dataSource.wheel(self, configure: slot)
            } else if let slot = pool.first(where: { $0.index < 0 && !$0.departing }) {
                slot.key = dataSource.wheel(self, keyForItemAt: index)
                slot.index = index
                slot.isSelected = selected
                slot.entering = reorderStart != nil
                dataSource.wheel(self, configure: slot)
                slot.itemView.isHidden = false
                slot.labelView.isHidden = false
            }
        }
    }

    private func recycle(_ slot: OrbitalWheelSlot) {
        slot.itemView.isHidden = true
        slot.labelView.isHidden = true
        slot.index = -1
        slot.key = nil
        slot.departing = false
        slot.entering = false
        slot.reorderOrigin = nil
    }

    private func finishReorder() {
        guard reorderStart != nil else { return }
        reorderStart = nil
        for slot in pool {
            if slot.departing { recycle(slot) }
            slot.reorderOrigin = nil
            slot.entering = false
        }
    }

    private func updatePointer() {
        let u = unit
        let center = configuration.geometry.pointerCenter(unit: Double(u), height: Double(bounds.height))
        let halfWidth = u * 0.014
        let halfHeight = u * 0.016
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -halfWidth, y: -halfHeight))
        path.addLine(to: CGPoint(x: halfWidth, y: 0))
        path.addLine(to: CGPoint(x: -halfWidth, y: halfHeight))
        path.closeSubpath()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointerLayer.isHidden = !configuration.showsPointer || itemCount == 0
        pointerLayer.path = path
        pointerLayer.fillColor = configuration.pointerColor.cgColor
        pointerLayer.position = CGPoint(x: center.x + stageOriginX, y: center.y)
        CATransaction.commit()
    }

    private func drawingDistance(for index: Int) -> Double {
        if reducesMotion { return Double(index - nearestIndex) }
        return motion.displayIndex(index) - position
    }

    /// The frame pass updates layer transforms and opacity. Size and contents are installed
    /// separately, on layout, slot binding or delivery of a prepared image.
    private func applyPoses() {
        guard itemSize.width > 0 else { return }
        let g = configuration.geometry
        let u = Double(unit)
        let h = Double(bounds.height)
        let x = stageOriginX
        let extra = contentRotation.value(at: clock)
        let shown = position
        let selected = nearestIndex
        let opacity = fade?.opacity ?? (reducesMotion && motion.phase == .dragging ? dragOpacity : 1)
        let movement = reorderStart.map { reorderSpring.value(at: clock - $0) } ?? 1
        let blend = min(max(movement, 0), 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for slot in pool where slot.index >= 0 || slot.departing {
            var d: Double
            var alpha = opacity
            if slot.departing {
                let origin = slot.reorderOrigin ?? 0
                d = origin + (origin < 0 ? -movement : movement)
                alpha *= 1 - blend
            } else {
                let target = motion.displayIndex(slot.index) - shown
                d = reducesMotion ? Double(slot.index - selected) : target
                if let origin = slot.reorderOrigin { d += (origin - target) * (1 - movement) }
                if slot.entering {
                    d += (d < 0 ? -1 : 1) * (1 - movement)
                    alpha *= blend
                }
            }
            slot.distance = d
            let item = slot.itemView.layer
            item.position = CGPoint(x: g.itemCenterX(d, unit: u) + x, y: g.itemCenterY(d, unit: u, height: h))
            let scale = g.itemScale(d)
            item.setAffineTransform(CGAffineTransform(rotationAngle: g.itemAngle(d) + extra).scaledBy(x: scale, y: scale))
            item.opacity = slot.index == hiddenIndex ? 0 : Float(alpha)
            item.zPosition = 10 - min(abs(d), 9)
            let label = slot.labelView.layer
            label.position = CGPoint(x: g.labelCenterX(d, unit: u) + x, y: g.labelCenterY(d, unit: u, height: h))
            let labelScale = g.labelScale(d)
            label.setAffineTransform(CGAffineTransform(rotationAngle: g.labelAngle(d) + extra).scaledBy(x: labelScale, y: labelScale))
            label.opacity = Float(g.labelAlpha(d) * alpha)
        }
        CATransaction.commit()
    }

    private var dragOpacity: Double {
        max(0, 1 - 2 * abs(min(max(position, 0), motion.maxIndex) - Double(nearestIndex)))
    }

    // MARK: Frames

    @objc private func reduceMotionChanged() { reducesMotion = UIAccessibility.isReduceMotionEnabled }

    private func startDriver() {
        driver.start()
    }

    private func move(to index: Int) {
        needsSettleEvent = true
        if reducesMotion {
            let target = min(max(index, 0), itemCount - 1)
            if target != nearestIndex {
                pendingIndex = target
                beginFade()
            } else {
                pendingIndex = nil
                motion.snap(to: target)
            }
        } else {
            motion.animate(to: index)
        }
        finishIfResting()
    }

    private func beginFade() {
        if fade?.hasReachedMidpoint != false { fade = WheelFade() }
        startDriver()
    }

    private var needsFrames: Bool {
        motion.phase == .animating || motion.isShifting || fade != nil || reorderStart != nil || !contentRotation.isSettled(at: clock)
    }

    private func tick(_ frame: DisplayFrame) -> Bool {
        frameObserver?(frame)
        clock += frame.delta
        motion.step(frame.delta)
        if let reorderStart, reorderSpring.isSettled(at: clock - reorderStart) { finishReorder() }
        if var fade {
            let wasBeforeMidpoint = !fade.hasReachedMidpoint
            fade.step(frame.delta)
            if wasBeforeMidpoint && fade.hasReachedMidpoint {
                if let pendingIndex { motion.snap(to: pendingIndex) }
                if let pendingRotation { contentRotation.snap(to: pendingRotation) }
                pendingIndex = nil
                pendingRotation = nil
            }
            self.fade = fade.isFinished ? nil : fade
        }
        afterMotion()
        finishIfResting()
        return needsFrames
    }

    private func afterMotion() {
        syncSlots()
        applyPoses()
        let revision = dataRevision
        let nearest = nearestIndex
        // A fast frame can pass more than one detent. The sensory layer throttles physical pulses.
        while lastDetent != nearest {
            lastDetent += lastDetent < nearest ? 1 : -1
            delegate?.wheel(self, didReachDetent: lastDetent)
            if dataRevision != revision { return }
        }
        delegate?.wheel(self, didUpdate: motion.shown)
    }

    private func finishIfResting() {
        if needsFrames {
            startDriver()
        } else if motion.phase != .dragging {
            driver.stop()
            resumeWaiter()
            if needsSettleEvent, itemCount > 0 {
                needsSettleEvent = false
                delegate?.wheel(self, didSettle: nearestIndex)
            }
        }
    }

    private func resumeWaiter() {
        let continuation = waiter
        waiter = nil
        continuation?.resume()
    }

    // MARK: Touches

    private func touchDown(at point: CGPoint) {
        pressedKey = hitSlot(at: point)?.key
        caughtByTouch = motion.phase == .animating || pendingIndex != nil
        guard caughtByTouch else { return }
        motion.catchNow()
        pendingIndex = nil
        if pendingRotation == nil { fade = nil }
        resumeWaiter()
        if !needsFrames { driver.stop() }
    }

    private func touchUp() {
        guard caughtByTouch, motion.phase == .dragging,
              panRecognizer.state != .began, panRecognizer.state != .changed else { return }
        settleDrag()
    }

    private func settleDrag() {
        if reducesMotion {
            let opacity = dragOpacity
            motion.snap(to: nearestIndex)
            if pendingRotation == nil { fade = opacity < 1 ? WheelFade(fadingInFrom: opacity) : nil }
        } else {
            motion.settle()
        }
        needsSettleEvent = true
        afterMotion()
        finishIfResting()
    }

    public override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === panRecognizer {
            let v = panRecognizer.velocity(in: self)
            return itemCount > 0 && abs(v.y) > abs(v.x)
        }
        if recognizer === tapRecognizer || recognizer === longPressRecognizer {
            guard !caughtByTouch, let index = pressedIndex else { return false }
            return recognizer === tapRecognizer || (index == nearestIndex && !isMoving)
        }
        return true
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        // Trackpad sequences that only carry the previous swipe's momentum are swallowed.
        guard pan.admit(&scrollFilter, axis: .vertical) else { return }
        let pitch = max(self.pitch, 1)
        let translation = pan.translation(in: self).y
        switch pan.state {
        case .began:
            lastPanTranslation = caughtByTouch ? 0 : translation
            resumeWaiter()
            motion.catchNow()
            motion.drag(by: -(translation - lastPanTranslation) / pitch)
            lastPanTranslation = translation
            afterMotion()
        case .changed, .ended:
            motion.drag(by: -(translation - lastPanTranslation) / pitch)
            lastPanTranslation = translation
            if pan.state == .ended {
                if reducesMotion {
                    settleDrag()
                    return
                }
                motion.release(velocity: -pan.velocity(in: self).y / pitch, pitch: pitch)
                needsSettleEvent = true
            }
            afterMotion()
            finishIfResting()
        case .cancelled, .failed:
            if motion.phase == .dragging { settleDrag() }
        default:
            break
        }
    }

    @objc private func handleStep(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed:
            let translation = pan.translation(in: self)
            let delta = CGVector(dx: translation.x - lastStepTranslation.x, dy: translation.y - lastStepTranslation.y)
            lastStepTranslation = translation
            let step = stepper.step(delta: ScrollStepper.dominant(delta), at: CACurrentMediaTime())
            guard step != 0 else { return }
            if let onStep { onStep(step) } else { self.step(by: step) }
        default:
            lastStepTranslation = .zero
        }
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard let index = pressedIndex else { return }
        if index == nearestIndex, !isMoving {
            delegate?.wheel(self, didTapSelected: index)
        } else {
            resumeWaiter()
            move(to: index)
        }
    }

    @objc private func handleLongPress(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let index = pressedIndex,
              index == nearestIndex, !isMoving else { return }
        delegate?.wheel(self, didLongPressSelected: index)
    }

    private var pressedIndex: Int? {
        guard let pressedKey else { return nil }
        return pool.first { $0.index >= 0 && $0.key == pressedKey }?.index
    }

    private func hitSlot(at point: CGPoint) -> OrbitalWheelSlot? {
        var best: OrbitalWheelSlot?
        var bestDistance = Double.infinity
        for slot in pool where slot.index >= 0 {
            let distance = abs(drawingDistance(for: slot.index))
            if distance >= bestDistance { continue }
            let item = slot.itemView.layer
            let label = slot.labelView.layer
            if (item.opacity > 0.05 && item.bounds.contains(item.convert(point, from: layer))) ||
                (label.opacity > 0.05 && label.bounds.contains(label.convert(point, from: layer))) {
                best = slot
                bestDistance = distance
            }
        }
        return best
    }
}

/// Observes the initial touch even if a caller's interactive item is the hit view. The observer
/// never claims the gesture, so the directional pan and the caller's horizontal pan can arbitrate.
@MainActor
private final class WheelTouchObserver: UIGestureRecognizer {
    var onDown: ((CGPoint) -> Void)?
    var onUp: (() -> Void)?
    private var trackedTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard trackedTouch == nil, let touch = touches.first else { return }
        trackedTouch = touch
        onDown?(touch.location(in: view))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { end(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { end(touches) }

    private func end(_ touches: Set<UITouch>) {
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        self.trackedTouch = nil
        onUp?()
        state = .failed
    }

    override func reset() {
        if trackedTouch != nil {
            trackedTouch = nil
            onUp?()
        }
        super.reset()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
#endif
