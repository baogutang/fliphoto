import CoreGraphics
import Foundation

/// Geometry of the two-ring wheel (home book wheel and photo wheel). Port of Android
/// `WheelGeometry`, same defaults.
///
/// Lengths are fractions of the layout unit `u` (Android: the screen width W; iOS:
/// `StageLayout.unit`, which equals the window width on every iPhone in portrait), except
/// [centerY], a fraction of the wheel's height H. Coordinates are portrait wheel-local points:
/// x right, y down, origin at the wheel's top-left (add your own x offset to centre the wheel in a
/// wider window).
///
/// Item `i` at wheel position `p` (fractional index) has `d = i − p`. On a ring with centre
/// `(cx, cy)`, radius `R` and spacing `s`, its angle is `θ = d·s`, its centre is
/// `(cx + R·cosθ, cy + R·sinθ)` and it is turned by `θ` (clockwise below the focus).
///
/// Every function is pure and allocation-free, so it can run per frame and be checked by hand.
public struct WheelGeometry: Hashable, Sendable {
    /// x of the focused item's centre (× u). The ring centre is at `itemFocusX − itemRadius`.
    public var itemFocusX: Double = 0.683
    /// Item ring radius (× u).
    public var itemRadius: Double = 1.77
    /// Angle between neighbouring items, degrees.
    public var itemSpacingDeg: Double = 19.7
    /// x of the focused label's centre (× u).
    public var labelFocusX: Double = 0.25
    /// Label ring radius (× u).
    public var labelRadius: Double = 1.74
    /// Angle between neighbouring labels, degrees.
    public var labelSpacingDeg: Double = 11.8
    /// y of both ring centres (× H).
    public var centerY: Double = 0.5
    /// ▶ pointer centre x (× u); y is [centerY].
    public var pointerX: Double = 0.085
    /// Scale of the focused item (|d| = 0); eases to 1 at |d| = 1.
    public var focusedItemScale: Double = 1.08
    /// Scale of the focused label (|d| = 0); eases to 1 at |d| = 1.
    public var focusedLabelScale: Double = 1.12
    /// Label opacity at |d| = 1, 2, 3 (1 at the focus, 0 from 4 on).
    public var labelAlpha1: Double = 0.55
    public var labelAlpha2: Double = 0.30
    public var labelAlpha3: Double = 0.14
    /// Blur radius of far labels (× u), reached at |d| = 3, starting at |d| = 1.5. 0 = off (default).
    public var farLabelBlur: Double = 0
    /// How many items before and after the focus are kept alive.
    public var visibleRadius: Int = 3

    public init() {}

    public static let standard = WheelGeometry()

    private var itemSpacingRad: Double { itemSpacingDeg * .pi / 180 }
    private var labelSpacingRad: Double { labelSpacingDeg * .pi / 180 }

    // MARK: Item ring

    /// Item rotation in degrees (clockwise positive in y-down coordinates).
    public func itemAngleDeg(_ d: Double) -> Double { d * itemSpacingDeg }

    /// Item rotation in radians (what `CGAffineTransform(rotationAngle:)` wants).
    public func itemAngle(_ d: Double) -> Double { d * itemSpacingRad }

    public func itemCenterX(_ d: Double, unit u: Double) -> Double {
        (itemFocusX - itemRadius) * u + itemRadius * u * cos(d * itemSpacingRad)
    }

    public func itemCenterY(_ d: Double, unit u: Double, height h: Double) -> Double {
        centerY * h + itemRadius * u * sin(d * itemSpacingRad)
    }

    public func itemCenter(_ d: Double, unit u: Double, height h: Double) -> CGPoint {
        CGPoint(x: itemCenterX(d, unit: u), y: itemCenterY(d, unit: u, height: h))
    }

    /// Finger travel that moves the wheel by one item: `R·sin(spacing)` (≈ 0.597 u).
    public func pitch(unit u: Double) -> Double { itemRadius * u * sin(itemSpacingRad) }

    public func itemScale(_ d: Double) -> Double { 1 + (focusedItemScale - 1) * focusWeight(d) }

    // MARK: Label ring

    public func labelAngleDeg(_ d: Double) -> Double { d * labelSpacingDeg }

    public func labelAngle(_ d: Double) -> Double { d * labelSpacingRad }

    public func labelCenterX(_ d: Double, unit u: Double) -> Double {
        (labelFocusX - labelRadius) * u + labelRadius * u * cos(d * labelSpacingRad)
    }

    public func labelCenterY(_ d: Double, unit u: Double, height h: Double) -> Double {
        centerY * h + labelRadius * u * sin(d * labelSpacingRad)
    }

    public func labelCenter(_ d: Double, unit u: Double, height h: Double) -> CGPoint {
        CGPoint(x: labelCenterX(d, unit: u), y: labelCenterY(d, unit: u, height: h))
    }

    public func labelScale(_ d: Double) -> Double { 1 + (focusedLabelScale - 1) * focusWeight(d) }

    /// 1 at the focus, [labelAlpha1] at |d| = 1, [labelAlpha2] at 2, [labelAlpha3] at 3, 0 from 4.
    public func labelAlpha(_ d: Double) -> Double {
        let a = abs(d)
        switch a {
        case ...1: return lerp(1, labelAlpha1, a)
        case ...2: return lerp(labelAlpha1, labelAlpha2, a - 1)
        case ...3: return lerp(labelAlpha2, labelAlpha3, a - 2)
        case ...4: return lerp(labelAlpha3, 0, a - 3)
        default: return 0
        }
    }

    /// Blur radius (points) of a label at distance d (0 until |d| = 1.5).
    public func labelBlur(_ d: Double, unit u: Double) -> Double {
        let a = abs(d)
        if a <= 1.5 { return 0 }
        return farLabelBlur * u * min((a - 1.5) / 1.5, 1)
    }

    /// ▶ pointer centre.
    public func pointerCenter(unit u: Double, height h: Double) -> CGPoint {
        CGPoint(x: pointerX * u, y: centerY * h)
    }

    // MARK: Helpers

    /// Smooth 1 → 0 as |d| goes 0 → 1 (smoothstep), 0 beyond.
    public func focusWeight(_ d: Double) -> Double {
        let t = min(max(1 - abs(d), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Pose of an item box of [size] at distance [d]; [extraRotation] (radians) is added (landscape).
    public func itemPose(_ d: Double, unit u: Double, height h: Double, size: CGSize, extraRotation: Double = 0) -> WheelItemPose {
        WheelItemPose(center: itemCenter(d, unit: u, height: h), rotation: itemAngle(d) + extraRotation, scale: itemScale(d), size: size)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}

/// Size of the box every wheel item is laid out in, as fractions of the layout unit.
public struct WheelItemBox: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// Home wheel closed book: 0.41 u × 0.50 u.
    public static let closedBook = WheelItemBox(width: 0.41, height: 0.50)

    public func size(unit u: Double) -> CGSize { CGSize(width: width * u, height: height * u) }
}

/// Where one wheel item is drawn: its box of [size] scaled by [scale] and turned by [rotation]
/// (radians, clockwise in y-down coordinates, landscape content rotation included) around [center].
public struct WheelItemPose: Hashable, Sendable {
    public var center: CGPoint
    public var rotation: Double
    public var scale: Double
    public var size: CGSize

    public init(center: CGPoint, rotation: Double, scale: Double, size: CGSize) {
        self.center = center
        self.rotation = rotation
        self.scale = scale
        self.size = size
    }

    /// Axis-aligned bounds of the scaled box before rotation (exact when upright).
    public var bounds: CGRect {
        let w = size.width * scale
        let h = size.height * scale
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }

    /// The transform that puts a view of [size] centred at the origin into this pose
    /// (apply to a layer whose position is [center]).
    public var transform: CGAffineTransform {
        CGAffineTransform(rotationAngle: rotation).scaledBy(x: scale, y: scale)
    }

    /// Same pose moved by (dx, dy), e.g. into another coordinate space.
    public func offsetBy(dx: Double, dy: Double) -> WheelItemPose {
        WheelItemPose(center: CGPoint(x: center.x + dx, y: center.y + dy), rotation: rotation, scale: scale, size: size)
    }
}
