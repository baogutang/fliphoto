import CoreGraphics
import Foundation

/// All measurements of the open book for one layout, in points of the *portrait* frame.
/// Port of Android `book/BookGeometry.kt` (same constants), without the drawing paths.
///
/// Coordinates:
///  - **Book space**: origin at the spread centre (middle of the spine), x right, y down.
///  - **Content (u, v)** of a half page: u is the distance from the spine along the page (right
///    half 0...h, left half −h...0), v is vertical from the spread centre.
///  - **Flat spread** (what gets rasterised): x 0...[spreadWidth], y 0...[pageHeight]; spine at x = h.
///
/// A half page with content angle α is projected with a pinhole camera [d] in front of the spine:
///   x' = u·cosα / w,  y' = v / w,  w = 1 − u·sinα / d.
/// The right half rests at α = fold, the left at α = −fold; a turning leaf at leaf angle
/// A ∈ [fold, π − fold] shows its front (right content) with α = A and its back (left content of the
/// next spread) with α = A − π. Leaf position p ∈ [0, 1] maps to A = fold + p·sweep.
public struct BookGeometry: Hashable, Sendable {
    /// Each half page leans toward the reader by this much at rest (degrees).
    public static let foldDegrees: Double = 13
    /// Eye distance from the page plane, in flat half-page widths. Larger = flatter perspective.
    public static let cameraFactor: Double = 5

    /// The layout unit the book is sized by (Android: screen width W).
    public let unit: Double
    /// Spread centre in the portrait frame.
    public let center: CGPoint

    public let fold: Double
    public let sinFold: Double
    public let cosFold: Double
    /// How much bigger the outer edge looks than the spine at rest.
    public let outerScale: Double
    /// Visible half width (spine to outer edge) at rest: the spread is 0.84 u wide.
    public let visibleHalfWidth: Double
    /// Visible height at the outer edge (0.645 u); the spine is [pageHeight].
    public let visibleOuterHeight: Double
    /// Flat half-page width.
    public let h: Double
    /// Flat page height (= visible height at the spine, ≈ 0.615 u).
    public let pageHeight: Double
    public let spreadWidth: Double
    /// Camera distance.
    public let d: Double
    /// Outer corner radius on the flat page.
    public let cornerRadius: Double
    /// How much of a neighbouring month shows beyond the outer edge.
    public let peekReveal: Double
    /// Leaf angle sweep from resting right to resting left (π − 2·fold).
    public let sweep: Double

    /// - Parameters:
    ///   - unit: layout unit (`StageLayout.unit`; the portrait window width on iPhone).
    ///   - center: where the spine centre sits (Android: the screen centre).
    public init(unit: Double, center: CGPoint) {
        self.unit = unit
        self.center = center
        fold = Self.foldDegrees * .pi / 180
        sinFold = sin(fold)
        cosFold = cos(fold)
        outerScale = Self.cameraFactor / (Self.cameraFactor - sinFold)
        visibleHalfWidth = 0.42 * unit
        visibleOuterHeight = 0.645 * unit
        h = visibleHalfWidth / (cosFold * outerScale)
        pageHeight = visibleOuterHeight / outerScale
        spreadWidth = 2 * h
        d = Self.cameraFactor * h
        cornerRadius = 0.0385 * unit
        peekReveal = 0.07 * unit
        sweep = .pi - 2 * fold
    }

    /// Android's layout: unit = width, centred in a width × height frame.
    public init(width: Double, height: Double) {
        self.init(unit: width, center: CGPoint(x: width / 2, y: height / 2))
    }

    public func angle(ofPosition p: Double) -> Double { fold + p * sweep }
    public func position(ofAngle a: Double) -> Double { (a - fold) / sweep }

    // MARK: Projection

    public func projW(u: Double, alpha: Double) -> Double { 1 - u * sin(alpha) / d }
    public func projX(u: Double, alpha: Double) -> Double { u * cos(alpha) / projW(u: u, alpha: alpha) }
    public func projY(u: Double, v: Double, alpha: Double) -> Double { v / projW(u: u, alpha: alpha) }

    /// Inverse of [projX] for a page with content angle [alpha].
    public func unprojU(x: Double, alpha: Double) -> Double { x / (cos(alpha) + x * sin(alpha) / d) }
    public func unprojV(y: Double, u: Double, alpha: Double) -> Double { y * projW(u: u, alpha: alpha) }

    /// Projected x of the point [u] along a leaf at leaf angle [a] (front side).
    public func leafX(u: Double, angle a: Double) -> Double { u * cos(a) * d / (d - u * sin(a)) }

    /// dX/dA of [leafX]; negative on the leaf range for u ≤ h.
    public func leafXSlope(u: Double, angle a: Double) -> Double {
        let den = d - u * sin(a)
        return u * d * (u - d * sin(a)) / (den * den)
    }

    /// Leaf angle that puts the point [u] of the leaf at projected x = [x] (bisection, 26 steps).
    public func solveLeafAngle(x: Double, u: Double) -> Double {
        var lo = fold
        var hi = .pi - fold
        if x >= leafX(u: u, angle: lo) { return lo }
        if x <= leafX(u: u, angle: hi) { return hi }
        for _ in 0..<26 {
            let mid = (lo + hi) * 0.5
            if leafX(u: u, angle: mid) > x { lo = mid } else { hi = mid }
        }
        return (lo + hi) * 0.5
    }

    /// Converts a point in the portrait frame to book space.
    public func toBook(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - center.x, y: p.y - center.y) }
    /// Converts a point in book space to the portrait frame.
    public func fromBook(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + center.x, y: p.y + center.y) }

    /// Visible bounds of the resting spread in the portrait frame (outer edges are the tallest).
    public var restingSpreadBounds: CGRect {
        CGRect(x: center.x - visibleHalfWidth, y: center.y - visibleOuterHeight / 2, width: 2 * visibleHalfWidth, height: visibleOuterHeight)
    }

    // MARK: Stacks of neighbouring months

    /// Scale of a page [slot] places away from the open spread (0 open, ±1 the peeking neighbour,
    /// ±2 hidden behind it). [deep] (0...1) opens up deeper stacks in landscape.
    public func slotScale(_ slot: Double, deep: Double) -> Double {
        let a = abs(slot)
        let near = min(a, 1)
        let far = min(max(a - 1, 0), 3)
        return 1 - 0.085 * near - (0.05 - 0.035 * deep) * far
    }

    /// Horizontal shift of a page at [slot] so its outer edge reveals [peekReveal].
    public func slotDx(_ slot: Double, deep: Double) -> Double {
        if slot == 0 { return 0 }
        let a = abs(slot)
        let reveal = peekReveal * min(a, 1) + 0.032 * unit * deep * min(max(a - 1, 0), 3)
        return (slot > 0 ? 1 : -1) * (visibleHalfWidth * (1 - slotScale(slot, deep: deep)) + reveal)
    }

    // MARK: Boundary lift (rubber band at the first / last page)

    /// Most a first / last page can lift, radians (≈ 23°).
    public static let maxLift: Double = 0.40

    /// Lift angle for a finger travel [distance] past the end (points; 0 or less = no lift).
    public func liftAngle(forDistance distance: Double) -> Double {
        distance <= 0 ? 0 : Self.maxLift * (1 - exp(-distance / (0.6 * h)))
    }

    /// Inverse of [liftAngle(forDistance:)] (so a caught lift continues without a jump).
    public func liftDistance(forAngle angle: Double) -> Double {
        angle <= 0 ? 0 : -0.6 * h * log(1 - min(angle / Self.maxLift, 0.98))
    }
}
