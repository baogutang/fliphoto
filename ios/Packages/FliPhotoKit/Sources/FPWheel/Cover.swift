import CoreGraphics
import CoreText
import FPCore
import FPMedia
import FPPhysics
import FPStage
import SwiftUI

/// What a cover shows, decoupled from the shelf so pages without a book (the permission page's
/// blank book) can draw one too.
public struct CoverContent: Hashable, Sendable {
    /// Band text: the year, or the book title.
    public var title: String
    /// Draw [title] in the numeral face (years) rather than the title face.
    public var titleIsNumeral: Bool
    public var spine: BookSpineColor
    /// Cover photo; nil = cloth (spine colour).
    public var photo: Photo?
    /// 0.22...1: thickness of the closed book's page block (`BookCollection.pageThicknessScore`).
    public var thickness: Double

    public init(title: String, titleIsNumeral: Bool, spine: BookSpineColor, photo: Photo?, thickness: Double) {
        self.title = title
        self.titleIsNumeral = titleIsNumeral
        self.spine = spine
        self.photo = photo
        self.thickness = thickness
    }

    /// The cover of [book] as configured (Android: `coverPhoto` + `coverTitle`).
    public init(book: BookCollection, config: BookCoverConfig) {
        let title = CoverContent.displayTitle(book: book, config: config)
        self.init(title: title, titleIsNumeral: Int(title) != nil, spine: config.spineColor,
                  photo: book.coverPhoto(config), thickness: book.pageThicknessScore)
    }

    /// A book with no photo, sage cloth and this year: the permission page and the empty state.
    public static func blank(year: Int) -> CoverContent {
        CoverContent(title: String(year), titleIsNumeral: true, spine: .meadow, photo: nil, thickness: 0.5)
    }

    private static func displayTitle(book: BookCollection, config: BookCoverConfig) -> String {
        let title = book.coverTitle(config)
        guard config.customTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return title }
        switch (book.kind, title) {
        case (.onThisDay, "那年今日"): return String(localized: "那年今日", bundle: .module)
        case (.favorites, "收藏"): return String(localized: "收藏", bundle: .module)
        case (.anthology, "全部回忆"): return String(localized: "全部回忆", bundle: .module)
        default: return title
        }
    }
}

/// Draws covers into images (Core Graphics only, any thread). Part A owns the look; these are the
/// signatures the wheel, the cover picker (E) and the transitions (F) use.
public enum CoverRenderer {
    /// Pixel size cover photos are requested at (Android `CoverDecodePx`).
    public static let photoDecodePixels: CGFloat = 640
    /// Cover face width / closed book width (Android `ClosedBookCoverFraction`).
    public static let closedBookCoverFraction: CGFloat = 0.83
    /// Closed book box (× layout unit), same as the home wheel item box.
    public static let closedBookBox = WheelItemBox.closedBook
    /// Width / height of a cover face (the face part of a closed book).
    public static let faceAspect: CGFloat = (0.41 * 0.83) / (0.50 * 0.93)

    /// A cover face of [size] points: photo (or cloth), dark arched band, title. Rounded corners.
    public static func face(_ content: CoverContent, photo: CGImage?, size: CGSize, scale: CGFloat) -> CGImage? {
        guard canRender(size: size, scale: scale) else { return nil }
        return StageRaster.image(size: size, scale: scale) { ctx in
            drawFace(content, photo: photo, in: CGRect(origin: .zero, size: size), context: ctx)
        }
    }

    /// A closed hardcover rendered into the same item box used by the wheel and book flight.
    public static func closedBook(_ content: CoverContent, photo: CGImage?, size: CGSize, scale: CGFloat) -> CGImage? {
        guard canRender(size: size, scale: scale) else { return nil }
        let layout = ClosedCoverGeometry(size: size, thickness: content.thickness)
        let cloth = Stage.spine(content.spine)
        let deepCloth = Stage.spineDeep(content.spine)
        let blur = size.width * 0.075
        let padding = StageShadow.padding(blur: blur)
        let shadowRect = layout.back.offsetBy(dx: size.width * 0.035, dy: size.height * 0.045)
            .insetBy(dx: -padding, dy: -padding)

        return StageRaster.image(size: size, scale: scale) { ctx in
            if let shadow = StageShadow.image(size: layout.back.size, cornerRadius: layout.corner, blur: blur) {
                ctx.saveGState()
                ctx.setAlpha(0.30)
                StageRaster.draw(shadow, in: shadowRect, context: ctx)
                ctx.restoreGState()
            }

            drawSurface(layout.back, leftRadius: 0, rightRadius: layout.corner, color: deepCloth,
                        grain: .cloth, alpha: 0.45, context: ctx)
            let pageShape = outline(layout.pages, leftRadius: 0, rightRadius: layout.corner)
            drawSurface(layout.pages, shape: pageShape, color: Stage.pageFront,
                        grain: .paper, alpha: 0.40, context: ctx)
            ctx.saveGState()
            ctx.addPath(pageShape)
            ctx.clip()
            ctx.setStrokeColor(StageColor(argb: 0x1400_0000).cgColor)
            ctx.setLineWidth(max(1 / scale, size.width * 0.003))
            for line in 1...layout.pageLines {
                let x = layout.front.maxX + layout.pageWidth * CGFloat(line) / CGFloat(layout.pageLines + 1)
                ctx.move(to: CGPoint(x: x, y: layout.pages.minY))
                ctx.addLine(to: CGPoint(x: x, y: layout.pages.maxY))
            }
            ctx.strokePath()
            ctx.restoreGState()

            drawSurface(layout.front, leftRadius: 0, rightRadius: layout.corner, color: cloth,
                        grain: .cloth, alpha: 0.45, context: ctx)
            ctx.setStrokeColor(StageColor(argb: 0x2200_0000).cgColor)
            ctx.setLineWidth(max(1 / scale, size.width * 0.004))
            let edge = layout.front.maxX - size.width * 0.006
            ctx.move(to: CGPoint(x: edge, y: layout.front.minY + layout.corner))
            ctx.addLine(to: CGPoint(x: edge, y: layout.front.maxY - layout.corner))
            ctx.strokePath()
            drawFace(content, photo: photo, in: layout.face, context: ctx)
        }
    }

    private static func canRender(size: CGSize, scale: CGFloat) -> Bool {
        size.width.isFinite && size.height.isFinite && scale.isFinite && size.width > 0 && size.height > 0 && scale > 0
    }

    /// Request the pixels the face crop needs, bounded by the cover thumbnail budget.
    static func thumbnailPixels(photo: Photo, size: CGSize, scale: CGFloat) -> CGSize {
        let rect = CGRect(origin: .zero, size: size)
        let source = CGSize(width: photo.pixelWidth, height: photo.pixelHeight)
        let crop = StageRaster.aspectFill(source, into: rect)
        let edge = max(1, min(photoDecodePixels, max(crop.width, crop.height) * scale))
        return CGSize(width: edge, height: edge)
    }

    private static func drawFace(_ content: CoverContent, photo: CGImage?, in rect: CGRect, context ctx: CGContext) {
        let w = rect.width, h = rect.height
        let spine = Stage.spine(content.spine)
        let path = outline(rect, leftRadius: w * 0.03, rightRadius: w * 0.09)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(spine.cgColor)
        ctx.fill(rect)
        if let photo {
            StageRaster.drawAspectFill(photo, in: rect, context: ctx)
        } else {
            StageTexture.cloth.overlay(in: ctx, rect: rect)
        }

        let curve = CGMutablePath()
        let right = CGPoint(x: rect.maxX, y: rect.minY + 0.205 * h)
        curve.move(to: right)
        curve.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + 0.315 * h),
                           control: CGPoint(x: rect.minX + 0.52 * w, y: rect.minY + 0.29 * h))
        let band = CGMutablePath()
        band.addPath(curve)
        band.addLine(to: rect.origin)
        band.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        band.closeSubpath()
        let ink = StageColor(rgb: 0x151515).mixed(with: Stage.spineDeep(content.spine), 0.20).withAlpha(0.94)
        drawSurface(rect, shape: band, color: ink, grain: .cloth, alpha: 0.35, context: ctx)
        ctx.addPath(curve)
        ctx.setStrokeColor(spine.cgColor)
        ctx.setLineWidth(w * 0.016)
        ctx.strokePath()

        let hingeColors = [StageColor.clear, .black.withAlpha(0.22), .white.withAlpha(0.10), .clear]
        if let hinge = CGGradient(colorsSpace: StageRaster.colorSpace, colors: hingeColors.map(\.cgColor) as CFArray,
                                  locations: [0, 0.45, 0.62, 1]) {
            ctx.drawLinearGradient(hinge,
                                   start: CGPoint(x: rect.minX + w * 0.03, y: rect.midY),
                                   end: CGPoint(x: rect.minX + w * 0.085, y: rect.midY), options: [])
        }

        let white = StageColor(rgb: 0xF7F5F0).cgColor
        let textLeft = rect.minX + w * 0.095
        let textWidth = w * 0.80
        let textHeight = h * 0.19
        let makeStyle: (CGFloat) -> StageType.Style = content.titleIsNumeral
            ? { StageType.numeral(size: $0) } : { StageType.title(size: $0) }
        let base = w * (content.titleIsNumeral ? 0.30 : 0.135)
        let probe = StageText.line(content.title, style: makeStyle(base), color: white)
        let metrics = StageText.metrics(probe)
        let probeGlyphs = CTLineGetBoundsWithOptions(probe, .useGlyphPathBounds)
        let probeWidth = max(metrics.width, probeGlyphs.maxX - min(0, probeGlyphs.minX))
        let probeHeight = content.titleIsNumeral ? probeGlyphs.height : metrics.height
        let widthFactor = content.titleIsNumeral
            ? textWidth / max(1, probeWidth)
            : min(1, max(0.72, textWidth / max(1, probeWidth)))
        let factor = min(textHeight / max(1, probeHeight), widthFactor)
        let style = makeStyle(base * factor)
        let fitted = StageText.line(content.title, style: style, color: white)
        let line = content.titleIsNumeral ? fitted
            : StageText.truncated(fitted, width: textWidth, color: white, font: StageType.ctFont(style))
        let m = StageText.metrics(line)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let baselineOffset = content.titleIsNumeral ? glyphBounds.midY : (m.ascent - m.descent) / 2
        let leftAdjust = glyphBounds.minX < 0 ? -glyphBounds.minX : 0
        StageText.draw(line, baseline: CGPoint(x: textLeft + leftAdjust, y: rect.minY + h * 0.12 + baselineOffset),
                       context: ctx)
        ctx.restoreGState()
    }

    private static func drawSurface(_ rect: CGRect, leftRadius: CGFloat, rightRadius: CGFloat, color: StageColor,
                                    grain: StageTexture, alpha: Double, context ctx: CGContext) {
        drawSurface(rect, shape: outline(rect, leftRadius: leftRadius, rightRadius: rightRadius),
                    color: color, grain: grain, alpha: alpha, context: ctx)
    }

    private static func drawSurface(_ rect: CGRect, shape: CGPath, color: StageColor,
                                    grain: StageTexture, alpha: Double, context ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
        grain.overlay(in: ctx, rect: rect, alpha: alpha)
        ctx.restoreGState()
    }

    private static func outline(_ rect: CGRect, leftRadius: CGFloat, rightRadius: CGFloat) -> CGPath {
        let l = min(leftRadius, rect.width / 2, rect.height / 2)
        let r = min(rightRadius, rect.width / 2, rect.height / 2)
        let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x0 + l, y: y0))
        path.addLine(to: CGPoint(x: x1 - r, y: y0))
        path.addQuadCurve(to: CGPoint(x: x1, y: y0 + r), control: CGPoint(x: x1, y: y0))
        path.addLine(to: CGPoint(x: x1, y: y1 - r))
        path.addQuadCurve(to: CGPoint(x: x1 - r, y: y1), control: CGPoint(x: x1, y: y1))
        path.addLine(to: CGPoint(x: x0 + l, y: y1))
        path.addQuadCurve(to: CGPoint(x: x0, y: y1 - l), control: CGPoint(x: x0, y: y1))
        path.addLine(to: CGPoint(x: x0, y: y0 + l))
        path.addQuadCurve(to: CGPoint(x: x0 + l, y: y0), control: CGPoint(x: x0, y: y0))
        path.closeSubpath()
        return path
    }
}

struct ClosedCoverGeometry {
    let face: CGRect
    let front: CGRect
    let pages: CGRect
    let back: CGRect
    let corner: CGFloat
    let pageWidth: CGFloat
    let pageLines: Int

    init(size: CGSize, thickness: Double) {
        let score = thickness.isFinite ? min(max(thickness, 0.22), 1) : 0.22
        let w = size.width, h = size.height
        face = CGRect(x: 0, y: h * 0.02, width: w * CoverRenderer.closedBookCoverFraction, height: h * 0.93)
        corner = face.width * 0.09
        pageWidth = w * (0.030 + 0.055 * score)
        pageLines = Int((3 + score * 5).rounded())
        front = CGRect(x: w * 0.05, y: face.minY, width: face.maxX + w * 0.035 - w * 0.05, height: face.height)
        pages = CGRect(x: front.minX, y: face.minY + h * 0.022,
                       width: front.width + pageWidth, height: face.height - h * 0.044)
        back = CGRect(x: front.minX, y: face.minY, width: pages.maxX + w * 0.026 - front.minX, height: face.height)
    }
}

/// A cover face as a SwiftUI view (cover picker grid, settings). Loads the photo thumbnail itself.
public struct CoverFaceView: View {
    let content: CoverContent
    let thumbnails: ThumbnailLoader?

    public init(_ content: CoverContent, thumbnails: ThumbnailLoader?) {
        self.content = content
        self.thumbnails = thumbnails
    }

    public var body: some View {
        CoverImageView(content: content, thumbnails: thumbnails, closed: false)
            .aspectRatio(CoverRenderer.faceAspect, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: content.title))
    }
}

/// A closed hardcover as a SwiftUI view (permission page, empty state).
public struct ClosedBookView: View {
    let content: CoverContent
    let thumbnails: ThumbnailLoader?

    public init(_ content: CoverContent, thumbnails: ThumbnailLoader?) {
        self.content = content
        self.thumbnails = thumbnails
    }

    public var body: some View {
        CoverImageView(content: content, thumbnails: thumbnails, closed: true)
            .aspectRatio(WheelItemBox.closedBook.width / WheelItemBox.closedBook.height, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: content.title))
    }
}

/// Renders off the main thread once per size and content.
struct CoverImageView: View {
    let content: CoverContent
    let thumbnails: ThumbnailLoader?
    let closed: Bool
    @Environment(\.displayScale) private var scale
    @State private var rendered: Rendered?

    var body: some View {
        GeometryReader { proxy in
            let key = RenderKey(content: content, size: proxy.size, scale: scale,
                                loader: thumbnails.map(ObjectIdentifier.init))
            ZStack {
                if let rendered, rendered.key.content == key.content, rendered.key.loader == key.loader {
                    Image(decorative: rendered.image, scale: rendered.key.scale)
                        .resizable()
                }
            }
            .task(id: key) { await render(key) }
        }
    }

    private func render(_ key: RenderKey) async {
        guard key.size.width > 1, key.size.height > 1 else { return }
        let faceSize = closed ? ClosedCoverGeometry(size: key.size, thickness: key.content.thickness).face.size : key.size
        if let photo = key.content.photo, let thumbnails {
            let pixels = CoverRenderer.thumbnailPixels(photo: photo, size: faceSize, scale: key.scale)
            if let image = thumbnails.cached(photo.id, pixelSize: pixels, mode: .fit) {
                await rasterize(key, photo: image)
            } else {
                if rendered?.key.content != key.content || rendered?.key.loader != key.loader {
                    await rasterize(key, photo: nil)
                }
                guard !Task.isCancelled,
                      let image = await thumbnails.image(photo.id, pixelSize: pixels, mode: .fit) else { return }
                await rasterize(key, photo: image)
            }
        } else {
            await rasterize(key, photo: nil)
        }
    }

    private func rasterize(_ key: RenderKey, photo: CGImage?) async {
        guard !Task.isCancelled else { return }
        let closed = closed
        let out = await Task.detached(priority: .userInitiated) {
            closed ? CoverRenderer.closedBook(key.content, photo: photo, size: key.size, scale: key.scale)
                   : CoverRenderer.face(key.content, photo: photo, size: key.size, scale: key.scale)
        }.value
        if !Task.isCancelled, let out { rendered = Rendered(key: key, image: out) }
    }

    private struct Rendered {
        let key: RenderKey
        let image: CGImage
    }

    private struct RenderKey: Hashable, Sendable {
        var content: CoverContent
        var size: CGSize
        var scale: CGFloat
        var loader: ObjectIdentifier?
    }
}
