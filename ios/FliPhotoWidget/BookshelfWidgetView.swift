import FPCore
import FPStage
import SwiftUI
import WidgetKit

/// Hardcover photo books standing side by side on a wooden shelf, almost filling the widget. Each cover is
/// a sharp photo with the year in large white type; the gem-coloured cloth spine runs down the left. The
/// background is a blurred, darkened cover. Small shows one book filling the widget.
struct BookshelfWidgetView: View {
    let scene: WidgetShelfScene
    let entry: BookWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GeometryReader { proxy in
            if family == .systemSmall, let book = scene.books.first {
                singleBook(book, size: proxy.size)
            } else {
                shelves(size: proxy.size)
            }
        }
        .widgetURL(family == .systemSmall ? scene.books.first.map { bookURL($0.book) } : nil)
        .containerBackground(for: .widget) { backdrop }
    }

    private func bookURL(_ book: WidgetShelfBook) -> URL {
        WidgetDeepLink.url(for: .book(id: book.id, page: nil))
    }

    private var backdrop: some View {
        ZStack {
            WidgetPalette.night
            if let art = scene.backdrop {
                WidgetPhotoFill(artwork: art)
                    .blur(radius: 10)
                    .overlay(Color.black.opacity(0.26))
            }
        }
    }

    // MARK: Shelves

    /// Medium stands four books in one row, large two rows of three; a short group keeps the book shape
    /// and stands centred.
    private func shelves(size: CGSize) -> some View {
        let large = family == .systemLarge
        let rows = large ? 2 : 1
        let perRow = large ? 3 : 4
        let pad: CGFloat = 12
        let plank: CGFloat = large ? 15 : 17
        let top: CGFloat = large ? 12 : 11
        let gap: CGFloat = 3
        let rowHeight = (size.height - top) / CGFloat(rows)
        let bookHeight = rowHeight - plank - (rows > 1 ? 7 : 0)
        let available = (size.width - pad * 2 - gap * CGFloat(perRow - 1)) / CGFloat(perRow)
        let bookWidth = min(available, bookHeight * 0.72)
        return VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { row in
                let books = Array(scene.books.dropFirst(row * perRow).prefix(perRow))
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(books) { book in
                            Link(destination: bookURL(book.book)) {
                                ShelfBook(book: book, width: bookWidth, height: bookHeight)
                            }
                            .accessibilityLabel(label(book.book))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: bookHeight, alignment: .bottom)
                    .zIndex(1)
                    ShelfPlank()
                        .frame(height: plank)
                        .offset(y: -1)
                }
                .frame(height: rowHeight, alignment: .bottom)
            }
        }
        .padding(.top, top)
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .overlay(alignment: .bottomTrailing) {
            nextButton.padding(.trailing, 8).padding(.bottom, plank + 6)
        }
    }

    @ViewBuilder private var nextButton: some View {
        if let next = scene.nextID {
            WidgetTurnButton(intent: WidgetPageIntent(WidgetPageChannel.shelf(for: family), anchor: next),
                             title: "下一组书", enabled: entry.canTurn) {
                WidgetChevronChip(size: family == .systemSmall ? 24 : 22)
                    .padding(6)
                    .contentShape(Rectangle())
            }
        }
    }

    private func label(_ book: WidgetShelfBook) -> Text {
        if let count = book.photoCount { return Text("\(book.title), \(count) 张照片") }
        return Text(verbatim: book.title)
    }

    // MARK: Small

    private func singleBook(_ book: WidgetShelfScene.Book, size: CGSize) -> some View {
        let spine: CGFloat = 15
        return ZStack(alignment: .topLeading) {
            if let art = book.artwork {
                WidgetPhotoFill(artwork: art)
            } else {
                ClothSpine(color: book.book.spine)
            }
            WidgetPhotoScrim()
            VStack(alignment: .leading, spacing: 4) {
                ShelfTitle(book: book.book, size: 34)
                Rectangle().fill(.white.opacity(0.88)).frame(height: 1)
                if let count = book.book.photoCount {
                    Text("\(count) 张照片")
                        .widgetType(StageType.title(size: 12))
                        .lineLimit(1)
                }
            }
            .fixedSize()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.38), radius: 2, y: 1)
            .widgetAccentable()
            .padding(.leading, spine + 12)
            .padding(.top, 13)
            ClothSpine(color: book.book.spine)
                .frame(width: spine)
                .frame(maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) { nextButton.padding(4) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(book.book))
    }
}

/// One standing hardcover: cloth spine, photo cover with the title, a sliver of page edge.
private struct ShelfBook: View {
    let book: WidgetShelfScene.Book
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let spine = max(8, width * 0.13)
        let edge = max(2, width * 0.025)
        HStack(spacing: 0) {
            ClothSpine(color: book.book.spine)
                .frame(width: spine)
            ZStack(alignment: .top) {
                if let art = book.artwork {
                    WidgetPhotoFill(artwork: art)
                } else {
                    WidgetPalette.spine(book.book.spine)
                        .stageGrain(.cloth)
                }
                LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.5))
                LinearGradient(colors: [.black.opacity(0.38), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ShelfTitle(book: book.book, size: min((width - spine - edge) * 0.36, 40))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .padding(.top, height * 0.06)
                    .padding(.horizontal, 4)
                    .widgetAccentable()
            }
            LinearGradient(colors: [StageColor(rgb: 0xE9E0CC).color, StageColor(rgb: 0xFBF7EC).color,
                                    StageColor(rgb: 0xD8CDB6).color], startPoint: .leading, endPoint: .trailing)
                .frame(width: edge)
        }
        .frame(width: width, height: height)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                          bottomTrailingRadius: 4, topTrailingRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 4, x: 2, y: 2)
    }
}

/// The book's title: a year in the heavy serif, other titles in the heavy sans.
private struct ShelfTitle: View {
    let book: WidgetShelfBook
    let size: CGFloat

    var body: some View {
        if book.kind == .year, let year = book.year {
            Text(verbatim: String(year))
                .widgetType(StageType.numeral(size: size))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text(verbatim: book.title)
                .widgetType(StageType.title(size: size * 0.62))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
        }
    }
}

/// A wooden plank: lit top surface, darker front edge, a shadow under it.
private struct ShelfPlank: View {
    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                LinearGradient(colors: [StageColor(rgb: 0xA57C55).color, StageColor(rgb: 0xD6B48C).color],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: proxy.size.height * 0.48)
                Rectangle().fill(StageColor(rgb: 0xF0D9B8).color.opacity(0.8)).frame(height: 0.75)
                LinearGradient(colors: [StageColor(rgb: 0x8A603D).color, StageColor(rgb: 0x5C3C24).color],
                               startPoint: .top, endPoint: .bottom)
            }
            .stageGrain(.paper, alpha: 0.5)
        }
        .shadow(color: .black.opacity(0.45), radius: 5, y: 3)
        .accessibilityHidden(true)
    }
}
