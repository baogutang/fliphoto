import CoreGraphics
@testable import FPStage
import Testing

@Suite("Trackpad, mouse wheel and keyboard")
struct StagePointerTests {
    // MARK: Momentum

    @Test func aFreshSwipeAlwaysPasses() {
        var gate = ScrollMomentumGate()
        let r1 = gate.begin(at: 0, direction: -40)
        #expect(r1)
        gate.end(at: 0.07, direction: -300)
        // Lifted and swiped again, same way: a person needs far longer than the window.
        let r2 = gate.begin(at: 0.07 + ScrollMomentumGate.window + 0.05, direction: -20)
        #expect(r2)
    }

    @Test func momentumRightAfterASwipeIsIgnoredWholeChain() {
        var gate = ScrollMomentumGate()
        let r3 = gate.begin(at: 0, direction: -40)
        #expect(r3)
        gate.end(at: 0.07, direction: -300)
        var time = 0.08
        for _ in 0..<5 {
            let r4 = gate.begin(at: time, direction: -12)
            #expect(!r4)
            gate.end(at: time + 0.016, direction: -30)
            time += 0.05
        }
    }

    @Test func reversingRightAwayIsNotMomentum() {
        var gate = ScrollMomentumGate()
        let r5 = gate.begin(at: 0, direction: -40)
        #expect(r5)
        gate.end(at: 0.07, direction: -300)
        let r6 = gate.begin(at: 0.09, direction: 25)
        #expect(r6)
    }

    @Test func filterLetsFingersThroughAndSwallowsMomentumSequences() {
        var filter = ScrollSequenceFilter()
        // A trackpad swipe.
        let r7 = filter.admit(.began, scrolling: true, direction: 12, time: 0)
        #expect(r7)
        let r8 = filter.admit(.changed, scrolling: true, direction: 90, time: 0.03)
        #expect(r8)
        let r9 = filter.admit(.ended, scrolling: true, direction: 180, time: 0.07)
        #expect(r9)
        // Its momentum as a new sequence: every callback is swallowed, the end included.
        let r10 = filter.admit(.began, scrolling: true, direction: 8, time: 0.09)
        #expect(!r10)
        let r11 = filter.admit(.changed, scrolling: true, direction: 40, time: 0.12)
        #expect(!r11)
        let r12 = filter.admit(.ended, scrolling: true, direction: 60, time: 0.2)
        #expect(!r12)
        // A finger right after is never filtered.
        let r13 = filter.admit(.began, scrolling: false, direction: 10, time: 0.21)
        #expect(r13)
        let r14 = filter.admit(.changed, scrolling: false, direction: 30, time: 0.25)
        #expect(r14)
        let r15 = filter.admit(.ended, scrolling: false, direction: 30, time: 0.3)
        #expect(r15)
    }

    // MARK: Trackpad drag replay

    @Test func scrollReplaysAsOneFingerFromThePointer() {
        var drag = ScrollDrag(axis: .horizontal)
        // The recognizer reports location = pointer + translation.
        let began = drag.began(location: CGPoint(x: 590, y: 400), translation: CGVector(dx: -10, dy: 2), time: 0)
        #expect(began == [.begin(CGPoint(x: 600, y: 398)), .move(CGPoint(x: 590, y: 400))])
        #expect(drag.isActive)
        #expect(drag.changed(translation: CGVector(dx: -120, dy: 4)) == [.move(CGPoint(x: 480, y: 402))])
        let ended = drag.ended(translation: CGVector(dx: -200, dy: 4), velocity: CGVector(dx: -900, dy: 0), time: 0.1)
        #expect(ended == [.move(CGPoint(x: 400, y: 402)), .end(velocity: CGVector(dx: -900, dy: 0), cancelled: false)])
        #expect(!drag.isActive)
    }

    @Test func oneSwipeAndItsMomentumTurnOnePage() {
        var drag = ScrollDrag(axis: .horizontal)
        var releases = 0
        func count(_ events: [ScrollDrag.Event]) {
            for case .end(velocity: _, cancelled: false) in events { releases += 1 }
        }
        count(drag.began(location: CGPoint(x: 500, y: 300), translation: CGVector(dx: -8, dy: 0), time: 0))
        count(drag.changed(translation: CGVector(dx: -150, dy: 0)))
        count(drag.ended(translation: CGVector(dx: -260, dy: 0), velocity: CGVector(dx: -2400, dy: 0), time: 0.08))
        // Momentum arriving as more sequences (fast, same way) never lands a second finger.
        var time = 0.1
        for _ in 0..<4 {
            let r16 = drag.began(location: CGPoint(x: 240, y: 300), translation: CGVector(dx: -6, dy: 0), time: time)
            #expect(r16.isEmpty)
            #expect(drag.changed(translation: CGVector(dx: -40, dy: 0)).isEmpty)
            count(drag.ended(translation: CGVector(dx: -60, dy: 0), velocity: CGVector(dx: -600, dy: 0), time: time + 0.03))
            time += 0.06
        }
        #expect(releases == 1)
        // A deliberate second swipe turns the next page.
        let r17 = drag.began(location: CGPoint(x: 500, y: 300), translation: CGVector(dx: -8, dy: 0), time: time + 0.4)
        #expect(!r17.isEmpty)
    }

    @Test func cancelAndAbandonNeverRelease() {
        var drag = ScrollDrag(axis: .vertical)
        _ = drag.began(location: CGPoint(x: 10, y: 10), translation: CGVector(dx: 0, dy: 4), time: 0)
        let r18 = drag.cancelled(translation: CGVector(dx: 0, dy: 30), time: 0.05)
        #expect(r18 == [.end(velocity: .zero, cancelled: true)])
        _ = drag.began(location: CGPoint(x: 10, y: 10), translation: CGVector(dx: 0, dy: -4), time: 1)
        drag.abandon()
        #expect(drag.changed(translation: CGVector(dx: 0, dy: -30)).isEmpty)
        let r19 = drag.ended(translation: CGVector(dx: 0, dy: -50), velocity: CGVector(dx: 0, dy: -500), time: 1.1)
        #expect(r19.isEmpty)
    }

    // MARK: Mouse wheel

    @Test func oneNotchIsOneStepInTheFingerDirection() {
        var stepper = ScrollStepper()
        // Content moves up / left (wheel down): forward, as a finger dragging up / left.
        let r20 = stepper.step(delta: -10, at: 0)
        #expect(r20 == 1)
        // More events of the same notch are throttled.
        let r21 = stepper.step(delta: -10, at: 0.05)
        #expect(r21 == 0)
        let r22 = stepper.step(delta: -10, at: 0.1)
        #expect(r22 == 0)
        let r23 = stepper.step(delta: -10, at: ScrollStepper.interval + 0.01)
        #expect(r23 == 1)
        // Reversing steps at once.
        let r24 = stepper.step(delta: 10, at: ScrollStepper.interval + 0.02)
        #expect(r24 == -1)
        // Noise is not a notch.
        let r25 = stepper.step(delta: 0.2, at: 2)
        #expect(r25 == 0)
    }

    @Test func shiftWheelUsesTheLargerAxis() {
        #expect(ScrollStepper.dominant(CGVector(dx: -12, dy: 1)) == -12)
        #expect(ScrollStepper.dominant(CGVector(dx: 2, dy: 9)) == 9)
    }

    // MARK: Keys

    @Test func keysMapToStepsOpenAndBack() {
        typealias U = StageKeyCommand.Usage
        #expect(StageKeyCommand.command(usage: U.leftArrow) == .step(.horizontal, -1))
        #expect(StageKeyCommand.command(usage: U.rightArrow) == .step(.horizontal, 1))
        #expect(StageKeyCommand.command(usage: U.upArrow) == .step(.vertical, -1))
        #expect(StageKeyCommand.command(usage: U.downArrow) == .step(.vertical, 1))
        #expect(StageKeyCommand.command(usage: U.spacebar) == .activate)
        #expect(StageKeyCommand.command(usage: U.returnOrEnter) == .activate)
        #expect(StageKeyCommand.command(usage: U.keypadEnter) == .activate)
        #expect(StageKeyCommand.command(usage: U.escape) == .back)
        #expect(StageKeyCommand.command(usage: 0x04) == nil)
    }

    @Test func systemShortcutsStayWithTheSystem() {
        typealias U = StageKeyCommand.Usage
        #expect(StageKeyCommand.command(usage: U.leftArrow, otherModifiers: true) == nil)
        #expect(StageKeyCommand.command(usage: U.escape, otherModifiers: true) == nil)
        #expect(StageKeyCommand.command(usage: U.rightArrow, shift: true) == .step(.horizontal, 1))
        #expect(StageKeyCommand.command(usage: U.spacebar, shift: true) == nil)
    }

    @Test func stepsApplyOnlyAlongTheScreensAxes() {
        let down = StageKeyCommand.step(.vertical, 1)
        #expect(down.step(along: [.horizontal]) == nil)
        #expect(down.step(along: [.horizontal, .vertical]) == 1)
        #expect(StageKeyCommand.step(.horizontal, -1).step(along: [.horizontal]) == -1)
        #expect(StageKeyCommand.activate.step(along: [.horizontal, .vertical]) == nil)
    }
}
