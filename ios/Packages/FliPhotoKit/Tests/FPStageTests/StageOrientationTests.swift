import CoreGraphics
@testable import FPStage
import Testing

@Suite("Orientation")
struct StageOrientationTests {
    @Test func rotationSignsMatchAndroid() {
        #expect(StageOrientation.portrait.contentRotationDegrees == 0)
        #expect(StageOrientation.landscapeLeft.contentRotationDegrees == 90)
        #expect(StageOrientation.landscapeRight.contentRotationDegrees == -90)
        #expect(abs(StageOrientation.landscapeLeft.contentRotation - .pi / 2) < 1e-12)
        #expect(!StageOrientation.portrait.isLandscape)
        #expect(StageOrientation.landscapeRight.isLandscape)
        // Clockwise-positive in a y-down space: +90° takes the content's top edge to the right,
        // i.e. it reads upright on a device whose top edge points left.
        let t = CGAffineTransform(rotationAngle: StageOrientation.landscapeLeft.contentRotation)
        let up = CGPoint(x: 0, y: -1).applying(t)
        #expect(abs(up.x - 1) < 1e-12 && abs(up.y) < 1e-12)
    }

    @Test func launchValues() {
        #expect(StageOrientation(launchValue: "left") == .landscapeLeft)
        #expect(StageOrientation(launchValue: "R") == .landscapeRight)
        #expect(StageOrientation(launchValue: "portrait") == .portrait)
        #expect(StageOrientation(launchValue: "sideways") == nil)
    }

    @Test func deviceSamples() {
        #expect(StageOrientation.resolve(current: .portrait, sample: .landscapeLeft) == .landscapeLeft)
        #expect(StageOrientation.resolve(current: .landscapeLeft, sample: .faceUp) == .landscapeLeft)
        #expect(StageOrientation.resolve(current: .landscapeRight, sample: .portraitUpsideDown) == .landscapeRight)
        #expect(StageOrientation.resolve(current: .landscapeRight, sample: .unknown) == .landscapeRight)
        #expect(StageOrientation.resolve(current: .landscapeRight, sample: .portrait) == .portrait)
    }

    @Test func degreeHysteresisIsAndroids() {
        #expect(StageOrientation.resolve(current: .portrait, degrees: 59) == .portrait)
        #expect(StageOrientation.resolve(current: .portrait, degrees: 60) == .landscapeRight)
        #expect(StageOrientation.resolve(current: .portrait, degrees: 270) == .landscapeLeft)
        #expect(StageOrientation.resolve(current: .portrait, degrees: 180) == .portrait)
        // Once landscape, it takes a near-upright reading to come back.
        #expect(StageOrientation.resolve(current: .landscapeRight, degrees: 45) == .landscapeRight)
        #expect(StageOrientation.resolve(current: .landscapeRight, degrees: 30) == .portrait)
        #expect(StageOrientation.resolve(current: .landscapeRight, degrees: 340) == .portrait)
        #expect(StageOrientation.resolve(current: .landscapeRight, degrees: 250) == .landscapeLeft)
        #expect(StageOrientation.resolve(current: .landscapeLeft, degrees: 320) == .landscapeLeft)
        #expect(StageOrientation.resolve(current: .landscapeLeft, degrees: 100) == .landscapeRight)
        #expect(StageOrientation.resolve(current: .landscapeLeft, degrees: -1) == .landscapeLeft)
    }

    @Test func policy() {
        let phone = CGSize(width: 393, height: 852)
        let unfolded = CGSize(width: 700, height: 840)
        #expect(StageOrientationController.policy(device: .phone, screenSize: phone) == .contentRotates)
        #expect(StageOrientationController.policy(device: .phone, screenSize: unfolded) == .followsSystem)
        #expect(StageOrientationController.policy(device: .pad, screenSize: CGSize(width: 744, height: 1133)) == .followsSystem)
        #expect(StageOrientationController.policy(device: .other, screenSize: phone) == .followsSystem)
    }

    @MainActor @Test func controller() {
        let c = StageOrientationController(policy: .contentRotates)
        #expect(c.orientation == .portrait)
        c.ingest(.landscapeRight)
        #expect(c.orientation == .landscapeRight)
        c.ingest(.faceUp)
        #expect(c.orientation == .landscapeRight)
        c.forced = .landscapeLeft
        #expect(c.orientation == .landscapeLeft)
        c.forced = nil
        c.setPolicy(.followsSystem)
        #expect(c.orientation == .portrait)
        #expect(c.sensed == .landscapeRight)
    }

    @Test func frameStepIsClamped() {
        #expect(DisplayFrame.step(from: nil, to: 10) == 0)
        #expect(abs(DisplayFrame.step(from: 10, to: 10 + 1.0 / 120) - 1.0 / 120) < 1e-12)
        #expect(DisplayFrame.step(from: 10, to: 11) == DisplayFrame.maxStep)
        #expect(DisplayFrame.step(from: 10, to: 9) == 0)
    }
}
