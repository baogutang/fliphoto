import CoreGraphics
import FPCore
import FPPhysics
import FPStage
import Foundation
import QuartzCore

struct BookLayout: Equatable {
    let stage: StageLayout
    let geometry: BookGeometry

    init(stage: StageLayout) {
        self.stage = stage
        let bookUnit: CGFloat
        switch stage.sizeClass {
        case .phone:
            bookUnit = stage.unit
        case .medium, .large:
            let safeW = stage.safeRect.width > 0 ? stage.safeRect.width : stage.width
            let safeH = stage.safeRect.height > 0 ? stage.safeRect.height : stage.height
            let fitWidth = safeW / 1.06
            let fitHeight = max(0, safeH - 160) / 0.88
            bookUnit = max(stage.unit, min(fitWidth, fitHeight))
        }
        geometry = BookGeometry(unit: bookUnit, center: CGPoint(x: stage.bounds.midX, y: stage.bounds.midY))
    }

    var chromeInset: CGFloat {
        switch stage.sizeClass {
        case .phone: 0.04 * stage.unit
        case .medium: 0.055 * stage.unit
        case .large: 0.065 * stage.unit
        }
    }

    var chromePillWidth: CGFloat { min(max(0.50 * stage.unit, 135), 188) }

    /// The rotated pill stands upright in the portrait window. Leave room for its entire hit
    /// region at the bottom and for the hardware safe area at the top.
    private var sidewaysRange: ClosedRange<Double> {
        let top = stage.safeRect.minY + chromeInset
        let bottom = stage.safeRect.maxY - chromeInset - chromePillWidth
        return top...max(top, bottom)
    }

    var landscapeScale: Double {
        let g = geometry
        guard g.unit > 0 else { return 1 }
        let longEdge = 2 * (g.visibleHalfWidth + g.peekReveal)
        let available = sidewaysRange.upperBound - sidewaysRange.lowerBound
        return max(1, min(0.80 * stage.width / g.visibleOuterHeight, available / longEdge))
    }

    func pose(angle: Double) -> BookPose {
        let g = geometry
        let fraction = min(abs(angle) / (.pi / 2), 1)
        let sidewaysScale = landscapeScale
        let halfSpan = (g.visibleHalfWidth + g.peekReveal) * sidewaysScale
        let range = sidewaysRange
        let sidewaysY = range.upperBound - range.lowerBound >= 2 * halfSpan
            ? min(max(g.center.y, range.lowerBound + halfSpan), range.upperBound - halfSpan)
            : (range.lowerBound + range.upperBound) / 2
        let shift = CGPoint(x: (angle < 0 ? 1.0 : -1.0) * 0.07 * g.unit * fraction,
                            y: (sidewaysY - g.center.y) * fraction)
        return BookPose(geometry: g, angle: angle, fraction: fraction, shift: shift,
                        scale: 1 + (sidewaysScale - 1) * fraction)
    }

    func titleCenter(at pose: BookPose) -> CGPoint {
        let safe = stage.safeRect
        let g = geometry
        let side = pose.angle < 0 ? max(safe.minX + 21, stage.width * 0.085)
            : min(safe.maxX - 21, stage.width * 0.915)
        let top = max(safe.minY + stageMinimumHitTarget + chromeInset, g.center.y - 0.43 * g.unit)
        return CGPoint(x: g.center.x + (side - g.center.x) * pose.fraction,
                       y: top + (pose.center.y - top) * pose.fraction)
    }
}

struct BookPose {
    let geometry: BookGeometry
    let angle: Double
    let fraction: Double
    let shift: CGPoint
    let scale: Double

    var center: CGPoint { CGPoint(x: geometry.center.x + shift.x, y: geometry.center.y + shift.y) }
    var transform: CGAffineTransform {
        CGAffineTransform(scaleX: scale, y: scale).rotated(by: angle)
    }

    func toBook(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - center.x, y: point.y - center.y).applying(transform.inverted())
    }

    func toView(_ point: CGPoint) -> CGPoint {
        let mapped = point.applying(transform)
        return CGPoint(x: mapped.x + center.x, y: mapped.y + center.y)
    }

    var restingBounds: CGRect {
        flatBounds(CGRect(x: 0, y: 0, width: geometry.spreadWidth, height: geometry.pageHeight))
    }

    func flatBounds(_ rect: CGRect) -> CGRect {
        let g = geometry
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        // The center column has a vertex on the spine as well as the outer corners.
        let xs = rect.minX < g.h && rect.maxX > g.h ? [rect.minX, g.h, rect.maxX] : [rect.minX, rect.maxX]
        for x in xs {
            let u = x - g.h
            let alpha = u < 0 ? -g.fold : g.fold
            for y in [rect.minY, rect.maxY] {
                let v = y - g.pageHeight / 2
                let p = toView(CGPoint(x: g.projX(u: u, alpha: alpha), y: g.projY(u: u, v: v, alpha: alpha)))
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func flatPoint(at bookPoint: CGPoint, alpha: Double, right: Bool) -> CGPoint? {
        let g = geometry
        let u = g.unprojU(x: bookPoint.x, alpha: alpha)
        let v = g.unprojV(y: bookPoint.y, u: u, alpha: alpha)
        let outer = right ? u : -u
        guard u.isFinite, outer >= 0, outer <= g.h, abs(v) <= g.pageHeight / 2 else { return nil }
        let radius = g.cornerRadius
        let cornerX = max(0, outer - (g.h - radius))
        let cornerY = max(0, abs(v) - (g.pageHeight / 2 - radius))
        guard cornerX * cornerX + cornerY * cornerY <= radius * radius else { return nil }
        return CGPoint(x: g.h + u, y: g.pageHeight / 2 + v)
    }

    func flatPoint(at bookPoint: CGPoint) -> CGPoint? {
        let right = bookPoint.x >= 0
        return flatPoint(at: bookPoint, alpha: right ? geometry.fold : -geometry.fold, right: right)
    }
}

/// The same flat grid is used for rasterization, touch hit testing, and VoiceOver.
struct CalendarGrid: Sendable {
    let geometry: BookGeometry

    var left: CGFloat { geometry.spreadWidth * 0.057 }
    var right: CGFloat { geometry.spreadWidth - left }
    var top: CGFloat { geometry.pageHeight * 0.284 }
    var bottom: CGFloat { geometry.pageHeight * 0.948 }
    var columnWidth: CGFloat { (right - left) / 7 }
    var rowHeight: CGFloat { (bottom - top) / 6 }
    var chipTop: CGFloat { geometry.pageHeight * 0.212 }
    var chipBottom: CGFloat { geometry.pageHeight * 0.266 }

    func cell(_ slot: Int) -> CGRect {
        CGRect(x: left + CGFloat(slot % 7) * columnWidth, y: top + CGFloat(slot / 7) * rowHeight,
               width: columnWidth, height: rowHeight)
    }

    func cell(day: Int, in month: MonthSpread) -> CGRect { cell(month.firstWeekdayMondayBased + day - 1) }

    func day(at point: CGPoint, in month: MonthSpread) -> Int? {
        guard point.x >= left, point.x < right, point.y >= top, point.y < bottom else { return nil }
        let column = min(6, Int((point.x - left) / columnWidth))
        let row = min(5, Int((point.y - top) / rowHeight))
        let day = row * 7 + column - month.firstWeekdayMondayBased + 1
        return day >= 1 && day <= month.daysInMonth ? day : nil
    }

    func isWeekend(day: Int, in month: MonthSpread) -> Bool {
        (month.firstWeekdayMondayBased + day - 1) % 7 >= 5
    }
}

/// The index avoids splitting a label over the spine and leaves room for translated month names.
struct MonthIndex {
    let labels: [CGRect]

    init(grid: CalendarGrid, leftStart: CGFloat, rightEnd: CGFloat, widths: [CGFloat]) {
        let g = grid.geometry
        let gutter = 0.016 * g.unit
        let leftSpan = max(0, g.h - gutter - leftStart)
        let rightSpan = max(0, rightEnd - g.h - gutter)
        let n = widths.count
        var bestSplit = 0
        var bestGap = -CGFloat.infinity
        for split in 0...n {
            let leftGap = split == 0 ? .infinity : (leftSpan - widths.prefix(split).reduce(0, +)) / CGFloat(split)
            let rightGap = split == n ? .infinity : (rightSpan - widths.dropFirst(split).reduce(0, +)) / CGFloat(n - split)
            if min(leftGap, rightGap) > bestGap {
                bestGap = min(leftGap, rightGap)
                bestSplit = split
            }
        }
        var result: [CGRect] = []
        for (indices, start, span) in [(0..<bestSplit, leftStart, leftSpan), (bestSplit..<n, g.h + gutter, rightSpan)] {
            guard !indices.isEmpty else { continue }
            let total = widths[indices].reduce(0, +)
            let scale = total > 0 ? min(1, span / total) : 1
            let gap = (span - total * scale) / CGFloat(indices.count)
            var x = start
            for i in indices {
                let width = widths[i] * scale + gap
                result.append(CGRect(x: x, y: 0.08 * g.pageHeight, width: width, height: 0.125 * g.pageHeight))
                x += width
            }
        }
        labels = result
    }

    func month(at point: CGPoint) -> Int? {
        labels.firstIndex { $0.contains(point) }.map { $0 + 1 }
    }
}


extension BookGeometry {
    /// Layer-local perspective, anchored on the spine. The rotation puts positive z toward the
    /// eye on both resting halves, then the slot scale acts on the projected position.
    func halfTransform(alpha: Double, slot: Double, deep: Double) -> CATransform3D {
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / d
        let tilt = CATransform3DMakeRotation(-alpha, 0, 1, 0)
        let scale = slotScale(slot, deep: deep)
        return CATransform3DConcat(CATransform3DConcat(tilt, perspective),
                                   CATransform3DMakeScale(scale, scale, 1))
    }
}
