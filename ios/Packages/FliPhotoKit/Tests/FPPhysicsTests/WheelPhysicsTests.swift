import Foundation
import Testing
@testable import FPPhysics

/// Expected values are worked out by hand from the Kotlin formulas (see the comments).
@Suite("WheelPhysics: rubber band")
struct RubberTests {
    @Test func rubberShape() {
        #expect(WheelPhysics.rubber(0) == 0)
        // 2·(1 − 1/(0.35/2 + 1)) = 0.297872…
        #expect(abs(WheelPhysics.rubber(1) - 0.2978723404) < 1e-9)
        // Slope at 0 is the rubber slope.
        #expect(abs(WheelPhysics.rubber(1e-6) / 1e-6 - 0.35) < 1e-5)
        // Saturates below the limit.
        #expect(WheelPhysics.rubber(1_000) < 2)
        #expect(WheelPhysics.rubber(1_000) > 1.98)
    }

    @Test func unrubberIsInverse() {
        for x in [0.0, 0.1, 0.5, 1, 3, 10] {
            #expect(abs(WheelPhysics.unrubber(WheelPhysics.rubber(x)) - x) < 1e-9)
        }
    }

    @Test func displayAndUndisplay() {
        #expect(WheelPhysics.display(raw: 3, maxIndex: 5) == 3)
        #expect(abs(WheelPhysics.display(raw: -1, maxIndex: 5) + 0.2978723404) < 1e-9)
        #expect(abs(WheelPhysics.display(raw: 6, maxIndex: 5) - 5.2978723404) < 1e-9)
        for raw in [-3.0, -0.2, 0, 2.5, 5, 5.4, 9] {
            let shown = WheelPhysics.display(raw: raw, maxIndex: 5)
            #expect(abs(WheelPhysics.undisplay(shown: shown, maxIndex: 5) - raw) < 1e-9)
        }
    }
}

@Suite("Curves")
struct CurveTests {
    @Test func landingCurve() {
        // T = 3·|D|/|v0| = 3·6/12 = 1.5 s
        let c = LandingCurve(start: 0, distance: 6, velocity: 12)
        #expect(c.duration == 1.5)
        #expect(c.value(at: 0) == 0)
        #expect(c.velocity(at: 0) == 12) // starts at the release velocity
        #expect(c.value(at: 0.75) == 5.25) // 6·(1 − 0.5³)
        #expect(c.value(at: 1.5) == 6)
        #expect(c.velocity(at: 1.5) == 0)
        #expect(c.isFinished(at: 1.5))
        #expect(!c.isFinished(at: 1.49))
        #expect(abs(c.time(at: 5.25) - 0.75) < 1e-12)
        #expect(c.end == 6)
    }

    @Test func landingCurveDurationIsClamped() {
        #expect(LandingCurve(start: 0, distance: 0.01, velocity: 100).duration == 0.05)
        #expect(LandingCurve(start: 0, distance: 100, velocity: 1).duration == 4)
    }

    @Test func springStartsWhereItIsAndSettles() {
        for v0 in [0.0, 5, -8] {
            let s = SpringCurve(start: 1, velocity: v0, target: 0, stiffness: 320, dampingRatio: 0.86)
            #expect(abs(s.value(at: 0) - 1) < 1e-12)
            #expect(abs(s.velocity(at: 0) - v0) < 1e-9)
            #expect(abs(s.value(at: 1.5)) < 0.001)
            #expect(s.isFinished(at: 3.01))
        }
    }

    @Test func criticallyDampedSpring() {
        let s = SpringCurve(start: 2, velocity: 0, target: 1, omega: 10, zeta: 1)
        #expect(abs(s.value(at: 0) - 2) < 1e-12)
        #expect(abs(s.velocity(at: 0)) < 1e-12)
        // e(t) = e^{−ωt}(e0 + (ω e0) t) at t = 0.1: e^{−1}(1 + 1) = 0.7357…
        #expect(abs(s.error(at: 0.1) - 2 * exp(-1.0)) < 1e-12)
        // Never overshoots.
        for i in 0..<300 { #expect(s.value(at: Double(i) / 100) >= 1 - 1e-12) }
    }

    @Test func numericVelocityMatchesDerivative() {
        let s = SpringCurve(start: 0.3, velocity: -2, target: 4, stiffness: 320, dampingRatio: 0.86)
        for t in [0.01, 0.1, 0.3] {
            let numeric = (s.value(at: t + 1e-6) - s.value(at: t - 1e-6)) / 2e-6
            #expect(abs(numeric - s.velocity(at: t)) < 1e-5)
        }
    }

    @Test func chainedCurveSwitchesClock() {
        let a = LandingCurve(start: 0, distance: 10, velocity: 20)
        let b = SpringCurve(start: 5, velocity: 0, target: 5, omega: 10, zeta: 1)
        let c = ChainedCurve(first: a, switchAt: 0.2, second: b)
        #expect(c.value(at: 0.1) == a.value(at: 0.1))
        #expect(c.value(at: 0.3) == b.value(at: 0.1))
        #expect(c.end == 5)
        #expect(!c.isFinished(at: 0.1))
    }

    @Test func springValueRetargetsWithoutJump() {
        var v = SpringValue(0, spring: .rotation)
        v.retarget(to: 1, at: 10)
        let mid = v.value(at: 10.1)
        #expect(mid > 0 && mid < 1.2)
        let vel = v.velocity(at: 10.1)
        v.retarget(to: -1, at: 10.1)
        #expect(abs(v.value(at: 10.1) - mid) < 1e-12)
        #expect(abs(v.velocity(at: 10.1) - vel) < 1e-9)
        #expect(v.isSettled(at: 20))
        #expect(v.value(at: 20) == -1)
        v.snap(to: 3)
        #expect(v.value(at: 0) == 3)
    }

    @Test func springParameters() {
        let s = SpringParameters.settle
        #expect(abs(s.omega - 17.888543820) < 1e-8)
        #expect(abs(s.response - 0.351240) < 1e-6) // 2π/√320
        #expect(abs(s.dampingCoefficient - 30.768295) < 1e-5) // 2·0.86·√320
    }
}

@Suite("WheelPhysics.planFling")
struct PlanFlingTests {
    @Test func releasedPastStartGoesBack() {
        let c = WheelPhysics.planFling(from: -0.5, velocity: -3, natural: -1, maxIndex: 10)
        #expect(c is SpringCurve)
        #expect(c.end == 0)
    }

    @Test func releasedPastEndButFlungInwardContinues() {
        // naturalEnd = 5.5 − 3 = 2.5 → Math.round → 3; distance −2.5 → landing curve.
        let c = WheelPhysics.planFling(from: 5.5, velocity: -4, natural: -3, maxIndex: 5)
        #expect(c is LandingCurve)
        #expect(c.end == 3)
    }

    @Test func longFlingLandsOnRoundedNaturalStop() {
        let c = WheelPhysics.planFling(from: 2, velocity: 10, natural: 6.3, maxIndex: 20)
        #expect(c is LandingCurve)
        #expect(c.end == 8)
        #expect(abs(c.velocity(at: 0) - 10) < 1e-9) // continuous with the finger
    }

    @Test func shortHopSettlesOnSpring() {
        let c = WheelPhysics.planFling(from: 2, velocity: 1, natural: 0.4, maxIndex: 20)
        #expect(c is SpringCurve)
        #expect(c.end == 2)
        let back = WheelPhysics.planFling(from: 2.4, velocity: -0.3, natural: -0.1, maxIndex: 20)
        #expect(back.end == 2)
    }

    @Test func flingPastEndFliesThenSprings() {
        let c = WheelPhysics.planFling(from: 2, velocity: 10, natural: 6.3, maxIndex: 5)
        let chained = try! #require(c as? ChainedCurve)
        #expect(chained.end == 5)
        // At the switch the flight is exactly at the end.
        #expect(abs(chained.first.value(at: chained.switchAt) - 5) < 1e-9)
        #expect(chained.second.velocity(at: 0) > 0) // carries its speed into the rubber band
    }

    @Test func halfwayRoundsUpLikeKotlin() {
        #expect(WheelPhysics.roundHalfUp(2.5) == 3)
        #expect(WheelPhysics.roundHalfUp(-2.5) == -2)
        #expect(WheelPhysics.roundHalfUp(-2.51) == -3)
    }
}

@Suite("FlingDecay")
struct FlingDecayTests {
    @Test func androidSplineDistances() {
        // friction·coeff·exp(r/(r−1)·ln(0.35·v/(friction·coeff))), coeff = 9.80665·39.37·160·0.84
        let d = FlingDecay.androidSpline()
        #expect(abs(d.distance(velocity: 3000) - 1308.92097) < 1e-3)
        #expect(abs(d.distance(velocity: -1000) + 194.31362) < 1e-3)
        #expect(abs(d.distance(velocity: 500) - 58.32230) < 1e-3)
        #expect(d.distance(velocity: 0) == 0)
        #expect(abs(d.duration(velocity: 3000) - 1.2465914) < 1e-6)
    }

    @Test func densityScalesDistance() {
        // Scale-free: travel in px at density 3 is 3× the travel in dp for the same physical speed.
        let dp = FlingDecay.androidSpline(density: 1).distance(velocity: 1000)
        let px = FlingDecay.androidSpline(density: 3).distance(velocity: 3000)
        #expect(abs(px - 3 * dp) < 1e-6)
    }

    @Test func scrollViewDecay() {
        // v/1000 · d/(1−d) = 3 · 499 = 1497
        #expect(abs(FlingDecay.scrollView().distance(velocity: 3000) - 1497) < 1e-6)
    }
}
