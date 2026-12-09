import Foundation

/// How far a free fling travels. The wheel asks this for its "natural" stop before snapping.
///
/// Default is a port of Android's spline decay (`rememberSplineBasedDecay` → `FlingCalculator`,
/// scroll friction 0.015), which the Android wheel was tuned with. It is scale-free in the length
/// unit when density matches the unit: give it points and density 1 (an iOS point is ~1 dp).
///
/// `.scrollView` is UIKit's `UIScrollView` deceleration (rate per ms), offered if the iOS feel is
/// preferred after trying both on a device.
public enum FlingDecay: Sendable, Hashable {
    case androidSpline(friction: Double = 0.015, density: Double = 1)
    /// `UIScrollView.DecelerationRate.normal.rawValue` = 0.998, `.fast` = 0.99.
    case scrollView(rate: Double = 0.998)

    public static let `default`: FlingDecay = .androidSpline()

    /// Signed travel for a release [velocity] (length units per second).
    public func distance(velocity: Double) -> Double {
        guard velocity != 0 else { return 0 }
        switch self {
        case let .androidSpline(friction, density):
            let coefficient = AndroidSpline.physicalCoefficient(density: density)
            let l = AndroidSpline.deceleration(velocity: velocity, friction: friction * coefficient)
            let decelMinusOne = AndroidSpline.decelerationRate - 1
            let d = friction * coefficient * exp(AndroidSpline.decelerationRate / decelMinusOne * l)
            return velocity > 0 ? d : -d
        case let .scrollView(rate):
            // v·d/(1−d) per ms → per second the travel is v/1000 · d/(1−d).
            return velocity / 1000 * rate / (1 - rate)
        }
    }

    /// Seconds until a free fling stops (informational; the wheel uses its own landing curve).
    public func duration(velocity: Double) -> Double {
        guard velocity != 0 else { return 0 }
        switch self {
        case let .androidSpline(friction, density):
            let coefficient = AndroidSpline.physicalCoefficient(density: density)
            let l = AndroidSpline.deceleration(velocity: velocity, friction: friction * coefficient)
            return exp(l / (AndroidSpline.decelerationRate - 1))
        case let .scrollView(rate):
            // Until the speed falls under 0.5 units/s.
            let v = abs(velocity)
            guard v > 0.5 else { return 0 }
            return log(0.5 / v) / (1000 * log(rate))
        }
    }

    private enum AndroidSpline {
        static let decelerationRate = log(0.78) / log(0.9)
        static let inflection = 0.35
        static let gravityEarth = 9.80665
        static let inchesPerMeter = 39.37

        static func physicalCoefficient(density: Double) -> Double {
            gravityEarth * inchesPerMeter * density * 160 * 0.84
        }

        static func deceleration(velocity: Double, friction: Double) -> Double {
            log(inflection * abs(velocity) / friction)
        }
    }
}
