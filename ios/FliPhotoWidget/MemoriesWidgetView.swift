import CoreGraphics
import FPCore
import FPMedia
import FPStage
import SwiftUI
import WidgetKit

struct MemoriesWidgetView: View {
    let entry: MemoriesWidgetEntry
    @Environment(\.widgetFamily) private var family

    private let seam: CGFloat = 3

    init(entry: MemoriesWidgetEntry) {
        _ = StageType.registerFonts()
        self.entry = entry
    }

    var body: some View {
        Group {
            if entry.access == .noAccess || entry.photos.isEmpty {
                EmptyMemoryCard(
                    displayDate: entry.displayDate,
                    needsPermission: entry.access == .noAccess,
                    family: family
                )
            } else {
                photoLayout
            }
        }
        .widgetURL(entry.photos.first?.item.deepLinkURL ?? WidgetDeepLink.url(for: .home))
        .containerBackground(for: .widget) {
            if entry.access == .noAccess || entry.photos.isEmpty {
                WidgetPaperBackdrop()
            } else {
                Stage.night.bg.color
            }
        }
    }

    @ViewBuilder
    private var photoLayout: some View {
        let items = entry.photos
        switch family {
        case .systemSmall:
            if let first = items.first {
                MemoryPhotoCard(
                    photo: first,
                    kind: entry.kind,
                    sizeTier: .small,
                    maxDecodePixels: 520,
                    wrapsInLink: false
                )
            }

        case .systemMedium:
            if items.count >= 2 {
                HStack(spacing: seam) {
                    MemoryPhotoCard(
                        photo: items[0],
                        kind: entry.kind,
                        sizeTier: .compact,
                        maxDecodePixels: 460,
                        wrapsInLink: true
                    )
                    MemoryPhotoCard(
                        photo: items[1],
                        kind: entry.kind,
                        sizeTier: .compact,
                        maxDecodePixels: 460,
                        wrapsInLink: true
                    )
                }
            } else if let first = items.first {
                MemoryPhotoCard(
                    photo: first,
                    kind: entry.kind,
                    sizeTier: .hero,
                    maxDecodePixels: 680,
                    wrapsInLink: true
                )
            }

        case .systemLarge:
            if items.count >= 3 {
                GeometryReader { proxy in
                    let topHeight = max(1, (proxy.size.height - seam) * 0.58)
                    let bottomHeight = max(1, proxy.size.height - seam - topHeight)
                    VStack(spacing: seam) {
                        MemoryPhotoCard(
                            photo: items[0],
                            kind: entry.kind,
                            sizeTier: .hero,
                            maxDecodePixels: 720,
                            wrapsInLink: true
                        )
                        .frame(height: topHeight)

                        HStack(spacing: seam) {
                            MemoryPhotoCard(
                                photo: items[1],
                                kind: entry.kind,
                                sizeTier: .compact,
                                maxDecodePixels: 440,
                                wrapsInLink: true
                            )
                            MemoryPhotoCard(
                                photo: items[2],
                                kind: entry.kind,
                                sizeTier: .compact,
                                maxDecodePixels: 440,
                                wrapsInLink: true
                            )
                        }
                        .frame(height: bottomHeight)
                    }
                }
            } else if items.count == 2 {
                VStack(spacing: seam) {
                    MemoryPhotoCard(
                        photo: items[0],
                        kind: entry.kind,
                        sizeTier: .hero,
                        maxDecodePixels: 680,
                        wrapsInLink: true
                    )
                    MemoryPhotoCard(
                        photo: items[1],
                        kind: entry.kind,
                        sizeTier: .hero,
                        maxDecodePixels: 680,
                        wrapsInLink: true
                    )
                }
            } else if let first = items.first {
                MemoryPhotoCard(
                    photo: first,
                    kind: entry.kind,
                    sizeTier: .largeHero,
                    maxDecodePixels: 820,
                    wrapsInLink: true
                )
            }

        case .systemExtraLarge:
            if items.count >= 4 {
                GeometryReader { proxy in
                    let leftWidth = max(1, (proxy.size.width - seam) * 0.46)
                    let rightWidth = max(1, proxy.size.width - seam - leftWidth)
                    let rightTopHeight = max(1, (proxy.size.height - seam) * 0.52)
                    let rightBottomHeight = max(1, proxy.size.height - seam - rightTopHeight)
                    HStack(spacing: seam) {
                        MemoryPhotoCard(
                            photo: items[0],
                            kind: entry.kind,
                            sizeTier: .largeHero,
                            maxDecodePixels: 720,
                            wrapsInLink: true
                        )
                        .frame(width: leftWidth)

                        VStack(spacing: seam) {
                            MemoryPhotoCard(
                                photo: items[1],
                                kind: entry.kind,
                                sizeTier: .hero,
                                maxDecodePixels: 560,
                                wrapsInLink: true
                            )
                            .frame(height: rightTopHeight)

                            HStack(spacing: seam) {
                                MemoryPhotoCard(
                                    photo: items[2],
                                    kind: entry.kind,
                                    sizeTier: .compact,
                                    maxDecodePixels: 380,
                                    wrapsInLink: true
                                )
                                MemoryPhotoCard(
                                    photo: items[3],
                                    kind: entry.kind,
                                    sizeTier: .compact,
                                    maxDecodePixels: 380,
                                    wrapsInLink: true
                                )
                            }
                            .frame(height: rightBottomHeight)
                        }
                        .frame(width: rightWidth)
                    }
                }
            } else if items.count == 3 {
                GeometryReader { proxy in
                    let leftWidth = max(1, (proxy.size.width - seam) * 0.56)
                    let rightWidth = max(1, proxy.size.width - seam - leftWidth)
                    HStack(spacing: seam) {
                        MemoryPhotoCard(
                            photo: items[0],
                            kind: entry.kind,
                            sizeTier: .largeHero,
                            maxDecodePixels: 720,
                            wrapsInLink: true
                        )
                        .frame(width: leftWidth)

                        VStack(spacing: seam) {
                            MemoryPhotoCard(
                                photo: items[1],
                                kind: entry.kind,
                                sizeTier: .compact,
                                maxDecodePixels: 480,
                                wrapsInLink: true
                            )
                            MemoryPhotoCard(
                                photo: items[2],
                                kind: entry.kind,
                                sizeTier: .compact,
                                maxDecodePixels: 480,
                                wrapsInLink: true
                            )
                        }
                        .frame(width: rightWidth)
                    }
                }
            } else if items.count == 2 {
                HStack(spacing: seam) {
                    MemoryPhotoCard(
                        photo: items[0],
                        kind: entry.kind,
                        sizeTier: .largeHero,
                        maxDecodePixels: 720,
                        wrapsInLink: true
                    )
                    MemoryPhotoCard(
                        photo: items[1],
                        kind: entry.kind,
                        sizeTier: .largeHero,
                        maxDecodePixels: 720,
                        wrapsInLink: true
                    )
                }
            } else if let first = items.first {
                MemoryPhotoCard(
                    photo: first,
                    kind: entry.kind,
                    sizeTier: .largeHero,
                    maxDecodePixels: 860,
                    wrapsInLink: true
                )
            }

        default:
            if let first = items.first {
                MemoryPhotoCard(
                    photo: first,
                    kind: entry.kind,
                    sizeTier: .small,
                    maxDecodePixels: 520,
                    wrapsInLink: false
                )
            }
        }
    }
}

// MARK: - Photo Card

private struct MemoryPhotoCard: View {
    enum SizeTier {
        case compact
        case small
        case hero
        case largeHero

        var yearFontSize: CGFloat {
            switch self {
            case .compact: 22
            case .small: 26
            case .hero: 32
            case .largeHero: 38
            }
        }

        var captionFontSize: CGFloat {
            switch self {
            case .compact: 11
            case .small: 12
            case .hero: 13
            case .largeHero: 14
            }
        }

        var inset: CGFloat {
            switch self {
            case .compact: 11
            case .small: 13
            case .hero: 15
            case .largeHero: 18
            }
        }

        var showsHeaderTag: Bool {
            self == .hero || self == .largeHero
        }
    }

    let photo: WidgetRenderPhoto
    let kind: MemorySelectionKind
    let sizeTier: SizeTier
    let maxDecodePixels: Int
    let wrapsInLink: Bool

    var body: some View {
        if wrapsInLink {
            Link(destination: photo.item.deepLinkURL) {
                cardContent
            }
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        let decoded = resolvedImage
        let dateText = CalendarText.memoryDate(
            year: photo.item.year,
            month: photo.item.month,
            day: photo.item.day
        )
        let prefixText: String = switch kind {
        case .onThisDay:
            String(localized: "\(photo.item.yearsAgo) 年前")
        case .monthFallback, .empty:
            String(localized: "本月回忆")
        }
        let captionText = "\(prefixText) · \(dateText)"

        return GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                if let decoded {
                    Image(decorative: decoded, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    Stage.night.bg.color
                }

                // Bottom scrim for legibility over bright scenes (no gray card fill).
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.black.opacity(0.08), location: 0.36),
                        .init(color: Color.black.opacity(0.46), location: 0.72),
                        .init(color: Color.black.opacity(0.80), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: proxy.size.height * 0.62)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

                if sizeTier.showsHeaderTag {
                    LinearGradient(
                        colors: [Color.black.opacity(0.38), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(Stage.monthColor(photo.item.month).color)
                            .frame(width: 6, height: 6)
                        Text(kind == .monthFallback ? "本月回忆" : "那年今日")
                            .font(StageType.font(StageType.title(size: 11)))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    .shadow(color: Color.black.opacity(0.28), radius: 3, x: 0, y: 1)
                    .padding(.top, sizeTier.inset)
                    .padding(.leading, sizeTier.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: String(photo.item.year))
                        .font(StageType.font(StageType.numeral(size: sizeTier.yearFontSize)))
                        .tracking(-0.01 * sizeTier.yearFontSize)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    HStack(spacing: 5) {
                        if kind == .monthFallback && !sizeTier.showsHeaderTag {
                            Circle()
                                .fill(Stage.monthColor(photo.item.month).color)
                                .frame(width: 5, height: 5)
                        }
                        Text(verbatim: captionText)
                            .font(StageType.font(StageType.body(size: sizeTier.captionFontSize)))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                }
                .shadow(color: Color.black.opacity(0.30), radius: 4, x: 0, y: 1)
                .padding(sizeTier.inset)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(photo.item.year) \(captionText)"))
    }

    private var resolvedImage: CGImage? {
        if let image = photo.image { return image }
        if let url = photo.fileURL {
            return WidgetImageEncoder.downsampleImage(at: url, maxPixelSize: maxDecodePixels)
        }
        return nil
    }
}

// MARK: - Empty & No-Permission Card (Paper Stage)

private struct EmptyMemoryCard: View {
    let displayDate: MemoryCalendarDate
    let needsPermission: Bool
    let family: WidgetFamily

    var body: some View {
        let isCompact = family == .systemSmall
        let inset: CGFloat = isCompact ? 15 : 20
        let accent = Stage.monthColor(displayDate.month).color

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: StageFormat.monthDot(month: displayDate.month, day: displayDate.day))
                    .font(StageType.font(StageType.numeral(size: isCompact ? 30 : 38)))
                    .tracking(-0.01 * (isCompact ? 30 : 38))
                    .foregroundStyle(accent)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: needsPermission ? "photo.on.rectangle.angled" : "book.closed")
                    .font(.system(size: isCompact ? 15 : 18, weight: .semibold))
                    .foregroundStyle(Stage.paper.inkSoft.color)
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 8)

            Text("那年今日")
                .font(StageType.font(StageType.title(size: isCompact ? 16 : 19)))
                .foregroundStyle(Stage.paper.ink.color)
                .lineLimit(1)

            Text(needsPermission ? "打开 FliPhoto 允许访问照片" : "往年今天和本月还没有照片")
                .font(StageType.font(StageType.body(size: isCompact ? 12 : 14)))
                .foregroundStyle(Stage.paper.inkSoft.color)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .padding(inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Pure SwiftUI Paper stage backdrop (WidgetKit cannot host `UIViewRepresentable`).
private struct WidgetPaperBackdrop: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Stage.paper.bg.color))
            for blob in StageBlob.defaultBook {
                let frame = blob.frame(in: size)
                let gradient = Gradient(stops: blob.stops.map {
                    Gradient.Stop(color: $0.color.color, location: $0.location)
                })
                ctx.fill(
                    Path(ellipseIn: frame),
                    with: .radialGradient(
                        gradient,
                        center: CGPoint(x: frame.midX, y: frame.midY),
                        startRadius: 0,
                        endRadius: frame.width / 2
                    )
                )
            }
        }
    }
}

// MARK: - Previews

#Preview("Small · On This Day", as: .systemSmall) {
    MemoriesWidget()
} timeline: {
    WidgetPreviewSample.entry(family: .systemSmall, kind: .onThisDay)
    WidgetPreviewSample.entry(family: .systemSmall, kind: .monthFallback)
}

#Preview("Medium · Multi-Year", as: .systemMedium) {
    MemoriesWidget()
} timeline: {
    WidgetPreviewSample.entry(family: .systemMedium, kind: .onThisDay)
    WidgetPreviewSample.entry(family: .systemMedium, kind: .monthFallback)
}

#Preview("Large · Multi-Year", as: .systemLarge) {
    MemoriesWidget()
} timeline: {
    WidgetPreviewSample.entry(family: .systemLarge, kind: .onThisDay)
    WidgetPreviewSample.entry(family: .systemLarge, kind: .empty, access: .noAccess)
}
