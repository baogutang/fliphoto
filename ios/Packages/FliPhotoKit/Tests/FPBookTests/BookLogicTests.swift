import CoreGraphics
import FPCore
import FPPhysics
import FPStage
import Testing
@testable import FPBook

struct BookLogicTests {
    @Test func spreadFitsTheThreeStageSizes() {
        for (size, expected) in [
            (CGSize(width: 320, height: 568), StageSizeClass.phone),
            (CGSize(width: 800, height: 1200), .medium),
            (CGSize(width: 1366, height: 1024), .large),
        ] {
            let stage = StageLayout(size: size)
            let layout = BookLayout(stage: stage)
            let rect = layout.pose(angle: 0).restingBounds
            #expect(stage.sizeClass == expected)
            if expected == .phone {
                #expect(abs(layout.geometry.unit - stage.unit) < 1e-8)
            } else {
                #expect(layout.geometry.unit >= stage.unit)
            }
            #expect(abs(rect.width - 0.84 * layout.geometry.unit) < 1e-8)
            #expect(abs(rect.height - 0.645 * layout.geometry.unit) < 1e-8)
            #expect(stage.bounds.contains(rect))
            #expect(abs(rect.midX - stage.bounds.midX) < 1e-8)
            #expect(abs(rect.midY - stage.bounds.midY) < 1e-8)
        }
    }

    @Test func inverseProjectionAndRotatedCellBoundsIncludeTheSpine() throws {
        let stage = StageLayout(size: CGSize(width: 393, height: 852), safeArea: StageInsets(top: 59, bottom: 34))
        let layout = BookLayout(stage: stage)
        let grid = CalendarGrid(geometry: layout.geometry)
        let rect = grid.cell(3)
        let g = layout.geometry
        #expect(rect.minX < g.h && rect.maxX > g.h)
        for angle in [0, Double.pi / 2, -Double.pi / 2] {
            let pose = layout.pose(angle: angle)
            let cell = pose.flatBounds(rect)
            #expect(stage.safeRect.contains(cell))
            for x in [rect.minX, g.h, rect.maxX] {
                for y in [rect.minY, rect.maxY] {
                    let u = x - g.h
                    let alpha = u < 0 ? -g.fold : g.fold
                    let point = CGPoint(x: g.projX(u: u, alpha: alpha),
                                        y: g.projY(u: u, v: y - g.pageHeight / 2, alpha: alpha))
                    let projected = pose.toView(point)
                    #expect(cell.insetBy(dx: -1e-8, dy: -1e-8).contains(projected))
                    let flat = try #require(pose.flatPoint(at: pose.toBook(projected)))
                    #expect(abs(flat.x - x) < 1e-8)
                    #expect(abs(flat.y - y) < 1e-8)
                }
            }
        }
        #expect(layout.landscapeScale > 1)
    }

    @Test func sidewaysBookKeepsClearOfTheRotatedPillOnASmallPhone() {
        let stage = StageLayout(size: CGSize(width: 320, height: 568), safeArea: StageInsets(top: 20))
        let layout = BookLayout(stage: stage)
        for angle in [Double.pi / 2, -Double.pi / 2] {
            let bounds = layout.pose(angle: angle).restingBounds
            #expect(stage.safeRect.contains(bounds))
            #expect(bounds.maxY < stage.safeRect.maxY - layout.chromeInset - layout.chromePillWidth)
        }
        #expect(layout.landscapeScale > 1)
    }

    @Test func layerProjectionMatchesHitTestProjection() {
        let g = BookGeometry(unit: 393, center: .zero)
        for (alpha, u) in [(g.fold, g.h), (-g.fold, -g.h), (0.9, g.h * 0.7), (-0.9, -g.h * 0.7)] {
            for slot in [-2.0, 0, 1] {
                let v = g.pageHeight / 2
                let deep = 0.65
                let t = g.halfTransform(alpha: alpha, slot: slot, deep: deep)
                let w = u * t.m14 + v * t.m24 + t.m44
                let x = (u * t.m11 + v * t.m21 + t.m41) / w
                let y = (u * t.m12 + v * t.m22 + t.m42) / w
                let slotScale = g.slotScale(slot, deep: deep)
                #expect(abs(x - g.projX(u: u, alpha: alpha) * slotScale) < 1e-8)
                #expect(abs(y - g.projY(u: u, v: v, alpha: alpha) * slotScale) < 1e-8)
            }
        }
    }

    @Test func leapMonthAndIndexHitTargets() {
        let layout = BookLayout(stage: StageLayout(size: CGSize(width: 320, height: 568)))
        let grid = CalendarGrid(geometry: layout.geometry)
        let month = MonthSpread(year: 2024, month: 2, photos: [], days: [:], daysInMonth: 29, firstWeekdayMondayBased: 3)
        for day in 1...29 {
            let cell = grid.cell(day: day, in: month)
            #expect(grid.day(at: CGPoint(x: cell.midX, y: cell.midY), in: month) == day)
        }
        let before = grid.cell(2), after = grid.cell(32)
        #expect(grid.day(at: CGPoint(x: before.midX, y: before.midY), in: month) == nil)
        #expect(grid.day(at: CGPoint(x: after.midX, y: after.midY), in: month) == nil)
        #expect(grid.isWeekend(day: 3, in: month))
        #expect(!grid.isWeekend(day: 2, in: month))

        let unit = layout.geometry.unit
        let index = MonthIndex(grid: grid, leftStart: 0.29 * unit, rightEnd: 0.72 * unit,
                               widths: (1...12).map { CGFloat($0 + 6) })
        #expect(index.labels.count == 12)
        for (offset, label) in index.labels.enumerated() {
            #expect(label.maxX < layout.geometry.h || label.minX > layout.geometry.h)
            #expect(index.month(at: CGPoint(x: label.midX, y: label.midY)) == offset + 1)
        }
    }

    @Test func slowDragReturnsAndCatchDoesNotRepeatLift() {
        var book = BookTurn(count: 13, page: 4)
        var events: [BookTurn.Event] = []
        book.grab(4)
        book.drag(4, to: 0.35)
        book.release(4, velocity: 0)
        advance(&book, seconds: 0.6, events: &events)
        #expect(book.page == 4)
        #expect(events == [.land(strength: BookMotion.returnStrength, closedCover: false)])

        events.removeAll()
        book.turn(to: 5)
        advance(&book, seconds: 0.12, events: &events)
        let held = book.positions[4]
        #expect(held > 0 && held < 1)
        book.grab(4)
        #expect(!book.needsFrames)
        advance(&book, seconds: 0.09, events: &events)
        #expect(book.positions[4] == held)
        #expect(book.caughtFlying(4, toward: 1))
        book.resume(4)
        advance(&book, seconds: 0.8, events: &events)
        #expect(book.page == 5 && !book.isBusy)
        #expect(events.count == 2)
        #expect(book.positions[4] == 1)
    }

    @Test func fiveQuickFlicksKeepLeafOrderAndLandFivePagesLater() {
        var book = BookTurn(count: 13, page: 1)
        var events: [BookTurn.Event] = []
        for leaf in 1...5 {
            book.grab(leaf)
            book.drag(leaf, to: 0.21)
            book.release(leaf, velocity: 5, forcedSide: 1)
            advance(&book, seconds: 0.025, events: &events)
            #expect(book.page == leaf + 1)
            #expect(zip(book.positions, book.positions.dropFirst()).allSatisfy { $0 >= $1 })
        }
        #expect(book.positions.filter { $0 > 0 && $0 < 1 }.count >= 3)
        advance(&book, seconds: 1, events: &events)
        #expect(book.page == 6 && !book.isBusy)
        #expect(book.positions.prefix(6).allSatisfy { $0 == 1 })
        #expect(book.positions.dropFirst(6).allSatisfy { $0 == 0 })
        #expect(events.count == 10)
    }

    @Test func closingCoverAnnouncesBeforeClosedCoverContact() throws {
        var book = BookTurn(count: 13, page: 1)
        var closing: Double?
        var contact: Double?
        book.turn(to: 0)
        for frame in 1...65 {
            let now = Double(frame) * 0.005
            book.step(0.005, closeLead: 0.035) { event in
                if case .coverClosing = event { closing = now }
                if case .land(_, closedCover: true) = event { contact = now }
            }
        }
        let lead = try #require(contact) - #require(closing)
        #expect(abs(lead - 0.035) <= 0.00501)
        #expect(abs((contact ?? 0) - BookMotion.programmaticSingle) <= 0.00501)
    }

    @Test func reversingARiffleRetargetsEveryLeafAndLandsInOrder() {
        var book = BookTurn(count: 13, page: 1)
        var events: [BookTurn.Event] = []
        book.turn(to: 10)
        advance(&book, seconds: 0.15, events: &events)
        book.turn(to: 0)
        advance(&book, seconds: 1.5, events: &events)
        #expect(book.page == 0 && !book.isBusy)
        #expect(book.positions.allSatisfy { $0 == 0 })
        #expect(events.filter { $0 == .coverClosing }.count == 1)
    }

    @Test func boundarySpringCanBeCaughtAndSettlesWithASoftLanding() {
        var book = BookTurn(count: 13, page: 0)
        var events: [BookTurn.Event] = []
        book.grabBoundary(1)
        book.dragBoundary(to: 1)
        #expect(book.boundary?.angle == BookGeometry.maxLift)
        book.releaseBoundary()
        advance(&book, seconds: 0.09, events: &events)
        book.grabBoundary(1)
        let held = book.boundary?.angle
        advance(&book, seconds: 0.08, events: &events)
        #expect(book.boundary?.angle == held)
        book.releaseBoundary()
        advance(&book, seconds: 0.8, events: &events)
        #expect(book.boundary == nil && book.page == 0 && !book.isBusy)
        #expect(events == [.land(strength: BookMotion.returnStrength, closedCover: false)])
    }

    private func advance(_ book: inout BookTurn, seconds: Double, events: inout [BookTurn.Event]) {
        for _ in 0..<Int((seconds / 0.005).rounded()) {
            book.step(0.005, closeLead: 0.035) { events.append($0) }
        }
    }
}
