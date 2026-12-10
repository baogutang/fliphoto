import CoreGraphics
import Foundation
import Testing
@testable import FPPages

@Suite struct GridZoomTests {
    private func columns(_ ladder: GridZoomLadder) -> [Int] { ladder.rungs.map(\.columns) }

    @Test func testLevelsBecomeColumnsByTargetWidth() {
        // 13-inch iPad in landscape, and a 6.3-inch phone in portrait.
        let pad = GridZoomLadder(width: 1376)
        #expect(columns(pad) == [4, 6, 9, 11, 18, 30])
        #expect(pad.rungs.map(\.level) == GridZoomLevel.allCases)
        let phone = GridZoomLadder(width: 402)
        #expect(columns(phone) == [1, 2, 3, 4, 5, 9])
        // The default level is the grid's column rule from before zooming.
        for width: CGFloat in [320, 402, 744, 1024, 1376] {
            let ladder = GridZoomLadder(width: width)
            #expect(ladder.rungs[ladder.index(of: .l3)].columns == TimelineGeometry.columns(for: width))
        }
    }

    @Test func testNeighboursWithTheSameColumnsMergeAndKeepTheDefault() {
        // 300 pt: L0 and L1 are both one column; L3's floor of 4 columns equals L4.
        let narrow = GridZoomLadder(width: 300)
        #expect(columns(narrow) == [1, 2, 4, 7])
        #expect(narrow.rungs[0].levels == [.l0, .l1])
        #expect(narrow.rungs[0].level == .l0)
        #expect(narrow.rungs[2].levels == [.l3, .l4])
        #expect(narrow.rungs[2].level == .l3)
        #expect(narrow.index(of: .l4) == 2)
        #expect(narrow.index(of: .l1) == 0)
        // Columns never go down as the cells get smaller, and every column count appears once.
        for width: CGFloat in stride(from: 200, through: 2_400, by: 37) {
            let counts = columns(GridZoomLadder(width: width))
            #expect(counts == counts.sorted())
            #expect(Set(counts).count == counts.count)
            #expect(counts.allSatisfy { $0 >= 1 })
        }
    }

    @Test func testSmallCellsHideBadgesNarrowTheGapAndFoldHeaders() {
        let pad = GridZoomLadder(width: 1376)
        let l4 = pad.rungs[pad.index(of: .l4)]
        let l5 = pad.rungs[pad.index(of: .l5)]
        #expect(l4.side >= 70 && l4.gap == 2 && l4.showsBadges)
        #expect(l5.side < 70 && l5.gap == 1 && !l5.showsBadges)
        #expect(l5.compactHeaders && !l4.compactHeaders)
        let width = CGFloat(l5.columns) * l5.side + CGFloat(l5.columns - 1) * l5.gap
        #expect(abs(width - 1376) < 0.001)
    }

    @Test func testPinchPositionIsContinuousAndRoundTrips() {
        let ladder = GridZoomLadder(width: 1376)
        for index in ladder.rungs.indices {
            let position = ladder.position(forSide: ladder.rungs[index].side)
            #expect(abs(position.z - Double(index)) < 1e-9)
            #expect(position.overshoot == 0)
        }
        var previous = -1.0
        for step in 0...400 {
            let side = 400 * pow(40.0 / 400.0, Double(step) / 400)
            let position = ladder.position(forSide: CGFloat(side))
            #expect(position.z >= previous - 1e-12)
            previous = position.z
            if position.overshoot == 0 {
                #expect(abs(Double(ladder.side(at: position.z)) - side) < 1e-6)
            }
        }
        // Halfway between two rungs is halfway in the log of the size.
        let a = Double(ladder.rungs[3].side)
        let b = Double(ladder.rungs[4].side)
        #expect(abs(ladder.position(forSide: CGFloat((a * b).squareRoot())).z - 3.5) < 1e-9)
        // Past the ends: the overshoot, in log of the size ratio.
        #expect(abs(ladder.position(forSide: ladder.rungs[0].side * 1.2).overshoot - log(1.2)) < 1e-9)
        #expect(ladder.position(forSide: ladder.rungs[5].side * 0.8).overshoot < 0)
    }

    @Test func testReleaseSettlesOnTheNearerRungUnlessStillMoving() {
        let ladder = GridZoomLadder(width: 402)
        #expect(ladder.target(from: 2.3, velocity: 0) == 2)
        #expect(ladder.target(from: 2.6, velocity: 0) == 3)
        // Fingers still closing (cells shrinking) carry it on; opening brings it back.
        #expect(ladder.target(from: 2.3, velocity: 3) == 3)
        #expect(ladder.target(from: 2.6, velocity: -3) == 2)
        // Never further than the rungs around the position.
        #expect(ladder.target(from: 2.3, velocity: 40) == 3)
        #expect(ladder.target(from: 2.6, velocity: -40) == 2)
        // From a whole rung, a quick pinch steps once; a slow one stays.
        #expect(ladder.target(from: 2, velocity: 1) == 2)
        #expect(ladder.target(from: 2, velocity: 6) == 3)
        #expect(ladder.target(from: 2, velocity: -6) == 1)
        #expect(ladder.target(from: 2, velocity: 40) == 3)
        #expect(ladder.target(from: 0, velocity: -6) == 0)
        #expect(ladder.target(from: 5, velocity: 6) == 5)
        #expect(ladder.target(from: -0.4, velocity: 0) == 0)
        #expect(ladder.target(from: 7, velocity: 0) == 5)
        // A pinch that ends just past a level, slowing down: stays there (even where the next
        // level is close, as on a 13-inch iPad between 9 and 11 columns).
        #expect(ladder.target(from: 2.004, velocity: 0.9) == 2)
        #expect(ladder.target(from: 1.996, velocity: -0.9) == 2)
        let pad = GridZoomLadder(width: 1376)
        #expect(pad.target(from: 2.001, velocity: 0.9) == 2)
        #expect(pad.target(from: 2.001, velocity: 3) == 3)
    }

    @Test func testRubberBandResistsAndInverts() {
        let limit = GridZoomLadder.stretchLimit
        var previous = 0.0
        // Up to pinching twice as far as the end allows.
        for step in 1...35 {
            let overshoot = Double(step) * 0.02
            let shown = GridZoomLadder.rubberBand(overshoot)
            #expect(shown > previous && shown < overshoot && shown < limit)
            #expect(abs(GridZoomLadder.rubberBand(-overshoot) + shown) < 1e-12)
            #expect(abs(GridZoomLadder.overshoot(forStretch: shown) - overshoot) < 1e-6)
            previous = shown
        }
        #expect(GridZoomLadder.rubberBand(0) == 0)
    }

    @Test func testAnchorStaysUnderTheFingersOnEveryLevel() {
        let ladder = GridZoomLadder(width: 1376)
        let counts = [180, 140, 12, 300]
        let viewport: CGFloat = 900
        // The 100th photo of the second month, a third of the way down, under a finger at y 420.
        for rung in ladder.rungs {
            let geometry = TimelineGeometry(width: 1376, columns: rung.columns, headerHeight: 48, counts: counts,
                                            gap: rung.gap)
            let frame = geometry.itemFrame(section: 1, item: 100)
            let offset = GridZoomLadder.anchoredOffset(cellTop: frame.minY, side: frame.height, fraction: 1.0 / 3,
                                                       screenY: 420, contentHeight: geometry.contentHeight,
                                                       viewportHeight: viewport)
            let maxOffset = geometry.contentHeight - viewport
            if offset > 0, offset < maxOffset {
                #expect(abs(frame.minY + frame.height / 3 - offset - 420) < 1e-9)
            }
            #expect(offset >= 0 && offset <= max(0, maxOffset))
            #expect(geometry.item(at: CGPoint(x: frame.midX, y: frame.midY)) == GridCell(section: 1, item: 100))
        }
        // Near the top of the timeline the offset stops at 0 instead of showing past the content.
        let geometry = TimelineGeometry(width: 1376, columns: 4, headerHeight: 48, counts: counts)
        let first = geometry.itemFrame(section: 0, item: 0)
        #expect(GridZoomLadder.anchoredOffset(cellTop: first.minY, side: first.height, fraction: 0.5, screenY: 600,
                                              contentHeight: geometry.contentHeight, viewportHeight: viewport) == 0)
    }

    @Test func testScaledLevelKeepsTheAnchorAndCoversTheView() {
        let viewport = CGSize(width: 1376, height: 900)
        let content: CGFloat = 20_000
        // At scale 1 the origin is the anchored scroll offset.
        let anchor = CGPoint(x: 700, y: 5_000)
        let point = CGPoint(x: 700, y: 420)
        let plain = GridZoomLadder.origin(anchor: anchor, point: point, scale: 1, width: 1376, contentHeight: content,
                                          viewport: viewport)
        let offset = GridZoomLadder.anchoredOffset(cellTop: 4_900, side: 200, fraction: 0.5, screenY: 420,
                                                   contentHeight: content, viewportHeight: 900)
        #expect(plain == CGPoint(x: 0, y: -offset))
        // Scaled about the anchor, the anchor stays under the fingers.
        for scale: CGFloat in [0.7, 0.85, 1.2, 1.5] {
            let origin = GridZoomLadder.origin(anchor: anchor, point: point, scale: scale, width: 1376,
                                               contentHeight: content, viewport: viewport)
            #expect(abs(origin.y + anchor.y * scale - point.y) < 1e-6)
            // Narrower than the view: wholly on screen; wider: no gap at either side.
            if scale < 1 {
                #expect(origin.x >= 0 && origin.x + 1376 * scale <= 1376 + 1e-6)
            } else {
                #expect(origin.x <= 0 && origin.x + 1376 * scale >= 1376 - 1e-6)
            }
        }
        // Near the top, the content never comes down past the top of the view.
        let top = GridZoomLadder.origin(anchor: CGPoint(x: 100, y: 120), point: CGPoint(x: 100, y: 600), scale: 0.8,
                                        width: 1376, contentHeight: content, viewport: viewport)
        #expect(top.y == 0)
        // Short content stays at the top.
        let short = GridZoomLadder.origin(anchor: CGPoint(x: 100, y: 300), point: CGPoint(x: 100, y: 100), scale: 1,
                                          width: 1376, contentHeight: 600, viewport: viewport)
        #expect(short.y == 0)
    }

    @Test func testLayoutSwitchesJustPastTheMiddleBetweenLevels() {
        let ladder = GridZoomLadder(width: 1376)
        #expect(ladder.layoutRung(at: 3.5, overshoot: 0, current: 3) == 3)
        #expect(ladder.layoutRung(at: 3.56, overshoot: 0, current: 3) == 4)
        // Back toward the middle: stays until just past it the other way.
        #expect(ladder.layoutRung(at: 3.48, overshoot: 0, current: 4) == 4)
        #expect(ladder.layoutRung(at: 3.44, overshoot: 0, current: 4) == 3)
        // One quick pinch can cross several levels.
        #expect(ladder.layoutRung(at: 5, overshoot: 0, current: 1) == 5)
        #expect(ladder.layoutRung(at: 0.2, overshoot: 0, current: 4) == 0)
        // Past the ends: the end level.
        #expect(ladder.layoutRung(at: 0, overshoot: 0.1, current: 1) == 0)
        #expect(ladder.layoutRung(at: 5, overshoot: -0.1, current: 4) == 5)
    }

    @Test func testGeometryFindsCellsAndPinsHeaders() {
        let geometry = TimelineGeometry(width: 402, columns: 4, headerHeight: 40, counts: [6, 0, 9], gap: 2)
        #expect(geometry.cellSide == 99)
        #expect(geometry.itemFrame(section: 0, item: 5) == CGRect(x: 101, y: 141, width: 99, height: 99))
        // Rows 0-1 of month 0 (items 0…5), through the header of month 2 and its first row.
        let range = geometry.items(from: 50, to: geometry.monthStarts[2] + 45)
        #expect(range?.first == GridCell(section: 0, item: 0))
        #expect(range?.last == GridCell(section: 2, item: 3))
        // Pinned while its month is under it, then pushed up by the next header.
        #expect(geometry.headerFrame(section: 0, pinnedTo: 60).minY == 60)
        #expect(geometry.headerFrame(section: 0, pinnedTo: 230).minY == geometry.monthStarts[1] - 40)
        #expect(geometry.headerFrame(section: 2, pinnedTo: 0).minY == geometry.monthStarts[2])
        #expect(geometry.item(at: CGPoint(x: 10, y: 20)) == nil)
    }
}
