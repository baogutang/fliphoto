import Foundation

// The calendar's and the shelf's layout rules (Android `CalendarArt` / `WidgetData`), in points.
// Pure arithmetic: the widget measures its type and draws; everything that decides where things stand
// lives here and is tested on macOS.

// MARK: - Calendar

public enum WidgetCalendarLayout {
    /// Share of the width taken by the left column (month, name, cover photo), at least…
    public static let columnShare = 0.24
    /// …and at most (where the "this month" link needs it).
    public static let columnShareMax = 0.28
    /// Width of the "previous month" tap area at the column's left edge.
    public static let prevTap = 40.0

    /// Size of the column's small type (the link, the line about the photos): 11 to 12 pt.
    public static func typeSize(height: Double) -> Double { min(12, max(11, height * 0.07)) }

    /// Share of a `width` page for its left column: `columnShare`, more (up to `columnShareMax`) where the
    /// "this month" link, `backWidth` wide in the column's small type, needs it to stand beside the
    /// "previous month" tap area. The same on every month, so the grid never moves as the pages turn.
    public static func columnShare(width: Double, backWidth: Double) -> Double {
        min(columnShareMax, max(columnShare, (prevTap + 2 + backWidth + 4) / width))
    }

    /// Size of the dates in weeks `rowHeight` high, days `columnWidth` wide: about half a week's height
    /// (no more than the width allows, at most 17 pt), the figures (`figures`: their height for a size of
    /// 1) at most 45 % of the week, so a photo under a date stays mostly in view.
    public static func dateSize(rowHeight: Double, columnWidth: Double, figures: Double) -> Double {
        min(rowHeight * 0.52, columnWidth * 0.42, 17, rowHeight * 0.45 / figures)
    }

    /// Height of the month's cover photo `width` wide with `room` down to the column's foot: all of it,
    /// up to 3 : 5; none under 0.6 of the width.
    public static func coverHeight(width: Double, room: Double) -> Double? {
        room >= width * 0.6 ? min(room, width * 5 / 3) : nil
    }

    /// Where the parts of a `width` × `height` page fall.
    public struct Geometry: Sendable, Equatable {
        public let width: Double
        public let height: Double
        public let tall: Bool
        public let columnRight: Double
        public let padLeft = 13.0
        public let gridLeft: Double
        public let gridRight: Double
        public let top = 7.0
        /// Foot of the grid and of the column.
        public let bottom: Double
        public let headerHeight: Double
        /// Room between the columns of days.
        public let gap = 2.0
        /// Room between the weeks (the hairline runs in it).
        public let rowGap = 1.4
        public let cellRadius = 4.5
        public let gridTop: Double
        public let columnWidth: Double

        public init(width: Double, height: Double, columnShare: Double = WidgetCalendarLayout.columnShare) {
            self.width = width
            self.height = height
            tall = height > width * 0.62
            columnRight = width * columnShare
            gridLeft = columnRight + 2
            gridRight = width - 10
            bottom = height - 8
            headerHeight = min(20, max(11, height * 0.07))
            gridTop = 7 + headerHeight + 1
            columnWidth = (gridRight - gridLeft - 6 * 2) / 7
        }

        public func rowHeight(rows: Int) -> Double {
            (bottom - gridTop - Double(rows - 1) * rowGap) / Double(max(rows, 1))
        }

        /// The frame of a weekday head: x, y, width, height.
        public func header(column: Int) -> (x: Double, y: Double, width: Double, height: Double) {
            (gridLeft + Double(column) * (columnWidth + gap), top, columnWidth, headerHeight)
        }

        /// The frame of a day's cell.
        public func cell(rows: Int, row: Int, column: Int) -> (x: Double, y: Double, width: Double, height: Double) {
            let rh = rowHeight(rows: rows)
            return (gridLeft + Double(column) * (columnWidth + gap), gridTop + Double(row) * (rh + rowGap), columnWidth, rh)
        }
    }
}

/// A day's photo as a candidate for the month's cover: its day, size, whether it is a screenshot, and
/// whether the user picked it (a chosen day cover or a favourite).
public struct WidgetCoverChoice: Hashable, Sendable {
    public let day: Int
    public let width: Int
    public let height: Int
    public let screenshot: Bool
    public let picked: Bool

    public init(day: Int, width: Int, height: Int, screenshot: Bool = false, picked: Bool = false) {
        self.day = day
        self.width = width
        self.height = height
        self.screenshot = screenshot
        self.picked = picked
    }

    /// Landscape or near square (at least 0.9 as wide as high); unknown sizes count as not.
    public var wide: Bool { width > 0 && height > 0 && Double(width) >= Double(height) * 0.9 }

    /// The day whose photo stands for the month in the calendar's column: screenshots last; then
    /// landscape and near-square photos before portrait ones; then photos the user picked; then the
    /// earliest day. Nil when there are none.
    public static func monthCoverDay(_ choices: some Collection<WidgetCoverChoice>) -> Int? {
        choices.min { a, b in
            if a.screenshot != b.screenshot { return !a.screenshot }
            if a.wide != b.wide { return a.wide }
            if a.picked != b.picked { return a.picked }
            return a.day < b.day
        }?.day
    }
}

// MARK: - Shelf

/// How the shelf's books stand in one row (Android `shelfFit` / `ShelfRow`), in points.
public enum WidgetShelfLayout {
    /// Covers stand this wide for their height at best (close to 3 : 4)…
    public static let aspect = 0.75
    /// …and no narrower than this where the books need the width to stand tall.
    public static let aspectMin = 0.70
    /// Room between books at best…
    public static let gap = 12.0
    /// …at least…
    public static let gapMin = 8.0
    /// …and at most, when there is room to spare.
    public static let gapMax = 14.0
    /// The narrowest tap column of the next book peeking in.
    public static let nextTap = 40.0
    /// The least of the next book that peeks in.
    public static let peekMin = 0.18

    /// Share of the next book's width that peeks in at the right edge at best: about a third, a fifth
    /// beside a single book.
    public static func peek(slots: Int) -> Double { slots <= 1 ? 0.20 : 0.35 }

    /// Height the books aim at, as a share of the widget's: 80 % beside the next book (84 % for a single
    /// book), 86 % without it.
    public static func target(slots: Int, withNext: Bool) -> Double {
        if !withNext { return 0.86 }
        return slots <= 1 ? 0.84 : 0.80
    }

    /// Room at the ends of the row: as much as above and below the books, within 10 to 16 pt.
    public static func margin(height: Double, bookHeight: Double) -> Double {
        min(16, max(10, (height - bookHeight) / 2))
    }

    /// How the books of a row stand: their height, width for height, the room between them, the share of
    /// the next book that shows.
    public struct Fit: Sendable, Equatable {
        public let bookHeight: Double
        public let aspect: Double
        public let gap: Double
        public let peek: Double
        public var bookWidth: Double { bookHeight * aspect }
    }

    /// How `slots` books stand side by side in a `width` × `height` widget, with the next book peeking in
    /// at the right edge or not: as tall as `target`, the covers, the room between them and the next
    /// book's part giving way together (to `aspectMin`, `gapMin`, `peekMin`) as far as the width needs;
    /// if even that is not enough, lower.
    public static func fit(width: Double, height: Double, slots: Int, withNext: Bool) -> Fit {
        let k = max(slots, 1)
        let peek = peek(slots: k)
        func at(_ t: Double, _ bookHeight: Double) -> Fit {
            Fit(bookHeight: bookHeight, aspect: aspect + (aspectMin - aspect) * t,
                gap: gap + (gapMin - gap) * t, peek: peek + (peekMin - peek) * t)
        }
        func span(_ f: Fit) -> Double {
            let bw = f.bookWidth
            if !withNext { return Double(k) * bw + Double(k - 1) * f.gap + 2 * margin(height: height, bookHeight: f.bookHeight) }
            // A single book stands in the middle, with room for the next one beside it.
            if k == 1 { return bw * (1 + 2 * f.peek) + 2 * f.gap }
            return margin(height: height, bookHeight: f.bookHeight) + Double(k) * bw + Double(k) * f.gap + f.peek * bw
        }
        let goal = height * target(slots: k, withNext: withNext)
        for i in 0...50 {
            let f = at(Double(i) / 50, goal)
            if span(f) <= width { return f }
        }
        var bookHeight = goal
        while bookHeight > 1 && span(at(1, bookHeight)) > width { bookHeight -= 0.25 }
        return at(1, max(0, bookHeight))
    }

    /// The most books (one to four) that stand side by side at least 62 % of the widget's height and
    /// 75 pt wide (room for a title on the cover).
    public static func capacity(width: Double, height: Double, withNext: Bool) -> Int {
        for k in stride(from: 4, through: 2, by: -1) {
            let f = fit(width: width, height: height, slots: k, withNext: withNext)
            if f.bookHeight >= height * 0.62 && f.bookWidth >= 75 { return k }
        }
        return 1
    }

    /// Books on a page of a `width` × `height` shelf of `total` books: all of them if they fit without the
    /// next one peeking in, else as many as fit beside it (the rest come on the next pages).
    public static func slots(width: Double, height: Double, total: Int) -> Int {
        let all = capacity(width: width, height: height, withNext: false)
        return total <= all ? all : capacity(width: width, height: height, withNext: true)
    }

    /// Number of pages of `slots` books for `total` books (at least 1).
    public static func pages(total: Int, slots: Int) -> Int {
        total <= 0 || slots <= 0 ? 1 : (total + slots - 1) / slots
    }

    /// Indexes of the books on `page` (wrapped into range).
    public static func page(total: Int, slots: Int, page: Int) -> Range<Int> {
        guard total > 0, slots > 0 else { return 0..<0 }
        let count = pages(total: total, slots: slots)
        let p = ((page % count) + count) % count
        return (p * slots)..<min(total, p * slots + slots)
    }

    /// Where the books of one page stand in one row: `count` books of a page of `slots`, all as large as a
    /// full page's (a short last page stands centred where the full page stands), as much room above as
    /// below; the row centred, or, with `withNext`, starting as far from the left edge as the books stand
    /// from the top, the next book cut off by the right edge.
    public struct Row: Sendable, Equatable {
        public let width: Double
        public let height: Double
        public let bookHeight: Double
        public let bookWidth: Double
        /// Share of the next book that shows.
        public let peek: Double
        public let top: Double
        /// Room between two books.
        public let gap: Double
        /// Left edge of each book.
        public let lefts: [Double]
        /// Left edge of the next book (cut off by the right edge), or nil.
        public let nextLeft: Double?

        public var bottom: Double { top + bookHeight }

        public init(width: Double, height: Double, count: Int, slots: Int, withNext: Bool) {
            let fit = WidgetShelfLayout.fit(width: width, height: height, slots: slots, withNext: withNext)
            self.width = width
            self.height = height
            bookHeight = fit.bookHeight
            bookWidth = fit.bookWidth
            peek = fit.peek
            top = (height - fit.bookHeight) / 2
            let k = max(slots, 1)
            let n = min(max(count, 0), k)
            let margin = WidgetShelfLayout.margin(height: height, bookHeight: fit.bookHeight)
            let start: Double
            let end: Double
            if !withNext {
                // Room to spare widens the gaps (up to the most), then the margins.
                let spare = max(0, width - (Double(k) * bookWidth + Double(k - 1) * fit.gap + 2 * margin))
                gap = k > 1 ? min(max(fit.gap, WidgetShelfLayout.gapMax), fit.gap + spare / Double(k + 1)) : fit.gap
                nextLeft = nil
                start = 0
                end = width
            } else if k == 1 {
                let next = width - peek * bookWidth
                nextLeft = next
                gap = next - (width + bookWidth) / 2
                start = 0
                end = width
            } else {
                let peekAt = width - peek * bookWidth
                let spare = max(0, peekAt - (margin + Double(k) * bookWidth + Double(k) * fit.gap))
                gap = min(max(fit.gap, WidgetShelfLayout.gapMax), fit.gap + spare / Double(k + 2))
                nextLeft = peekAt
                end = peekAt - gap
                start = end - (Double(k) * bookWidth + Double(k - 1) * gap)
            }
            let group = Double(n) * bookWidth + Double(max(n - 1, 0)) * gap
            let first = start + ((end - start) - group) / 2
            let step = bookWidth + gap
            lefts = (0..<n).map { first + Double($0) * step }
        }

        /// Tap columns from left to right, the whole height: one per book, then the next book's; each
        /// border halfway between two books (the next book's column at least `nextTap` wide), so together
        /// they cover the whole width.
        public func zones() -> [ClosedRange<Double>] {
            var out: [ClosedRange<Double>] = []
            let nextFrom = nextLeft.map { next in
                min(((lefts.last.map { $0 + bookWidth }) ?? next) / 2 + next / 2, width - WidgetShelfLayout.nextTap)
            }
            var from = 0.0
            for (i, left) in lefts.enumerated() {
                let right = left + bookWidth
                let to = i + 1 < lefts.count ? (right + lefts[i + 1]) / 2 : nextFrom ?? width
                out.append(from...to)
                from = to
            }
            if nextFrom != nil { out.append(from...width) }
            return out
        }
    }
}
