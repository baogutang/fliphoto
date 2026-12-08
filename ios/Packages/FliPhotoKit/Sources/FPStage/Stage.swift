import FPCore
import FPPhysics
import SwiftUI

/// FliPhoto shared visual tokens. Same numbers as Android `stage/Stage.kt` (see DESIGN.md).
///
/// Two atmospheres only:
///  - ``Stage/paper``: light stage (home wheel, book, cover picker, settings).
///  - ``Stage/night``: pure black stage (photo wheel, photo detail).
///
/// Every screen takes its colours from here. Do not add per-screen colour literals for anything
/// that already has a token.
public enum Stage {

    public struct Atmosphere: Hashable, Sendable {
        public let isDark: Bool
        /// Full-screen background.
        public let bg: StageColor
        /// Main text.
        public let ink: StageColor
        /// Secondary text (sizes, sub labels).
        public let inkSoft: StageColor
        /// Far / unselected wheel labels.
        public let inkFaint: StageColor
        /// Fill of the round chrome buttons and pills.
        public let chromeFill: StageColor
        /// Icon / text colour on chrome buttons.
        public let chromeInk: StageColor
        /// Soft shadow under chrome buttons (alpha included).
        public let chromeShadow: StageColor

        public init(isDark: Bool, bg: StageColor, ink: StageColor, inkSoft: StageColor, inkFaint: StageColor,
                    chromeFill: StageColor, chromeInk: StageColor, chromeShadow: StageColor) {
            self.isDark = isDark
            self.bg = bg
            self.ink = ink
            self.inkSoft = inkSoft
            self.inkFaint = inkFaint
            self.chromeFill = chromeFill
            self.chromeInk = chromeInk
            self.chromeShadow = chromeShadow
        }

        /// Status bar / home indicator style that reads on this atmosphere.
        public var prefersLightStatusBar: Bool { isDark }
    }

    public static let paper = Atmosphere(
        isDark: false,
        bg: StageColor(argb: 0xFFF5_F5F5),
        ink: StageColor(argb: 0xFF11_1111),
        inkSoft: StageColor(argb: 0xFF6E_6E73),
        inkFaint: StageColor(argb: 0xFFA9_A9AE),
        chromeFill: StageColor(argb: 0xFFFF_FFFF),
        chromeInk: StageColor(argb: 0xFF11_1111),
        chromeShadow: StageColor(argb: 0x1400_0000)
    )

    public static let night = Atmosphere(
        isDark: true,
        bg: StageColor(argb: 0xFF00_0000),
        ink: StageColor(argb: 0xFFFF_FFFF),
        inkSoft: StageColor(argb: 0xFF8E_8E93),
        inkFaint: StageColor(argb: 0xFF5A_5A5F),
        chromeFill: StageColor(argb: 0xFF1F_1F21),
        chromeInk: StageColor(argb: 0xFFFF_FFFF),
        chromeShadow: StageColor(argb: 0x0000_0000)
    )

    // MARK: Paper (book pages)

    public static let pageFront = StageColor(argb: 0xFFFE_FEFE)
    /// Back side of a turning leaf / page-stack edges.
    public static let pageBack = StageColor(argb: 0xFFF2_F2F2)
    public static let pageGridLine = StageColor(argb: 0x1F00_0000)
    public static let pageInk = StageColor(argb: 0xFF1C_1C1E)
    public static let weekendRed = StageColor(argb: 0xFFD0_353A)

    // MARK: Actions

    public static let delete = StageColor(argb: 0xFFE5_3D34)
    public static let keep = StageColor(argb: 0xFF2A_292A)
    public static let favorite = StageColor(argb: 0xFFF5_C518)
    public static let selected = StageColor(argb: 0xFF33_C758)

    // MARK: Backdrop light blobs on Paper (drawn very soft, large radius)

    public static let blobViolet = StageColor(argb: 0xFFD5_A4F7)
    public static let blobLemon = StageColor(argb: 0xFFF1_F896)
    public static let blobPink = StageColor(argb: 0xFFFA_8690)
    public static let blobPeach = StageColor(argb: 0xFFF8_C89A)

    // MARK: Months

    /// Month theme colours, index 0 = January. Used for month name, header chips, month number.
    public static let monthColors: [StageColor] = [
        StageColor(argb: 0xFFD9_534F), // 1
        StageColor(argb: 0xFFD3_A24D), // 2
        StageColor(argb: 0xFF4F_A58A), // 3
        StageColor(argb: 0xFFD9_668C), // 4
        StageColor(argb: 0xFF4C_8FD6), // 5
        StageColor(argb: 0xFF3F_A7A0), // 6
        StageColor(argb: 0xFF9A_6BB0), // 7
        StageColor(argb: 0xFFE0_784F), // 8
        StageColor(argb: 0xFFB9_8B5E), // 9
        StageColor(argb: 0xFFC9_503F), // 10
        StageColor(argb: 0xFF8D_7BC8), // 11
        StageColor(argb: 0xFF3E_8FA3), // 12
    ]

    /// Theme colour of month 1...12 (clamped).
    public static func monthColor(_ month: Int) -> StageColor {
        monthColors[min(max(month - 1, 0), 11)]
    }

    /// "一月"…"十二月" (String Catalog, see FPCore `CalendarText`).
    public static func monthName(_ month: Int, locale: Locale? = nil) -> String {
        CalendarText.monthName(month, locale: locale)
    }

    /// "一"…"日", Monday first.
    public static var weekdayNames: [String] { CalendarText.weekdayNamesMondayFirst }

    public static func weekdayNames(locale: Locale?) -> [String] { CalendarText.weekdayNamesMondayFirst(locale: locale) }

    // MARK: Book cloth

    /// Face colour of a spine colour.
    public static func spine(_ color: BookSpineColor) -> StageColor { StageColor(rgb: color.rgb) }

    /// Deep (shadow side / text) colour of a spine colour.
    public static func spineDeep(_ color: BookSpineColor) -> StageColor { StageColor(rgb: color.deepRGB) }

    // MARK: Motion

    /// Motion numbers (re-exported from FPPhysics so UI code needs only FPStage).
    public enum Motion {
        public static let settle = SpringParameters.settle
        public static let rotation = SpringParameters.rotation
        public static let press = SpringParameters.press
        public static let flipMin = FPPhysics.Motion.flipMin
        public static let flipMax = FPPhysics.Motion.flipMax
        public static let transitionMin = FPPhysics.Motion.transitionMin
        public static let transitionMax = FPPhysics.Motion.transitionMax

        /// SwiftUI animation for a spring given the Android way.
        public static func animation(_ spring: SpringParameters) -> Animation {
            .spring(response: spring.response, dampingFraction: spring.dampingRatio)
        }

        /// Settle spring as a SwiftUI animation (detents, card returns).
        public static var settleAnimation: Animation { animation(settle) }
        /// Landscape content rotation (Android `animateStageRotation`).
        public static var rotationAnimation: Animation { animation(rotation) }
        /// Chrome press feedback.
        public static var pressAnimation: Animation { animation(press) }
    }
}

// MARK: - Environment

private struct StageAtmosphereKey: EnvironmentKey {
    static let defaultValue: Stage.Atmosphere = Stage.paper
}

extension EnvironmentValues {
    /// The atmosphere of the screen being drawn. Chrome controls read it.
    public var stageAtmosphere: Stage.Atmosphere {
        get { self[StageAtmosphereKey.self] }
        set { self[StageAtmosphereKey.self] = newValue }
    }
}

extension View {
    /// Sets ``EnvironmentValues/stageAtmosphere`` for this subtree.
    public func stageAtmosphere(_ atmosphere: Stage.Atmosphere) -> some View {
        environment(\.stageAtmosphere, atmosphere)
    }
}
