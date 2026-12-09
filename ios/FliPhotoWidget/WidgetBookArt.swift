import CoreGraphics
import FPCore
import FPMedia
import FPStage
import SwiftUI
import WidgetKit

// MARK: - Palette

/// Colours of the widgets' paper, ink and night surfaces (Android `WidgetInk`). Photos are never tinted.
enum WidgetPalette {
    private static func color(_ rgb: UInt32) -> Color { StageColor(rgb: rgb).color }

    static func hairline(_ dark: Bool) -> Color { color(WidgetInk.hairline(dark: dark)) }
    static func ink(_ dark: Bool) -> Color { color(WidgetInk.ink(dark: dark)) }
    static func inkSoft(_ dark: Bool) -> Color { color(WidgetInk.inkSoft(dark: dark)) }
    static func under(_ dark: Bool) -> UInt32 { WidgetInk.under(dark: dark) }
    static func paperBack(_ dark: Bool) -> UInt32 { WidgetInk.paperBack(dark: dark) }
    static let night = StageColor(rgb: 0x15120F).color

    /// The month's theme colour as dark (or, at night, as light) as large type on this paper needs.
    static func month(_ month: Int, dark: Bool) -> Color {
        color(WidgetInk.monthInk(Stage.monthColor(month).argb & 0xFF_FFFF, dark: dark))
    }

    /// The month's colour for small type (weekend dates, the "this month" link, today's dot).
    static func monthType(_ month: Int, dark: Bool) -> Color {
        color(WidgetInk.monthInk(Stage.monthColor(month).argb & 0xFF_FFFF, dark: dark, target: 4.5))
    }

    /// A book without a photo: its spine colour, quietened.
    static func plainCover(_ spine: BookSpineColor) -> Color { color(WidgetInk.plainCover(spine.rgb)) }
}

extension View {
    /// Stage type (face, size, tracking) whose colour comes from the surrounding `foregroundStyle`.
    /// `stageText` without a colour resets the foreground to the default ink, so the widgets use this.
    func widgetType(_ style: StageType.Style) -> some View {
        font(StageType.font(style)).tracking(style.tracking)
    }
}

// MARK: - Bundled art

/// The gallery sample photos shipped in the extension, decoded down to the pixels a family needs (the
/// extension has about 30 MB).
enum WidgetArt {
    static let sampleCount = 14

    /// Gallery sample photo `index` (wraps) decoded to aspect-fill `target` pixels, or a plain warm wash
    /// if the file is missing.
    static func sample(_ index: Int, fill target: CGSize) -> WidgetArtwork {
        let number = (index % sampleCount + sampleCount) % sampleCount + 1
        if let url = Bundle.main.url(forResource: String(format: "widget_sample_%02d", number), withExtension: "jpg"),
           let image = WidgetImageFill.image(at: url, fill: target) {
            return .photo(image)
        }
        return .sample(index)
    }
}

// MARK: - Photos

/// A photo filling the frame it is given (aspect fill, clipped). Portrait photos are framed from the
/// top so faces are not cut off. Photos keep their colours in tinted mode.
struct WidgetPhotoFill: View {
    let artwork: WidgetArtwork

    var body: some View {
        Color.clear
            .overlay(alignment: portrait ? .top : .center) { picture }
            .clipped()
            .accessibilityHidden(true)
    }

    private var portrait: Bool {
        if case .photo(let image) = artwork { return image.height > image.width }
        return false
    }

    @ViewBuilder private var picture: some View {
        switch artwork {
        case .photo(let image):
            Image(decorative: image, scale: 1)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFill()
                .privacySensitive()
        case .sample(let seed):
            let hues: [UInt32] = [0xE9A36B, 0x7FA7C9, 0xC98B9F, 0x8DB58A]
            LinearGradient(colors: [StageColor(rgb: hues[(seed % 4 + 4) % 4]).color, StageColor(rgb: 0x3A2E2A).color],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// The soft shade under the type on a photo: dark in the top-leading corner, gone by the middle.
struct WidgetPhotoScrim: View {
    var strength: Double = 1

    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.46 * strength), location: 0),
                .init(color: .black.opacity(0.20 * strength), location: 0.38),
                .init(color: .clear, location: 0.72)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.18 * strength), location: 0),
                .init(color: .clear, location: 0.45)
            ], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }
}

/// "2021 / ── / 5 年前的今天" set in white over a photo.
struct WidgetYearHeading: View {
    let year: Int
    let caption: Text
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.08) {
            Text(verbatim: String(year))
                .widgetType(StageType.numeral(size: size))
                .lineLimit(1)
                .padding(.top, -size * 0.16)
                .padding(.bottom, -size * 0.06)
            Rectangle()
                .fill(.white.opacity(0.88))
                .frame(height: max(1, size * 0.028))
            caption
                .widgetType(StageType.title(size: max(11, size * 0.30)))
                .lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.38), radius: size * 0.06, y: 1)
        .widgetAccentable()
    }
}

// MARK: - Paper

/// The calendar's and the shelf's paper: warm white with a fine fibre (a deep warm grey at night, never black).
///
/// At night the Home Screen lights a widget's background from above (from iOS 26; measured on the iOS 27.2
/// simulator, where a background drawn #2A2724 came out #44423F at the top and #34322F at the foot while the
/// type on it kept its colour). So there the paper is laid deeper, ``WidgetInk/paperDarkUnderGlass``: it comes
/// out about #2A2724 on average, as on Android, and the hairlines and the month colours, chosen against that
/// paper, keep their contrast.
struct WidgetPaper: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        StageColor(rgb: dark ? Self.night : WidgetInk.paperLight).color
            .stageGrain(.paper, alpha: dark ? 0.22 : 0.30)
    }

    private static var night: UInt32 {
        if #available(iOS 26, *) { WidgetInk.paperDarkUnderGlass } else { WidgetInk.paperDark }
    }
}

// MARK: - Page curl

/// The corner of a page turned up at the top-trailing corner (Android `CalendarArt.drawCurl`'s colours).
/// `radius` is the widget's corner radius: the flap is the reflection of the rounded corner folded over.
struct WidgetCornerCurl: View {
    let size: CGFloat
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if renderingMode == .fullColor { paper } else { glass }
    }

    /// In the tinted and clear looks the system draws everything in one colour by its opacity, so a
    /// paper flap would come out as a solid white patch: here the flap is a veil, clearest at its tip,
    /// with the fold and its edge drawn as lines.
    private var glass: some View {
        ZStack {
            CurlFlap(radius: radius)
                .fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.22)],
                                     startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: UnitPoint(x: 0.16, y: 0.84)))
            CurlFlap(radius: radius)
                .stroke(.white.opacity(0.7), lineWidth: 0.8)
            Path { path in
                path.move(to: CGPoint(x: size * 0.02, y: size * 0.02))
                path.addLine(to: CGPoint(x: size * 0.98, y: size * 0.98))
            }
            .stroke(.white.opacity(0.95), lineWidth: 1.1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var paper: some View {
        let dark = scheme == .dark
        let under = WidgetPalette.under(dark)
        let back = WidgetPalette.paperBack(dark)
        ZStack {
            // The sheet under the corner, darker toward the fold where the curl shades it.
            CurlUnder()
                .fill(LinearGradient(colors: [StageColor(rgb: WidgetInk.mix(under, 0x000000, dark ? 0.25 : 0.18)).color,
                                              StageColor(rgb: under).color],
                                     startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: UnitPoint(x: 0.9, y: 0.1)))
            // The flap: the back of the page, lit along the fold.
            CurlFlap(radius: radius)
                .fill(LinearGradient(stops: [
                    .init(color: StageColor(rgb: WidgetInk.mix(back, 0xFFFFFF, 0.5)).color, location: 0),
                    .init(color: StageColor(rgb: back).color, location: 0.35),
                    .init(color: StageColor(rgb: WidgetInk.mix(back, 0x000000, dark ? 0.22 : 0.10)).color, location: 1)
                ], startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: UnitPoint(x: 0.16, y: 0.84)))
                .shadow(color: .black.opacity(dark ? 0.55 : 0.30), radius: size * 0.07, x: -size * 0.05, y: size * 0.07)
            Path { path in
                path.move(to: CGPoint(x: size * 0.04, y: size * 0.04))
                path.addLine(to: CGPoint(x: size * 0.96, y: size * 0.96))
            }
            .stroke(.white.opacity(dark ? 0.19 : 0.69), lineWidth: 0.9)
            CurlFlap(radius: radius)
                .stroke(.black.opacity(dark ? 0.19 : 0.10), lineWidth: 0.6)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The triangle beyond the fold (top-trailing half of the box).
private struct CurlUnder: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The folded flap: the rounded corner mirrored across the diagonal fold.
private struct CurlFlap: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let side = rect.width
        let r = min(radius, side)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + side - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY),
                          control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Controls

/// An intent button that wraps any drawn control, or the bare drawing when turning is off (gallery).
struct WidgetTurnButton<Label: View>: View {
    let intent: WidgetPageIntent
    let title: LocalizedStringKey
    let enabled: Bool
    let label: Label

    init(intent: WidgetPageIntent, title: LocalizedStringKey, enabled: Bool, @ViewBuilder label: () -> Label) {
        self.intent = intent
        self.title = title
        self.enabled = enabled
        self.label = label()
    }

    var body: some View {
        if enabled {
            Button(intent: intent) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(title))
        } else {
            label.accessibilityHidden(true)
        }
    }
}

// MARK: - Turning a page in place

/// The content of a page that is replaced in place (the memories). WidgetKit animates the swap between
/// timeline entries; the leaf pushes in from the side it is turned from. (The calendar and the shelf turn
/// without motion, as on Android: on the simulator the Home Screen often drew only the first frame of the
/// push until the next tap, which left two pages overlapping; the motion itself is unverified on a device.)
struct WidgetTurningLeaf<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let identity: String
    let backward: Bool
    let content: Content

    init(identity: String, backward: Bool = false, @ViewBuilder content: () -> Content) {
        self.identity = identity
        self.backward = backward
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .id(identity)
                .transition(reduceMotion ? .opacity : .push(from: backward ? .leading : .trailing))
        }
        .animation(.smooth(duration: reduceMotion ? 0.2 : 0.5), value: identity)
    }
}

// MARK: - Blank page

/// No photos to show (or no access yet): a quiet page with one line.
struct WidgetBlankPage: View {
    let needsPermission: Bool
    let today: MemoryCalendarDate
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "FliPhoto")
                .widgetType(StageType.numeral(size: family == .systemSmall ? 22 : 28))
                .foregroundStyle(WidgetPalette.ink(dark))
            (needsPermission ? Text("打开 FliPhoto 允许访问照片") : Text("打开 FliPhoto 查看照片"))
                .widgetType(StageType.title(size: family == .systemSmall ? 12 : 13))
                .foregroundStyle(WidgetPalette.inkSoft(dark))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .widgetAccentable()
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .widgetURL(WidgetDeepLink.url(for: .home))
        .containerBackground(for: .widget) { WidgetPaper() }
    }
}
