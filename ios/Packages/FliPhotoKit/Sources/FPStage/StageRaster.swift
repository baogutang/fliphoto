import CoreGraphics
import CoreText
import Foundation

/// Rasterising for the engines: everything that moves per frame is drawn once into a `CGImage`
/// and set as `CALayer.contents`; a frame only changes transforms.
///
/// Contexts made here are **y-down, in points** (origin top-left, like UIKit), sRGB,
/// premultiplied BGRA (Core Animation's native format: no conversion on upload).
public enum StageRaster {
    public static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Pixel size of a [size]-point raster at [scale].
    public static func pixelSize(_ size: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        (max(1, Int((size.width * scale).rounded(.up))), max(1, Int((size.height * scale).rounded(.up))))
    }

    /// A y-down bitmap context of [size] points at [scale] pixels per point.
    public static func context(size: CGSize, scale: CGFloat, opaque: Bool = false) -> CGContext? {
        let px = pixelSize(size, scale: scale)
        let alphaInfo: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        let info = alphaInfo.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: px.width, height: px.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace, bitmapInfo: info) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(px.height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        return ctx
    }

    /// Draws into a fresh y-down context and returns the image.
    public static func image(size: CGSize, scale: CGFloat, opaque: Bool = false, draw: (CGContext) -> Void) -> CGImage? {
        guard let ctx = context(size: size, scale: scale, opaque: opaque) else { return nil }
        draw(ctx)
        return ctx.makeImage()
    }

    /// Draws [image] upright into [rect] of a y-down context (plain `ctx.draw` would flip it).
    public static func draw(_ image: CGImage, in rect: CGRect, context ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    /// Draws [image] centre-cropped to fill [rect] (clipped to it) in a y-down context.
    public static func drawAspectFill(_ image: CGImage, in rect: CGRect, context ctx: CGContext) {
        let target = aspectFill(CGSize(width: image.width, height: image.height), into: rect)
        ctx.saveGState()
        ctx.clip(to: rect)
        draw(image, in: target, context: ctx)
        ctx.restoreGState()
    }

    /// Rect of a [content]-sized image scaled to cover [rect], centred.
    public static func aspectFill(_ content: CGSize, into rect: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0 else { return rect }
        let s = max(rect.width / content.width, rect.height / content.height)
        let w = content.width * s, h = content.height * s
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// Rect of a [content]-sized image scaled to fit inside [rect], centred.
    public static func aspectFit(_ content: CGSize, into rect: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0 else { return rect }
        let s = min(rect.width / content.width, rect.height / content.height)
        let w = content.width * s, h = content.height * s
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }
}

/// Soft drop shadows rendered once and reused as an image (Android `BookShadow`): a frame draws
/// one textured quad, no per-frame blur, no offscreen pass.
public enum StageShadow {
    /// The image covers the rect plus this many blur radii on every side.
    public static let padInRadii: CGFloat = 2.2

    /// Padding (points) the image adds on every side of the rect.
    public static func padding(blur: CGFloat) -> CGFloat { blur * padInRadii }

    private static let cache = ShadowCache()

    /// A black rounded rect of [size] (points) with [cornerRadius], blurred by [blur] (Android
    /// blur radius, points). The image represents `size + 2·padding(blur)`, centred on the rect.
    /// Rendered at [scale] pixels per point (a quarter of the screen scale is plenty: it is a blur).
    /// Cached by its parameters.
    public static func image(size: CGSize, cornerRadius: CGFloat, blur: CGFloat, scale: CGFloat = 0.75) -> CGImage? {
        let key = ShadowCache.Key(w: Int(size.width.rounded()), h: Int(size.height.rounded()),
                                  r: Int((cornerRadius * 4).rounded()), b: Int((blur * 4).rounded()),
                                  s: Int((scale * 100).rounded()))
        if let hit = cache[key] { return hit }
        let pad = padding(blur: blur)
        let full = CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad)
        let image = StageRaster.image(size: full, scale: scale) { ctx in
            // Draw the shape one canvas-width to the left and cast its shadow back in, so only
            // the blurred shadow lands on the canvas. Shadow offsets are in device pixels.
            let shift = full.width + 4 * pad
            let rect = CGRect(x: pad - shift, y: pad, width: size.width, height: size.height)
            let sigma = 0.57735 * blur * scale + 0.5 // Android BlurMaskFilter radius → σ (px)
            ctx.setShadow(offset: CGSize(width: shift * scale, height: 0), blur: 2 * sigma,
                          color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: min(cornerRadius, size.width / 2),
                               cornerHeight: min(cornerRadius, size.height / 2), transform: nil))
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
        }
        if let image { cache[key] = image }
        return image
    }
}

private final class ShadowCache: @unchecked Sendable {
    struct Key: Hashable { let w, h, r, b, s: Int }
    private let lock = NSLock()
    private var images: [Key: CGImage] = [:]

    subscript(key: Key) -> CGImage? {
        get { lock.withLock { images[key] } }
        set {
            lock.withLock {
                if images.count > 48 { images.removeAll() }
                images[key] = newValue
            }
        }
    }
}

/// Core Text helpers for drawing stage text into a y-down raster.
public enum StageText {
    /// Typographic metrics of a line.
    public struct Metrics: Hashable, Sendable {
        public var width: CGFloat
        public var ascent: CGFloat
        public var descent: CGFloat
        public var leading: CGFloat
        public var height: CGFloat { ascent + descent }
    }

    public static func attributed(_ text: String, style: StageType.Style, color: CGColor) -> NSAttributedString {
        attributed(text, font: StageType.ctFont(style), tracking: style.tracking, color: color)
    }

    public static func attributed(_ text: String, font: CTFont, tracking: CGFloat = 0, color: CGColor) -> NSAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        if tracking != 0 { attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = tracking }
        return NSAttributedString(string: text, attributes: attrs)
    }

    public static func line(_ text: String, style: StageType.Style, color: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(attributed(text, style: style, color: color))
    }

    public static func metrics(_ line: CTLine) -> Metrics {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return Metrics(width: width, ascent: ascent, descent: descent, leading: leading)
    }

    /// Draws [line] with its baseline starting at [baseline] in a y-down context.
    public static func draw(_ line: CTLine, baseline: CGPoint, context ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = baseline
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Draws [line] centred in [rect]: horizontally by advance, vertically by ascent + descent.
    public static func draw(_ line: CTLine, centeredIn rect: CGRect, context ctx: CGContext) {
        let m = metrics(line)
        let x = rect.midX - m.width / 2
        let baselineY = rect.midY - m.height / 2 + m.ascent
        draw(line, baseline: CGPoint(x: x, y: baselineY), context: ctx)
    }

    /// The line truncated with "…" to [width].
    public static func truncated(_ line: CTLine, width: CGFloat, color: CGColor, font: CTFont) -> CTLine {
        let ellipsis = CTLineCreateWithAttributedString(attributed("…", font: font, color: color))
        return CTLineCreateTruncatedLine(line, Double(width), .end, ellipsis) ?? line
    }
}
