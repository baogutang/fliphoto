import FPCore
import FPStage
import SwiftUI
import WidgetKit

/// The month as one full page of warm paper: a big month numeral and the season's painting on the left,
/// a tight grid of days on the right where every day with photos is the photo itself. The turned-up
/// corner goes to the next month; the chevron under the month name goes back, the numeral returns to today.
struct CalendarBookWidgetView: View {
    let scene: WidgetCalendarScene
    let entry: BookWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    /// Tinted and clear Home Screens draw every non-photo layer in one colour: paper shapes go faint there so
    /// the day numbers and the chevron stay readable on them.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var month: WidgetMonth { scene.page.month }
    private var current: WidgetMonth { WidgetMonth(date: entry.today) }
    private var dark: Bool { scheme == .dark }
    private var accented: Bool { renderingMode == .accented }

    var body: some View {
        GeometryReader { proxy in
            let metrics = Metrics(size: proxy.size, family: family)
            ZStack(alignment: .topLeading) {
                WidgetTurningLeaf(identity: scene.page.id, backward: entry.backward) {
                    page(metrics)
                }
                nextCorner(metrics)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topTrailing)
            }
        }
        .widgetURL(WidgetDeepLink.url(for: .month(month)))
        .containerBackground(for: .widget) { WidgetPaper() }
    }

    private func page(_ m: Metrics) -> some View {
        ZStack(alignment: .topLeading) {
            WidgetSeasonArt(month: month.month, side: m.artSide)
                .offset(x: -m.artSide * 0.10, y: m.size.height - m.artSide * 0.88)
            titleColumn(m)
                .frame(width: m.columnWidth, alignment: .topLeading)
            if m.navAtFoot {
                // Medium has no room under the month name: the chevron sits at the foot of the column.
                navigation(m)
                    .frame(width: m.columnWidth, height: m.size.height - m.pad, alignment: .bottomTrailing)
            }
            grid(m)
                .frame(width: m.gridWidth, height: m.gridHeight, alignment: .topLeading)
                .offset(x: m.gridX, y: m.pad)
        }
        .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)
    }

    // MARK: Title column

    private func titleColumn(_ m: Metrics) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetTurnButton(intent: WidgetPageIntent(.calendar, anchor: current.id, backward: current < month),
                             title: "回到本月", enabled: entry.canTurn && month != current) {
                // The tall page has room to stack the digits, magazine style, and set them twice as large.
                let lines = m.stacksNumeral ? String(month.month).map(String.init) : [String(month.month)]
                VStack(alignment: .leading, spacing: -m.numeralSize * 0.52) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, digits in
                        Text(verbatim: digits)
                            .widgetType(StageType.numeral(size: m.numeralSize))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.vertical, -m.numeralSize * 0.10)
                    }
                }
                .padding(.top, m.stacksNumeral ? -m.numeralSize * 0.22 : 0)
                .padding(.bottom, m.stacksNumeral ? -m.numeralSize * 0.18 : 0)
                .foregroundStyle(WidgetPalette.month(month.month, dark: dark))
                .widgetAccentable()
            }
            HStack(alignment: .firstTextBaseline, spacing: m.labelSize * 0.3) {
                Text(verbatim: Stage.monthName(month.month))
                    .widgetType(StageType.title(size: m.labelSize))
                Text(verbatim: String(month.year))
                    .widgetType(StageType.numeral(size: m.labelSize * 1.04))
            }
            .foregroundStyle(WidgetPalette.ink(dark))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.top, m.labelSize * 0.35)
            .widgetAccentable()
            Rectangle()
                .fill(WidgetPalette.ink(dark).opacity(0.22))
                .frame(height: 0.75)
                .padding(.top, m.labelSize * 0.35)
            if !m.navAtFoot {
                navigation(m)
                    .padding(.top, m.labelSize * 0.45)
            }
            if m.showsNote, !m.countInline, !scene.photos.isEmpty {
                Text("\(scene.photos.count) 天有照片")
                    .widgetType(StageType.body(size: m.labelSize * 0.8))
                    .foregroundStyle(WidgetPalette.inkSoft(dark))
                    .lineLimit(1)
                    .padding(.top, m.labelSize * 0.7)
            }
            if m.showsNote, let note = scene.page.note, !note.isEmpty {
                Text(verbatim: note)
                    .widgetType(StageType.body(size: m.labelSize * 0.86))
                    .foregroundStyle(WidgetPalette.inkSoft(dark))
                    .lineLimit(m.noteLines)
                    .minimumScaleFactor(0.85)
                    .padding(.top, m.labelSize * 0.6)
            }
        }
        .padding(.leading, m.pad + 2)
        .padding(.top, m.pad)
        .padding(.trailing, 2)
    }

    @ViewBuilder private func navigation(_ m: Metrics) -> some View {
        HStack(spacing: 6) {
            if let previous = scene.previous {
                WidgetTurnButton(intent: WidgetPageIntent(.calendar, anchor: previous.id, backward: true),
                                 title: "上个月", enabled: entry.canTurn) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: m.labelSize * 0.72, weight: .bold))
                        .foregroundStyle(WidgetPalette.inkSoft(dark))
                        .frame(width: m.navSize, height: m.navSize)
                        .background {
                            Circle().fill(WidgetPalette.paper(dark).opacity(accented ? 0.16 : 1))
                                .overlay(Circle().strokeBorder(WidgetPalette.ink(dark).opacity(0.14), lineWidth: 0.75))
                                .shadow(color: .black.opacity(accented ? 0 : 0.18), radius: 2, y: 1)
                        }
                        .widgetAccentable()
                }
            }
            if month != current {
                WidgetTurnButton(intent: WidgetPageIntent(.calendar, anchor: current.id, backward: current < month),
                                 title: "回到本月", enabled: entry.canTurn) {
                    Text("本月")
                        .widgetType(StageType.title(size: m.labelSize * 0.74))
                        .foregroundStyle(WidgetPalette.month(current.month, dark: dark))
                        .padding(.horizontal, m.navSize * 0.36)
                        .frame(height: m.navSize)
                        .background(Capsule().fill(WidgetPalette.month(current.month, dark: dark).opacity(0.13)))
                        .widgetAccentable()
                }
            }
            if m.countInline, !scene.photos.isEmpty {
                Text("\(scene.photos.count) 天有照片")
                    .widgetType(StageType.body(size: m.labelSize * 0.8))
                    .foregroundStyle(WidgetPalette.inkSoft(dark))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    // MARK: Grid

    private func grid(_ m: Metrics) -> some View {
        let rows = scene.grid.rows
        let cellWidth = (m.gridWidth - m.gap * 6) / 7
        let cellHeight = max(8, (m.gridHeight - m.header - m.gap * CGFloat(rows)) / CGFloat(rows))
        let links = cellWidth >= 40 && cellHeight >= 40
        return VStack(alignment: .leading, spacing: m.gap) {
            HStack(spacing: m.gap) {
                ForEach(Array(Stage.weekdayNames.enumerated()), id: \.offset) { column, name in
                    Text(verbatim: name)
                        .widgetType(StageType.title(size: m.headerSize))
                        .foregroundStyle(column >= 5 ? WidgetPalette.weekend(dark) : WidgetPalette.ink(dark))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: cellWidth, height: m.header)
                        .widgetAccentable()
                }
            }
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: m.gap) {
                    ForEach(0..<7, id: \.self) { column in
                        cell(scene.grid.cells[row * 7 + column], width: cellWidth, height: cellHeight, links: links, m: m)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ cell: WidgetMonthGrid.Cell, width: CGFloat, height: CGFloat, links: Bool, m: Metrics) -> some View {
        let shape = RoundedRectangle(cornerRadius: m.cellRadius, style: .continuous)
        if let day = cell.day {
            let date = MemoryCalendarDate(year: month.year, month: month.month, day: day)
            let photo = scene.photos[day]
            let face = dayFace(day: day, date: date, photo: photo, weekend: cell.isWeekend,
                               width: width, height: height, shape: shape, m: m)
            if links, let asset = photo?.assetID {
                Link(destination: WidgetDeepLink.url(for: .day(date: date, assetID: asset))) { face }
                    .accessibilityLabel(Text(verbatim: CalendarText.memoryDate(year: date.year, month: date.month, day: day)))
            } else {
                face
            }
        } else {
            shape.fill(WidgetPalette.cell(dark).opacity(accented ? 0.05 : 0.35))
                .frame(width: width, height: height)
        }
    }

    private func dayFace(day: Int, date: MemoryCalendarDate, photo: WidgetCalendarScene.DayPhoto?, weekend: Bool,
                         width: CGFloat, height: CGFloat, shape: RoundedRectangle, m: Metrics) -> some View {
        let future = date > entry.today
        let ink = weekend ? WidgetPalette.weekend(dark) : WidgetPalette.ink(dark)
        return ZStack(alignment: .topLeading) {
            if let photo {
                WidgetPhotoFill(artwork: photo.artwork)
                LinearGradient(colors: [.black.opacity(0.34), .clear], startPoint: .topLeading, endPoint: .center)
            } else {
                shape.fill(WidgetPalette.cell(dark).opacity(accented ? 0.12 : future ? 0.62 : 1))
                shape.strokeBorder(WidgetPalette.ink(dark).opacity(dark ? 0.10 : 0.07), lineWidth: 0.5)
            }
            Text(verbatim: String(day))
                .widgetType(StageType.numeral(size: m.daySize(width: width, height: height)))
                .foregroundStyle(photo != nil ? Color.white : ink.opacity(future ? 0.62 : 1))
                .shadow(color: .black.opacity(photo != nil ? 0.45 : 0), radius: 1.5, y: 0.5)
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, m.dayInset)
                .padding(.top, m.dayInset * 0.6)
                .widgetAccentable(photo == nil)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            if date == entry.today {
                shape.strokeBorder(WidgetPalette.month(month.month, dark: dark), lineWidth: m.todayStroke)
                    .widgetAccentable()
            }
        }
    }

    // MARK: Corner

    @ViewBuilder private func nextCorner(_ m: Metrics) -> some View {
        if let next = scene.next {
            WidgetTurnButton(intent: WidgetPageIntent(.calendar, anchor: next.id), title: "下个月", enabled: entry.canTurn) {
                WidgetCornerCurl(size: m.curl, radius: m.cornerRadius,
                                 hint: WidgetPalette.month(next.month, dark: dark))
                    .frame(width: m.curl + 14, height: m.curl + 10, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
        }
    }

    // MARK: Metrics

    private struct Metrics {
        let size: CGSize
        let family: WidgetFamily

        private var tall: Bool { family == .systemLarge }
        private var wide: Bool { family == .systemExtraLarge }

        var pad: CGFloat { wide ? 16 : tall ? 13 : 10 }
        var columnWidth: CGFloat { size.width * (wide ? 0.21 : tall ? 0.25 : 0.25) }
        var curl: CGFloat { wide ? 40 : tall ? 34 : 30 }
        var cornerRadius: CGFloat { wide ? 24 : 26 }
        var gridX: CGFloat { columnWidth + (wide ? 10 : 6) }
        var gridWidth: CGFloat { size.width - gridX - curl * 0.62 }
        var gridHeight: CGFloat { size.height - pad * 2 }
        var header: CGFloat { wide ? 22 : tall ? 20 : 14 }
        var headerSize: CGFloat { wide ? 15 : tall ? 13 : 10 }
        var gap: CGFloat { wide ? 4 : tall ? 3 : 2 }
        var cellRadius: CGFloat { wide ? 6 : tall ? 5 : 3.5 }
        var todayStroke: CGFloat { wide ? 3 : tall ? 2.5 : 2 }
        var dayInset: CGFloat { wide ? 6 : tall ? 4.5 : 3 }
        var stacksNumeral: Bool { tall }
        var numeralSize: CGFloat {
            tall ? min(columnWidth * 1.45, size.height * 0.33) : min(columnWidth * 0.95, size.height * (wide ? 0.36 : 0.44))
        }
        var labelSize: CGFloat { wide ? 17 : tall ? 15 : 12 }
        var navSize: CGFloat { wide ? 28 : tall ? 24 : 19 }
        /// The painting keeps clear of the month name: its leaves start about a quarter of the way down.
        var artSide: CGFloat { min(columnWidth * (tall ? 1.32 : 1.16), size.height * (tall ? 0.40 : wide ? 0.44 : 0.50)) }
        var showsNote: Bool { family != .systemMedium }
        var navAtFoot: Bool { family == .systemMedium }
        /// The wide page is short for its column: the photo count rides on the chevron's row, above the painting.
        var countInline: Bool { wide }
        var noteLines: Int { tall ? 4 : 2 }

        func daySize(width: CGFloat, height: CGFloat) -> CGFloat {
            min(wide ? 19 : tall ? 15 : 11, height * 0.5, width * 0.42)
        }
    }
}
