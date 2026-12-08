import CoreGraphics
import Foundation
import Testing
@testable import FPPhysics

@Suite("WheelGeometry (A acceptance numbers)")
struct WheelGeometryTests {
    let g = WheelGeometry.standard
    let u = 400.0
    let h = 870.0

    @Test func focusedItemPosition() {
        #expect(abs(g.itemCenterX(0, unit: u) - 0.683 * u) < 1e-9)
        #expect(abs(g.itemCenterY(0, unit: u, height: h) - 0.5 * h) < 1e-9)
        #expect(abs(g.labelCenterX(0, unit: u) - 0.25 * u) < 1e-9)
        #expect(g.itemAngle(0) == 0)
        #expect(g.itemScale(0) == 1.08)
        #expect(g.labelScale(0) == 1.12)
    }

    @Test func pitchIsAboutSixTenths() {
        // 1.77 · sin 19.7° = 0.596659 (acceptance: neighbours 0.6 u ± 0.02 apart)
        #expect(abs(g.pitch(unit: 1) - 0.5966586074) < 1e-9)
        let dy = g.itemCenterY(1, unit: u, height: h) - g.itemCenterY(0, unit: u, height: h)
        #expect(abs(dy - g.pitch(unit: u)) < 1e-9)
    }

    @Test func neighbourIsTurnedClockwiseBelow() {
        #expect(abs(g.itemAngleDeg(1) - 19.7) < 1e-12)
        #expect(abs(g.itemAngle(1) - 19.7 * .pi / 180) < 1e-12)
        #expect(g.itemCenterX(1, unit: u) < g.itemCenterX(0, unit: u)) // the ring curves away to the left
        #expect(g.itemScale(1) == 1)
    }

    @Test func labelFade() {
        #expect(g.labelAlpha(0) == 1)
        #expect(abs(g.labelAlpha(1) - 0.55) < 1e-12)
        #expect(abs(g.labelAlpha(-2) - 0.30) < 1e-12)
        #expect(abs(g.labelAlpha(3) - 0.14) < 1e-12)
        #expect(g.labelAlpha(4) == 0)
        #expect(g.labelAlpha(7) == 0)
        #expect(abs(g.labelAlpha(0.5) - 0.775) < 1e-12)
    }

    @Test func focusWeightIsSmoothstep() {
        #expect(g.focusWeight(0) == 1)
        #expect(g.focusWeight(1) == 0)
        #expect(g.focusWeight(-0.5) == 0.5)
        #expect(g.focusWeight(2) == 0)
    }

    @Test func blurOffByDefault() {
        #expect(g.labelBlur(3, unit: u) == 0)
        var b = g
        b.farLabelBlur = 0.0045
        #expect(b.labelBlur(1, unit: u) == 0)
        #expect(abs(b.labelBlur(3, unit: u) - 0.0045 * u) < 1e-12)
    }

    @Test func poseBounds() {
        let pose = g.itemPose(0, unit: u, height: h, size: WheelItemBox.closedBook.size(unit: u))
        #expect(abs(pose.bounds.width - 0.41 * u * 1.08) < 1e-9)
        #expect(abs(pose.bounds.midX - 0.683 * u) < 1e-9)
        #expect(pose.transform.a == 1.08)
        let moved = pose.offsetBy(dx: 10, dy: -5)
        #expect(moved.center.x == pose.center.x + 10)
    }
}

@Suite("BookGeometry (B acceptance numbers)")
struct BookGeometryTests {
    let g = BookGeometry(width: 400, height: 800)

    @Test func restingSpreadIs084By063() {
        // The resting right half's outer edge projects exactly to visibleHalfWidth = 0.42 u.
        #expect(abs(g.projX(u: g.h, alpha: g.fold) - 168) < 1e-9)
        // Outer edge height 0.645 u, spine height ≈ 0.616 u.
        #expect(abs(2 * g.projY(u: g.h, v: g.pageHeight / 2, alpha: g.fold) - 0.645 * 400) < 1e-9)
        #expect(abs(g.pageHeight / 400 - 0.6159813) < 1e-6)
        #expect(abs(g.h / 400 - 0.4116548) < 1e-6)
        let r = g.restingSpreadBounds
        #expect(abs(r.minX - 32) < 1e-9 && abs(r.minY - 271) < 1e-9)
        #expect(abs(r.width - 336) < 1e-9 && abs(r.height - 258) < 1e-9)
    }

    @Test func projectionRoundTrips() {
        for alpha in [g.fold, 0.6, -g.fold, 1.2] {
            for u in [10.0, 80, g.h] {
                let x = g.projX(u: u, alpha: alpha)
                #expect(abs(g.unprojU(x: x, alpha: alpha) - u) < 1e-9)
                let y = g.projY(u: u, v: 50, alpha: alpha)
                #expect(abs(g.unprojV(y: y, u: u, alpha: alpha) - 50) < 1e-9)
            }
        }
    }

    @Test func leafAngleSolverInvertsLeafX() {
        let u = 0.8 * g.h
        for a in [g.fold + 0.01, 0.9, .pi / 2, 2.4, .pi - g.fold - 0.01] {
            let x = g.leafX(u: u, angle: a)
            #expect(abs(g.solveLeafAngle(x: x, u: u) - a) < 1e-6)
        }
        // Outside the reachable range it clamps to the rest angles.
        #expect(g.solveLeafAngle(x: 10_000, u: u) == g.fold)
        #expect(g.solveLeafAngle(x: -10_000, u: u) == .pi - g.fold)
    }

    @Test func leafXSlopeMatchesNumeric() {
        let u = 0.7 * g.h
        for a in [0.5, 1.5, 2.5] {
            let numeric = (g.leafX(u: u, angle: a + 1e-6) - g.leafX(u: u, angle: a - 1e-6)) / 2e-6
            #expect(abs(numeric - g.leafXSlope(u: u, angle: a)) < 1e-3)
            #expect(g.leafXSlope(u: u, angle: a) < 0)
        }
    }

    @Test func positionAngleMapping() {
        #expect(g.angle(ofPosition: 0) == g.fold)
        #expect(abs(g.angle(ofPosition: 1) - (.pi - g.fold)) < 1e-12)
        #expect(abs(g.position(ofAngle: .pi / 2) - 0.5) < 1e-12)
    }

    @Test func neighbourStacks() {
        #expect(g.slotScale(0, deep: 0) == 1)
        #expect(abs(g.slotScale(1, deep: 0) - 0.915) < 1e-12)
        #expect(abs(g.slotScale(-2, deep: 0) - 0.865) < 1e-12)
        #expect(g.slotDx(0, deep: 0) == 0)
        // Outer edge of the neighbour shows 0.07 u beyond the open page.
        #expect(abs(g.slotDx(1, deep: 0) - (168 * 0.085 + 28)) < 1e-9)
        #expect(g.slotDx(-1, deep: 0) == -g.slotDx(1, deep: 0))
    }

    @Test func liftRubberBand() {
        #expect(g.liftAngle(forDistance: 0) == 0)
        #expect(g.liftAngle(forDistance: 1e9) <= BookGeometry.maxLift)
        for dist in [5.0, 40, 120] {
            #expect(abs(g.liftDistance(forAngle: g.liftAngle(forDistance: dist)) - dist) < 1e-6)
        }
    }
}

@Suite("BookMotion (page-turn timing)")
struct BookMotionTests {
    @Test func flightDurations() {
        #expect(BookMotion.flightDuration(distance: 1, velocityToward: 0) == 0.38)
        #expect(BookMotion.flightDuration(distance: 1, velocityToward: 5) == 0.38)
        #expect(abs(BookMotion.flightDuration(distance: 1, velocityToward: 10) - 0.26) < 1e-12)
        #expect(abs(BookMotion.flightDuration(distance: 0.25, velocityToward: 0) - 0.19) < 1e-12)
        // A fast flick near the end may go quicker than flipMin, but never under 40 ms.
        #expect(BookMotion.flightDuration(distance: 0.1, velocityToward: 20) == 0.04)
    }

    @Test func programmaticTurns() {
        #expect(BookMotion.programmaticDuration(distance: 1, riffle: false) == 0.32)
        #expect(BookMotion.programmaticDuration(distance: 0.1, riffle: true) == 0.26 * 0.35)
        #expect(BookMotion.programmaticStagger(count: 4) == 0.045)
        #expect(abs(BookMotion.programmaticStagger(count: 12) - 0.380 / 12) < 1e-12)
    }

    @Test func tapTurnLandsAtStrength068() {
        // From rest: m0 = 0, m1 = 0.55 → landing speed 0.55 / 0.32 = 1.71875 p/s → strength 0.682
        let f = LeafFlight(from: 0, target: 1, velocity: 0, duration: 0.32)
        #expect(f.m0 == 0)
        #expect(f.m1 == 0.55)
        #expect(f.position(at: 0) == 0)
        #expect(f.position(at: 1) == 1)
        #expect(f.velocity(at: 0) == 0)
        #expect(abs(f.landingSpeed - 1.71875) < 1e-12)
        #expect(abs(f.velocity(at: 1) - 1.71875) < 1e-12)
        #expect(abs(BookMotion.landStrength(speed: f.landingSpeed) - 0.6820833) < 1e-6)
    }

    @Test func flightContinuesReleaseVelocity() {
        // a = 4·0.2/0.7 = 1.142857; b = max(0.55, 0.457) = 0.55
        let f = LeafFlight(from: 0.3, target: 1, velocity: 4, duration: 0.2)
        #expect(abs(f.m0 - 0.8) < 1e-12)
        #expect(abs(f.m1 - 0.385) < 1e-12)
        #expect(abs(f.velocity(at: 0) - 4) < 1e-12)
        let delayed = LeafFlight(from: 0.3, target: 1, velocity: 4, duration: 0.2, delayed: true)
        #expect(delayed.m0 == 0)
    }

    @Test func flightBackwardAndClamped() {
        let f = LeafFlight(from: 0.6, target: 0, velocity: -3, duration: 0.25)
        #expect(f.position(at: 1) == 0)
        #expect(f.velocity(at: 0) < 0)
        for i in 0...100 {
            let p = f.position(at: Double(i) / 100)
            #expect(p >= 0 && p <= 1)
        }
        let none = LeafFlight(from: 1, target: 1, velocity: 2, duration: 0.2)
        #expect(none.m0 == 0 && none.m1 == 0)
    }

    @Test func landStrengthMapping() {
        #expect(BookMotion.landStrength(speed: 0.5) == 0.3)
        #expect(BookMotion.landStrength(speed: 0.9) == 0.3)
        #expect(abs(BookMotion.landStrength(speed: 2.4) - 1) < 1e-12)
        #expect(BookMotion.landStrength(speed: 9) == 1)
    }

    @Test func landingPressPeaksAfterOneOverOmega() {
        var p = LandingPress()
        p.land(at: 0, strength: 1, dim: BookMotion.landDim)
        #expect(p.dim == BookMotion.landDim)
        p.advance(to: 1 / LandingPress.omega)
        #expect(abs(p.press - LandingPress.maximum) < 1e-9) // v0/(ω e) = amplitude
        var t = 1 / LandingPress.omega
        while p.advance(to: t) { t += 1.0 / 120 }
        #expect(t < 0.4)
        #expect(p.press == 0 && p.dim == 0 && !p.isActive)
    }

    @Test func landingsAddUp() {
        var a = LandingPress()
        a.land(at: 0, strength: 0, dim: 0)
        a.advance(to: 0.01)
        let v1 = a.velocity
        a.land(at: 0.01, strength: 0, dim: 0)
        #expect(a.velocity > v1)
    }

    @Test func settleSpringStartsAtX0() {
        let s = BookMotion.settleSpring(x0: 0.3, v0: 0, t: 0)
        #expect(abs(s.x - 0.3) < 1e-12)
        #expect(abs(s.v) < 1e-12)
        #expect(abs(BookMotion.settleSpring(x0: 0.3, v0: 0, t: 2).x) < 1e-4)
    }
}
