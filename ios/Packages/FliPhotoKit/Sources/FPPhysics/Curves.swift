import Foundation

/// A 1-D motion that starts at t = 0 (seconds). Port of Android `WheelCurve`.
public protocol MotionCurve: Sendable {
    /// Position at [t] seconds after the start.
    func value(at t: Double) -> Double
    func velocity(at t: Double) -> Double
    func isFinished(at t: Double) -> Bool
    /// Exact resting position.
    var end: Double { get }
}

/// Snapping fling: `x(t) = x0 + D·(1 − (1 − t/T)³)` with `T = 3·|D| / |v0|`.
///
/// Starts exactly at the release velocity, decelerates smoothly and lands on `x0 + D` with zero
/// velocity at a finite time. Close to Android's spline fling in distance and duration, stretched so
/// that it stops on a whole item.
public struct LandingCurve: MotionCurve {
    public let start: Double
    public let distance: Double
    /// Seconds, clamped to 0.05...4.
    public let duration: Double

    public init(start: Double, distance: Double, velocity: Double) {
        self.start = start
        self.distance = distance
        let raw = abs(velocity) > 0 ? 3 * abs(distance) / abs(velocity) : 4
        self.duration = min(max(raw, 0.05), 4)
    }

    public var end: Double { start + distance }

    public func value(at t: Double) -> Double {
        let u = min(max(t / duration, 0), 1)
        let r = 1 - u
        return start + distance * (1 - r * r * r)
    }

    public func velocity(at t: Double) -> Double {
        let u = min(max(t / duration, 0), 1)
        let r = 1 - u
        return 3 * distance * r * r / duration
    }

    public func isFinished(at t: Double) -> Bool { t >= duration }

    /// Time at which the curve passes [x] (between start and end).
    public func time(at x: Double) -> Double {
        guard distance != 0 else { return 0 }
        let f = min(max((x - start) / distance, 0), 1)
        return (1 - cbrt(1 - f)) * duration
    }
}

/// Damped spring (mass 1) from [start] with [velocity] toward [target]. 0 < zeta ≤ 1.
/// Port of Android `SpringCurve` (same finish thresholds).
public struct SpringCurve: MotionCurve {
    public let target: Double
    public let omega: Double
    public let zeta: Double
    private let e0: Double
    private let v0: Double
    private let underdamped: Bool
    private let wd: Double
    private let b: Double

    public init(start: Double, velocity: Double, target: Double, omega: Double, zeta: Double) {
        self.target = target
        self.omega = omega
        self.zeta = zeta
        self.e0 = start - target
        self.v0 = velocity
        self.underdamped = zeta < 0.999
        self.wd = underdamped ? omega * (1 - zeta * zeta).squareRoot() : 0
        self.b = underdamped ? (velocity + zeta * omega * (start - target)) / wd : velocity + omega * (start - target)
    }

    /// Spring from stiffness (mass 1) and damping ratio.
    public init(start: Double, velocity: Double, target: Double, stiffness: Double, dampingRatio: Double) {
        self.init(start: start, velocity: velocity, target: target, omega: stiffness.squareRoot(), zeta: min(max(dampingRatio, 0.05), 1))
    }

    public var end: Double { target }

    /// Displacement from the target.
    public func error(at t: Double) -> Double {
        if underdamped {
            return exp(-zeta * omega * t) * (e0 * cos(wd * t) + b * sin(wd * t))
        }
        return exp(-omega * t) * (e0 + b * t)
    }

    public func value(at t: Double) -> Double { target + error(at: t) }

    public func velocity(at t: Double) -> Double {
        if underdamped {
            let k = exp(-zeta * omega * t)
            let c = cos(wd * t)
            let s = sin(wd * t)
            return k * (-zeta * omega * (e0 * c + b * s) + (-e0 * wd * s + b * wd * c))
        }
        return exp(-omega * t) * (b - omega * (e0 + b * t))
    }

    public func isFinished(at t: Double) -> Bool {
        (t > 0.02 && abs(error(at: t)) < 0.0006 && abs(velocity(at: t)) < 0.02) || t > 3
    }
}

/// [first] until [switchAt] seconds, then [second] (whose own clock starts at the switch).
public struct ChainedCurve: MotionCurve {
    public let first: any MotionCurve
    public let switchAt: Double
    public let second: any MotionCurve

    public init(first: any MotionCurve, switchAt: Double, second: any MotionCurve) {
        self.first = first
        self.switchAt = switchAt
        self.second = second
    }

    public var end: Double { second.end }

    public func value(at t: Double) -> Double {
        t < switchAt ? first.value(at: t) : second.value(at: t - switchAt)
    }

    public func velocity(at t: Double) -> Double {
        t < switchAt ? first.velocity(at: t) : second.velocity(at: t - switchAt)
    }

    public func isFinished(at t: Double) -> Bool { t >= switchAt && second.isFinished(at: t - switchAt) }
}

/// A value that springs toward a target and can be retargeted at any time without a jump
/// (position and velocity carry over). Sample it from a display link.
///
///     var rotation = SpringValue(0, spring: .rotation)
///     rotation.retarget(to: .pi / 2, at: now)
///     layer.transform = ... rotation.value(at: now)
public struct SpringValue: Sendable {
    public private(set) var target: Double
    public let spring: SpringParameters
    private var curve: SpringCurve?
    private var startTime: Double = 0

    public init(_ value: Double, spring: SpringParameters = .settle) {
        self.target = value
        self.spring = spring
    }

    public func value(at time: Double) -> Double {
        guard let curve else { return target }
        let t = time - startTime
        return curve.isFinished(at: t) ? target : curve.value(at: t)
    }

    public func velocity(at time: Double) -> Double {
        guard let curve else { return 0 }
        let t = time - startTime
        return curve.isFinished(at: t) ? 0 : curve.velocity(at: t)
    }

    public func isSettled(at time: Double) -> Bool {
        guard let curve else { return true }
        return curve.isFinished(at: time - startTime)
    }

    /// Springs from wherever the value is at [time] toward [newTarget].
    public mutating func retarget(to newTarget: Double, at time: Double) {
        let x = value(at: time)
        let v = velocity(at: time)
        target = newTarget
        startTime = time
        curve = SpringCurve(start: x, velocity: v, target: newTarget, stiffness: spring.stiffness / spring.mass, dampingRatio: spring.dampingRatio)
    }

    /// Jumps to [value] with no motion.
    public mutating func snap(to value: Double) {
        target = value
        curve = nil
    }
}
