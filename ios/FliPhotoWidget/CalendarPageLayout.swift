import CoreText
import FPCore
import FPStage
import SwiftUI

/// Where every part of a calendar page stands (Android `CalendarArt.column` / `drawGrid`), in points. The
/// timeline provider uses it to read the photos at the size they are shown; the view draws from it.
struct CalendarPageLayout {
    /// A line of type placed by its baseline.
    struct Line {
        let text: String
        let font: CTFont
        let origin: CGPoint
    }

    let size: CGSize
    let geometry: WidgetCalendarLayout.Geometry
    let rows: Int
    // The column.
    let numeral: Line
    let name: Line
    let year: Line
    let rule: CGRect
    /// Centre of the "previous month" arrow, and its tap area.
    let chevron: CGPoint
    let prev: CGRect
    /// The "this month" link (only on another month) and its tap area.
    let back: Line?
    let backTap: CGRect?
    /// Tap area over the month's number and name (back to this month).
    let todayTap: CGRect
    /// The month's cover photo, where it stands (nil without photos or room).
    let cover: CGRect?
    /// Where a cover stands or would stand.
    let slot: CGRect?
    /// "N days with photos" or "No photos this month", on one to three lines.
    let info: [Line]
    let note: [Line]
    // The grid.
    let heads: [Line]
    let dateSize: CGFloat
    let curl: CGFloat
    let nextTap: CGRect

    static let numeralWeight: CGFloat = 900

    /// - Parameters:
    ///   - photoDays: days of the month with a photo.
    ///   - withCover: whether a cover photo will stand in the column (when there is room for one).
    init(size: CGSize, month: WidgetMonth, isCurrent: Bool, photoDays: Int, withCover: Bool, note: String?,
         calendar: PhotoCalendar = .current) {
        self.size = size
        let w = size.width, h = size.height
        let texts = CalendarTexts.current
        let typeSize = WidgetCalendarLayout.typeSize(height: h)
        let linkFont = WidgetFace.sans(typeSize, weight: 500)
        let share = WidgetCalendarLayout.columnShare(width: w, backWidth: WidgetFace.width(texts.back, linkFont))
        let g = WidgetCalendarLayout.Geometry(width: w, height: h, columnShare: share)
        geometry = g
        rows = WidgetMonthGrid(month: month, calendar: calendar).rows

        // The number as large as leaves room for a cover photo under it, measured the same on every month
        // (with or without photos), so the arrow and the link stand in the same place as the pages turn.
        let base = g.tall ? 0.22 : 0.30
        let numeralShare = [base, base * 0.9, base * 0.8].first { share in
            Column(g: g, month: month, texts: texts, numeralShare: share, hasPhotos: true, withCover: true,
                   showBack: false, photoDays: 0, note: nil).slot != nil
        } ?? base
        let c = Column(g: g, month: month, texts: texts, numeralShare: numeralShare, hasPhotos: photoDays > 0,
                       withCover: withCover, showBack: !isCurrent, photoDays: photoDays, note: note)
        numeral = c.numeral
        name = c.name
        year = c.year
        rule = c.rule
        chevron = c.chevron
        prev = c.prev
        back = c.back
        backTap = c.backTap
        todayTap = c.todayTap
        cover = c.cover
        slot = c.slot
        info = c.info
        self.note = c.note

        // Weekday heads: small, quiet; the last one keeps clear of the turned-up corner. (The corner is at
        // least as large as the Home Screen's corner rounding, so that it reads as a turned-up page; at the
        // heads' height the flap's edge stands a little in from its square corner because the folded-over
        // corner is rounded, hence less margin than on Android.)
        curl = min(28, max(24, min(w, h) * 0.11))
        var headFont = WidgetFace.sans(min(g.headerHeight * 0.6, g.columnWidth * 0.28, 10.5), weight: 500)
        let last = g.header(column: 6)
        let lastRoom: CGFloat = (w - curl * 1.12) - CGFloat(last.x) - 1
        let lastWidth = WidgetFace.width(texts.weekdays[6], headFont)
        if lastWidth > lastRoom && lastRoom > 0 {
            headFont = WidgetFace.resized(headFont, CTFontGetSize(headFont) * lastRoom / lastWidth)
        }
        let a = WidgetFace.ascent(headFont), d = WidgetFace.descent(headFont)
        heads = (0..<7).map { column in
            let r = g.header(column: column)
            let label = texts.weekdays[column]
            let tw = WidgetFace.width(label, headFont)
            let midY: CGFloat = CGFloat(r.y) + CGFloat(r.height) / 2 + (a - d) / 2
            var left: CGFloat = CGFloat(r.x) + CGFloat(r.width) / 2 - tw / 2
            if column == 6 { left = max(CGFloat(r.x), min(left, CGFloat(r.x) + 1 + (lastRoom - tw) / 2)) }
            return Line(text: label, font: headFont, origin: CGPoint(x: left, y: midY))
        }

        let figures = WidgetFace.ink("28", WidgetFace.lining(100)).height / 100
        dateSize = WidgetCalendarLayout.dateSize(rowHeight: g.rowHeight(rows: rows), columnWidth: g.columnWidth, figures: figures)
        let spot = max(curl * 1.7, 46)
        nextTap = CGRect(x: w - spot, y: 0, width: spot, height: spot)
    }

    func cell(row: Int, column: Int) -> CGRect {
        let c = geometry.cell(rows: rows, row: row, column: column)
        return CGRect(x: c.x, y: c.y, width: c.width, height: c.height)
    }

    /// Size of a day's cell (the photos are read at it).
    var cellSize: CGSize { cell(row: 0, column: 0).size }

    /// Where a date stands in its cell: the top-left of its outline `pad` in from the cell's corner.
    func date(_ text: String, in cell: CGRect, font: CTFont) -> (origin: CGPoint, ink: CGRect) {
        let ink = WidgetFace.ink(text, font)
        let pad = min(cell.width, cell.height) * 0.11 + 1
        let origin = CGPoint(x: cell.minX + pad - ink.minX, y: cell.minY + pad - ink.minY)
        return (origin, ink.offsetBy(dx: origin.x, dy: origin.y))
    }
}

/// The words the page measures, in the widget's language.
struct CalendarTexts {
    let monthNames: [String]
    let weekdays: [String]
    let back: String
    let empty: String

    static var current: CalendarTexts {
        CalendarTexts(monthNames: (1...12).map { Stage.monthName($0) }, weekdays: Stage.weekdayNames,
                      back: String(localized: "widget.backShort", defaultValue: "回到本月"),
                      empty: String(localized: "这个月还没有照片"))
    }

    func days(_ count: Int) -> String { String(localized: "\(count) 天有照片") }
}

/// The month column, laid out from the top: the number, the name and year over a fine rule, the arrow and
/// the link, then the cover photo standing on the column's foot with the line about the photos over it.
private struct Column {
    var numeral: CalendarPageLayout.Line
    var name: CalendarPageLayout.Line
    var year: CalendarPageLayout.Line
    var rule: CGRect
    var chevron: CGPoint
    var prev: CGRect
    var back: CalendarPageLayout.Line?
    var backTap: CGRect?
    var todayTap: CGRect
    var cover: CGRect?
    var slot: CGRect?
    var info: [CalendarPageLayout.Line] = []
    var note: [CalendarPageLayout.Line] = []

    init(g: WidgetCalendarLayout.Geometry, month: WidgetMonth, texts: CalendarTexts, numeralShare: Double,
         hasPhotos: Bool, withCover: Bool, showBack: Bool, photoDays: Int, note noteText: String?) {
        let x = g.padLeft
        let innerW = g.columnRight - x - 5
        let h = g.height
        let foot = g.bottom

        // The month's number, as big as the column allows, standing on the same line every month.
        let digits = String(month.month)
        let box = min(h * numeralShare, innerW)
        let numeralFont = WidgetFace.lining(WidgetFace.fitted(digits, font: WidgetFace.lining(100), height: box, maxWidth: innerW))
        let numeralInk = WidgetFace.ink(digits, numeralFont)
        var y = g.top + 1
        numeral = .init(text: digits, font: numeralFont, origin: CGPoint(x: x - numeralInk.minX, y: y + box - numeralInk.maxY))
        y += box + 7

        // Month name and year on one line, or two if any month's would get too small on one.
        let nameSize = min(14, max(11.5, h * 0.075))
        var nameFont = WidgetFace.sans(nameSize, weight: 800)
        var yearFont = WidgetFace.lining(nameSize * 1.04)
        let gap = nameSize * 0.35
        let yearText = String(month.year)
        let monthName = texts.monthNames[month.month - 1]
        let yearW = WidgetFace.width(yearText, yearFont)
        let ratios: [CGFloat] = texts.monthNames.map { (monthText: String) -> CGFloat in
            CGFloat(innerW) / (WidgetFace.width(monthText, nameFont) + CGFloat(gap) + yearW)
        }
        let s: CGFloat = min(1, ratios.min() ?? 1)
        let textW: CGFloat
        if nameSize * s >= 10 {
            nameFont = WidgetFace.resized(nameFont, nameSize * s)
            yearFont = WidgetFace.resized(yearFont, nameSize * 1.04 * s)
            y += WidgetFace.ascent(nameFont)
            let nameW = WidgetFace.width(monthName, nameFont)
            name = .init(text: monthName, font: nameFont, origin: CGPoint(x: x, y: y))
            year = .init(text: yearText, font: yearFont, origin: CGPoint(x: x + nameW + gap * s, y: y))
            textW = nameW + gap * s + WidgetFace.width(yearText, yearFont)
            y += WidgetFace.descent(nameFont)
        } else {
            // (A little under the exact fit: widths do not scale quite evenly with the size.)
            let fits: [CGFloat] = texts.monthNames.map { (monthText: String) -> CGFloat in
                let fit: CGFloat = CGFloat(nameSize) * CGFloat(innerW) * 0.97 / WidgetFace.width(monthText, nameFont)
                return min(CGFloat(nameSize), fit)
            }
            let fitted: CGFloat = fits.min() ?? CGFloat(nameSize)
            nameFont = WidgetFace.resized(nameFont, max(9, fitted))
            y += WidgetFace.ascent(nameFont)
            name = .init(text: WidgetFace.ellipsized(monthName, nameFont, maxWidth: innerW), font: nameFont, origin: CGPoint(x: x, y: y))
            y += WidgetFace.descent(nameFont) + CTFontGetSize(yearFont) * 0.95
            year = .init(text: yearText, font: yearFont, origin: CGPoint(x: x, y: y))
            textW = max(min(innerW, WidgetFace.width(monthName, nameFont)), WidgetFace.width(yearText, yearFont))
            y += WidgetFace.descent(yearFont) * 0.5
        }
        // A fine rule under the name.
        y += 4
        let ruleY = y
        rule = CGRect(x: x, y: y, width: textW, height: 0.8)
        y += 8
        let ruleEnd = x + textW

        // Under the rule: the arrow at the left, the link at the right, each with a tap area at least 40 pt a side.
        let typeSize = WidgetCalendarLayout.typeSize(height: h)
        var linkFont = WidgetFace.sans(typeSize, weight: 500)
        let rowH = WidgetFace.ascent(linkFont) + WidgetFace.descent(linkFont)
        let cy = y + rowH / 2
        let areaTop = y + rowH + 8

        // The room under them for the cover photo: the column's width, down to its foot, if that is at least
        // 0.6 as high as wide; no higher than 3 : 5, standing on the foot.
        let coverW = g.columnRight - x - 6
        slot = WidgetCalendarLayout.coverHeight(width: coverW, room: foot - areaTop)
            .map { CGRect(x: x, y: foot - $0, width: coverW, height: $0) }
        cover = hasPhotos && withCover ? slot : nil

        chevron = CGPoint(x: x + 2.5, y: cy)
        let split = WidgetCalendarLayout.prevTap
        // (Bounded by where a cover would stand, photos or not, so that the tap area stays put as the pages turn.)
        let slotTop: CGFloat = slot?.minY ?? CGFloat(foot + 8)
        let prevBottom: CGFloat = min(CGFloat(cy + 21), slotTop - 1)
        prev = CGRect(x: 0, y: prevBottom - 42, width: split, height: 42)
        if showBack {
            let roomW = g.columnRight - 4 - (split + 2)
            linkFont = WidgetFace.shrunk(texts.back, font: linkFont, maxWidth: roomW, minSize: 9)
            let text = WidgetFace.ellipsized(texts.back, linkFont, maxWidth: roomW)
            let tw = WidgetFace.width(text, linkFont)
            // Its end under the end of the rule where that leaves it room, else at the column's edge.
            let end = min(g.columnRight - 4, max(ruleEnd, split + 2 + tw))
            let a = WidgetFace.ascent(linkFont), d = WidgetFace.descent(linkFont)
            back = .init(text: text, font: linkFont, origin: CGPoint(x: end - tw, y: cy + (a - d) / 2))
            backTap = CGRect(x: split, y: prev.minY, width: g.columnRight + 2 - split, height: prev.height)
        }

        // Below: the photo and the line about the photos; the month's note in the room left.
        let small = WidgetFace.sans(typeSize, weight: 500)
        let lineHeight = (WidgetFace.ascent(small) + WidgetFace.descent(small)) * 1.12
        func lines(_ text: String, maxLines: Int, top: CGFloat) -> [CalendarPageLayout.Line] {
            WidgetFace.balancedLines(text, small, width: innerW, maxLines: maxLines).enumerated().map { i, line in
                .init(text: line, font: small, origin: CGPoint(x: x, y: top + WidgetFace.ascent(small) + CGFloat(i) * lineHeight))
            }
        }
        var freeBottom = foot
        let text = hasPhotos ? texts.days(photoDays) : texts.empty
        let count = WidgetFace.balancedLines(text, small, width: innerW, maxLines: cover != nil ? 2 : 3).count
        let height = CGFloat(count) * lineHeight
        if let cover {
            freeBottom = cover.minY - 8
            // The line standing on the photo, where the photo leaves room above it.
            if cover.minY - 6 - height >= areaTop {
                let top = cover.minY - 6 - height
                info = lines(text, maxLines: 2, top: top)
                freeBottom = top - 8
            }
        } else if count > 0 {
            // Where the photo would stand: on the column's foot.
            let top = max(areaTop, foot - height)
            info = lines(text, maxLines: 3, top: top)
            freeBottom = top - 8
        }

        // The month's note, where there is room for it.
        if let noteText, !noteText.isEmpty, freeBottom - areaTop > typeSize * 2.6 {
            let room = Int((freeBottom - areaTop) / (typeSize * 1.3))
            note = lines(noteText, maxLines: min(10, max(1, room)), top: areaTop)
        }
        // The month's number and name, down to the rule or the arrow's tap area.
        todayTap = CGRect(x: 0, y: 0, width: g.columnRight, height: min(ruleY + 3, prev.minY))
    }
}
