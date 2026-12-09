import FPCore
import FPStage
import SwiftUI
import WidgetKit

/// The month as one full page of warm paper (Android `CalendarArt`): the month's number, name and cover photo
/// in a column on the left, the days on the right — a photo filling every day that has one, only the date on
/// the others. Weekend dates in the month's colour, today on a dot of it. The turned-up corner turns to the
/// next month, the thin arrow under the name to the previous one, the number and the "this month" link back
/// to this month; the rest of the page opens the month in its year book.
struct CalendarBookWidgetView: View {
    let scene: WidgetCalendarScene
    let entry: BookWidgetEntry
    @Environment(\.colorScheme) private var scheme
    /// Tinted and clear Home Screens draw everything but the photos in one colour (the theme colours in the
    /// accent, the rest in white) and drop the paper: hairlines go faint and today's date is cut out of its dot.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var month: WidgetMonth { scene.page.month }
    private var current: WidgetMonth { WidgetMonth(date: entry.today) }
    private var dark: Bool { scheme == .dark }
    private var accented: Bool { renderingMode == .accented }

    var body: some View {
        GeometryReader { proxy in
            let layout = CalendarPageLayout(size: proxy.size, month: month, isCurrent: month == current,
                                            photoDays: scene.photos.count, withCover: scene.cover != nil,
                                            note: scene.page.note)
            ZStack(alignment: .topLeading) {
                page(layout)
                controls(layout)
            }
        }
        .widgetURL(WidgetDeepLink.url(for: .month(month)))
        .containerBackground(for: .widget) { WidgetPaper() }
    }

    // MARK: Page

    private func page(_ layout: CalendarPageLayout) -> some View {
        let cells = photoCells(layout)
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in drawInk(context, layout) }
            ForEach(cells, id: \.day) { cell in
                WidgetPhotoFill(artwork: cell.photo.artwork)
                    .frame(width: cell.rect.width, height: cell.rect.height)
                    .clipShape(RoundedRectangle(cornerRadius: layout.geometry.cellRadius, style: .continuous))
                    .position(x: cell.rect.midX, y: cell.rect.midY)
            }
            if let cover = layout.cover, let art = scene.cover {
                WidgetPhotoFill(artwork: art)
                    .frame(width: cover.width, height: cover.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .position(x: cover.midX, y: cover.midY)
            }
            Canvas { context, _ in drawTheme(context, layout, cells: cells) }
                .widgetAccentable()
            Canvas { context, _ in drawOnPhotos(context, layout, cells: cells) }
            dayLinks(layout, cells: cells)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    private struct PhotoCell {
        let day: Int
        let rect: CGRect
        let weekend: Bool
        let photo: WidgetCalendarScene.DayPhoto
    }

    private func photoCells(_ layout: CalendarPageLayout) -> [PhotoCell] {
        scene.grid.cells.compactMap { cell in
            guard let day = cell.day, let photo = scene.photos[day] else { return nil }
            return PhotoCell(day: day, rect: layout.cell(row: cell.id / 7, column: cell.id % 7), weekend: cell.isWeekend, photo: photo)
        }
    }

    private func isToday(_ day: Int) -> Bool {
        entry.today.year == month.year && entry.today.month == month.month && entry.today.day == day
    }

    private var ink: Color { WidgetPalette.ink(dark) }
    private var inkSoft: Color { WidgetPalette.inkSoft(dark) }

    /// Everything in ink on the paper: the weekday heads, the hairlines between the weeks, the plain dates,
    /// the month's name and year, the rule, the arrow, the line about the photos and the note.
    private func drawInk(_ context: GraphicsContext, _ layout: CalendarPageLayout) {
        let g = layout.geometry
        for head in layout.heads { context.draw(head.text, font: head.font, color: inkSoft, baseline: head.origin) }
        // Hairlines between the weeks.
        let hairline = WidgetPalette.hairline(dark).opacity(accented ? 0.18 : 1)
        for row in 1..<max(layout.rows, 1) {
            let y = layout.cell(row: row, column: 0).minY - g.rowGap / 2
            context.fill(Path(CGRect(x: g.gridLeft, y: y - 0.17, width: g.gridRight - g.gridLeft, height: 0.52)), with: .color(hairline))
        }
        let plain = WidgetFace.lining(layout.dateSize, weight: 700)
        for cell in scene.grid.cells {
            guard let day = cell.day, scene.photos[day] == nil, !cell.isWeekend, !isToday(day) else { continue }
            let label = String(day)
            let place = layout.date(label, in: layout.cell(row: cell.id / 7, column: cell.id % 7), font: plain)
            context.draw(label, font: plain, color: ink, baseline: place.origin)
        }

        context.draw(layout.name.text, font: layout.name.font, color: ink, baseline: layout.name.origin)
        context.draw(layout.year.text, font: layout.year.font, color: ink, baseline: layout.year.origin)
        context.fill(Path(layout.rule), with: .color(ink.opacity(0.45)))
        if scene.previous != nil {
            let c = layout.chevron, a: CGFloat = 4.6
            var arrow = Path()
            arrow.move(to: CGPoint(x: c.x + a * 0.5, y: c.y - a))
            arrow.addLine(to: CGPoint(x: c.x - a * 0.5, y: c.y))
            arrow.addLine(to: CGPoint(x: c.x + a * 0.5, y: c.y + a))
            context.stroke(arrow, with: .color(inkSoft), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        for line in layout.info + layout.note { context.draw(line.text, font: line.font, color: inkSoft, baseline: line.origin) }
    }

    /// Everything in the month's colour: the number, the weekend dates, today's dot, the link, and the ring
    /// around today's photo.
    private func drawTheme(_ context: GraphicsContext, _ layout: CalendarPageLayout, cells: [PhotoCell]) {
        let theme = WidgetPalette.month(month.month, dark: dark)
        let type = WidgetPalette.monthType(month.month, dark: dark)
        context.draw(layout.numeral.text, font: layout.numeral.font, color: theme, baseline: layout.numeral.origin)
        if let back = layout.back {
            context.draw(back.text, font: back.font, color: type, baseline: back.origin)
        }
        let plain = WidgetFace.lining(layout.dateSize, weight: 700)
        for cell in scene.grid.cells {
            guard let day = cell.day, scene.photos[day] == nil, cell.isWeekend || isToday(day) else { continue }
            let label = String(day)
            let place = layout.date(label, in: layout.cell(row: cell.id / 7, column: cell.id % 7), font: plain)
            if isToday(day) {
                let radius = max(place.ink.width, place.ink.height) / 2 + 3.6
                let dot = Path(ellipseIn: CGRect(x: place.ink.midX - radius, y: place.ink.midY - radius,
                                                 width: radius * 2, height: radius * 2))
                var layer = context
                layer.fill(dot, with: .color(type))
                // On a tinted Home Screen the date is cut out of the dot (white on white would vanish).
                if accented { layer.blendMode = .destinationOut }
                layer.draw(label, font: plain, color: .white, baseline: place.origin)
            } else {
                context.draw(label, font: plain, color: type, baseline: place.origin)
            }
        }
        for cell in cells where isToday(cell.day) {
            let r = layout.geometry.cellRadius + 1
            let ring = cell.rect.insetBy(dx: -0.5, dy: -0.5)
            context.stroke(Path(roundedRect: ring, cornerRadius: r, style: .continuous), with: .color(theme), lineWidth: 2.2)
        }
    }

    /// The dates on the photos: white over a soft shade in the photo's top-left corner.
    private func drawOnPhotos(_ context: GraphicsContext, _ layout: CalendarPageLayout, cells: [PhotoCell]) {
        let font = WidgetFace.lining(layout.dateSize, weight: 900)
        for cell in cells {
            let r = cell.rect
            if !accented {
                let radius = min(layout.dateSize * 2.1, min(r.width, r.height) * 0.95)
                var shade = context
                shade.clip(to: Path(roundedRect: r, cornerRadius: layout.geometry.cellRadius, style: .continuous))
                shade.fill(Path(ellipseIn: CGRect(x: r.minX - radius, y: r.minY - radius, width: radius * 2, height: radius * 2)),
                           with: .radialGradient(Gradient(stops: [
                               .init(color: .black.opacity(0x70 / 255.0), location: 0),
                               .init(color: .black.opacity(0x30 / 255.0), location: 0.55),
                               .init(color: .black.opacity(0), location: 1)
                           ]), center: r.origin, startRadius: 0, endRadius: radius))
            }
            let label = String(cell.day)
            let place = layout.date(label, in: r, font: font)
            context.draw(label, font: font, color: .white, baseline: place.origin,
                         shadow: accented ? nil : (.black.opacity(0.42), 2.2, 1))
        }
    }

    /// On pages with large days (iPad), a photo opens that day.
    @ViewBuilder private func dayLinks(_ layout: CalendarPageLayout, cells: [PhotoCell]) -> some View {
        if layout.cellSize.width >= 40 && layout.cellSize.height >= 40 {
            ForEach(cells.filter { $0.photo.assetID != nil }, id: \.day) { cell in
                let date = MemoryCalendarDate(year: month.year, month: month.month, day: cell.day)
                Link(destination: WidgetDeepLink.url(for: .day(date: date, assetID: cell.photo.assetID ?? ""))) {
                    Color.clear.contentShape(Rectangle())
                }
                .frame(width: cell.rect.width, height: cell.rect.height)
                .position(x: cell.rect.midX, y: cell.rect.midY)
                .accessibilityLabel(Text(verbatim: CalendarText.memoryDate(year: date.year, month: date.month, day: cell.day)))
            }
        }
    }

    // MARK: Controls

    /// The tap areas that turn the page (they stay put while the leaf turns) and the turned-up corner.
    @ViewBuilder private func controls(_ layout: CalendarPageLayout) -> some View {
        if let previous = scene.previous {
            tapArea(layout.prev, intent: WidgetPageIntent(.calendar, anchor: previous.id, backward: true), title: "上个月")
        }
        if month != current {
            let home = WidgetPageIntent(.calendar, anchor: current.id, backward: current < month)
            tapArea(layout.todayTap, intent: home, title: "回到本月")
            if let tap = layout.backTap { tapArea(tap, intent: home, title: "回到本月") }
        }
        if let next = scene.next {
            WidgetTurnButton(intent: WidgetPageIntent(.calendar, anchor: next.id), title: "下个月", enabled: entry.canTurn) {
                WidgetCornerCurl(size: layout.curl, radius: cornerRadius)
                    .frame(width: layout.nextTap.width, height: layout.nextTap.height, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .position(x: layout.nextTap.midX, y: layout.nextTap.midY)
        }
    }

    private func tapArea(_ rect: CGRect, intent: WidgetPageIntent, title: LocalizedStringKey) -> some View {
        WidgetTurnButton(intent: intent, title: title, enabled: entry.canTurn) {
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
        }
        .position(x: rect.midX, y: rect.midY)
    }

    /// The Home Screen's widget corner: the turned-up flap mirrors it.
    private var cornerRadius: CGFloat { 23 }
}
