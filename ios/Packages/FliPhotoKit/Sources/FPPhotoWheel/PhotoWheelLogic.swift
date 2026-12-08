import CoreGraphics
import FPPhysics
import Foundation

enum PhotoWheelLogic {
    static let box = WheelItemBox(width: 0.48, height: 0.535)

    static func cardSize(aspect: Double, unit: CGFloat) -> CGSize {
        let a = aspect.isFinite && aspect > 0 ? aspect : 0.75
        let limit = box.size(unit: unit)
        let width = min(limit.width, limit.height * a)
        return CGSize(width: width, height: width / a)
    }

    static func isDeleteArmed(offset: CGFloat, unit: CGFloat) -> Bool {
        unit > 0 && offset > 0.22 * unit
    }

    static func displayedSwipe(_ raw: CGFloat, unit: CGFloat) -> CGFloat {
        let limit = max(1, unit * 0.20)
        return raw >= 0 ? raw : limit * tanh(raw / limit)
    }

    static func rawSwipe(_ offset: CGFloat, unit: CGFloat) -> CGFloat {
        let limit = max(1, unit * 0.20)
        return offset >= 0 ? offset : -limit * atanh(min(-offset / limit, 0.995))
    }

    enum Swipe {
        case delete, keep, restore
    }

    static func release(offset: CGFloat, velocity: CGFloat, unit: CGFloat) -> Swipe {
        guard unit > 0 else { return .restore }
        if (isDeleteArmed(offset: offset, unit: unit) && velocity > -600)
            || (velocity > 1600 && offset > 0.04 * unit) { return .delete }
        if (offset < -0.10 * unit && velocity < 600)
            || (velocity < -1600 && offset < -0.03 * unit) { return .keep }
        return .restore
    }

    static func removalShift(at index: Int, remaining: Int) -> (from: Int, amount: Double)? {
        guard remaining > 0 else { return nil }
        return index < remaining ? (index, 1) : (0, -1)
    }
}

struct DetailZoom: Equatable {
    static let maxScale: CGFloat = 5
    static let doubleTapScale: CGFloat = 2.5
    var scale: CGFloat = 1
    var offset: CGPoint = .zero

    func magnified(to newScale: CGFloat, from previous: CGPoint, to current: CGPoint, frame: CGRect) -> Self {
        let next = min(max(newScale, 1), Self.maxScale)
        let ratio = next / scale
        return Self(scale: next, offset: CGPoint(
            x: current.x - frame.midX - (previous.x - frame.midX - offset.x) * ratio,
            y: current.y - frame.midY - (previous.y - frame.midY - offset.y) * ratio
        ))
    }

    func bounded(frame: CGRect, viewport: CGSize) -> Self {
        guard scale > 1 else { return Self() }
        let x = Self.axisBounds(length: viewport.width, media: frame.width * scale, center: frame.midX)
        let y = Self.axisBounds(length: viewport.height, media: frame.height * scale, center: frame.midY)
        return Self(scale: scale, offset: CGPoint(x: min(max(offset.x, x.lowerBound), x.upperBound),
                                                  y: min(max(offset.y, y.lowerBound), y.upperBound)))
    }

    private static func axisBounds(length: CGFloat, media: CGFloat, center: CGFloat) -> ClosedRange<CGFloat> {
        let low = length - media / 2 - center
        let high = media / 2 - center
        let middle = length / 2 - center
        return low <= high ? low...high : middle...middle
    }

    static func dismissProgress(drag: CGFloat, height: CGFloat) -> CGFloat {
        height > 0 ? min(max(drag / (0.30 * height), 0), 1) : 0
    }

    static func shouldDismiss(drag: CGFloat, velocity: CGFloat, height: CGFloat) -> Bool {
        height > 0 && (drag > 0.16 * height || (drag > 0 && velocity > 1400))
    }
}
