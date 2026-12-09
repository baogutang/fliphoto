import CoreGraphics
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A colour written the Android way, `0xAARRGGBB`, in sRGB.
///
/// One value type that converts to every colour type the app needs: SwiftUI `Color` for the
/// shell, `CGColor` for layers and raster drawing, `UIColor` for UIKit views.
public struct StageColor: Hashable, Sendable {
    /// `0xAARRGGBB`.
    public let argb: UInt32

    public init(argb: UInt32) { self.argb = argb }

    /// Opaque colour from `0xRRGGBB`.
    public init(rgb: UInt32) { self.argb = 0xFF00_0000 | (rgb & 0x00FF_FFFF) }

    public var alpha: Double { Double((argb >> 24) & 0xFF) / 255 }
    public var red: Double { Double((argb >> 16) & 0xFF) / 255 }
    public var green: Double { Double((argb >> 8) & 0xFF) / 255 }
    public var blue: Double { Double(argb & 0xFF) / 255 }

    /// Same colour with its alpha replaced (Compose `copy(alpha =)`). Rounded to 8 bits.
    public func withAlpha(_ a: Double) -> StageColor {
        let a8 = UInt32((min(max(a, 0), 1) * 255).rounded())
        return StageColor(argb: (a8 << 24) | (argb & 0x00FF_FFFF))
    }

    /// Same colour with its alpha multiplied by [factor].
    public func fading(_ factor: Double) -> StageColor { withAlpha(alpha * factor) }

    /// Linear mix in sRGB space, `t = 0` is self, `t = 1` is [other]. Alpha mixes too.
    public func mixed(with other: StageColor, _ t: Double) -> StageColor {
        let t = min(max(t, 0), 1)
        func ch(_ shift: UInt32) -> UInt32 {
            let a = Double((argb >> shift) & 0xFF)
            let b = Double((other.argb >> shift) & 0xFF)
            return UInt32((a + (b - a) * t).rounded()) << shift
        }
        return StageColor(argb: ch(24) | ch(16) | ch(8) | ch(0))
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    public var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    #if canImport(UIKit)
    public var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
    #endif

    public static let clear = StageColor(argb: 0x0000_0000)
    public static let black = StageColor(argb: 0xFF00_0000)
    public static let white = StageColor(argb: 0xFFFF_FFFF)
}

extension StageColor: ShapeStyle {
    public func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        Color.Resolved(colorSpace: .sRGB, red: Float(red), green: Float(green), blue: Float(blue), opacity: Float(alpha))
    }
}
