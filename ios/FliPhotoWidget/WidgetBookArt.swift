import CoreGraphics
import FPCore
import FPMedia
import FPStage
import SwiftUI
import WidgetKit

// MARK: - Palette

/// Colours of the widgets' paper, ink and night surfaces. Photos are never tinted.
enum WidgetPalette {
    static func paper(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0x2A2622 : 0xF8F2E4).color }
    static func paperDeep(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0x221E1B : 0xEDE3CF).color }
    static func cell(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0x37312B : 0xEFE6D3).color }
    static func ink(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0xF4EDDF : 0x2A241E).color }
    static func inkSoft(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0xB9AF9E : 0x7B705F).color }
    static func weekend(_ dark: Bool) -> Color { StageColor(rgb: dark ? 0xF08C80 : 0xC63F37).color }
    static let night = StageColor(rgb: 0x15120F).color

    /// The month's theme colour, lifted a little on dark paper so it keeps its punch.
    static func month(_ month: Int, dark: Bool) -> Color {
        let base = Stage.monthColor(month)
        return (dark ? base.mixed(with: .white, 0.16) : base).color
    }

    static func spine(_ spine: BookSpineColor) -> Color { StageColor(rgb: spine.rgb).color }
    static func spineDeep(_ spine: BookSpineColor) -> Color { StageColor(rgb: spine.deepRGB).color }
}

extension View {
    /// Stage type (face, size, tracking) whose colour comes from the surrounding `foregroundStyle`.
    /// `stageText` without a colour resets the foreground to the default ink, so the widgets use this.
    func widgetType(_ style: StageType.Style) -> some View {
        font(StageType.font(style)).tracking(style.tracking)
    }
}

// MARK: - Bundled art

/// Art shipped in the extension: the twelve seasonal corner paintings and the gallery sample photos.
/// Everything is decoded down to the pixels a family needs (the extension has about 30 MB).
enum WidgetArt {
    static func image(_ name: String, ext: String, pixels: Int) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return WidgetImageEncoder.downsampleImage(at: url, maxPixelSize: max(16, pixels))
    }

    static func season(_ month: Int, pixels: Int) -> CGImage? {
        image(String(format: "widget_season_%02d", min(max(month, 1), 12)), ext: "webp", pixels: pixels)
    }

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

/// The calendar's page: warm white with a fine fibre (dark paper at night, never black).
struct WidgetPaper: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        WidgetPalette.paper(dark)
            .overlay {
                RadialGradient(colors: [.clear, WidgetPalette.paperDeep(dark).opacity(0.55)],
                               center: .center, startRadius: 60, endRadius: 420)
            }
            .stageGrain(.paper, alpha: dark ? 0.22 : 0.32)
    }
}

/// A seasonal painting growing out of the bottom-leading corner.
struct WidgetSeasonArt: View {
    let month: Int
    let side: CGFloat

    var body: some View {
        if let image = WidgetArt.season(month, pixels: Int(side * 3)) {
            Image(decorative: image, scale: 1)
                .resizable()
                .widgetAccentedRenderingMode(.accentedDesaturated)
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Page curl

/// The corner of a page turned up at the top-trailing corner. `radius` is the widget's corner radius:
/// the flap is the reflection of the rounded corner that was folded over.
struct WidgetCornerCurl: View {
    let size: CGFloat
    let radius: CGFloat
    let hint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            // The next leaf, showing where the corner was lifted.
            CurlUnder()
                .fill(LinearGradient(colors: [WidgetPalette.paperDeep(dark).opacity(0.0),
                                              hint.opacity(dark ? 0.55 : 0.38)],
                                     startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: .topTrailing))
                .background(CurlUnder().fill(WidgetPalette.paperDeep(dark)))
            CurlFlap(radius: radius)
                .fill(LinearGradient(colors: [StageColor(rgb: dark ? 0x4A433C : 0xFFFDF7).color,
                                              StageColor(rgb: dark ? 0x342E29 : 0xE6DAC4).color],
                                     startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: .bottomLeading))
                .shadow(color: .black.opacity(dark ? 0.45 : 0.24), radius: size * 0.07, x: -size * 0.05, y: size * 0.06)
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

/// A small round chevron on a photo or a shelf.
struct WidgetChevronChip: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(.black.opacity(0.32)))
            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
            .widgetAccentable()
    }
}

// MARK: - Turning a page in place

/// The content of a page that is replaced in place (month, memory, shelf group). WidgetKit animates the swap
/// between timeline entries; the leaf pushes in from the side it is turned from. On the simulator used for
/// verification the Home Screen applied entry changes without animation, so the motion itself is unverified.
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

/// No photos to show (or no access yet): a quiet page with the season's painting and one line.
struct WidgetBlankPage: View {
    let needsPermission: Bool
    let today: MemoryCalendarDate
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * (family == .systemSmall ? 0.62 : 0.72)
            ZStack(alignment: .topLeading) {
                WidgetSeasonArt(month: today.month, side: side)
                    .offset(x: -side * 0.08, y: proxy.size.height - side * 0.9)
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
                .frame(maxWidth: family == .systemSmall ? .infinity : proxy.size.width * 0.62, alignment: .leading)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: family == .systemSmall ? .leading : .trailing)
            }
        }
        .widgetURL(WidgetDeepLink.url(for: .home))
        .containerBackground(for: .widget) { WidgetPaper() }
    }
}
