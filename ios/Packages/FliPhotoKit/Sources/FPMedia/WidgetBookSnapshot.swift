import FPCore
import Foundation

/// Settings captured on the app actor before the off-main snapshot build.
public struct WidgetBookSettings: Equatable, Sendable {
    public let customBooks: [CustomBookRecord]
    public let coverConfigs: [String: BookCoverConfig]
    public let dayCovers: [String: String]
    public let monthNotes: [String: String]

    public init(customBooks: [CustomBookRecord] = [], coverConfigs: [String: BookCoverConfig] = [:],
                dayCovers: [String: String] = [:], monthNotes: [String: String] = [:]) {
        self.customBooks = customBooks
        self.coverConfigs = coverConfigs
        self.dayCovers = dayCovers
        self.monthNotes = monthNotes
    }
}

enum WidgetImageVariant: String, Hashable, Sendable {
    case memory, calendar, monthCover, shelf

    var pixels: Int {
        switch self {
        case .memory: WidgetMemoryConfig.maxLongEdgePixels
        case .calendar: WidgetMemoryConfig.calendarThumbnailPixels
        case .monthCover: WidgetMemoryConfig.monthCoverPixels
        case .shelf: WidgetMemoryConfig.shelfThumbnailPixels
        }
    }

    var byteLimit: Int {
        switch self {
        case .memory: WidgetMemoryConfig.maxJPEGBytes
        case .calendar: WidgetMemoryConfig.calendarJPEGBytes
        case .monthCover: WidgetMemoryConfig.monthCoverJPEGBytes
        case .shelf: WidgetMemoryConfig.shelfJPEGBytes
        }
    }
}

struct WidgetThumbnailRequest: Hashable, Sendable {
    let photo: Photo
    let variant: WidgetImageVariant

    var reference: WidgetThumbnail {
        WidgetThumbnail(assetID: photo.id, imageFileName: WidgetSnapshotStore.imageFileName(for: photo, variant: variant))
    }
}

struct WidgetBookSnapshot {
    let months: [WidgetCalendarPage]
    let shelf: [WidgetShelfBook]
    let requests: Set<WidgetThumbnailRequest>

    init(photos: [Photo], settings: WidgetBookSettings, now: Date, calendar: PhotoCalendar) {
        let books = BookShelf.build(photos: photos, customBooks: settings.customBooks, now: now, calendar: calendar)
        let yearBooks = Dictionary(uniqueKeysWithValues: books.compactMap { book in book.year.map { ($0, book) } })
        var configs: [String: BookCoverConfig] = [:]
        for (index, book) in books.enumerated() {
            configs[book.id] = settings.coverConfigs[book.id] ?? BookCoverConfig(
                spineColor: AtelierStore.defaultSpine(for: book.id, indexHint: index, customBooks: settings.customBooks)
            )
        }

        var requests = Set<WidgetThumbnailRequest>()
        func thumbnail(for photo: Photo, variant: WidgetImageVariant) -> WidgetThumbnail {
            let request = WidgetThumbnailRequest(photo: photo, variant: variant)
            requests.insert(request)
            return request.reference
        }

        let today = MemoryCalendarDate(date: now, calendar: calendar)
        let end = today.addingDays(WidgetMemoryConfig.scheduleDays - 1, calendar: calendar) ?? today
        let firstMonth = WidgetMonth(date: today)
        let radius = WidgetMemoryConfig.monthRadius
        let lastOffset = end.month == today.month ? radius : radius + 1
        months = (-WidgetMemoryConfig.monthsBack...lastOffset).compactMap { offset in
            guard let month = firstMonth.shifted(by: offset) else { return nil }
            let yearID = BookID.year(month.year)
            let spine = configs[yearID]?.spineColor ?? settings.coverConfigs[yearID]?.spineColor ?? .meadow
            let spread = yearBooks[month.year]?.months.first { $0.month == month.month }
            var dayCovers: [Int: WidgetThumbnail] = [:]
            var choices: [WidgetCoverChoice] = []
            var photos: [Int: Photo] = [:]
            if let spread {
                for day in spread.days.keys {
                    let key = AtelierStore.dayKey(year: month.year, month: month.month, day: day)
                    if let photo = spread.cover(on: day, preferredID: settings.dayCovers[key]) {
                        dayCovers[day] = thumbnail(for: photo, variant: .calendar)
                        photos[day] = photo
                        choices.append(WidgetCoverChoice(
                            day: day, width: photo.pixelWidth, height: photo.pixelHeight, screenshot: photo.isScreenshot,
                            picked: settings.dayCovers[key] == photo.id || photo.isFavorite
                        ))
                    }
                }
            }
            let cover = WidgetCoverChoice.monthCoverDay(choices).flatMap { photos[$0] }
                .map { thumbnail(for: $0, variant: .monthCover) }
            return WidgetCalendarPage(month: month, spine: spine, note: settings.monthNotes[month.id], dayCovers: dayCovers,
                                      cover: cover)
        }

        shelf = WidgetShelfSelection.ordered(books).compactMap { book in
            guard let config = configs[book.id] else { return nil }
            return WidgetShelfBook(
                id: book.id, title: book.coverTitle(config), kind: book.kind, year: book.year,
                spine: config.spineColor, photoCount: book.photos.count,
                cover: thumbnail(for: book.coverPhoto(config), variant: .shelf)
            )
        }
        self.requests = requests
    }
}
