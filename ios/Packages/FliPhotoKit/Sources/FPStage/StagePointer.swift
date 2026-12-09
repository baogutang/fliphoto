import CoreGraphics
import Foundation

// Trackpad, mouse and hardware keyboard input for the engine views (iPad).
//
// A trackpad two-finger swipe and a mouse wheel arrive as scroll events, not touches: a
// `UIPanGestureRecognizer` sees them only when its `allowedScrollTypesMask` allows them, and then
// with `numberOfTouches == 0`. Translations are already "content follows the fingers", the same
// sign as a finger drag (the system applies the natural-scrolling setting).
// The pure parts below decide what a scroll sequence or a key press means and are tested on macOS.

/// Recognizes scroll sequences that only continue the momentum of the previous one.
///
/// UIKit ends a trackpad pan when the fingers lift. Should the momentum that follows reach the
/// recognizer as further sequences, each would begin within a frame or two of the previous end,
/// moving the same way. A person who lifts and swipes again needs far longer than ``window``.
public struct ScrollMomentumGate: Sendable, Equatable {
    /// Seconds after a sequence ends during which a new one in the same direction is momentum.
    public static let window: Double = 0.15

    private var lastEnd: Double?
    private var lastDirection = 0

    public init() {}

    /// A scroll sequence begins at [time], moving along the gated axis by [direction] (the sign of
    /// its translation). False when it is momentum and must be ignored until it ends.
    public mutating func begin(at time: Double, direction: Double) -> Bool {
        let sign = Self.sign(direction)
        guard let lastEnd, sign != 0, sign == lastDirection else { return true }
        let gap: Double = time - lastEnd
        return gap < 0 || gap > Self.window
    }

    /// Every sequence that began (accepted or not) ends here, so a chain of momentum stays ignored.
    public mutating func end(at time: Double, direction: Double) {
        let sign = Self.sign(direction)
        lastEnd = time
        if sign != 0 { lastDirection = sign }
    }

    private static func sign(_ value: Double) -> Int {
        if value > 0 { return 1 }
        if value < 0 { return -1 }
        return 0
    }
}

/// Applies ``ScrollMomentumGate`` to one pan recognizer that serves both fingers and the trackpad:
/// finger sequences always pass, momentum-only scroll sequences are swallowed whole.
public struct ScrollSequenceFilter: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case began, changed, ended }

    private var gate = ScrollMomentumGate()
    private var scrolling = false
    private var swallowing = false

    public init() {}

    /// False when this callback belongs to a swallowed sequence. [direction] is the translation
    /// along the gated axis; [scrolling] tells a scroll sequence from a finger (read on `.began`).
    public mutating func admit(_ phase: Phase, scrolling isScroll: Bool, direction: Double, time: Double) -> Bool {
        switch phase {
        case .began:
            if scrolling { gate.end(at: time, direction: direction) }
            scrolling = isScroll
            swallowing = isScroll && !gate.begin(at: time, direction: direction)
            return !swallowing
        case .changed:
            return !swallowing
        case .ended:
            if scrolling { gate.end(at: time, direction: direction) }
            let admitted = !swallowing
            scrolling = false
            swallowing = false
            return admitted
        }
    }
}

/// Turns the events of a discrete scroll (a mouse wheel) into single steps: one notch, one step.
/// A free-spinning wheel or several events for one notch are throttled to one step per ``interval``.
public struct ScrollStepper: Sendable, Equatable {
    /// Shortest time between two steps in the same direction.
    public static let interval: Double = 0.16
    /// Movement (points) below which an event is not a notch.
    public static let threshold: Double = 0.5

    private var lastTime: Double?
    private var lastStep = 0

    public init() {}

    /// One event moved the content by [delta] points along the wheel's axis (negative = up or
    /// left, i.e. the reader moves forward). Returns +1 (next), -1 (previous) or 0.
    public mutating func step(delta: Double, at time: Double) -> Int {
        guard abs(delta) >= Self.threshold else { return 0 }
        let step = delta < 0 ? 1 : -1
        if let lastTime, step == lastStep {
            let elapsed: Double = time - lastTime
            if elapsed >= 0, elapsed < Self.interval { return 0 }
        }
        lastTime = time
        lastStep = step
        return step
    }

    /// The axis delta of a 2-D scroll event: the larger component (Shift turns a mouse wheel sideways).
    public static func dominant(_ delta: CGVector) -> Double {
        let dx = Double(delta.dx)
        let dy = Double(delta.dy)
        return abs(dx) > abs(dy) ? dx : dy
    }
}

/// Replays a continuous scroll sequence as a single finger: it lands where the pointer is and
/// moves with the scroll translation, so a touch-driven engine (the book) follows a trackpad
/// exactly as it follows a finger, momentum gate included.
public struct ScrollDrag: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        /// The synthetic finger lands (touch down).
        case begin(CGPoint)
        case move(CGPoint)
        /// The fingers lifted ([cancelled] = false) or the sequence was cancelled.
        case end(velocity: CGVector, cancelled: Bool)
    }

    public enum Axis: Sendable, Equatable { case horizontal, vertical }

    public let axis: Axis
    private var gate = ScrollMomentumGate()
    private var sequence = false
    private var origin: CGPoint?

    public init(axis: Axis) {
        self.axis = axis
    }

    /// The synthetic finger is down.
    public var isActive: Bool { origin != nil }

    /// `.began` of a scroll pan. [location] is the recognizer's location (pointer + translation).
    public mutating func began(location: CGPoint, translation: CGVector, time: Double) -> [Event] {
        if sequence { _ = ended(translation: translation, velocity: .zero, time: time) }
        sequence = true
        guard gate.begin(at: time, direction: along(translation)) else { return [] }
        let start = CGPoint(x: location.x - translation.dx, y: location.y - translation.dy)
        origin = start
        return [.begin(start), .move(point(translation))]
    }

    public func changed(translation: CGVector) -> [Event] {
        guard origin != nil else { return [] }
        return [.move(point(translation))]
    }

    /// `.ended`: the last movement, then the release with the recognizer's velocity.
    public mutating func ended(translation: CGVector, velocity: CGVector, time: Double) -> [Event] {
        guard sequence else { return [] }
        sequence = false
        gate.end(at: time, direction: along(translation))
        guard origin != nil else { return [] }
        let events: [Event] = [.move(point(translation)), .end(velocity: velocity, cancelled: false)]
        origin = nil
        return events
    }

    /// `.cancelled` / `.failed`.
    public mutating func cancelled(translation: CGVector, time: Double) -> [Event] {
        guard sequence else { return [] }
        sequence = false
        gate.end(at: time, direction: along(translation))
        guard origin != nil else { return [] }
        origin = nil
        return [.end(velocity: .zero, cancelled: true)]
    }

    /// The engine turned the drag down (e.g. it went the wrong way): ignore the rest of the sequence.
    public mutating func abandon() {
        origin = nil
    }

    private func point(_ translation: CGVector) -> CGPoint {
        guard let origin else { return .zero }
        return CGPoint(x: origin.x + translation.dx, y: origin.y + translation.dy)
    }

    private func along(_ translation: CGVector) -> Double {
        Double(axis == .horizontal ? translation.dx : translation.dy)
    }
}

/// What a hardware key asks of the screen in front.
public enum StageKeyCommand: Sendable, Hashable {
    public enum Axis: Sendable, Hashable { case horizontal, vertical }

    /// An arrow key: -1 = left / up (previous), +1 = right / down (next).
    case step(Axis, Int)
    /// Space or Return: open the selected item.
    case activate
    /// Escape: back one level.
    case back

    /// HID usages (`UIKeyboardHIDUsage` raw values).
    public enum Usage {
        public static let returnOrEnter = 0x28
        public static let escape = 0x29
        public static let spacebar = 0x2C
        public static let rightArrow = 0x4F
        public static let leftArrow = 0x50
        public static let downArrow = 0x51
        public static let upArrow = 0x52
        public static let keypadEnter = 0x58
    }

    /// The command for a key press without ⌘ / ⌥ / ⌃ (those stay with the system and menus).
    /// Shift is tolerated for the arrows only.
    public static func command(usage: Int, shift: Bool = false, otherModifiers: Bool = false) -> StageKeyCommand? {
        guard !otherModifiers else { return nil }
        switch usage {
        case Usage.leftArrow: return .step(.horizontal, -1)
        case Usage.rightArrow: return .step(.horizontal, 1)
        case Usage.upArrow: return .step(.vertical, -1)
        case Usage.downArrow: return .step(.vertical, 1)
        case Usage.spacebar, Usage.returnOrEnter, Usage.keypadEnter: return shift ? nil : .activate
        case Usage.escape: return shift ? nil : .back
        default: return nil
        }
    }

    /// The step this command makes on a screen that moves along [axes]; nil when it does not apply.
    public func step(along axes: Set<Axis>) -> Int? {
        guard case let .step(axis, delta) = self, axes.contains(axis) else { return nil }
        return delta
    }
}

#if canImport(UIKit)
import UIKit

public extension UIPanGestureRecognizer {
    /// A pan that receives only scroll events of [types] (trackpad: `.continuous`, mouse wheel:
    /// `.discrete`), never touches, so it cannot disturb a finger gesture.
    static func scrollOnly(_ types: UIScrollTypeMask, target: Any?, action: Selector?) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer(target: target, action: action)
        pan.allowedScrollTypesMask = types
        pan.allowedTouchTypes = []
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        return pan
    }

    /// The current sequence comes from a trackpad or mouse wheel (scroll events carry no touches).
    /// Read it on `.began`; at `.ended` a finger pan also has no touches left.
    var isScrolling: Bool { numberOfTouches == 0 }

    /// Runs [filter] for the current state. False = this callback continues trackpad momentum and
    /// must be ignored. [axis] is the one whose direction the gate compares (nil: the larger one).
    func admit(_ filter: inout ScrollSequenceFilter, axis: ScrollDrag.Axis?) -> Bool {
        let phase: ScrollSequenceFilter.Phase
        switch state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended, .cancelled, .failed: phase = .ended
        default: return true
        }
        let moved: CGPoint = translation(in: view)
        let direction: Double
        switch axis {
        case .horizontal: direction = Double(moved.x)
        case .vertical: direction = Double(moved.y)
        case nil: direction = ScrollStepper.dominant(CGVector(dx: moved.x, dy: moved.y))
        }
        return filter.admit(phase, scrolling: isScrolling, direction: direction, time: CACurrentMediaTime())
    }
}

public extension CGPoint {
    /// The point as a vector (recognizer translations and velocities are points).
    var stageVector: CGVector { CGVector(dx: x, dy: y) }
}
#endif
