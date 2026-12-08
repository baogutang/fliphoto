import Foundation

/// Motion constants shared by every engine. Same numbers as Android `Stage.kt`.
/// (`FPStage.Stage.Motion` re-exports them for UI code.)
public enum Motion {
    /// Spring used when something settles onto a detent (wheel snap, card return). Mass 1.
    public static let settleStiffness: Double = 320
    /// Damping ratio of the settle spring.
    public static let settleDamping: Double = 0.86

    /// Page turn completion time bounds, seconds (velocity-scaled between the two).
    public static let flipMin: Double = 0.220
    public static let flipMax: Double = 0.380

    /// Landscape content rotation spring (Android `animateStageRotation`).
    public static let rotationStiffness: Double = 180
    public static let rotationDamping: Double = 0.82

    /// Press feedback of the chrome controls.
    public static let pressStiffness: Double = 600
    public static let pressDamping: Double = 0.7

    /// Transitions and enter/exit animations stay inside this range (00-COMMON 动效规则).
    public static let transitionMin: Double = 0.220
    public static let transitionMax: Double = 0.520
}

/// A damped spring described the Android way (stiffness, damping ratio, mass 1), converted to
/// what Core Animation and SwiftUI want.
public struct SpringParameters: Hashable, Sendable {
    public var stiffness: Double
    public var dampingRatio: Double
    public var mass: Double

    public init(stiffness: Double, dampingRatio: Double, mass: Double = 1) {
        self.stiffness = stiffness
        self.dampingRatio = dampingRatio
        self.mass = mass
    }

    public static let settle = SpringParameters(stiffness: Motion.settleStiffness, dampingRatio: Motion.settleDamping)
    public static let rotation = SpringParameters(stiffness: Motion.rotationStiffness, dampingRatio: Motion.rotationDamping)
    public static let press = SpringParameters(stiffness: Motion.pressStiffness, dampingRatio: Motion.pressDamping)

    /// Undamped angular frequency ω = √(k/m).
    public var omega: Double { (stiffness / mass).squareRoot() }

    /// Viscous damping coefficient c = 2ζ√(km) (`CASpringAnimation.damping`).
    public var dampingCoefficient: Double { 2 * dampingRatio * (stiffness * mass).squareRoot() }

    /// Period of the undamped oscillation, 2π/ω (SwiftUI `.spring(response:dampingFraction:)`).
    public var response: Double { 2 * Double.pi / omega }

    /// Time until the spring is within [epsilon] (fraction of the distance) of rest, ignoring
    /// oscillation: −ln(ε)/(ζω). Useful as a `CASpringAnimation.duration`.
    public func settlingTime(epsilon: Double = 0.001) -> Double {
        -log(epsilon) / (max(dampingRatio, 0.05) * omega)
    }
}
