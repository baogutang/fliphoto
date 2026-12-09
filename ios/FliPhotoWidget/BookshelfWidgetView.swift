import FPCore
import FPStage
import SwiftUI
import WidgetKit

/// The bookshelf (Android `BookshelfWidget`): the user's own books, favourites and year books as printed
/// photo hardcovers standing face out on the calendar's paper, side by side in one row. The photo fills each
/// cover, pressed in along the spine; the edge of the pages shows at the side and the foot; the title stands
/// at the foot of the cover in white. A tap on a book opens it. When there are more books than fit, the next
/// one peeks in at the right edge, cut off; a tap on it brings the next books.
struct BookshelfWidgetView: View {
    let scene: WidgetShelfScene
    let entry: BookWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    /// Tinted and clear Home Screens drop the paper and draw everything but the photos in one colour: the
    /// shadows, the shades over the photos and the page edges (which would turn into white haze) are left out.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var dark: Bool { scheme == .dark }
    private var accented: Bool { renderingMode == .accented }
    private var pixel: CGFloat { 1 / max(displayScale, 1) }

    var body: some View {
        GeometryReader { proxy in
            let row = scene.row(in: proxy.size)
            ZStack(alignment: .topLeading) {
                shelf(row)
                taps(row)
            }
        }
        .widgetURL(family == .systemSmall ? scene.books.first.map { bookURL($0.book) } : nil)
        .containerBackground(for: .widget) { WidgetPaper() }
    }

    private struct Placed {
        let book: WidgetShelfScene.Book
        let rect: CGRect
        let titled: Bool
    }

    private func placed(_ row: WidgetShelfLayout.Row) -> [Placed] {
        var out = zip(scene.books, row.lefts).map { book, left in
            Placed(book: book, rect: CGRect(x: left, y: row.top, width: row.bookWidth, height: row.bookHeight), titled: true)
        }
        if let next = scene.next, let left = row.nextLeft {
            // The next book without its title: only its edge shows, and cut-off type would look broken.
            out.insert(Placed(book: next, rect: CGRect(x: left, y: row.top, width: row.bookWidth, height: row.bookHeight),
                              titled: false), at: 0)
        }
        return out
    }

    // MARK: Drawing

    private func shelf(_ row: WidgetShelfLayout.Row) -> some View {
        let books = placed(row)
        return ZStack(alignment: .topLeading) {
            // All the shadows and page edges first, so none falls over a neighbour.
            Canvas { context, _ in
                for book in books { drawUnder(context, book.rect) }
            }
            ForEach(books, id: \.book.id) { book in
                cover(book)
                    .frame(width: book.rect.width, height: book.rect.height)
                    .clipShape(Self.outline)
                    .position(x: book.rect.midX, y: book.rect.midY)
            }
            Canvas { context, _ in
                for book in books {
                    drawEdges(context, book.rect)
                    if book.titled { drawTitle(context, book) }
                }
            }
        }
        .frame(width: row.width, height: row.height, alignment: .topLeading)
    }

    /// Covers: smaller corners at the spine, larger at the fore-edge.
    private static let outline = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                                        bottomTrailingRadius: 5, topTrailingRadius: 5, style: .circular)

    /// The edge of the pages shows this far beyond the cover at the side and the foot.
    private var pageEdge: CGFloat { max(2 * pixel, 1.2) }

    /// The book's shadows on the paper — a soft one thrown to the lower right by a light from the upper left,
    /// and a short dark contact line where it stands (on dark paper a deeper one hugs the right side and the
    /// foot as well) — and the cream edge of its pages.
    private func drawUnder(_ context: GraphicsContext, _ r: CGRect) {
        let e = pageEdge
        let body = CGRect(x: r.minX, y: r.minY, width: r.width + e, height: r.height + e)
        func shadow(_ rect: CGRect, radius: CGFloat, blur: CGFloat, alpha: Double, dx: CGFloat = 0, dy: CGFloat = 0) {
            var layer = context
            // Android's blur radius, as a Gaussian's standard deviation.
            layer.addFilter(.blur(radius: blur * 0.577))
            layer.fill(Path(roundedRect: rect.offsetBy(dx: dx, dy: dy), cornerRadius: radius), with: .color(.black.opacity(alpha)))
        }
        if !accented {
            if dark {
                shadow(body, radius: 5, blur: 10, alpha: 0.50, dx: 3, dy: 4)
                shadow(body, radius: 4, blur: 3, alpha: 0.62, dx: 1.2, dy: 1.8)
                let foot = CGRect(x: r.minX + r.width * 0.02, y: body.maxY - 1.6,
                                  width: body.maxX + r.width * 0.02 - (r.minX + r.width * 0.02), height: 3.4)
                shadow(foot, radius: 1.5, blur: 1.8, alpha: 0.85, dy: 0.6)
            } else {
                shadow(body, radius: 5, blur: 10, alpha: 0.22, dx: 3, dy: 4)
                let foot = CGRect(x: r.minX + r.width * 0.04, y: body.maxY - 1.6,
                                  width: body.maxX + r.width * 0.03 - (r.minX + r.width * 0.04), height: 3.8)
                shadow(foot, radius: 2, blur: 2.6, alpha: 0.20, dy: 0.6)
            }
        }
        // The pages: cream (in the dark, in the room's shade too), a little in from the cover at the spine and
        // the head, out past it at the fore-edge and the foot.
        let pages = Path(roundedRect: CGRect(x: r.minX + 4, y: r.minY + 2.5, width: r.width - 4 + e, height: r.height - 2.5 + e),
                         cornerRadius: 5)
        let paper = StageColor(rgb: dark ? 0xA39A8B : 0xF4EDE0).color
        context.fill(pages, with: .color(accented ? paper.opacity(0.35) : paper))
        if !accented {
            context.stroke(pages, with: .color(.black.opacity(0x33 / 255.0)), lineWidth: max(pixel, 0.5))
        }
    }

    /// The cover: the photo filling it (or the book's colour, quietened), darkening toward the foot under the
    /// title, pressed in along the spine.
    @ViewBuilder private func cover(_ placed: Placed) -> some View {
        let r = placed.rect
        ZStack(alignment: .leading) {
            if let art = placed.book.artwork {
                WidgetPhotoFill(artwork: art)
            } else {
                WidgetPalette.plainCover(placed.book.book.spine)
                    .opacity(accented ? 0.3 : 1)
            }
            if !accented {
                if placed.titled {
                    LinearGradient(colors: [.black.opacity(0), .black.opacity(0x73 / 255.0)],
                                   startPoint: UnitPoint(x: 0.5, y: 0.65), endPoint: .bottom)
                }
                crease(width: r.width)
            }
        }
    }

    /// Pressed in along the spine: a lit edge, then the groove of the hinge, then the board.
    private func crease(width: CGFloat) -> some View {
        let c = width * 0.05
        let hl = max(1.5 * pixel, 0.45)
        let gc = c * 0.62
        let gh = max(2.5 * pixel, 0.8) / 2
        var last: CGFloat = 0
        func at(_ x: CGFloat) -> CGFloat {
            last = max(last, min(1, max(0, x / c)))
            return last
        }
        let stops: [Gradient.Stop] = [
            .init(color: .white.opacity(0x66 / 255.0), location: at(0)),
            .init(color: .white.opacity(0x2E / 255.0), location: at(hl)),
            .init(color: .black.opacity(0x0A / 255.0), location: at(hl + 0.5 * pixel)),
            .init(color: .black.opacity(0x1F / 255.0), location: at(gc - gh * 2.2)),
            .init(color: .black.opacity(0x75 / 255.0), location: at(gc)),
            .init(color: .black.opacity(0x1A / 255.0), location: at(gc + gh * 1.4)),
            .init(color: .white.opacity(0x24 / 255.0), location: at(gc + gh * 2.6)),
            .init(color: .white.opacity(0), location: at(c))
        ]
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            .frame(width: c)
    }

    /// A hairline to part a light photo from the paper; in the dark, the light catching the cover's top and
    /// left edge.
    private func drawEdges(_ context: GraphicsContext, _ r: CGRect) {
        if !accented {
            context.stroke(Self.outline.path(in: r), with: .color(.black.opacity(dark ? 0x26 / 255.0 : 0x29 / 255.0)), lineWidth: pixel)
        }
        if dark && !accented {
            let sw = max(pixel, 0.5), i = sw / 2, rl: CGFloat = 2, rr: CGFloat = 5
            var lit = Path()
            lit.move(to: CGPoint(x: r.minX + i, y: r.maxY - rl))
            lit.addLine(to: CGPoint(x: r.minX + i, y: r.minY + rl))
            lit.addQuadCurve(to: CGPoint(x: r.minX + rl, y: r.minY + i), control: CGPoint(x: r.minX + i, y: r.minY + i))
            lit.addLine(to: CGPoint(x: r.maxX - rr, y: r.minY + i))
            lit.addQuadCurve(to: CGPoint(x: r.maxX - i, y: r.minY + rr), control: CGPoint(x: r.maxX - i, y: r.minY + i))
            context.stroke(lit, with: .color(.white.opacity(0x1F / 255.0)), lineWidth: sw)
        }
    }

    /// The title at the foot of the cover, white: a year in Playfair figures, another title in Playfair (the
    /// system sans for scripts it lacks) on up to two lines, made smaller as far as needed; under it the number
    /// of photos in small type.
    private func drawTitle(_ context: GraphicsContext, _ placed: Placed) {
        let r = placed.rect, book = placed.book.book
        guard !book.title.isEmpty else { return }
        let crease = r.width * 0.05
        let x = r.minX + crease + r.width * 0.07
        let maxW = r.maxX - r.width * 0.08 - x
        var baseline = r.maxY - r.height * 0.07
        let shade = Color.black.opacity(0x66 / 255.0)
        if let count = book.photoCount, count > 0 {
            let font = WidgetFace.sans(min(11, max(7.5, r.width * 0.085)), weight: 600)
            context.draw(WidgetFace.ellipsized(Self.countLabel(count), font, maxWidth: maxW), font: font,
                         color: .white.opacity(0xE6 / 255.0), baseline: CGPoint(x: x, y: baseline),
                         shadow: accented ? nil : (shade, 1.2, 0.5))
            baseline -= CTFontGetSize(font) * 1.32
        }
        let shadow: (Color, CGFloat, CGFloat)? = accented ? nil : (shade, 1.7, 0.8)
        let latin = book.title.unicodeScalars.allSatisfy { $0.value < 0x2E80 }
        if book.kind == .year, let year = book.year, book.title == String(year) {
            let size = WidgetFace.fitted(book.title, font: WidgetFace.lining(100, weight: 700), height: r.height * 0.125, maxWidth: maxW)
            context.draw(book.title, font: WidgetFace.lining(size, weight: 700), color: .white,
                         baseline: CGPoint(x: x, y: baseline), shadow: shadow)
            return
        }
        // Another title: up to two lines, smaller until it fits.
        func face(_ size: CGFloat) -> CTFont { latin ? WidgetFace.lining(size, weight: 700) : WidgetFace.sans(size, weight: 700) }
        var size = min(r.width * 0.15, r.height * 0.105)
        var lines = WidgetFace.wrappedLines(book.title, face(size), width: maxW)
        while size > 9 && (lines.count > 2 || lines.contains { WidgetFace.width($0, face(size)) > maxW + 0.5 }) {
            size = max(9, size * 0.92)
            lines = WidgetFace.wrappedLines(book.title, face(size), width: maxW)
        }
        let font = face(size)
        if lines.count > 2 {
            lines = [lines[0], WidgetFace.ellipsized(lines[1...].joined(separator: latin ? " " : ""), font, maxWidth: maxW)]
        }
        let step = WidgetFace.ascent(font) + WidgetFace.descent(font)
        for (i, line) in lines.reversed().enumerated() {
            context.draw(line, font: font, color: .white, baseline: CGPoint(x: x, y: baseline - CGFloat(i) * step), shadow: shadow)
        }
    }

    /// "128 张" / "128 photos", the number grouped as in the app.
    static func countLabel(_ count: Int) -> String {
        String(localized: "\(count) 张").replacingOccurrences(of: String(count), with: count.formatted())
    }

    // MARK: Taps

    private func bookURL(_ book: WidgetShelfBook) -> URL {
        WidgetDeepLink.url(for: .book(id: book.id, page: nil))
    }

    private func label(_ book: WidgetShelfBook) -> Text {
        if let count = book.photoCount { return Text("\(book.title), \(count) 张照片") }
        return Text(verbatim: book.title)
    }

    /// A column over each book (borders halfway between books), then the next book's; the whole height.
    @ViewBuilder private func taps(_ row: WidgetShelfLayout.Row) -> some View {
        let zones = row.zones()
        if family != .systemSmall {
            ForEach(Array(zip(scene.books, zones).enumerated()), id: \.offset) { _, pair in
                let (book, zone) = pair
                Link(destination: bookURL(book.book)) {
                    Color.clear.contentShape(Rectangle())
                }
                .frame(width: zone.upperBound - zone.lowerBound, height: row.height)
                .position(x: (zone.lowerBound + zone.upperBound) / 2, y: row.height / 2)
                .accessibilityLabel(label(book.book))
            }
        }
        if let next = scene.next, let zone = zones.last, zones.count > scene.books.count {
            WidgetTurnButton(intent: WidgetPageIntent(.shelf(for: family), anchor: next.id), title: "下一组书", enabled: entry.canTurn) {
                Color.clear
                    .frame(width: zone.upperBound - zone.lowerBound, height: row.height)
                    .contentShape(Rectangle())
            }
            .position(x: (zone.lowerBound + zone.upperBound) / 2, y: row.height / 2)
        }
    }
}
