import CoreGraphics
import CoreText
@testable import FPStage
import Testing

/// BGRA premultiplied pixel at device pixel (x, y), y from the top.
private func pixel(_ ctx: CGContext, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    let i = y * ctx.bytesPerRow + x * 4
    return (Int(p[i + 2]), Int(p[i + 1]), Int(p[i]), Int(p[i + 3]))
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
    let ctx = StageRaster.context(size: CGSize(width: image.width, height: image.height), scale: 1)!
    StageRaster.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), context: ctx)
    return pixel(ctx, x, y)
}

@Suite("Raster")
struct StageRasterTests {
    @Test func contextIsYDownInPoints() throws {
        let ctx = try #require(StageRaster.context(size: CGSize(width: 10, height: 20), scale: 2))
        #expect(ctx.width == 20 && ctx.height == 40)
        ctx.setFillColor(StageColor(rgb: 0xFF0000).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 5)) // top quarter, in points
        #expect(pixel(ctx, 5, 2).r == 255)
        #expect(pixel(ctx, 5, 9).a == 255)
        #expect(pixel(ctx, 5, 10).a == 0)
        #expect(pixel(ctx, 5, 39).a == 0)
    }

    @Test func imagesDrawUpright() throws {
        // An image red on top, blue below…
        let source = try #require(StageRaster.image(size: CGSize(width: 4, height: 4), scale: 1) { ctx in
            ctx.setFillColor(StageColor(rgb: 0xFF0000).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
            ctx.setFillColor(StageColor(rgb: 0x0000FF).cgColor)
            ctx.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
        })
        // …stays red on top when drawn into another y-down raster.
        let top = pixel(source, 1, 0), bottom = pixel(source, 1, 3)
        #expect(top.r == 255 && top.b == 0)
        #expect(bottom.b == 255 && bottom.r == 0)
    }

    @Test func aspectRects() {
        let fill = StageRaster.aspectFill(CGSize(width: 200, height: 100), into: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(fill == CGRect(x: -50, y: 0, width: 200, height: 100))
        let fit = StageRaster.aspectFit(CGSize(width: 200, height: 100), into: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(fit == CGRect(x: 0, y: 25, width: 100, height: 50))
    }

    @Test func textDrawsUprightAboveItsBaseline() throws {
        let ctx = try #require(StageRaster.context(size: CGSize(width: 120, height: 60), scale: 1))
        let line = StageText.line("88", style: StageType.numeral(size: 40), color: StageColor.black.cgColor)
        let m = StageText.metrics(line)
        #expect(m.width > 20 && m.ascent > 20)
        StageText.draw(line, baseline: CGPoint(x: 10, y: 45), context: ctx)
        var inkAbove = 0, inkBelow = 0
        for y in 0..<60 {
            for x in 0..<120 where pixel(ctx, x, y).a > 128 {
                if y < 45 { inkAbove += 1 } else { inkBelow += 1 }
            }
        }
        #expect(inkAbove > 200)
        #expect(inkBelow < inkAbove / 10)
    }

    @Test func centredText() throws {
        let ctx = try #require(StageRaster.context(size: CGSize(width: 100, height: 100), scale: 1))
        let line = StageText.line("0", style: StageType.numeral(size: 30), color: StageColor.black.cgColor)
        StageText.draw(line, centeredIn: CGRect(x: 0, y: 0, width: 100, height: 100), context: ctx)
        var minX = 100, maxX = 0
        for y in 0..<100 { for x in 0..<100 where pixel(ctx, x, y).a > 128 { minX = min(minX, x); maxX = max(maxX, x) } }
        #expect(abs((minX + maxX) / 2 - 50) <= 3)
    }

    @Test func shadowIsASoftBox() throws {
        let blur: CGFloat = 10
        let img = try #require(StageShadow.image(size: CGSize(width: 100, height: 60), cornerRadius: 6, blur: blur, scale: 1))
        let pad = StageShadow.padding(blur: blur)
        #expect(img.width == Int((100 + 2 * pad).rounded(.up)))
        let ctx = try #require(StageRaster.context(size: CGSize(width: img.width, height: img.height), scale: 1))
        StageRaster.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height), context: ctx)
        let cy = img.height / 2
        let centre = pixel(ctx, img.width / 2, cy).a
        let edge = pixel(ctx, Int(pad), cy).a // the rect's left edge
        let rim = pixel(ctx, 0, cy).a
        #expect(centre > 240)
        #expect(edge > 90 && edge < 165) // ≈ half on the edge of a Gaussian-blurred box
        #expect(rim < 10)
        // Cached by parameters.
        #expect(StageShadow.image(size: CGSize(width: 100, height: 60), cornerRadius: 6, blur: blur, scale: 1) === img)
    }

    @Test func texturesLoadAndOverlayKeepsTheColour() throws {
        for t in StageTexture.allCases {
            let image = try #require(t.image)
            #expect(image.width == 512 && image.height == 512)
        }
        let ctx = try #require(StageRaster.context(size: CGSize(width: 64, height: 64), scale: 1, opaque: true))
        let surface = StageColor(rgb: 0x4C8FD6)
        ctx.setFillColor(surface.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        // Tile drawn 1:1 so the grain is not averaged away by the downscale.
        StageTexture.cloth.overlay(in: ctx, rect: CGRect(x: 0, y: 0, width: 64, height: 64), tilePoints: 512)
        var sum = 0, varied = Set<Int>()
        for y in 0..<64 { for x in 0..<64 { let p = pixel(ctx, x, y); sum += p.b; varied.insert(p.r << 16 | p.g << 8 | p.b) } }
        let mean = Double(sum) / 4096
        #expect(abs(mean - surface.blue * 255) < 25) // keeps its colour
        #expect(varied.count > 4) // gains grain
    }

    @Test func blobs() {
        let blob = StageBlob(Stage.blobPeach, x: 0.5, y: 0.25, radius: 0.25, alpha: 0.8, drift: 0.5)
        let size = CGSize(width: 400, height: 800)
        #expect(blob.frame(in: size) == CGRect(x: 100, y: 100, width: 200, height: 200))
        #expect(blob.offset(for: CGPoint(x: 10, y: -4)) == CGPoint(x: 5, y: -2))
        #expect(blob.stops.map(\.location) == [0, 0.45, 1])
        #expect(blob.stops[0].color.argb == Stage.blobPeach.withAlpha(0.8).argb)
        #expect(blob.stops[2].color.alpha == 0)
        #expect(StageBlob.defaultBook.count == 5)
        #expect(StageBlob.homeWheel.count == 6)
        #expect(StageBlob.homeWheel[0].drift == 0)
        // Back in place on every detent.
        #expect(abs(StageBlob.homeWheelShift(position: 3, width: 400).y) < 1e-9)
        #expect(abs(StageBlob.homeWheelShift(position: 0.25, width: 400).y + 8.8) < 1e-9)
    }
}
