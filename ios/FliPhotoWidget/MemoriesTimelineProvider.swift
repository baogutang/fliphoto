import CoreGraphics
import FPCore
import FPMedia
import FPStage
import Foundation
import WidgetKit

struct WidgetRenderPhoto: Identifiable, Sendable {
    var id: String { item.assetID }
    let item: WidgetMemoryItem
    /// Shared App Group JPEG file (downsampled lazily at render time to stay within ~30 MB RAM).
    let fileURL: URL?
    /// Pre-decoded small image (used by PhotoKit fallback, widget gallery preview, and `#Preview`).
    let image: CGImage?
}

struct MemoriesWidgetEntry: TimelineEntry, Sendable {
    let date: Date
    let displayDate: MemoryCalendarDate
    let access: WidgetLibraryAccessState
    let kind: MemorySelectionKind
    let photos: [WidgetRenderPhoto]
}

struct MemoriesTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> MemoriesWidgetEntry {
        WidgetPreviewSample.entry(
            family: context.family,
            kind: .onThisDay,
            now: Date()
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MemoriesWidgetEntry) -> Void) {
        let deliver = UncheckedSendable(completion)
        let family = context.family
        let isPreview = context.isPreview

        Task {
            let entry = await loadCurrentEntry(family: family, isPreview: isPreview)
            deliver.value(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MemoriesWidgetEntry>) -> Void) {
        let deliver = UncheckedSendable(completion)
        let family = context.family

        Task {
            let timeline = await buildTimeline(family: family)
            deliver.value(timeline)
        }
    }

    // MARK: Loading

    private func loadCurrentEntry(family: WidgetFamily, isPreview: Bool) async -> MemoriesWidgetEntry {
        let now = Date()
        let calendar = PhotoCalendar.current
        let today = MemoryCalendarDate(date: now, calendar: calendar)
        let maxCount = Self.maxPhotos(for: family)

        if let store = WidgetSnapshotStore.appGroupStore(),
           let manifest = store.loadManifest() {
            if manifest.access == .noAccess {
                return isPreview
                    ? WidgetPreviewSample.entry(family: family, kind: .onThisDay, now: now)
                    : MemoriesWidgetEntry(date: now, displayDate: today, access: .noAccess, kind: .empty, photos: [])
            }
            if let day = manifest.days.first(where: { $0.calendarDate == today }) {
                let entry = makeEntry(from: day, date: now, access: manifest.access, store: store, maxCount: maxCount)
                if !entry.photos.isEmpty || !isPreview {
                    return entry
                }
            }
        }

        let fallback = await WidgetPhotoKitFallback.loadToday(
            now: now,
            calendar: calendar,
            maxPhotos: maxCount,
            targetPixelSize: Self.fallbackPixelSize(for: family)
        )
        if isPreview && fallback.photos.isEmpty {
            return WidgetPreviewSample.entry(family: family, kind: .onThisDay, now: now)
        }
        return makeFallbackEntry(from: fallback, now: now, today: today)
    }

    private func buildTimeline(family: WidgetFamily) async -> Timeline<MemoriesWidgetEntry> {
        let now = Date()
        let calendar = PhotoCalendar.current
        let today = MemoryCalendarDate(date: now, calendar: calendar)
        let maxCount = Self.maxPhotos(for: family)
        let nextMidnight = today.addingDays(1, calendar: calendar)?.startOfDay(in: calendar)
            ?? now.addingTimeInterval(3600 * 6)

        // Main path: App Group 14-day precomputed snapshot, switching at midnight (`policy: .atEnd`).
        if let store = WidgetSnapshotStore.appGroupStore(),
           let manifest = store.loadManifest() {
            if manifest.access == .noAccess {
                let entry = MemoriesWidgetEntry(
                    date: now,
                    displayDate: today,
                    access: .noAccess,
                    kind: .empty,
                    photos: []
                )
                return Timeline(entries: [entry], policy: .after(nextMidnight))
            }

            let upcoming = manifest.days
                .compactMap { day -> (MemoryCalendarDate, WidgetMemoryDay)? in
                    guard let d = day.calendarDate, d >= today else { return nil }
                    return (d, day)
                }
                .sorted { $0.0 < $1.0 }

            if !upcoming.isEmpty {
                let entries: [MemoriesWidgetEntry] = upcoming.map { dayDate, day in
                    let entryDate = (dayDate == today) ? now : (dayDate.startOfDay(in: calendar) ?? now)
                    return makeEntry(
                        from: day,
                        date: entryDate,
                        access: manifest.access,
                        store: store,
                        maxCount: maxCount
                    )
                }
                return Timeline(entries: entries, policy: .atEnd)
            }
        }

        // Fallback path: App Group unavailable (e.g. third-party re-signing) or manifest missing/expired.
        let fallback = await WidgetPhotoKitFallback.loadToday(
            now: now,
            calendar: calendar,
            maxPhotos: maxCount,
            targetPixelSize: Self.fallbackPixelSize(for: family)
        )
        let entry = makeFallbackEntry(from: fallback, now: now, today: today)
        return Timeline(entries: [entry], policy: .after(nextMidnight))
    }

    private func makeEntry(
        from day: WidgetMemoryDay,
        date: Date,
        access: WidgetLibraryAccessState,
        store: WidgetSnapshotStore,
        maxCount: Int
    ) -> MemoriesWidgetEntry {
        let displayDate = day.calendarDate ?? MemoryCalendarDate(date: date)
        let photos: [WidgetRenderPhoto] = day.items
            .prefix(maxCount)
            .compactMap { item in
                guard !item.imageFileName.isEmpty, store.imageExists(item.imageFileName) else { return nil }
                return WidgetRenderPhoto(item: item, fileURL: store.imageURL(for: item.imageFileName), image: nil)
            }
        let effectiveKind: MemorySelectionKind = photos.isEmpty ? .empty : day.kind
        return MemoriesWidgetEntry(
            date: date,
            displayDate: displayDate,
            access: access,
            kind: effectiveKind,
            photos: photos
        )
    }

    private func makeFallbackEntry(
        from result: WidgetFallbackResult,
        now: Date,
        today: MemoryCalendarDate
    ) -> MemoriesWidgetEntry {
        let photos = result.photos.map {
            WidgetRenderPhoto(item: $0.item, fileURL: nil, image: $0.image)
        }
        let kind: MemorySelectionKind = photos.isEmpty ? .empty : result.kind
        return MemoriesWidgetEntry(
            date: now,
            displayDate: today,
            access: result.access,
            kind: kind,
            photos: photos
        )
    }

    static func maxPhotos(for family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 2
        case .systemLarge: 3
        case .systemExtraLarge: 4
        default: 1
        }
    }

    static func fallbackPixelSize(for family: WidgetFamily) -> CGFloat {
        switch family {
        case .systemSmall: 420
        case .systemMedium: 360
        case .systemLarge: 420
        case .systemExtraLarge: 380
        default: 400
        }
    }
}

// MARK: - Procedural Samples for Placeholder, Gallery Preview, and #Preview

enum WidgetPreviewSample {
    static func entry(
        family: WidgetFamily,
        kind: MemorySelectionKind,
        access: WidgetLibraryAccessState = .authorized,
        now: Date = Date()
    ) -> MemoriesWidgetEntry {
        let calendar = PhotoCalendar.current
        let today = MemoryCalendarDate(date: now, calendar: calendar)
        guard access != .noAccess, kind != .empty else {
            return MemoriesWidgetEntry(
                date: now,
                displayDate: today,
                access: access,
                kind: .empty,
                photos: []
            )
        }
        let count = MemoriesTimelineProvider.maxPhotos(for: family)
        let palettes: [(StageColor, StageColor, StageColor)] = [
            (StageColor(rgb: 0x2F5278), StageColor(rgb: 0xD98B5F), StageColor(rgb: 0xF5D28C)),
            (StageColor(rgb: 0x2D4B43), StageColor(rgb: 0x7BA68F), StageColor(rgb: 0xE5D4A1)),
            (StageColor(rgb: 0x4A3A63), StageColor(rgb: 0xC97682), StageColor(rgb: 0xF6C794)),
            (StageColor(rgb: 0x3A4E6C), StageColor(rgb: 0x8BA5B8), StageColor(rgb: 0xF0DFC2)),
        ]
        let dayOffset = kind == .monthFallback ? 3 : 0
        let photos: [WidgetRenderPhoto] = (0..<count).map { index in
            let yearsAgo = index + 1
            let year = today.year - yearsAgo
            let day = max(1, min(28, today.day - dayOffset * (index + 1)))
            let taken = MemoryCalendarDate(year: year, month: today.month, day: day)
            let item = WidgetMemoryItem(
                assetID: "preview/\(year)-\(today.month)-\(day)",
                takenDate: taken.isoString,
                year: taken.year,
                month: taken.month,
                day: taken.day,
                yearsAgo: yearsAgo,
                imageFileName: ""
            )
            let palette = palettes[index % palettes.count]
            let image = renderSampleBackdrop(
                top: palette.0,
                bottom: palette.1,
                sun: palette.2,
                seed: index
            )
            return WidgetRenderPhoto(item: item, fileURL: nil, image: image)
        }
        return MemoriesWidgetEntry(
            date: now,
            displayDate: today,
            access: access,
            kind: kind,
            photos: photos
        )
    }

    private static func renderSampleBackdrop(
        top: StageColor,
        bottom: StageColor,
        sun: StageColor,
        seed: Int
    ) -> CGImage? {
        let size = 360
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        let w = CGFloat(size)
        let h = CGFloat(size)
        if let gradient = CGGradient(
            colorsSpace: space,
            colors: [bottom.cgColor, top.cgColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: w * 0.25, y: h),
                options: []
            )
        }
        let sunX = w * (0.34 + 0.14 * CGFloat(seed % 3))
        let sunY = h * (0.58 + 0.08 * CGFloat(seed % 2))
        let sunR = w * 0.24
        if let glow = CGGradient(
            colorsSpace: space,
            colors: [sun.withAlpha(0.75).cgColor, sun.withAlpha(0).cgColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: sunX, y: sunY),
                startRadius: 0,
                endCenter: CGPoint(x: sunX, y: sunY),
                endRadius: sunR * 1.9,
                options: []
            )
        }
        // Soft foreground ridge for a photographic silhouette feel.
        ctx.setFillColor(top.mixed(with: .black, 0.45).withAlpha(0.45).cgColor)
        ctx.move(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: h * 0.28))
        ctx.addQuadCurve(
            to: CGPoint(x: w, y: h * 0.22),
            control: CGPoint(x: w * (0.45 + 0.1 * CGFloat(seed % 2)), y: h * 0.44)
        )
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.closePath()
        ctx.fillPath()
        return ctx.makeImage()
    }
}
