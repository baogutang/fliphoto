import CoreGraphics
import CoreText
import FPCore
import FPPhysics
@testable import FPStage
import SwiftUI
import Testing

@Suite("Colour and tokens")
struct StageTokenTests {
    /// The widgets' month colours (`WidgetInk.monthInk` over the app's month palette) read on both papers
    /// and change only where they must (Android `monthColoursReadOnBothPapersAndChangeOnlyWhereTheyMust`).
    @Test func widgetMonthColoursReadOnBothPapers() {
        for month in 1...12 {
            let base = Stage.monthColor(month).argb & 0xFF_FFFF
            let light = WidgetInk.monthInk(base, dark: false)
            let dark = WidgetInk.monthInk(base, dark: true)
            #expect(WidgetInk.contrast(light, WidgetInk.paperLight) >= 3.0, "month \(month) light")
            #expect(WidgetInk.contrast(dark, WidgetInk.paperDark) >= 4.5, "month \(month) dark")
            // Small type (weekend dates, the link) in a deeper shade where it needs one.
            let type = WidgetInk.monthInk(base, dark: false, target: 4.5)
            #expect(WidgetInk.contrast(type, WidgetInk.paperLight) >= 4.5, "month \(month) type")
            #expect(WidgetInk.luminance(type) <= WidgetInk.luminance(light), "month \(month) type")
            #expect(WidgetInk.monthInk(base, dark: true, target: 4.5) == dark)
        }
    }

    @Test func colourComponents() {
        let c = StageColor(argb: 0x80FF_8000)
        #expect(abs(c.alpha - 128.0 / 255) < 1e-12)
        #expect(c.red == 1)
        #expect(abs(c.green - 128.0 / 255) < 1e-12)
        #expect(c.blue == 0)
        #expect(StageColor(rgb: 0x123456).argb == 0xFF12_3456)
        #expect(c.withAlpha(1).argb == 0xFFFF_8000)
        #expect(c.withAlpha(0).argb == 0x00FF_8000)
        #expect(StageColor.white.fading(0.5).argb == 0x80FF_FFFF)
        #expect(StageColor.black.mixed(with: .white, 0.5).argb == 0xFF80_8080)
        let cg = c.cgColor.components ?? []
        #expect(cg.count == 4)
        #expect(abs(Double(cg[3]) - c.alpha) < 1e-6)
    }

    @Test func atmospheresMatchAndroid() {
        #expect(Stage.paper.bg.argb == 0xFFF5_F5F5)
        #expect(Stage.paper.ink.argb == 0xFF11_1111)
        #expect(Stage.paper.chromeShadow.argb == 0x1400_0000)
        #expect(!Stage.paper.isDark)
        #expect(Stage.night.bg.argb == 0xFF00_0000)
        #expect(Stage.night.chromeFill.argb == 0xFF1F_1F21)
        #expect(Stage.night.isDark)
        #expect(Stage.delete.argb == 0xFFE5_3D34)
        #expect(Stage.favorite.argb == 0xFFF5_C518)
        #expect(Stage.pageGridLine.argb == 0x1F00_0000)
    }

    @Test func monthColours() {
        #expect(Stage.monthColors.count == 12)
        #expect(Stage.monthColor(1).argb == 0xFFD9_534F)
        #expect(Stage.monthColor(8).argb == 0xFFE0_784F)
        #expect(Stage.monthColor(12).argb == 0xFF3E_8FA3)
        #expect(Stage.monthColor(0) == Stage.monthColor(1))
        #expect(Stage.monthColor(13) == Stage.monthColor(12))
        let zh = Locale(identifier: "zh-Hans"), en = Locale(identifier: "en")
        #expect(Stage.monthName(3, locale: zh) == "三月")
        #expect(Stage.weekdayNames(locale: zh).first == "一")
        #expect(Stage.monthName(3, locale: en) == "March")
        #expect(Stage.weekdayNames(locale: en).first == "Mon")
    }

    @Test func spineColoursComeFromCore() {
        for c in BookSpineColor.allCases {
            #expect(Stage.spine(c).argb == 0xFF00_0000 | c.rgb)
            #expect(Stage.spineDeep(c).argb == 0xFF00_0000 | c.deepRGB)
        }
    }

    @Test func motionReexportsPhysics() {
        #expect(Stage.Motion.settle.stiffness == 320)
        #expect(Stage.Motion.settle.dampingRatio == 0.86)
        #expect(Stage.Motion.rotation.stiffness == 180)
        #expect(Stage.Motion.flipMin == 0.22)
        #expect(Stage.Motion.flipMax == 0.38)
    }
}

@Suite("Type")
struct StageTypeTests {
    @Test func numeralFaceIsPlayfairBlack() throws {
        #expect(StageType.registerFonts())
        let font = StageType.ctFont(StageType.numeral(size: 40))
        #expect(font.postScriptName == StageType.numeralPostScriptName)
        #expect(CTFontGetSize(font) == 40)
        let variation = CTFontCopyVariation(font) as? [UInt32: Double]
        #expect(variation?[0x7767_6874] == 900)
        // Black is visibly heavier than Regular: wider advance for the same digits.
        let regular = CTFontCreateWithName("PlayfairDisplay-Regular" as CFString, 40, nil)
        func width(_ f: CTFont) -> Double {
            Double(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(
                StageText.attributed("2026", font: f, color: StageColor.black.cgColor)), nil, nil, nil))
        }
        #expect(width(font) > width(regular))
    }

    @Test func systemFacesHaveTheirWeights() {
        let title = StageType.ctFont(StageType.title(size: 17))
        let body = StageType.ctFont(StageType.body(size: 17))
        func weight(_ f: CTFont) -> Double {
            let traits = CTFontCopyTraits(f) as NSDictionary
            return (traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0
        }
        #expect(weight(title) > weight(body))
        #expect(weight(body) > 0)
        #expect(CTFontGetSize(title) == 17)
    }

    @Test func styleMetrics() {
        #expect(StageType.numeral(size: 40).lineHeight == 40)
        #expect(StageType.numeral(size: 40).tracking == -0.4)
        #expect(abs(StageType.title(size: 20).lineHeight - 24) < 1e-9)
        #expect(abs(StageType.body(size: 20).lineHeight - 27) < 1e-9)
        #expect(StageType.body(size: 20).tracking == 0)
        #expect(StageType.title(size: 10).scaled(by: 1.5).size == 15)
    }

    @Test func dynamicTypeScale() {
        #expect(StageType.dynamicScale(.large) == 1)
        #expect(abs(StageType.dynamicScale(.xSmall) - 14.0 / 17) < 1e-9)
        #expect(abs(StageType.dynamicScale(.xLarge) - 19.0 / 17) < 1e-9)
        #expect(StageType.dynamicScale(.accessibility5) == 1.35)
        #expect(abs(StageType.dynamicScale(.accessibility5, maximum: 10) - 53.0 / 17) < 1e-9)
    }
}

@Suite("Layout")
struct StageLayoutTests {
    @Test func unitIsWidthOnEveryPortraitPhone() {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 393, height: 852), CGSize(width: 440, height: 956)] {
            let l = StageLayout(size: size)
            #expect(l.unit == size.width)
            #expect(l.sizeClass == .phone)
            #expect(l.stageRect == CGRect(x: 0, y: 0, width: size.width, height: size.height))
        }
    }

    @Test func unitIsBoundedByHeightOnWideWindows() {
        let portraitPad = StageLayout(size: CGSize(width: 1024, height: 1366))
        #expect(abs(portraitPad.unit - 1366 / 1.75) < 1e-9)
        #expect(portraitPad.sizeClass == .large)
        let landscapePad = StageLayout(size: CGSize(width: 1366, height: 1024))
        #expect(abs(landscapePad.unit - 1024 / 1.75) < 1e-9)
        #expect(landscapePad.isLandscapeWindow)
        let r = landscapePad.stageRect
        #expect(abs(r.midX - 683) < 1e-9)
        #expect(r.height == 1024)
        #expect(abs(landscapePad.u(0.5) - landscapePad.unit / 2) < 1e-12)
    }

    @Test func sizeClasses() {
        #expect(StageSizeClass.classify(CGSize(width: 320, height: 1024)) == .phone) // slide over
        #expect(StageSizeClass.classify(CGSize(width: 744, height: 1133)) == .medium) // iPad mini
        #expect(StageSizeClass.classify(CGSize(width: 834, height: 1210)) == .medium) // 11"
        #expect(StageSizeClass.classify(CGSize(width: 1376, height: 1032)) == .large) // 13" landscape
        #expect(StageSizeClass.classify(CGSize(width: 678, height: 1024)) == .medium) // half 13"
        #expect(StageSizeClass.phone < .medium && StageSizeClass.medium < .large)
    }

    @Test func safeRect() {
        let l = StageLayout(size: CGSize(width: 393, height: 852), safeArea: StageInsets(top: 59, left: 0, bottom: 34, right: 0))
        #expect(l.safeRect == CGRect(x: 0, y: 59, width: 393, height: 852 - 93))
    }

    @Test func rotatedLayoutFollowsTheHardware() {
        let insets = StageInsets(top: 59, left: 0, bottom: 34, right: 0)
        let l = StageLayout(size: CGSize(width: 393, height: 852), safeArea: insets)
        #expect(l.rotated(for: .portrait) == l)
        // Top edge points left: the notch is on the content's left, the home indicator on its right.
        let left = l.rotated(for: .landscapeLeft)
        #expect(left.size == CGSize(width: 852, height: 393))
        #expect(left.safeArea == StageInsets(top: 0, left: 59, bottom: 0, right: 34))
        let right = l.rotated(for: .landscapeRight)
        #expect(right.safeArea == StageInsets(top: 0, left: 34, bottom: 0, right: 59))
        // A full turn round brings every edge back.
        let a = StageInsets(top: 1, left: 2, bottom: 3, right: 4)
        #expect(a.rotated(for: .landscapeLeft).rotated(for: .landscapeLeft).rotated(for: .landscapeLeft).rotated(for: .landscapeLeft) == a)
    }
}
