import CoreGraphics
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
        let title = book.coverTitle(config)
        self.init(title: title, titleIsNumeral: Int(title) != nil, spine: config.spineColor,
                  photo: book.coverPhoto(config), thickness: book.pageThicknessScore)
    }

    /// A book with no photo, sage cloth and this year: the permission page and the empty state.
    public static func blank(year: Int) -> CoverContent {
        CoverContent(title: String(year), titleIsNumeral: true, spine: .meadow, photo: nil, thickness: 0.5)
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
        StageRaster.image(size: size, scale: scale) { ctx in
            drawFace(content, photo: photo, in: CGRect(origin: .zero, size: size), context: ctx)
        }
    }

    /// A closed hardcover of [size] points: the face on the left, page block and board edge on the
    /// right, soft shadow below (drawn inside [size]).
    public static func closedBook(_ content: CoverContent, photo: CGImage?, size: CGSize, scale: CGFloat) -> CGImage? {
        StageRaster.image(size: size, scale: scale) { ctx in
            let w = size.width, h = size.height
            let faceW = w * closedBookCoverFraction
            let pageW = (w - faceW) * (0.35 + 0.45 * CGFloat(content.thickness))
            let r = w * 0.05
            let bookRect = CGRect(x: 0, y: h * 0.02, width: w, height: h * 0.93)
            // Shadow.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: h * 0.02 * scale), blur: h * 0.05 * scale,
                          color: StageColor(argb: 0x3800_0000).cgColor)
            ctx.addPath(CGPath(roundedRect: bookRect, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setFillColor(Stage.spineDeep(content.spine).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // Pages.
            let pages = CGRect(x: faceW - r, y: bookRect.minY + h * 0.03, width: pageW + r, height: bookRect.height - h * 0.06)
            ctx.addPath(CGPath(roundedRect: pages, cornerWidth: r * 0.6, cornerHeight: r * 0.6, transform: nil))
            ctx.setFillColor(Stage.pageFront.cgColor)
            ctx.fillPath()
            StageTexture.paper.overlay(in: ctx, rect: pages)
            // Face.
            drawFace(content, photo: photo, in: CGRect(x: 0, y: bookRect.minY, width: faceW, height: bookRect.height), context: ctx)
        }
    }

    static func drawFace(_ content: CoverContent, photo: CGImage?, in rect: CGRect, context ctx: CGContext) {
        let r = rect.width * 0.06
        let shape = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.setFillColor(Stage.spine(content.spine).cgColor)
        ctx.fill(rect)
        if let photo {
            StageRaster.drawAspectFill(photo, in: rect, context: ctx)
        } else {
            StageTexture.cloth.overlay(in: ctx, rect: rect)
        }
        // Arched band.
        let bandH = rect.height * 0.24
        let band = CGMutablePath()
        band.move(to: CGPoint(x: rect.minX, y: rect.minY))
        band.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        band.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + bandH))
        band.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + bandH),
                          control: CGPoint(x: rect.midX, y: rect.minY + bandH * 1.32))
        band.closeSubpath()
        ctx.addPath(band)
        ctx.setFillColor(Stage.spineDeep(content.spine).withAlpha(0.92).cgColor)
        ctx.fillPath()
        // Title.
        let style = content.titleIsNumeral ? StageType.numeral(size: rect.width * 0.26) : StageType.title(size: rect.width * 0.15)
        var line = StageText.line(content.title, style: style, color: StageColor(argb: 0xFFFF_FFFF).cgColor)
        line = StageText.truncated(line, width: rect.width * 0.86, color: StageColor(argb: 0xFFFF_FFFF).cgColor, font: StageType.ctFont(style))
        StageText.draw(line, centeredIn: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bandH), context: ctx)
        ctx.restoreGState()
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
    }
}

/// Renders off the main thread once per size and content.
struct CoverImageView: View {
    let content: CoverContent
    let thumbnails: ThumbnailLoader?
    let closed: Bool
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(decorative: image, scale: scale)
                        .resizable()
                }
            }
            .task(id: RenderKey(content: content, size: proxy.size, closed: closed)) {
                await render(size: proxy.size)
            }
        }
    }

    private func render(size: CGSize) async {
        guard size.width > 1, size.height > 1 else { return }
        var photo: CGImage?
        if let p = content.photo, let thumbnails {
            let px = CoverRenderer.photoDecodePixels
            photo = await thumbnails.image(p.id, pixelSize: CGSize(width: px, height: px))
        }
        let content = content, closed = closed, scale = scale, cover = photo
        let out = await Task.detached(priority: .userInitiated) {
            closed ? CoverRenderer.closedBook(content, photo: cover, size: size, scale: scale)
                   : CoverRenderer.face(content, photo: cover, size: size, scale: scale)
        }.value
        if !Task.isCancelled { image = out }
    }

    private struct RenderKey: Hashable {
        var content: CoverContent
        var size: CGSize
        var closed: Bool
        func hash(into h: inout Hasher) {
            h.combine(content)
            h.combine(size.width)
            h.combine(size.height)
            h.combine(closed)
        }
    }
}
