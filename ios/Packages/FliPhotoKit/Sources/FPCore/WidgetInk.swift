import Foundation

/// The calendar's and the shelf's paper and ink (Android `WidgetInk`), as 0xRRGGBB, with the colour
/// arithmetic that keeps the month colours readable on that paper.
public enum WidgetInk {
    /// Warm paper; in the dark a deep warm grey, never black.
    public static let paperLight: UInt32 = 0xF8F4EC
    public static let paperDark: UInt32 = 0x2A2724
    /// The night paper as laid on an iOS Home Screen that lights widget backgrounds from above (iOS 26 on):
    /// on screen it comes out about ``paperDark`` on average, from about #32302D at the top to #201E1C at the foot.
    public static let paperDarkUnderGlass: UInt32 = 0x141210

    public static func paper(dark: Bool) -> UInt32 { dark ? paperDark : paperLight }
    /// A hairline on the paper: the paper a few percent deeper.
    public static func hairline(dark: Bool) -> UInt32 { dark ? 0x34312D : 0xEDE8DE }
    public static func ink(dark: Bool) -> UInt32 { dark ? 0xEDE8DF : 0x1F1C18 }
    public static func inkSoft(dark: Bool) -> UInt32 { dark ? 0xB5AEA3 : 0x6E665B }
    /// The sheet under the page (seen in the turned-up corner).
    public static func under(dark: Bool) -> UInt32 { dark ? 0x1E1C19 : 0xE2DBCE }
    /// Back of the page on the curled corner.
    public static func paperBack(dark: Bool) -> UInt32 { dark ? 0x3A3632 : 0xFFFDF8 }

    /// `a` mixed with `b` by `t` per sRGB channel (rounded half up, as on Android).
    public static func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Float((a >> shift) & 0xFF)
            let y = Float((b >> shift) & 0xFF)
            let value = (x + (y - x) * t).rounded(.toNearestOrAwayFromZero)
            return UInt32(min(255, max(0, value)))
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    /// WCAG relative luminance of an sRGB colour.
    public static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ value: UInt32) -> Double {
            let x = Double(value & 0xFF) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
    }

    /// WCAG contrast ratio of two colours (1 … 21).
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `base` (a month colour) as dark (on light paper) or as light (on dark paper) as it must be to
    /// stand out by `target` (WCAG contrast): mixed toward black or white in steps of 2 %, at most 60 %.
    /// The default target is 3 on light paper (large type, the month's numeral) and 4.5 on dark paper;
    /// small type (weekend dates, the "this month" link, today's dot) asks for 4.5 on both.
    public static func monthInk(_ base: UInt32, dark: Bool, target: Double? = nil) -> UInt32 {
        let goal = target ?? (dark ? 4.5 : 3.0)
        let paper = paper(dark: dark)
        let toward: UInt32 = dark ? 0xFFFFFF : 0x000000
        var step = 0
        var color = base & 0xFFFFFF
        while contrast(color, paper) < goal && step < 30 {
            step += 1
            color = mix(base, toward, Float(step) * 0.02)
        }
        return color
    }

    /// A book without a photo: its spine colour, quietened toward its own grey, and dark enough under
    /// white type (contrast 3.2).
    public static func plainCover(_ rgb: UInt32) -> UInt32 {
        let grey = UInt32(min(255, max(0, Int(pow(luminance(rgb), 1 / 2.2) * 255))))
        let neutral = grey << 16 | grey << 8 | grey
        var color = mix(rgb, neutral, 0.45)
        var t: Float = 0
        while contrast(color, 0xFFFFFF) < 3.2 && t < 0.6 {
            t += 0.04
            color = mix(mix(rgb, 0x000000, t), neutral, 0.45 * (1 - t))
        }
        return color
    }
}
