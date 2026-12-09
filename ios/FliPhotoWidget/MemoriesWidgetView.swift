import FPCore
import FPStage
import SwiftUI
import WidgetKit

/// A memory filling the whole widget: the photo edge to edge, the year set large in white in the top-leading
/// corner over a soft shade. With more than one memory the next two or three show as the rounded edges of a
/// stack of prints along the trailing side; tapping the stack turns to the next one (across years).
/// The album book ("相册书") adds the year book's cloth spine along the leading edge.
struct MemoryWidgetView: View {
    let scene: WidgetMemoryScene
    let entry: BookWidgetEntry
    let kind: WidgetBookKind
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let m = Metrics(size: size, family: family)
            let behind = family == .systemSmall ? [] : Array(scene.photos.dropFirst().prefix(3))
            let stackWidth = behind.isEmpty ? 0 : m.stackWidth(count: behind.count)
            let heroWidth = size.width - stackWidth
            ZStack(alignment: .topLeading) {
                if !behind.isEmpty {
                    stack(behind, heroWidth: heroWidth, m: m)
                }
                if let hero = scene.photos.first {
                    WidgetTurningLeaf(identity: hero.id, backward: entry.backward) {
                        heroCard(hero, width: heroWidth, stacked: !behind.isEmpty, m: m)
                    }
                    .frame(width: heroWidth, height: size.height)
                }
            }
        }
        .widgetURL(family == .systemSmall ? scene.photos.first.map(dayURL) : nil)
        .containerBackground(for: .widget) { WidgetPalette.night }
    }

    private func dayURL(_ photo: WidgetMemoryPhoto) -> URL {
        let date = MemoryCalendarDate(year: photo.item.year, month: photo.item.month, day: photo.item.day)
        return WidgetDeepLink.url(for: .day(date: date, assetID: photo.item.assetID))
    }

    // MARK: Hero

    @ViewBuilder
    private func heroCard(_ hero: WidgetMemoryPhoto, width: CGFloat, stacked: Bool, m: Metrics) -> some View {
        let radius = stacked ? m.cardRadius : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                           bottomTrailingRadius: radius, topTrailingRadius: radius, style: .continuous)
        let spine = kind == .album ? m.spineWidth : 0
        let face = ZStack(alignment: .topLeading) {
            WidgetPhotoFill(artwork: hero.artwork)
            WidgetPhotoScrim()
            WidgetYearHeading(year: hero.item.year,
                              caption: hero.caption(for: scene.kind, short: family == .systemSmall),
                              size: m.yearSize)
                .padding(.leading, m.inset + spine)
                .padding(.top, m.inset * 0.85)
            if kind == .album {
                ClothSpine(color: hero.spine)
                    .frame(width: spine)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: width, height: m.size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(stacked ? 0.45 : 0), radius: 6, x: 2)

        if family == .systemSmall {
            face
        } else {
            Link(destination: dayURL(hero)) { face }
                .accessibilityLabel(hero.openLabel)
        }
    }

    // MARK: Stack

    /// Prints behind the hero, each reaching a little further right and sitting a little lower and higher.
    private func stack(_ photos: [WidgetMemoryPhoto], heroWidth: CGFloat, m: Metrics) -> some View {
        let step = (m.size.width - heroWidth) / CGFloat(photos.count)
        let cards = ZStack(alignment: .topLeading) {
            ForEach(Array(photos.enumerated()).reversed(), id: \.element.id) { index, photo in
                let depth = CGFloat(index + 1)
                let hidden = m.cardRadius + 6
                let width = step * depth + hidden
                let inset = depth * m.stackInset
                WidgetPhotoFill(artwork: photo.artwork)
                    .frame(width: width, height: m.size.height - inset * 2)
                    .clipShape(RoundedRectangle(cornerRadius: m.cardRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: m.cardRadius, style: .continuous)
                            .strokeBorder(StageColor(rgb: 0xFBF7EE).color, lineWidth: m.printBorder)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 3, x: 1.5)
                    .offset(x: heroWidth - hidden, y: inset)
            }
        }
        .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)

        let channel: WidgetPageChannel = kind == .album ? .album : .memories
        return WidgetTurnButton(intent: WidgetPageIntent(channel, anchor: scene.nextID ?? "", scope: entry.today.isoString),
                                title: "下一段回忆", enabled: entry.canTurn && scene.nextID != nil) {
            cards.contentShape(Rectangle())
        }
    }

    // MARK: Metrics

    private struct Metrics {
        let size: CGSize
        let family: WidgetFamily

        var yearSize: CGFloat {
            switch family {
            case .systemSmall: min(40, size.width * 0.24)
            case .systemLarge: 64
            case .systemExtraLarge: 76
            default: min(56, size.height * 0.34)
            }
        }
        var inset: CGFloat { family == .systemSmall ? 14 : family == .systemMedium ? 16 : 20 }
        var cardRadius: CGFloat { family == .systemMedium ? 14 : 18 }
        var stackInset: CGFloat { family == .systemMedium ? 4 : 6 }
        var printBorder: CGFloat { family == .systemMedium ? 2 : 2.5 }
        var spineWidth: CGFloat { family == .systemMedium ? 15 : 19 }

        func stackWidth(count: Int) -> CGFloat {
            (family == .systemMedium ? 11 : 13) * CGFloat(count) + 2
        }
    }
}

/// A strip of book cloth: a deep gem colour with a lit ridge, woven grain and a hinge groove on its trailing side.
struct ClothSpine: View {
    let color: BookSpineColor

    var body: some View {
        let base = Stage.spine(color).mixed(with: Stage.spineDeep(color), 0.45)
        let deep = Stage.spineDeep(color).mixed(with: .black, 0.28)
        let lit = Stage.spine(color).mixed(with: .white, 0.12)
        LinearGradient(stops: [
            .init(color: deep.color, location: 0),
            .init(color: lit.color, location: 0.24),
            .init(color: base.color, location: 0.52),
            .init(color: deep.color, location: 0.9),
            .init(color: deep.mixed(with: .black, 0.3).color, location: 1)
        ], startPoint: .leading, endPoint: .trailing)
        .stageGrain(.cloth, alpha: 0.7)
        .overlay(alignment: .trailing) {
            LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 5)
                .offset(x: 5)
        }
        .accessibilityHidden(true)
    }
}

extension WidgetMemoryPhoto {
    var dateLabel: String { CalendarText.memoryDate(year: item.year, month: item.month, day: item.day) }
    var openLabel: Text { Text("打开照片 \(dateLabel)") }

    func caption(for kind: MemorySelectionKind, short: Bool) -> Text {
        switch kind {
        case .onThisDay: short ? Text("\(item.yearsAgo) 年前") : Text("\(item.yearsAgo) 年前的今天")
        case .weekFallback: Text("往年这周")
        case .monthFallback: Text("往年本月")
        case .currentMonth: Text("本月精选")
        case .recent, .empty: Text("最近的照片")
        }
    }
}
