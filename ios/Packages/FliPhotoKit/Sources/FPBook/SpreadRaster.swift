import CoreGraphics
import CoreText
import FPCore
import FPStage
import Foundation

struct BookSpread: Sendable {
    let left: CGImage
    let right: CGImage
    let index: MonthIndex?
    var bytes: Int { left.bytesPerRow * left.height + right.bytesPerRow * right.height }
}

struct SpreadRaster: Sendable {
    struct DayCover: Sendable {
        let day: Int
        let photo: Photo
        let count: Int
    }

    let grid: CalendarGrid
    let scale: CGFloat
    let textScale: CGFloat
    let monthNames: [String]
    let indexMonthNames: [String]
    let weekdays: [String]
    let today: DateComponents

    func cover(title: String, numeric: Bool, color: StageColor) -> BookSpread? {
        let g = grid.geometry
        let font = numeric ? StageType.numeral(size: g.unit * 0.235)
            : StageType.title(size: g.unit * 0.085 * textScale)
        let ink = StageColor(argb: 0xDBFF_FFFF).cgColor
        let area = CGRect(x: g.spreadWidth * 0.10, y: g.pageHeight * 0.12,
                          width: g.spreadWidth * 0.80, height: g.pageHeight * 0.76)
        let lines = coverLines(title, font: font, width: area.width, color: ink)
        return record(base: color, texture: .cloth) { ctx in
            let lineHeight = font.size * 1.18
            for (i, line) in lines.enumerated() {
                let y = area.midY + (CGFloat(i) - CGFloat(lines.count - 1) / 2) * lineHeight
                StageText.draw(line, centeredIn: CGRect(x: area.minX, y: y - lineHeight / 2,
                                                        width: area.width, height: lineHeight), context: ctx)
            }
            gutter(ctx, cover: true)
        }
    }

    func month(_ month: MonthSpread, covers: [DayCover], images: [Int: CGImage]) -> BookSpread? {
        let g = grid.geometry
        let theme = Stage.monthColor(month.month)
        let header = header(for: month, theme: theme)
        let coversByDay = Dictionary(uniqueKeysWithValues: covers.map { ($0.day, $0) })
        let lineWidth = max(1 / scale, 0.0021 * g.unit)
        let dateSize = min(g.unit * 0.0245 * textScale, grid.rowHeight * 0.45)
        let dayFont = StageType.numeral(size: dateSize)
        let todayDay = today.year == month.year && today.month == month.month ? today.day : nil
        return record(base: Stage.pageFront, texture: .paper, index: header.index) { ctx in
            for (line, position) in header.lines { StageText.draw(line, baseline: position, context: ctx) }

            let chipH = grid.chipBottom - grid.chipTop
            let chipGap = 0.0045 * g.spreadWidth
            for (column, word) in weekdays.enumerated() {
                let rect = CGRect(x: grid.left + CGFloat(column) * grid.columnWidth + chipGap,
                                  y: grid.chipTop, width: grid.columnWidth - 2 * chipGap, height: chipH)
                roundedFill(rect, radius: chipH * 0.34, color: theme.withAlpha(0.15).cgColor, in: ctx)
                let text = StageText.line(word, style: StageType.body(size: min(g.unit * 0.0165 * textScale, chipH * 0.72)),
                                          color: theme.cgColor)
                StageText.draw(text, centeredIn: rect, context: ctx)
            }

            for cover in covers {
                let rect = grid.cell(day: cover.day, in: month).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
                if let image = images[cover.day] {
                    StageRaster.drawAspectFill(image, in: rect, context: ctx)
                } else {
                    ctx.setFillColor(theme.withAlpha(0.10).cgColor)
                    ctx.fill(rect)
                }
            }
            ctx.setStrokeColor(theme.withAlpha(0.24).cgColor)
            ctx.setLineWidth(lineWidth)
            for row in 0...6 {
                let y = grid.top + CGFloat(row) * grid.rowHeight
                ctx.move(to: CGPoint(x: grid.left, y: y))
                ctx.addLine(to: CGPoint(x: grid.right, y: y))
            }
            for column in 0...7 {
                let x = grid.left + CGFloat(column) * grid.columnWidth
                ctx.move(to: CGPoint(x: x, y: grid.top))
                ctx.addLine(to: CGPoint(x: x, y: grid.bottom))
            }
            ctx.strokePath()

            for day in 1...max(1, month.daysInMonth) where day <= month.daysInMonth {
                let rect = grid.cell(day: day, in: month)
                let photo = coversByDay[day]
                let marked = images[day] != nil
                let weekend = grid.isWeekend(day: day, in: month)
                let color = weekend ? Stage.weekendRed : marked ? Self.white : Stage.pageInk
                let line = StageText.line(String(day), style: dayFont, color: color.cgColor)
                let metrics = StageText.metrics(line)
                let x = rect.maxX - 0.012 * g.unit - metrics.width / 2
                let y = rect.minY + 0.008 * g.unit + metrics.height / 2
                let radius = max(metrics.width, metrics.height * 0.74) / 2 + g.unit * 0.005
                if marked {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    drawDateScrim(ctx, center: CGPoint(x: x, y: y), radius: max(radius * 1.7, 0.04 * g.unit),
                                  light: weekend)
                    ctx.restoreGState()
                }
                if day == todayDay {
                    ctx.setLineWidth(max(lineWidth, 0.0026 * g.unit))
                    ctx.setStrokeColor((marked ? Self.white : theme).cgColor)
                    ctx.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                }
                StageText.draw(line, baseline: CGPoint(x: x - metrics.width / 2, y: y + (metrics.ascent - metrics.descent) / 2),
                               context: ctx)
                if let photo { marks(photo, rect: rect, in: ctx) }
            }
            gutter(ctx, cover: false)
        }
    }

    private struct Header {
        let lines: [(CTLine, CGPoint)]
        let index: MonthIndex
    }

    private func header(for month: MonthSpread, theme: StageColor) -> Header {
        let g = grid.geometry
        let titleX = grid.left + 0.003 * g.spreadWidth
        let title = monthNames.indices.contains(month.month - 1) ? monthNames[month.month - 1] : month.title
        let name = fit(title, kind: .title, size: 0.066 * g.unit * textScale,
                       width: 0.214 * g.unit, color: theme.cgColor)
        let year = fit(String(month.year), kind: .numeral, size: 0.027 * g.unit * textScale,
                       width: 0.072 * g.unit, color: theme.withAlpha(0.72).cgColor)
        let yearX = titleX + StageText.metrics(name).width + 0.012 * g.unit
        let number = fit(StageFormat.twoDigit(month.month), kind: .numeral, size: 0.064 * g.unit * textScale,
                         width: 0.10 * g.unit, color: theme.cgColor)
        let numberX = grid.right - StageText.metrics(number).width - 0.002 * g.spreadWidth
        var lines = [(name, CGPoint(x: titleX, y: 0.168 * g.pageHeight)),
                     (year, CGPoint(x: yearX, y: 0.158 * g.pageHeight)),
                     (number, CGPoint(x: numberX, y: 0.163 * g.pageHeight))]
        let leftStart = yearX + StageText.metrics(year).width + 0.018 * g.unit
        let rightEnd = numberX - 0.018 * g.unit
        let indexFont = 0.0122 * g.unit * textScale
        let shortNames = indexMonthNames.count == monthNames.count ? indexMonthNames : monthNames
        let tags = shortNames.enumerated().map { i, name in
            StageText.line(name, style: i + 1 == month.month ? StageType.title(size: indexFont) : StageType.body(size: indexFont),
                           color: (i + 1 == month.month ? theme : Stage.paper.inkSoft).cgColor)
        }
        let index = MonthIndex(grid: grid, leftStart: leftStart, rightEnd: rightEnd,
                               widths: tags.map { StageText.metrics($0).width + 0.0062 * g.unit })
        for (i, rect) in index.labels.enumerated() {
            let color = i + 1 == month.month ? theme : Stage.paper.inkSoft
            let tag = fit(shortNames[i], kind: i + 1 == month.month ? .title : .body, size: indexFont,
                          width: max(rect.width - 0.002 * g.unit, 0), color: color.cgColor)
            lines.append((tag, CGPoint(x: rect.midX - StageText.metrics(tag).width / 2, y: 0.150 * g.pageHeight)))
        }
        return Header(lines: lines, index: index)
    }

    private func fit(_ text: String, kind: StageType.Kind, size: CGFloat, width: CGFloat, color: CGColor) -> CTLine {
        func line(_ size: CGFloat) -> CTLine {
            let style = switch kind {
            case .body: StageType.body(size: size)
            case .title: StageType.title(size: size)
            case .numeral: StageType.numeral(size: size)
            }
            return StageText.line(text, style: style, color: color)
        }
        let candidate = line(size)
        let measured = StageText.metrics(candidate).width
        if measured > width { return line(max(0.5, size * width / measured)) }
        return candidate
    }

    private func coverLines(_ title: String, font: StageType.Style, width: CGFloat, color: CGColor) -> [CTLine] {
        let attr = StageText.attributed(title, style: font, color: color)
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        let count = CTTypesetterSuggestLineBreak(typesetter, 0, width)
        if count >= attr.length { return [CTLineCreateWithAttributedString(attr)] }
        if count == 0 { return [fit(title, kind: font.kind, size: font.size, width: width, color: color)] }
        let first = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: count))
        let end = CTTypesetterCreateLine(typesetter, CFRange(location: count, length: attr.length - count))
        return [first, StageText.truncated(end, width: width, color: color, font: StageType.ctFont(font))]
    }

    private func record(base: StageColor, texture: StageTexture, index: MonthIndex? = nil,
                        draw: (CGContext) -> Void) -> BookSpread? {
        let g = grid.geometry
        let size = CGSize(width: g.h, height: g.pageHeight)
        let full = CGRect(x: 0, y: 0, width: g.spreadWidth, height: g.pageHeight)
        func half(offset: CGFloat) -> CGImage? {
            StageRaster.image(size: size, scale: scale, opaque: true) { ctx in
                ctx.translateBy(x: -offset, y: 0)
                ctx.setFillColor(base.cgColor)
                ctx.fill(full.insetBy(dx: -1 / scale, dy: -1 / scale))
                texture.overlay(in: ctx, rect: full)
                draw(ctx)
            }
        }
        guard !Task.isCancelled, let left = half(offset: 0),
              !Task.isCancelled, let right = half(offset: g.h) else { return nil }
        return BookSpread(left: left, right: right, index: index)
    }

    private func marks(_ cover: DayCover, rect: CGRect, in ctx: CGContext) {
        let unit = grid.geometry.unit
        var x = rect.minX + unit * 0.0075
        let bottom = rect.maxY - unit * 0.0065
        if cover.count > 1 {
            let line = fit(String(cover.count), kind: .title, size: unit * 0.0135 * textScale,
                           width: rect.width * 0.50, color: Self.white.cgColor)
            let metrics = StageText.metrics(line)
            let height = metrics.height * 1.05
            let width = max(height, metrics.width + unit * 0.011)
            let badge = CGRect(x: x, y: bottom - height, width: width, height: height)
            roundedFill(badge, radius: height / 2, color: CGColor(gray: 0, alpha: 0.58), in: ctx)
            StageText.draw(line, centeredIn: badge, context: ctx)
            x += width + unit * 0.004
        }
        if cover.photo.isVideo {
            let size = unit * 0.015
            let y = bottom - size / 2
            ctx.setFillColor(Self.white.cgColor)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.40))
            ctx.setLineWidth(size * 0.25)
            ctx.move(to: CGPoint(x: x, y: y - size / 2))
            ctx.addLine(to: CGPoint(x: x + size * 0.86, y: y))
            ctx.addLine(to: CGPoint(x: x, y: y + size / 2))
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        }
    }

    private func roundedFill(_ rect: CGRect, radius: CGFloat, color: CGColor, in ctx: CGContext) {
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
    }

    private func gutter(_ ctx: CGContext, cover: Bool) {
        let g = grid.geometry
        let opacity: CGFloat = cover ? 0.12 : 0.075
        let colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: opacity),
                      CGColor(gray: 1, alpha: 0.10), CGColor(gray: 0, alpha: opacity / 2), CGColor(gray: 0, alpha: 0)]
        guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray,
                                        locations: [0, 0.48, 0.51, 0.58, 1]) else { return }
        let width = g.spreadWidth * (cover ? 0.03 : 0.039)
        ctx.drawLinearGradient(gradient, start: CGPoint(x: g.h - width, y: 0),
                               end: CGPoint(x: g.h + width, y: 0), options: [])
    }

    private func drawDateScrim(_ ctx: CGContext, center: CGPoint, radius: CGFloat, light: Bool) {
        let gray: CGFloat = light ? 1 : 0
        let colors = [CGColor(gray: gray, alpha: light ? 0.95 : 0.66), CGColor(gray: gray, alpha: 0)]
        guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: radius * 0.35,
                               endCenter: center, endRadius: radius, options: [.drawsBeforeStartLocation])
    }

    private static let white = StageColor(argb: 0xFFFF_FFFF)
}
