import CoreText
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Type tokens (Android `Stage.numeral / title / body`).
///
/// - Numerals (years, "8.30", "08") are Playfair Display Black (variable font, `wght` 900),
///   bundled with FPStage and registered for the process on first use.
/// - Titles are the system sans, heavy (Android ExtraBold 800). PingFang SC stops at Semibold, so
///   Chinese glyphs in a title come out Semibold; Latin and digits are SF Heavy.
/// - Body text is the system sans, medium.
///
/// Three ways to get each style: SwiftUI (`Font` + ``View/stageText(_:color:)``), UIKit
/// (`UIFont`) and Core Text (`CTFont`, for raster drawing in the engines).
public enum StageType {

    /// PostScript name of the numeral face once the bundled font is registered.
    public static let numeralPostScriptName = "PlayfairDisplayRoman-Black"

    /// Registers the bundled Playfair Display for this process. Idempotent and thread-safe;
    /// every accessor below calls it, so calling it at launch only moves the cost earlier.
    @discardableResult
    public static func registerFonts() -> Bool { registration }

    private static let registration: Bool = {
        guard let url = Bundle.module.url(forResource: "PlayfairDisplay", withExtension: "ttf") else { return false }
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
        // "Already registered" (a second bundle copy, a test host) still means usable.
        return CTFontCreateWithName(numeralPostScriptName as CFString, 12, nil).postScriptName == numeralPostScriptName
    }()

    // MARK: Styles

    public enum Kind: Sendable, Hashable {
        /// Heavy serif numerals.
        case numeral
        /// Chinese titles and labels, heavy.
        case title
        /// Small print and running text, medium.
        case body
    }

    /// A text style: face, size, line height and tracking, all in points.
    public struct Style: Sendable, Hashable {
        public var kind: Kind
        public var size: CGFloat

        public init(_ kind: Kind, size: CGFloat) {
            self.kind = kind
            self.size = size
        }

        /// Line box height (Android `lineHeight`).
        public var lineHeight: CGFloat {
            switch kind {
            case .numeral: size
            case .title: size * 1.2
            case .body: size * 1.35
            }
        }

        /// Letter spacing in points (numerals are set 1% tight).
        public var tracking: CGFloat {
            kind == .numeral ? -0.01 * size : 0
        }

        public func scaled(by factor: CGFloat) -> Style { Style(kind, size: size * factor) }
    }

    public static func numeral(size: CGFloat) -> Style { Style(.numeral, size: size) }
    public static func title(size: CGFloat) -> Style { Style(.title, size: size) }
    public static func body(size: CGFloat) -> Style { Style(.body, size: size) }

    // MARK: Core Text

    /// The Core Text font of a style. Cheap after the first call per size (Core Text caches).
    public static func ctFont(_ style: Style) -> CTFont {
        switch style.kind {
        case .numeral:
            registerFonts()
            let base = CTFontDescriptorCreateWithNameAndSize(numeralPostScriptName as CFString, style.size)
            // Pin the axis as well: a named instance alone is enough on current systems, the
            // explicit variation keeps the weight if the instance table ever is not consulted.
            let wght: UInt32 = 0x7767_6874 // 'wght'
            let attrs = [kCTFontVariationAttribute: [wght: 900]] as CFDictionary
            return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(base, attrs), style.size, nil)
        case .title:
            return systemCTFont(size: style.size, weight: .heavy)
        case .body:
            return systemCTFont(size: style.size, weight: .medium)
        }
    }

    private static func systemCTFont(size: CGFloat, weight: SystemWeight) -> CTFont {
        let traits = [kCTFontWeightTrait: weight.value] as CFDictionary
        let attrs = [kCTFontTraitsAttribute: traits] as CFDictionary
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName(".AppleSystemUIFont" as CFString, size, nil)
        let desc = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attrs)
        return CTFontCreateWithFontDescriptor(desc, size, nil)
    }

    private enum SystemWeight {
        case medium, heavy
        /// Values of `UIFont.Weight` / `NSFont.Weight`.
        var value: CGFloat {
            switch self {
            case .medium: 0.23
            case .heavy: 0.56
            }
        }
    }

    // MARK: SwiftUI

    /// SwiftUI font of a style (no line height / tracking: use ``View/stageText(_:color:)``).
    public static func font(_ style: Style) -> Font {
        switch style.kind {
        case .numeral:
            registerFonts()
            return .custom(numeralPostScriptName, fixedSize: style.size)
        case .title:
            return .system(size: style.size, weight: .heavy)
        case .body:
            return .system(size: style.size, weight: .medium)
        }
    }

    // MARK: UIKit

    #if canImport(UIKit)
    public static func uiFont(_ style: Style) -> UIFont {
        switch style.kind {
        case .numeral:
            registerFonts()
            return UIFont(name: numeralPostScriptName, size: style.size) ?? .systemFont(ofSize: style.size, weight: .black)
        case .title:
            return .systemFont(ofSize: style.size, weight: .heavy)
        case .body:
            return .systemFont(ofSize: style.size, weight: .medium)
        }
    }
    #endif

    // MARK: Dynamic Type

    /// How much a chrome / page text scales with the user's text size. `large` (the default) is 1.
    /// The steps follow the system body style (17 pt at Large). Wheel labels, numerals on covers
    /// and other text that is part of the drawing do not scale; settings, lists and buttons do,
    /// capped at [maximum] so a layout made for the stage never breaks.
    public static func dynamicScale(_ size: DynamicTypeSize, maximum: CGFloat = 1.35) -> CGFloat {
        let body: CGFloat = switch size {
        case .xSmall: 14
        case .small: 15
        case .medium: 16
        case .large: 17
        case .xLarge: 19
        case .xxLarge: 21
        case .xxxLarge: 23
        case .accessibility1: 28
        case .accessibility2: 33
        case .accessibility3: 40
        case .accessibility4: 47
        case .accessibility5: 53
        @unknown default: 17
        }
        return min(body / 17, maximum)
    }
}

extension CTFont {
    /// PostScript name as a Swift string.
    public var postScriptName: String { CTFontCopyPostScriptName(self) as String }

    /// Ascent + descent + leading.
    public var naturalLineHeight: CGFloat {
        CTFontGetAscent(self) + CTFontGetDescent(self) + CTFontGetLeading(self)
    }
}

// MARK: - SwiftUI modifier

private struct StageTextModifier: ViewModifier {
    let style: StageType.Style
    let color: StageColor?
    let dynamic: Bool
    let maximumScale: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let s = dynamic ? style.scaled(by: StageType.dynamicScale(typeSize, maximum: maximumScale)) : style
        let natural = StageType.ctFont(s).naturalLineHeight
        content
            .font(StageType.font(s))
            .tracking(s.tracking)
            .lineSpacing(max(0, s.lineHeight - natural))
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground))
    }
}

extension View {
    /// Applies a stage text style: face, size, tracking and line height. Fixed size (does not
    /// follow Dynamic Type): use for text that is part of the stage drawing.
    public func stageText(_ style: StageType.Style, color: StageColor? = nil) -> some View {
        modifier(StageTextModifier(style: style, color: color, dynamic: false, maximumScale: 1))
    }

    /// Like ``stageText(_:color:)`` but follows Dynamic Type up to [maximumScale]. Use for
    /// settings, lists, buttons and any running text.
    public func stageScaledText(_ style: StageType.Style, color: StageColor? = nil, maximumScale: CGFloat = 1.35) -> some View {
        modifier(StageTextModifier(style: style, color: color, dynamic: true, maximumScale: maximumScale))
    }
}
