import FPPhysics
import Foundation

/// The wheel's position, as a value: follows a drag 1:1, flies a planned curve after release, can
/// be caught at any moment, rubber-bands past both ends. Pure (no UIKit), stepped by the engine's
/// display link, tested on macOS.
///
/// Units are items (1.0 = one item) and seconds. "Raw" positions run past the ends; what is drawn
/// is ``shown`` (raw through the rubber band, `WheelPhysics.display`).
///
/// Part A owns this file and may change its internals; the engine (`OrbitalWheelView`) is the only
/// caller.
public struct WheelMotion: Sendable {
    public enum Phase: Sendable, Hashable {
        case idle
        case dragging
        case animating
    }

    public private(set) var raw: Double
    public private(set) var phase: Phase = .idle
    public private(set) var itemCount: Int
    /// Fling distance model (points → points); converted to items with the pitch.
    public var decay: FlingDecay = .default

    private var curve: (any MotionCurve)?
    private var curveTime: Double = 0
    // List-edit shift (Android `animateShift`): items at or after `shiftFrom` are drawn `shift`
    // items away from their slot and spring back to 0.
    private var shiftFrom = Int.max
    private var shift = SpringValue(0)
    private var shiftTime: Double = 0

    public init(index: Int = 0, itemCount: Int) {
        self.itemCount = max(itemCount, 0)
        raw = Double(min(max(index, 0), max(self.itemCount - 1, 0)))
    }

    public var maxIndex: Double { Double(max(itemCount - 1, 0)) }

    /// What is drawn (rubber band applied past the ends).
    public var shown: Double { WheelPhysics.display(raw: raw, maxIndex: maxIndex) }

    /// Whole index closest to ``shown``, within `0...itemCount-1`.
    public var nearestIndex: Int {
        guard itemCount > 0 else { return 0 }
        return Int(min(max(shown.rounded(), 0), maxIndex))
    }

    public var isMoving: Bool { phase != .idle || isShifting }

    public var isShifting: Bool { shiftFrom != .max }

    var animationTarget: Int? { curve.map { Int($0.end) } }

    /// Index → fractional drawing index (list-edit shift applied).
    public func displayIndex(_ index: Int) -> Double {
        index >= shiftFrom ? Double(index) + shift.value(at: shiftTime) : Double(index)
    }

    // MARK: Input

    /// A finger landed: stop wherever the wheel is (no jump, no bounce).
    public mutating func catchNow() {
        guard itemCount > 0 else { return }
        curve = nil
        phase = .dragging
    }

    /// Moves the wheel by [delta] items of finger travel (travel / pitch, sign already applied):
    /// 1:1 inside the range, resisted by the rubber band past the ends.
    public mutating func drag(by delta: Double) {
        guard itemCount > 0, delta.isFinite else { return }
        if phase != .dragging { catchNow() }
        raw += delta
    }

    /// The finger lifted with [velocity] items per second; [pitch] is points per item (for the
    /// fling distance model, which works in points).
    public mutating func release(velocity: Double, pitch: Double) {
        guard itemCount > 0 else { return }
        let velocity = velocity.isFinite ? velocity : 0
        let natural = pitch.isFinite && pitch > 0 ? decay.distance(velocity: velocity * pitch) / pitch : 0
        start(WheelPhysics.planFling(from: raw, velocity: velocity, natural: natural, maxIndex: maxIndex))
    }

    /// Settles on the nearest index without a fling (a touch that did not drag).
    public mutating func settle() {
        guard itemCount > 0 else { return }
        start(WheelPhysics.settle(from: raw, velocity: 0, to: Double(nearestIndex)))
    }

    /// Springs to [index] (clamped), keeping the current velocity.
    public mutating func animate(to index: Int) {
        guard itemCount > 0 else { return }
        let target = clampedIndex(index)
        let v = curve?.velocity(at: curveTime) ?? 0
        start(WheelPhysics.settle(from: raw, velocity: v, to: target))
    }

    /// Jumps to [index] (clamped), stopping any motion.
    public mutating func snap(to index: Int) {
        stop(at: clampedIndex(index))
        shiftFrom = .max
    }

    private func clampedIndex(_ index: Int) -> Double {
        Double(min(max(index, 0), max(itemCount - 1, 0)))
    }

    private mutating func stop(at index: Double) {
        curve = nil
        phase = .idle
        raw = index
    }

    /// The list changed size. The position is clamped; motion continues toward a valid index.
    public mutating func setItemCount(_ count: Int, keepIndex index: Int? = nil) {
        itemCount = max(count, 0)
        if itemCount == 0 {
            snap(to: 0)
        } else if let index {
            stop(at: clampedIndex(index))
        } else if phase == .animating, let curve, curve.end > maxIndex || curve.end < 0 {
            animate(to: Int(min(max(curve.end.rounded(), 0), maxIndex)))
        } else if phase == .idle {
            raw = min(max(raw, 0), maxIndex)
        }
    }

    /// Items from [fromIndex] on are drawn [initialShift] items off and slide home on the settle
    /// spring (delete: `animateShift(i, 1)`; undo of item k: `animateShift(k + 1, -1)`).
    public mutating func animateShift(from fromIndex: Int, initialShift: Double) {
        guard itemCount > 0, fromIndex < itemCount, initialShift.isFinite else { return }
        let fromIndex = max(0, fromIndex)
        let carried = fromIndex == shiftFrom ? shift.value(at: shiftTime) : 0
        shiftFrom = fromIndex
        shift = SpringValue(initialShift + carried)
        shift.retarget(to: 0, at: 0)
        shiftTime = 0
    }

    // MARK: Time

    /// Advances by [dt] seconds. Returns true while anything still moves (keep the display link).
    @discardableResult
    public mutating func step(_ dt: Double) -> Bool {
        let dt = dt.isFinite ? max(0, dt) : 0
        if isShifting {
            shiftTime += dt
            if shift.isSettled(at: shiftTime) {
                shiftFrom = .max
                shift = SpringValue(0)
            }
        }
        if let curve, phase == .animating {
            curveTime += dt
            if curve.isFinished(at: curveTime) {
                raw = curve.end
                self.curve = nil
                phase = .idle
            } else {
                raw = curve.value(at: curveTime)
            }
        }
        return phase == .animating || isShifting
    }

    private mutating func start(_ newCurve: any MotionCurve) {
        guard !newCurve.isFinished(at: 0) else {
            stop(at: newCurve.end)
            return
        }
        curve = newCurve
        curveTime = 0
        phase = .animating
    }
}
