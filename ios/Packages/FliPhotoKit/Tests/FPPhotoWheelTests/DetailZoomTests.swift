import CoreGraphics
import FPStage
import Testing
@testable import FPPhotoWheel

@Suite struct DetailZoomTests {
    private let viewport = CGSize(width: 1440, height: 3168)
    private var frame: CGRect { DetailLayout.mediaFrame(in: viewport, aspectRatio: 4.0 / 3) }

    private func content(at screen: CGPoint, zoom: DetailZoom, frame: CGRect) -> CGPoint {
        CGPoint(x: (screen.x - frame.midX - zoom.offset.x) / zoom.scale,
                y: (screen.y - frame.midY - zoom.offset.y) / zoom.scale)
    }

    private func screen(for content: CGPoint, zoom: DetailZoom, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX + zoom.offset.x + content.x * zoom.scale,
                y: frame.midY + zoom.offset.y + content.y * zoom.scale)
    }

    @Test func pinchAnchorsThroughLetterboxingAndScaleLimits() {
        let focus = CGPoint(x: 300, y: 1150)
        var zoom = DetailZoom()
        let anchor = content(at: focus, zoom: zoom, frame: frame)
        for step in 0..<70 {
            zoom = zoom.magnified(to: zoom.scale * 1.04, from: focus, to: focus, frame: frame)
            if step == 0 {
                #expect(frame.height * zoom.scale < viewport.height)
                #expect(zoom.offset.y != 0)
            }
            let drawn = screen(for: anchor, zoom: zoom, frame: frame)
            #expect(abs(drawn.x - focus.x) < 1)
            #expect(abs(drawn.y - focus.y) < 1)
        }
        #expect(zoom.scale > DetailZoom.maxScale)
        for _ in 0..<35 {
            zoom = zoom.magnified(to: zoom.scale * 0.9, from: focus, to: focus, frame: frame)
            let drawn = screen(for: anchor, zoom: zoom, frame: frame)
            #expect(abs(drawn.x - focus.x) < 1)
            #expect(abs(drawn.y - focus.y) < 1)
        }
        #expect(zoom.scale < 1)
        #expect(zoom.settled(at: focus, frame: frame, viewport: viewport) == DetailZoom())
    }

    @Test func pinchFollowsAMovingCentroid() {
        var zoom = DetailZoom(scale: 1.3, offset: CGPoint(x: -40, y: 25))
        var focus = CGPoint(x: 500, y: 1300)
        let anchor = content(at: focus, zoom: zoom, frame: frame)
        let steps: [(CGFloat, CGFloat, CGFloat)] = [
            (1.05, 12, -7), (1.10, 30, 4), (0.97, -18, 22),
            (1.20, 3, -40), (0.85, 25, 9), (1.33, -60, 15),
        ]
        for (factor, dx, dy) in steps {
            let next = CGPoint(x: focus.x + dx, y: focus.y + dy)
            zoom = zoom.magnified(to: zoom.scale * factor, from: focus, to: next, frame: frame)
            focus = next
            let drawn = screen(for: anchor, zoom: zoom, frame: frame)
            #expect(abs(drawn.x - focus.x) < 1)
            #expect(abs(drawn.y - focus.y) < 1)
        }
    }

    @Test func boundsCoverTheViewportOrCenterThePicture() {
        let left = DetailZoom(scale: 2.5, offset: CGPoint(x: 3000, y: 1000))
            .bounded(frame: frame, viewport: viewport)
        let right = DetailZoom(scale: 2.5, offset: CGPoint(x: -3000, y: -1000))
            .bounded(frame: frame, viewport: viewport)
        #expect(left.offset == CGPoint(x: 1080, y: 0))
        #expect(right.offset == CGPoint(x: -1080, y: 0))
        #expect(frame.midX + left.offset.x - frame.width * left.scale / 2 == 0)
        #expect(frame.midX + right.offset.x + frame.width * right.scale / 2 == viewport.width)
        let offCenter = CGRect(x: 0, y: 200, width: 200, height: 300)
        let centered = DetailZoom(scale: 1.5).bounded(frame: offCenter, viewport: viewport)
        #expect(offCenter.midX + centered.offset.x == viewport.width / 2)
        #expect(offCenter.midY + centered.offset.y == viewport.height / 2)
    }

    @Test func releaseSpringsAboutTheLastFocusAndClampsAtAnEdge() {
        let focus = CGPoint(x: 1300, y: frame.midY)
        let zoom = DetailZoom(scale: 6.5, offset: CGPoint(x: 2500, y: 0))
        let anchor = content(at: focus, zoom: zoom, frame: frame)
        let settled = zoom.settled(at: focus, frame: frame, viewport: viewport)
        #expect(settled.scale == DetailZoom.maxScale)
        #expect(abs(screen(for: anchor, zoom: settled, frame: frame).x - focus.x) < 1)

        let outside = DetailZoom(scale: 6.5, offset: CGPoint(x: 4900, y: 0))
        let clamped = outside.settled(at: focus, frame: frame, viewport: viewport)
        #expect(clamped.offset.x == 2880)
        #expect(frame.midX + clamped.offset.x - frame.width * clamped.scale / 2 == 0)
    }

    @Test func pinchTakesOverTheDisplayedDismissPose() {
        let drag = CGPoint(x: 18, y: 140)
        let zoom = DetailZoom().absorbingDismissDrag(drag, height: viewport.height)
        #expect(zoom.offset == drag)
        #expect(zoom.scale == DetailZoom.dismissScale(drag: drag.y, height: viewport.height))
        let focus = CGPoint(x: 400, y: 1480)
        let point = content(at: focus, zoom: zoom, frame: frame)
        let next = zoom.magnified(to: zoom.scale * 1.05, from: focus, to: focus, frame: frame)
        #expect(abs(screen(for: point, zoom: next, frame: frame).x - focus.x) < 1)
        #expect(abs(screen(for: point, zoom: next, frame: frame).y - focus.y) < 1)
    }

    @Test func doubleTapKeepsTheTapFixedWhereBoundsAllow() {
        let tap = CGPoint(x: 1000, y: 1300)
        let anchor = content(at: tap, zoom: DetailZoom(), frame: frame)
        let zoom = DetailZoom().doubleTapped(at: tap, frame: frame, viewport: viewport)
        #expect(zoom.scale == DetailZoom.doubleTapScale)
        #expect(abs(screen(for: anchor, zoom: zoom, frame: frame).x - tap.x) < 1)
        #expect(zoom.offset.y == 0)
        #expect(zoom.doubleTapped(at: tap, frame: frame, viewport: viewport) == DetailZoom())
    }

    @Test func panResistanceIsReversibleAcrossBounds() {
        let start = DetailZoom(scale: 2.5, offset: CGPoint(x: 1060, y: 0))
        let pushed = start.panned(by: CGPoint(x: 100, y: 100), frame: frame, viewport: viewport)
        #expect(abs(pushed.offset.x - 1108) < 0.001)
        #expect(abs(pushed.offset.y - 35) < 0.001)
        let moves: [CGFloat] = [150, 220, -90, 60, -340]
        var zoom = start
        for travel in moves + moves.reversed().map({ -$0 }) {
            zoom = zoom.panned(by: CGPoint(x: travel, y: travel), frame: frame, viewport: viewport)
        }
        #expect(abs(zoom.offset.x - start.offset.x) < 0.01)
        #expect(abs(zoom.offset.y - start.offset.y) < 0.01)
    }

    @Test func comparePanesShareFocalMovementAndBoundsInViewportFractions() {
        let viewport = DetailZoom.comparisonViewport
        let first = CGRect(x: 0.2, y: 0, width: 0.6, height: 1)
        let second = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
        let frame = DetailZoom.comparisonFrame(first: first.size, second: second.size)
        let focus = CGPoint(x: 0.8, y: 0.3)
        let smaller = DetailZoom(scale: 1.4, offset: CGPoint(x: 0.3, y: 0))
        #expect(smaller.settled(at: focus, frame: frame, viewport: viewport).offset.x == 0)
        let covering = DetailZoom(scale: 2, offset: CGPoint(x: 0.3, y: 0))
        #expect(abs(covering.settled(at: focus, frame: frame, viewport: viewport).offset.x - 0.1) < 0.0001)

        let moved = CGPoint(x: 0.72, y: 0.36)
        let pose = DetailZoom().magnified(to: 3, from: focus, to: moved, frame: frame)
        for pane in [first, second] {
            let anchor = content(at: focus, zoom: DetailZoom(), frame: pane)
            let drawn = screen(for: anchor, zoom: pose, frame: pane)
            #expect(abs(drawn.x - moved.x) < 0.0001)
            #expect(abs(drawn.y - moved.y) < 0.0001)
        }
    }

    @Test func mediaAspectFitsWithoutCroppingAndChromeAvoidsTheVideoBar() {
        #expect(frame == CGRect(x: 0, y: 1044, width: 1440, height: 1080))
        let portrait = DetailLayout.mediaFrame(in: viewport, aspectRatio: 0.75)
        #expect(portrait == CGRect(x: 0, y: 624, width: 1440, height: 1920))
        let tall = DetailLayout.mediaFrame(in: viewport, aspectRatio: 9.0 / 21)
        #expect(tall.height == viewport.height)
        #expect(abs(tall.midX - viewport.width / 2) < 0.001)

        let windows = [CGSize(width: 320, height: 568), CGSize(width: 393, height: 852),
                       CGSize(width: 1024, height: 1366), CGSize(width: 1366, height: 1024)]
        for window in windows {
            let layout = StageLayout(size: window, safeArea: StageInsets(top: 40, left: 0, bottom: 24, right: 0))
            for orientation in StageOrientation.allCases {
                let chrome = DetailLayout.Chrome(safe: layout.rotated(for: orientation).safeRect, isVideo: true)
                #expect(chrome.infoCard.height > 0)
                #expect(!chrome.infoCard.intersects(chrome.videoBar))
                #expect(chrome.videoBar.maxY < chrome.bottom - stageMinimumHitTarget / 2)
            }
        }
    }
}
