import FPPhysics
@testable import FPWheel
import Foundation
import Testing

@Suite("Wheel motion")
struct WheelMotionTests {
    /// Steps at 120 Hz until still (or 10 s).
    func run(_ m: inout WheelMotion) -> Double {
        var t = 0.0
        while m.step(1.0 / 120), t < 10 { t += 1.0 / 120 }
        return t
    }

    @Test func dragFollowsOneToOne() {
        var m = WheelMotion(index: 3, itemCount: 10)
        m.catchNow()
        m.drag(by: 0.25)
        m.drag(by: 0.25)
        #expect(abs(m.shown - 3.5) < 1e-9)
        #expect(m.nearestIndex == 4) // 3.5 rounds up
    }

    @Test func slowReleaseSettlesOnTheNearest() {
        var m = WheelMotion(index: 3, itemCount: 10)
        m.drag(by: 0.4)
        m.release(velocity: 0, pitch: 240)
        _ = run(&m)
        #expect(m.shown == 3)
        #expect(m.phase == .idle)
    }

    @Test func flingTravelsSeveralItemsAndLandsOnAWholeIndex() {
        // A fast flick on a 402-pt-wide phone: ~2400 pt/s finger speed, pitch ≈ 0.597 u.
        let pitch = WheelGeometry.standard.pitch(unit: 402)
        var m = WheelMotion(index: 0, itemCount: 60)
        m.drag(by: 0.1)
        m.release(velocity: 2400 / pitch, pitch: pitch)
        _ = run(&m)
        #expect(m.shown >= 3)
        #expect(m.shown == m.shown.rounded())
    }

    @Test func catchStopsInPlace() {
        let pitch = 240.0
        var m = WheelMotion(index: 0, itemCount: 60)
        m.release(velocity: 12, pitch: pitch)
        for _ in 0..<12 { m.step(1.0 / 120) }
        let here = m.shown
        m.catchNow()
        m.step(1.0 / 120)
        #expect(m.shown == here)
        #expect(m.phase == .dragging)
    }

    @Test func pastTheEndRubberBandsAndReturns() {
        var m = WheelMotion(index: 0, itemCount: 5)
        m.drag(by: -1) // one item past the start
        #expect(m.shown < 0)
        #expect(m.shown > -0.5) // resisted (slope 0.35)
        m.release(velocity: 0, pitch: 240)
        _ = run(&m)
        #expect(m.shown == 0)
    }

    @Test func shiftSlidesBackToZero() {
        var m = WheelMotion(index: 2, itemCount: 5)
        m.animateShift(from: 3, initialShift: 1)
        #expect(m.displayIndex(2) == 2)
        #expect(m.displayIndex(3) == 4)
        #expect(m.isMoving)
        _ = run(&m)
        #expect(m.displayIndex(3) == 3)
        #expect(!m.isShifting)
    }

    @Test func shrinkingTheListClamps() {
        var m = WheelMotion(index: 9, itemCount: 10)
        m.setItemCount(4)
        #expect(m.shown == 3)
        m.setItemCount(0)
        #expect(m.nearestIndex == 0)
    }

    @Test func oneBookRubberBandsAndEmptyWheelStaysStill() {
        var m = WheelMotion(itemCount: 1)
        m.drag(by: 1)
        #expect(m.shown > 0 && m.shown < 0.35)
        m.settle()
        _ = run(&m)
        #expect(m.shown == 0)
        m.setItemCount(0)
        m.drag(by: -2)
        m.release(velocity: 10, pitch: 240)
        #expect(m.shown == 0)
        #expect(!m.isMoving)
    }

    @Test func explicitSelectionDuringAFlightStopsTheOldCurve() {
        var m = WheelMotion(index: 4, itemCount: 60)
        m.release(velocity: 12, pitch: 240)
        m.step(1.0 / 120)
        m.setItemCount(59, keepIndex: 3)
        let isMoving = m.step(1.0 / 120)
        #expect(!isMoving)
        #expect(m.shown == 3)
    }

    @Test func repeatedEditsAtTheSameIndexCarryTheVisibleShift() {
        var m = WheelMotion(index: 2, itemCount: 8)
        m.animateShift(from: 2, initialShift: 1)
        m.step(1.0 / 60)
        let previous = m.displayIndex(2)
        m.setItemCount(7, keepIndex: 2)
        m.animateShift(from: 2, initialShift: 1)
        #expect(abs(m.displayIndex(2) - previous - 1) < 1e-9)
        _ = run(&m)
        #expect(m.displayIndex(2) == 2)
        #expect(m.shown == 2)
    }

    @Test func animateToTarget() {
        var m = WheelMotion(index: 0, itemCount: 10)
        m.animate(to: 7)
        let t = run(&m)
        #expect(m.shown == 7)
        #expect(t < 2)
    }
}
