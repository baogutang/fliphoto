#if canImport(UIKit)
import FPPhysics
import FPStage
import UIKit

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

    public var configuration: Configuration { didSet { setNeedsLayout(); updatePointer() } }

    /// Landscape content rotation; every item and label turns upright on the rotation spring.
    public var orientation: StageOrientation = .portrait {
        didSet {
            guard orientation != oldValue else { return }
            contentRotation.retarget(to: orientation.contentRotation, at: clock)
            startDriver()
        }
    }

    /// An index whose item is drawn invisible (a transition is showing it elsewhere).
    public var hiddenIndex: Int? { didSet { applyPoses() } }

    /// Layout unit override; nil = `StageLayout(size: bounds.size).unit`.
    public var unitOverride: CGFloat? { didSet { setNeedsLayout() } }

    public let panRecognizer = UIPanGestureRecognizer()
    public let tapRecognizer = UITapGestureRecognizer()
    public let longPressRecognizer = UILongPressGestureRecognizer()

    // State
    private var motion = WheelMotion(itemCount: 0)
    private var slots: [Int: OrbitalWheelSlot] = [:]
    private var spare: [OrbitalWheelSlot] = []
    private var lastDetent: Int?
    private var lastSelected: Int?
    private var caughtByTouch = false
    private var lastPanTranslation: CGFloat = 0
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.tick(frame) ?? false }
    private var clock: CFTimeInterval = 0
    private var contentRotation = SpringValue(0, spring: .rotation)
    private let pointerLayer = CAShapeLayer()

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        super.init(frame: .zero)
        clipsToBounds = false
        layer.addSublayer(pointerLayer)
        panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        panRecognizer.maximumNumberOfTouches = 1
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        longPressRecognizer.addTarget(self, action: #selector(handleLongPress(_:)))
        longPressRecognizer.minimumPressDuration = 0.45
        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(tapRecognizer)
        addGestureRecognizer(longPressRecognizer)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Public state

    /// Fractional index currently shown. Read it per frame (e.g. in `wheel(_:didUpdate:)`), never to drive SwiftUI.
    public var position: Double { motion.shown }
    /// Changes only when the wheel passes an item.
    public var nearestIndex: Int { motion.nearestIndex }
    public var isMoving: Bool { motion.isMoving }
    public var itemCount: Int { motion.itemCount }

    public var unit: CGFloat { unitOverride ?? StageLayout(size: bounds.size).unit }

    /// Points of finger travel per item.
    public var pitch: CGFloat { CGFloat(configuration.geometry.pitch(unit: Double(unit))) }

    /// The slot currently showing [index], if it is inside the visible window.
    public func slot(at index: Int) -> OrbitalWheelSlot? { slots[index] }

    /// Pose of [index] in this view's coordinates (computed even outside the visible window).
    public func itemPose(at index: Int) -> WheelItemPose {
        let d = motion.displayIndex(index) - motion.shown
        let u = Double(unit)
        return configuration.geometry.itemPose(d, unit: u, height: Double(bounds.height), size: configuration.itemBox.size(unit: u),
                                              extraRotation: contentRotation.value(at: clock))
            .offsetBy(dx: Double(stageOriginX), dy: 0)
    }

    /// Pose of [index] in [space] (e.g. the window, for transitions). Rotation and scale are unchanged.
    public func itemPose(at index: Int, in space: UICoordinateSpace) -> WheelItemPose {
        let pose = itemPose(at: index)
        let c = convert(pose.center, to: space)
        return WheelItemPose(center: c, rotation: pose.rotation, scale: pose.scale, size: pose.size)
    }

    // MARK: Data and control

    /// Re-reads the item count and reconfigures visible slots. The selection stays on the item with
    /// [key] (if given and present), else on the same index, clamped.
    public func reloadData(selecting key: AnyHashable? = nil) {
        let count = dataSource?.numberOfItems(in: self) ?? 0
        var keep: Int?
        if let key, let dataSource {
            keep = (0..<count).first { dataSource.wheel(self, keyForItemAt: $0) == key }
        }
        motion.setItemCount(count, keepIndex: keep)
        for (_, slot) in slots { recycle(slot) }
        slots.removeAll()
        lastSelected = nil
        lastDetent = motion.nearestIndex
        syncSlots()
        applyPoses()
    }

    /// Springs to [index]. Returns when the wheel has settled (or was interrupted).
    public func animate(toIndex index: Int) async {
        motion.animate(to: index)
        startDriver()
        await waitUntilSettled()
    }

    /// Jumps to [index] with no motion.
    public func snap(toIndex index: Int) {
        motion.snap(to: index)
        syncSlots()
        applyPoses()
        lastDetent = motion.nearestIndex
    }

    /// List edit: items from [fromIndex] on are drawn [initialShift] items off and slide into
    /// place; the position does not move (Android `WheelState.animateShift`). Call right after
    /// ``reloadData(selecting:)``.
    public func animateShift(fromIndex: Int, initialShift: Double) {
        motion.animateShift(from: fromIndex, initialShift: initialShift)
        startDriver()
    }

    // MARK: Layout

    /// Left edge of the unit-wide stage the geometry is laid out in (centred in wider windows).
    private var stageOriginX: CGFloat { max(0, (bounds.width - unit) / 2) }

    public override func layoutSubviews() {
        super.layoutSubviews()
        syncSlots()
        applyPoses()
        updatePointer()
    }

    private func updatePointer() {
        pointerLayer.isHidden = !configuration.showsPointer
        let u = unit
        let c = configuration.geometry.pointerCenter(unit: Double(u), height: Double(bounds.height))
        let s = u * 0.028
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -s * 0.8, y: -s))
        path.addLine(to: CGPoint(x: s, y: 0))
        path.addLine(to: CGPoint(x: -s * 0.8, y: s))
        path.closeSubpath()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointerLayer.path = path
        pointerLayer.fillColor = configuration.pointerColor.cgColor
        pointerLayer.position = CGPoint(x: c.x + stageOriginX, y: c.y)
        CATransaction.commit()
    }

    /// Makes slots exist exactly for the visible window around the focus.
    private func syncSlots() {
        guard let dataSource, motion.itemCount > 0, bounds.width > 0 else {
            for (_, slot) in slots { recycle(slot) }
            slots.removeAll()
            return
        }
        let r = configuration.geometry.visibleRadius + (motion.isMoving ? 1 : 0)
        let focus = Int(motion.shown.rounded())
        let wanted = max(0, focus - r)...min(motion.itemCount - 1, focus + r)
        for (i, slot) in slots where !wanted.contains(i) {
            recycle(slot)
            slots[i] = nil
        }
        let selected = motion.nearestIndex
        for i in wanted where slots[i] == nil {
            let slot = spare.popLast() ?? makeSlot()
            slot.index = i
            slot.isSelected = i == selected
            slot.itemView.isHidden = false
            slot.labelView.isHidden = false
            slots[i] = slot
            dataSource.wheel(self, configure: slot)
        }
        if lastSelected != selected {
            for (i, slot) in slots where slot.isSelected != (i == selected) {
                slot.isSelected = i == selected
                dataSource.wheel(self, configure: slot)
            }
            lastSelected = selected
        }
    }

    private func makeSlot() -> OrbitalWheelSlot {
        let slot = OrbitalWheelSlot()
        slot.itemView.layer.shouldRasterize = configuration.rasterizesItems
        slot.itemView.layer.rasterizationScale = window?.screen.scale ?? traitCollection.displayScale
        addSubview(slot.labelView)
        addSubview(slot.itemView)
        return slot
    }

    private func recycle(_ slot: OrbitalWheelSlot) {
        slot.itemView.isHidden = true
        slot.labelView.isHidden = true
        slot.index = -1
        spare.append(slot)
    }

    /// Per-frame: poses of every slot. Allocation-free apart from the transaction.
    private func applyPoses() {
        guard bounds.width > 0 else { return }
        let g = configuration.geometry
        let u = Double(unit)
        let h = Double(bounds.height)
        let x0 = Double(stageOriginX)
        let itemSize = configuration.itemBox.size(unit: u)
        let labelSize = configuration.labelBox.size(unit: u)
        let extra = contentRotation.value(at: clock)
        let p = motion.shown
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, slot) in slots {
            let d = motion.displayIndex(i) - p
            slot.distance = d
            let item = slot.itemView
            item.bounds = CGRect(origin: .zero, size: itemSize)
            item.center = CGPoint(x: g.itemCenterX(d, unit: u) + x0, y: g.itemCenterY(d, unit: u, height: h))
            item.transform = CGAffineTransform(rotationAngle: g.itemAngle(d) + extra).scaledBy(x: g.itemScale(d), y: g.itemScale(d))
            item.alpha = i == hiddenIndex ? 0 : 1
            item.layer.zPosition = CGFloat(10 - min(abs(d), 10))
            let label = slot.labelView
            label.bounds = CGRect(origin: .zero, size: labelSize)
            label.center = CGPoint(x: g.labelCenterX(d, unit: u) + x0, y: g.labelCenterY(d, unit: u, height: h))
            label.transform = CGAffineTransform(rotationAngle: g.labelAngle(d) + extra).scaledBy(x: g.labelScale(d), y: g.labelScale(d))
            label.alpha = g.labelAlpha(d)
        }
        CATransaction.commit()
    }

    // MARK: Frames

    private func startDriver() {
        if !driver.isRunning {
            clock = CACurrentMediaTime()
            driver.start()
        }
    }

    private func tick(_ frame: DisplayFrame) -> Bool {
        clock = frame.targetTimestamp
        let moving = motion.step(frame.delta)
        let rotating = !contentRotation.isSettled(at: clock)
        afterMotion()
        if moving || rotating { return true }
        if motion.phase == .idle {
            delegate?.wheel(self, didSettle: motion.nearestIndex)
            resumeWaiters()
        }
        return false
    }

    private func afterMotion() {
        syncSlots()
        applyPoses()
        let n = motion.nearestIndex
        if n != lastDetent {
            lastDetent = n
            delegate?.wheel(self, didReachDetent: n)
        }
        delegate?.wheel(self, didUpdate: motion.shown)
    }

    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func waitUntilSettled() async {
        guard motion.isMoving else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func resumeWaiters() {
        let list = waiters
        waiters.removeAll()
        for w in list { w.resume() }
    }

    // MARK: Touches

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if motion.phase == .animating {
            motion.catchNow()
            caughtByTouch = true
            afterMotion()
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
        guard caughtByTouch, motion.phase == .dragging, panRecognizer.state != .changed, panRecognizer.state != .began else { return }
        caughtByTouch = false
        motion.settle()
        startDriver()
    }

    public override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === panRecognizer {
            let v = panRecognizer.velocity(in: self)
            return abs(v.y) > abs(v.x)
        }
        if recognizer === tapRecognizer || recognizer === longPressRecognizer {
            return !caughtByTouch
        }
        return true
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let pitch = max(self.pitch, 1)
        switch pan.state {
        case .began:
            caughtByTouch = false
            lastPanTranslation = 0
            motion.catchNow()
            startDriver()
        case .changed:
            let t = pan.translation(in: self).y
            motion.drag(by: -Double((t - lastPanTranslation) / pitch))
            lastPanTranslation = t
            afterMotion()
        case .ended, .cancelled, .failed:
            let v = pan.state == .ended ? -Double(pan.velocity(in: self).y / pitch) : 0
            motion.release(velocity: v, pitch: Double(pitch))
            startDriver()
        default:
            break
        }
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard let index = hitIndex(at: tap.location(in: self)) else { return }
        if index == motion.nearestIndex, motion.phase == .idle {
            delegate?.wheel(self, didTapSelected: index)
        } else {
            motion.animate(to: index)
            startDriver()
        }
    }

    @objc private func handleLongPress(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let index = hitIndex(at: press.location(in: self)),
              index == motion.nearestIndex, motion.phase == .idle else { return }
        delegate?.wheel(self, didLongPressSelected: index)
    }

    /// Item or label under [point], nearest to the focus first.
    private func hitIndex(at point: CGPoint) -> Int? {
        let ordered = slots.values.sorted { abs($0.distance) < abs($1.distance) }
        for slot in ordered where slot.index >= 0 {
            for view in [slot.itemView, slot.labelView] where view.alpha > 0.05 {
                if view.bounds.contains(view.convert(point, from: self)) { return slot.index }
            }
        }
        return nil
    }
}
#endif
