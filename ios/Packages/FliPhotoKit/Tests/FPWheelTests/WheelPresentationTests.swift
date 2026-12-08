import CoreGraphics
import FPCore
import FPPhysics
import FPStage
@testable import FPWheel
import Foundation
import Testing

@Suite("Home wheel layout")
struct WheelPresentationTests {
    @Test(arguments: [
        CGSize(width: 320, height: 568),
        CGSize(width: 440, height: 956),
        CGSize(width: 375, height: 1024),
        CGSize(width: 744, height: 1133),
        CGSize(width: 1024, height: 1366),
        CGSize(width: 1366, height: 1024),
    ])
    func wheelKeepsTheReferenceGeometry(size: CGSize) {
        let layout = StageLayout(size: size)
        let geometry = WheelGeometry.standard
        let unit = Double(layout.unit)
        let box = WheelItemBox.closedBook.size(unit: unit)
        let focus = geometry.itemPose(0, unit: unit, height: size.height, size: box)
        let neighbor = geometry.itemPose(1, unit: unit, height: size.height, size: box)
        let label = geometry.labelCenter(0, unit: unit, height: size.height)
        let pointer = geometry.pointerCenter(unit: unit, height: size.height)
        #expect(abs(focus.center.x / unit - 0.683) < 0.02)
        #expect(abs((neighbor.center.y - focus.center.y) / unit - 0.60) < 0.02)
        #expect(focus.rotation == 0)
        #expect(abs(label.x / unit - 0.25) < 1e-8)
        #expect(abs(pointer.x / unit - 0.085) < 1e-8)
        #expect(pointer.y == size.height / 2)
        #expect(layout.stageRect.midX == size.width / 2)
        #expect(focus.bounds.maxY < rotatedBounds(neighbor).minY)
        let sideways = geometry.itemPose(0, unit: unit, height: size.height, size: box,
                                         extraRotation: StageOrientation.landscapeLeft.contentRotation)
        #expect(sideways.center == focus.center)
        #expect(sideways.rotation == .pi / 2)
    }

    @Test func initialSelectionFollowsIDOrNewestYear() {
        let cover = Photo(id: "cover", date: Date(timeIntervalSince1970: 0), pixelWidth: 1200, pixelHeight: 1800)
        let older = BookCollection(id: "year:2023", kind: .year, title: "2023", wheelLabel: "2023", subtitle: "",
                                   year: 2023, photos: [cover], months: [], defaultCover: cover)
        let newer = BookCollection(id: "year:2026", kind: .year, title: "2026", wheelLabel: "2026", subtitle: "",
                                   year: 2026, photos: [cover], months: [], defaultCover: cover)
        #expect(HomeWheelLayout.selection(in: [older, newer], preferredID: older.id) == 0)
        #expect(HomeWheelLayout.selection(in: [older, newer], preferredID: "removed") == 1)
        #expect(HomeWheelLayout.selection(in: [older], preferredID: nil) == 0)
        #expect(HomeWheelLayout.selection(in: [], preferredID: older.id) == nil)
    }

    @Test func slotWindowStaysBoundedAndDoesNotChurnAtLandings() {
        var window = WheelSlotWindow()
        #expect(window.indices(position: -1, count: 0, radius: 4).isEmpty)
        #expect(window.indices(position: -1, count: 1, radius: 4) == 0..<1)
        window.reset()
        #expect(window.indices(position: 10, count: 80, radius: 4) == 6..<16)
        #expect(window.indices(position: 9.97, count: 80, radius: 4) == 6..<16)
        #expect(window.indices(position: 10.7, count: 80, radius: 4) == 6..<16)
        #expect(window.indices(position: 11.06, count: 80, radius: 4) == 7..<17)
        #expect(window.indices(position: 79.9, count: 80, radius: 4) == 75..<80)
    }

    @Test func reducedMotionHidesThePoseSwap() {
        var fade = WheelFade()
        #expect(fade.opacity == 1)
        fade.step(Motion.transitionMin / 2)
        #expect(fade.opacity == 0)
        #expect(fade.hasReachedMidpoint)
        #expect(!fade.isFinished)
        fade.step(Motion.transitionMin / 2)
        #expect(fade.opacity == 1)
        #expect(fade.isFinished)
        #expect(WheelFade(fadingInFrom: 0.25).opacity == 0.25)
    }

    private func rotatedBounds(_ pose: WheelItemPose) -> CGRect {
        CGRect(x: -pose.size.width / 2, y: -pose.size.height / 2, width: pose.size.width, height: pose.size.height)
            .applying(pose.transform).offsetBy(dx: pose.center.x, dy: pose.center.y)
    }
}
