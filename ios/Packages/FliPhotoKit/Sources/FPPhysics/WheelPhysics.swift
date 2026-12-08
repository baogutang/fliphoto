import Foundation

/// Wheel motion in item units (1.0 = one item) and seconds. Port of Android `WheelPhysics`.
///
/// Positions here are "raw": inside `0...maxIndex` raw equals what is shown; beyond the ends the
/// shown position is [rubber] of the raw one, so a drag or a spring past the end feels like
/// pressing into something soft.
public enum WheelPhysics {

    /// Rubber band: initial resistance (shown / dragged) past either end.
    public static let rubberSlope: Double = 0.35
    /// Rubber band: the shown overscroll never exceeds this many items.
    public static let rubberLimit: Double = 2

    /// Shown overscroll for a raw overscroll [over] ≥ 0. Slope [rubberSlope] at 0, saturates at [rubberLimit].
    public static func rubber(_ over: Double) -> Double {
        rubberLimit * (1 - 1 / (over * rubberSlope / rubberLimit + 1))
    }

    /// Inverse of [rubber].
    public static func unrubber(_ shown: Double) -> Double {
        let s = min(max(shown, 0), rubberLimit * 0.999)
        return (rubberLimit / rubberSlope) * (1 / (1 - s / rubberLimit) - 1)
    }

    /// Raw → shown position for a wheel whose valid range is `0...maxIndex`.
    public static func display(raw: Double, maxIndex: Double) -> Double {
        if raw < 0 { return -rubber(-raw) }
        if raw > maxIndex { return maxIndex + rubber(raw - maxIndex) }
        return raw
    }

    /// Shown → raw position (inverse of [display]).
    public static func undisplay(shown: Double, maxIndex: Double) -> Double {
        if shown < 0 { return -unrubber(-shown) }
        if shown > maxIndex { return maxIndex + unrubber(shown - maxIndex) }
        return shown
    }

    /// Spring used to come to rest on a detent.
    public static func settle(
        from x0: Double, velocity v0: Double, to target: Double,
        stiffness: Double = Motion.settleStiffness, damping: Double = Motion.settleDamping
    ) -> SpringCurve {
        SpringCurve(start: x0, velocity: v0, target: target, omega: stiffness.squareRoot(), zeta: min(max(damping, 0.05), 1))
    }

    /// Plans the motion after the finger lifts.
    ///
    /// - Parameters:
    ///   - x0: raw position at release
    ///   - v0: velocity at release, items per second (positive = toward higher indices)
    ///   - natural: distance (items, signed like the fling) a free fling would travel
    ///     (`FlingDecay.distance(velocity:)` of the finger velocity, converted to items)
    ///   - maxIndex: last valid index (0 for one item)
    public static func planFling(
        from x0: Double,
        velocity v0: Double,
        natural: Double,
        maxIndex: Double,
        stiffness: Double = Motion.settleStiffness,
        damping: Double = Motion.settleDamping
    ) -> any MotionCurve {
        // Released past an end: go back unless flung clearly back into range.
        if x0 < 0 || x0 > maxIndex {
            let bound = min(max(x0, 0), maxIndex)
            let inward = sign(bound - x0)
            if sign(v0) != inward || abs(v0) < 1.5 {
                return settle(from: x0, velocity: v0, to: bound, stiffness: stiffness, damping: damping)
            }
        }

        let naturalEnd = x0 + natural
        let target = roundHalfUp(naturalEnd)
        let clamped = min(max(target, 0), maxIndex)

        if target == clamped {
            let dist = target - x0
            // Short hops and anything pointing against the fling settle on the spring.
            if abs(dist) >= 1.5, sign(dist) == sign(v0), abs(v0) > 0.5 {
                return LandingCurve(start: x0, distance: dist, velocity: v0)
            }
            return settle(from: x0, velocity: v0, to: target, stiffness: stiffness, damping: damping)
        }

        // The free fling would run past an end. Fly the natural curve until the end, then let the
        // spring (shown through the rubber band) absorb what is left.
        let toBound = clamped - x0
        if abs(toBound) < 0.5 || sign(toBound) != sign(v0) || abs(v0) <= 0.5 {
            return settle(from: x0, velocity: v0, to: clamped, stiffness: stiffness, damping: damping)
        }
        let flight = LandingCurve(start: x0, distance: natural, velocity: v0)
        let tHit = flight.time(at: clamped)
        let vHit = flight.velocity(at: tHit)
        return ChainedCurve(first: flight, switchAt: tHit, second: settle(from: clamped, velocity: vHit, to: clamped, stiffness: stiffness, damping: 1))
    }

    /// Kotlin `Float.sign`: −1, 0 or 1.
    @inline(__always) static func sign(_ x: Double) -> Double { x > 0 ? 1 : (x < 0 ? -1 : 0) }

    /// Kotlin `roundToInt()` = `Math.round`: `floor(x + 0.5)` (halves go toward +∞, so −2.5 → −2).
    @inline(__always) static func roundHalfUp(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
}
