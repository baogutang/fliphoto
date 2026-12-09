import Foundation

/// The time-dependent math of the page-turn engine. Port of the pure parts of Android
/// `book/BookState.kt` (the leaf state machine itself belongs to `FPBook`).
///
/// Units: leaf position p ∈ [0, 1] (0 = lying on the right, 1 = lying on the left), seconds,
/// p per second.
public enum BookMotion {
    /// Programmatic turns (tap on a neighbour, autoplay, index jump), per leaf.
    public static let programmaticSingle: Double = 0.320
    public static let programmaticRiffle: Double = 0.260
    public static let programmaticStagger: Double = 0.045
    /// Total stagger budget of one programmatic riffle (stagger = min(45 ms, 380 ms / n)).
    public static let programmaticStaggerBudget: Double = 0.380

    /// Landing slope of a flight, in units of its distance (≈ 40% of its top speed).
    public static let landSlope: Double = 0.55

    /// Sound / haptic strength of a leaf falling back where it was lifted from.
    public static let returnStrength: Double = 0.25

    /// Grey a landed half keeps for a moment, fading out.
    public static let landDim: Double = 0.065
    public static let landFade: Double = 0.10

    /// Flight time for the remaining distance [distance] (leaf positions) and the release speed
    /// toward the target [velocityToward] (p/s), bounded by `Motion.flipMin...flipMax`.
    /// Short remaining distances may go quicker than flipMin so a fling never brakes.
    public static func flightDuration(distance: Double, velocityToward: Double) -> Double {
        let dist = min(max(distance, 0), 1)
        let base = Motion.flipMax * dist.squareRoot()
        let byVelocity = velocityToward > 0.05 ? 2.6 * distance / velocityToward : .greatestFiniteMagnitude
        let lo = max(0.040, Motion.flipMin * dist)
        return min(max(min(base, byVelocity), lo), Motion.flipMax)
    }

    /// Duration of a programmatic turn of one leaf covering [distance].
    public static func programmaticDuration(distance: Double, riffle: Bool) -> Double {
        (riffle ? programmaticRiffle : programmaticSingle) * max(distance, 0.35)
    }

    /// Delay between consecutive leaves of a programmatic riffle of [count] leaves.
    public static func programmaticStagger(count: Int) -> Double {
        count <= 0 ? 0 : min(programmaticStagger, programmaticStaggerBudget / Double(count))
    }

    /// Landing speed (p/s) → 0...1 strength for sound and haptics: a slow release lands at ~0.9
    /// (0.3), a tap turn at ~1.7 (0.68), a fling at 2.4 and more (1).
    public static func landStrength(speed: Double) -> Double {
        0.3 + 0.7 * min(max((speed - 0.9) / 1.5, 0), 1)
    }

    /// Settle spring around 0 with the stage constants (boundary lift falling back).
    /// Returns position and velocity at [t].
    public static func settleSpring(x0: Double, v0: Double, t: Double) -> (x: Double, v: Double) {
        let w = Motion.settleStiffness.squareRoot()
        let z = Motion.settleDamping
        let wd = w * (1 - z * z).squareRoot()
        let c2 = (v0 + z * w * x0) / wd
        let e = exp(-z * w * t)
        let x = e * (x0 * cos(wd * t) + c2 * sin(wd * t))
        let v = e * (v0 * cos(wd * t) - (z * w * c2 + wd * x0) * sin(wd * t))
        return (x, v)
    }
}

/// The flight of one leaf from where it is to a side: a cubic Hermite curve from p0 (slope m0, the
/// release speed) to the target (slope m1, still moving when it lands). Port of Android
/// `BookState.Leaf.startFlight` / `advanceFlight`.
public struct LeafFlight: Hashable, Sendable {
    public let from: Double
    /// 0 (right) or 1 (left).
    public let target: Int
    /// Seconds (at least 1 ns).
    public let duration: Double
    /// Hermite tangents, in p (already multiplied by the distance).
    public let m0: Double
    public let m1: Double

    /// - Parameters:
    ///   - from: leaf position now.
    ///   - target: 1 = land on the left, 0 = on the right.
    ///   - velocity: current leaf velocity (p/s). Ignored when [delayed] (a staggered leaf starts from still).
    ///   - duration: flight time, seconds (`BookMotion.flightDuration` or `programmaticDuration`).
    public init(from: Double, target: Int, velocity: Double, duration: Double, delayed: Bool = false) {
        self.from = from
        self.target = target
        self.duration = max(duration, 1e-9)
        let dist = Double(target) - from
        let ad = abs(dist)
        if ad < 1e-5 {
            m0 = 0
            m1 = 0
            return
        }
        let sgn: Double = dist > 0 ? 1 : -1
        // Start slope matches the release speed (0 from rest: the leaf speeds up from still).
        let a = min(max((delayed ? 0 : velocity * self.duration) * sgn / ad, -0.4), 2.6)
        // End slope: the leaf is still moving when it lands (about 40% of its top speed).
        var b = min(max(BookMotion.landSlope, 0.4 * a), 1.3)
        let r = a * a + b * b
        if r > 9 { b *= 3 / r.squareRoot() } // keep the curve from overshooting
        m0 = a * dist
        m1 = b * dist
    }

    /// Normalised time s ∈ [0, 1] for [elapsed] seconds since the flight started.
    public func progress(elapsed: Double) -> Double { min(max(elapsed / duration, 0), 1) }

    /// Leaf position at normalised time [s] (clamped to 0...1).
    public func position(at s: Double) -> Double {
        let s2 = s * s
        let s3 = s2 * s
        let p1 = Double(target)
        let p = (2 * s3 - 3 * s2 + 1) * from + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * p1 + (s3 - s2) * m1
        return min(max(p, 0), 1)
    }

    /// Leaf velocity (p/s) at normalised time [s].
    public func velocity(at s: Double) -> Double {
        let s2 = s * s
        let p1 = Double(target)
        let dp = (6 * s2 - 6 * s) * from + (3 * s2 - 4 * s + 1) * m0 + (-6 * s2 + 6 * s) * p1 + (3 * s2 - 2 * s) * m1
        return dp / duration
    }

    /// Speed when it lands (p/s), for [BookMotion.landStrength].
    public var landingSpeed: Double { abs(m1) / duration }
}

/// After a leaf lands, the side it landed on is pressed flat by a little for a moment (1°...1.5°,
/// deepest after ~30 ms, ~120 ms in all) and keeps a grey that fades. Critically damped, so landings in
/// quick succession add up without a jump. Port of Android `BookState.settle / advanceSettle`.
public struct LandingPress: Hashable, Sendable {
    public static let minimum: Double = 0.0175
    public static let maximum: Double = 0.026
    public static let omega: Double = 34
    public static let endTime: Double = 0.12

    /// Extra flattening, radians (≥ 0 while pressed).
    public private(set) var press: Double = 0
    public private(set) var velocity: Double = 0
    /// Grey of the landed half, 0...[BookMotion.landDim].
    public private(set) var dim: Double = 0
    public private(set) var isActive = false
    private var started: Double = 0
    private var last: Double = 0
    private var dimAmplitude: Double = 0

    public init() {}

    /// A leaf landed at [time] with [strength] (0...1); [dim] is the grey to show (0 for a leaf
    /// falling back where it came from).
    public mutating func land(at time: Double, strength: Double, dim newDim: Double) {
        if !isActive {
            press = 0
            velocity = 0
            last = time
        }
        isActive = true
        started = time
        let amplitude = Self.minimum + (Self.maximum - Self.minimum) * strength
        // An impulse v gives a peak of v / (ω e) after 1/ω.
        velocity = max(velocity, 0) + amplitude * Self.omega * M_E
        dimAmplitude = max(newDim, dim)
        dim = dimAmplitude
    }

    /// Advances to [time]. Returns false once the press has fully settled (nothing left to draw).
    @discardableResult
    public mutating func advance(to time: Double) -> Bool {
        guard isActive else { return false }
        let dt = min(max(time - last, 0), 0.05)
        last = time
        let w = Self.omega
        let x0 = press
        let v0 = velocity
        let e = exp(-w * dt)
        press = (x0 + (v0 + w * x0) * dt) * e
        velocity = (v0 - w * (v0 + w * x0) * dt) * e
        let t = time - started
        let f = min(max(1 - t / BookMotion.landFade, 0), 1)
        dim = dimAmplitude * f * f
        if t > Self.endTime, abs(press) < 0.0004 {
            press = 0
            velocity = 0
            dim = 0
            isActive = false
        }
        return isActive
    }
}
