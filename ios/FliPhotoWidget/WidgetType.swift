import CoreText
import FPStage
import SwiftUI

/// The calendar's and the shelf's type, measured with Core Text so that the layout can place every word
/// by its baseline and its real outline (as the Android widgets do), then drawn in a SwiftUI `Canvas`.
enum WidgetFace {
    /// Playfair Display with lining figures, at `weight` (700 bold … 900 black).
    static func lining(_ size: CGFloat, weight: CGFloat = 900) -> CTFont {
        StageType.registerFonts()
        let wght: UInt32 = 0x7767_6874 // 'wght'
        let attributes: [CFString: Any] = [
            kCTFontNameAttribute: StageType.numeralPostScriptName,
            kCTFontVariationAttribute: [wght: weight],
            kCTFontFeatureSettingsAttribute: [[kCTFontOpenTypeFeatureTag: "lnum", kCTFontOpenTypeFeatureValue: 1]]
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }

    /// The system sans at a CSS-style weight (500 medium, 600 semibold, 700 bold, 800 heavy).
    static func sans(_ size: CGFloat, weight: Int) -> CTFont {
        let value: CGFloat = switch weight {
        case ..<550: 0.23
        case ..<650: 0.3
        case ..<750: 0.4
        default: 0.56
        }
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName(".AppleSystemUIFont" as CFString, size, nil)
        let traits = [kCTFontTraitsAttribute: [kCTFontWeightTrait: value]] as CFDictionary
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), traits), size, nil)
    }

    static func resized(_ font: CTFont, _ size: CGFloat) -> CTFont {
        CTFontCreateCopyWithAttributes(font, size, nil, nil)
    }

    static func line(_ text: String, _ font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    }

    /// Advance width.
    static func width(_ text: String, _ font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, font), nil, nil, nil))
    }

    /// The real outline of `text` set at the origin, in a y-down frame: `minY` is the top of the ink
    /// (negative, above the baseline), `maxY` its foot.
    static func ink(_ text: String, _ font: CTFont) -> CGRect {
        let r = CTLineGetBoundsWithOptions(line(text, font), .useGlyphPathBounds)
        return CGRect(x: r.minX, y: -r.maxY, width: r.width, height: r.height)
    }

    static func ascent(_ font: CTFont) -> CGFloat { CTFontGetAscent(font) }
    static func descent(_ font: CTFont) -> CGFloat { CTFontGetDescent(font) }

    /// Size at which `text` stands `height` tall by its real outline and at most `maxWidth` wide.
    static func fitted(_ text: String, font: CTFont, height: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let probe = resized(font, 100)
        let byHeight = 100 * height / max(1, ink(text, probe).height)
        let byWidth = 100 * maxWidth / max(1, width(text, probe))
        return min(byHeight, byWidth)
    }

    /// `font` made smaller (to `minSize` at least) until `text` fits `maxWidth`.
    static func shrunk(_ text: String, font: CTFont, maxWidth: CGFloat, minSize: CGFloat) -> CTFont {
        var font = font
        var w = width(text, font)
        while w > maxWidth && CTFontGetSize(font) > minSize {
            font = resized(font, max(minSize, CTFontGetSize(font) * max(0.6, maxWidth / w * 0.98)))
            w = width(text, font)
        }
        return font
    }

    /// `text` cut to fit `maxWidth` with an ellipsis.
    static func ellipsized(_ text: String, _ font: CTFont, maxWidth: CGFloat) -> String {
        if width(text, font) <= maxWidth { return text }
        var characters = Array(text)
        while characters.count > 1 && width(String(characters) + "…", font) > maxWidth { characters.removeLast() }
        return String(characters).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `text` broken into lines of `width` where Core Text would break it.
    static func wrappedLines(_ text: String, _ font: CTFont, width: CGFloat) -> [String] {
        let string = NSAttributedString(string: text, attributes: [.font: font])
        let setter = CTFramesetterCreateWithAttributedString(string)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 10_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        let ns = text as NSString
        return (CTFrameGetLines(frame) as? [CTLine] ?? []).map { line in
            let range = CTLineGetStringRange(line)
            return ns.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// `text` broken into at most `maxLines` lines of `width`, the lines as even in length as the breaks allow
    /// (the last one ellipsized if the text does not fit).
    static func balancedLines(_ text: String, _ font: CTFont, width: CGFloat, maxLines: Int) -> [String] {
        func lines(_ w: CGFloat) -> [String] { wrappedLines(text, font, width: w) }
        let full = lines(width)
        guard full.count > 1 else { return full }
        var result = full
        if full.count <= maxLines {
            // The narrowest width that keeps as few lines.
            var low: CGFloat = width / CGFloat(full.count), high = width
            for _ in 0..<12 {
                let mid = (low + high) / 2
                if lines(mid).count <= full.count { high = mid } else { low = mid }
            }
            result = lines(high)
        } else {
            result = Array(full.prefix(maxLines))
            let rest = full.dropFirst(maxLines - 1).joined()
            result[maxLines - 1] = ellipsized(rest, font, maxWidth: width)
        }
        return result
    }
}

extension GraphicsContext {
    /// Draws one line of `text` with its baseline starting at `origin`.
    func draw(_ text: String, font: CTFont, color: Color, baseline origin: CGPoint,
              shadow: (color: Color, radius: CGFloat, y: CGFloat)? = nil) {
        var context = self
        if let shadow { context.addFilter(.shadow(color: shadow.color, radius: shadow.radius, x: 0, y: shadow.y)) }
        let resolved = context.resolve(Text(verbatim: text).font(Font(font)).foregroundColor(color))
        let first = resolved.firstBaseline(in: CGSize(width: CGFloat.infinity, height: .infinity))
        context.draw(resolved, at: CGPoint(x: origin.x, y: origin.y - first), anchor: .topLeading)
    }
}
