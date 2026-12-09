import CoreGraphics
import FPPhysics
import FPStage
import Testing
@testable import FPBook

/// A trackpad swipe drives the book through the same finger path; these pin the drag math it uses.
struct BookPointerTests {
    private let g = BookGeometry(unit: 820, center: .zero)

    @Test func theHeldPointStaysUnderTheSyntheticFinger() {
        let radius: Double = g.h
        let anchor: Double = BookTurn.dragAnchor(g, radius: radius, position: 0)
        #expect(anchor > 0)
        #expect(abs(BookTurn.dragPosition(g, anchor: anchor, radius: radius, distance: 0)) < 1e-3)
        // Spine (x = 0) halfway, the mirrored edge at the end of the sweep.
        #expect(abs(BookTurn.dragPosition(g, anchor: anchor, radius: radius, distance: -anchor) - 0.5) < 1e-3)
        #expect(abs(BookTurn.dragPosition(g, anchor: anchor, radius: radius, distance: -2 * anchor) - 1) < 1e-3)
    }

    @Test func scrollTranslationMovesTheLeafSmoothlyAndMonotonically() {
        let radius: Double = g.h
        let anchor: Double = BookTurn.dragAnchor(g, radius: radius, position: 0)
        var drag = ScrollDrag(axis: .horizontal)
        _ = drag.began(location: CGPoint(x: 300, y: 0), translation: CGVector(dx: -4, dy: 0), time: 0)
        var previous: Double = -1
        var largestJump: Double = 0
        var inBetween = 0
        for step in 1...40 {
            let dx: Double = -Double(step) * anchor / 20
            guard case let .move(point)? = drag.changed(translation: CGVector(dx: dx, dy: 0)).first else {
                Issue.record("no move")
                return
            }
            let distance: Double = Double(point.x) - 304
            let position: Double = BookTurn.dragPosition(g, anchor: anchor, radius: radius, distance: distance)
            #expect(position > previous)
            if previous >= 0 { largestJump = max(largestJump, position - previous) }
            if position > 0.05, position < 0.95 { inBetween += 1 }
            previous = position
        }
        // Following, not jumping: the leaf passes through the turn as the fingers move (the
        // perspective makes the last stretch quickest, as under a finger).
        #expect(largestJump < 0.15)
        #expect(inBetween >= 34)
        #expect(abs(previous - 1) < 1e-3)
    }
}
