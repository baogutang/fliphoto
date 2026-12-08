import CoreGraphics
import FPCore
@testable import FPMedia
@testable import FPWheel
import Foundation
import ImageIO
import Testing

@Suite("Cover renderer")
struct CoverRendererTests {
    @Test func thickerBooksHaveMoreVisiblePagesAndTheSameCover() {
        let size = CGSize(width: 165, height: 201)
        let thin = ClosedCoverGeometry(size: size, thickness: 0.22)
        let thick = ClosedCoverGeometry(size: size, thickness: 1)
        #expect(thick.face == thin.face)
        #expect(abs(thick.face.width / size.width - CoverRenderer.closedBookCoverFraction) < 1e-8)
        #expect(thick.pages.maxX > thin.pages.maxX)
        #expect(thick.pageLines > thin.pageLines)
        #expect(thick.pages.minY > thick.back.minY)
        #expect(thick.back.maxX <= size.width)
    }

    @Test func thumbnailRequestsUseTheDisplayScaleAndRespectTheCeiling() {
        let photo = Photo(id: "landscape", date: Date(), pixelWidth: 4000, pixelHeight: 2000)
        let face = CGSize(width: 100, height: 140)
        #expect(CoverRenderer.thumbnailPixels(photo: photo, size: face, scale: 1).width == 280)
        #expect(CoverRenderer.thumbnailPixels(photo: photo, size: face, scale: 3).width == CoverRenderer.photoDecodePixels)
    }

    @Test func rendersFaceAndClosedBook() throws {
        let photo = try #require(DemoSource.render(Photo(id: "demo/4", date: Date(), pixelWidth: 3024, pixelHeight: 4032),
                                                    targetPixels: CGSize(width: 640, height: 640), mode: .fill))
        let content = CoverContent(title: "2026", titleIsNumeral: true, spine: .vermilion, photo: nil, thickness: 0.8)
        let book = try #require(CoverRenderer.closedBook(content, photo: photo, size: CGSize(width: 165, height: 201), scale: 3))
        #expect(book.width == 495 && book.height == 603)
        let face = try #require(CoverRenderer.face(.blank(year: 2026), photo: nil, size: CGSize(width: 137, height: 187), scale: 2))
        #expect(face.width == 274)
        // Optional visual check: FP_RENDER_DIR=/some/dir swift test --filter CoverRenderer
        if let dir = ProcessInfo.processInfo.environment["FP_RENDER_DIR"] {
            for (name, image) in [("closed_book", book), ("blank_face", face)] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
                let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(dest, image, nil)
                #expect(CGImageDestinationFinalize(dest))
            }
        }
    }
}
