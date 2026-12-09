import FPCore
import Foundation
import WidgetKit

/// What the widget gallery shows before the app has written a snapshot: the finished design with the
/// bundled sample photos (original artwork made for FliPhoto, never library or demo-album photos).
enum WidgetBookSamples {
    /// Bundled sample photos, by index (`widget_sample_01.jpg` is 0).
    private enum Photo {
        static let dogSunset = 0, friendAndDog = 1, catLatte = 2, husky = 3, mountainLake = 4, seaVillage = 5
        static let canal = 6, cake = 7, snowVillage = 8, maples = 9, cityNight = 10, beach = 11, noodles = 12
        static let rapeseed = 13
        static let portrait: Set<Int> = [5, 9, 12]
    }

    static func entry(_ kind: WidgetBookKind, canvas: WidgetCanvas, now: Date) -> BookWidgetEntry {
        let today = MemoryCalendarDate(date: now)
        let month = WidgetMonth(date: today)
        let scene: BookWidgetEntry.Scene
        switch kind {
        case .calendar:
            let grid = WidgetMonthGrid(month: month)
            let order = [Photo.cake, Photo.catLatte, Photo.cityNight, Photo.dogSunset, Photo.mountainLake,
                         Photo.snowVillage, Photo.husky, Photo.canal, Photo.noodles, Photo.beach, Photo.maples,
                         Photo.rapeseed, Photo.seaVillage, Photo.friendAndDog]
            // About two days in three up to today carry a photo, as in a well-kept month.
            let days = grid.cells.compactMap(\.day).filter { $0 <= today.day && $0 % 3 != 0 }
            let page = WidgetCalendarPage(month: month, spine: .vermilion)
            let layout = CalendarPageLayout(size: canvas.points, month: month, isCurrent: true, photoDays: max(1, days.count),
                                            withCover: true, note: nil)
            let sample = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1, order[$0 % order.count]) })
            let photos = sample.mapValues { index in
                WidgetCalendarScene.DayPhoto(assetID: nil, artwork: WidgetArt.sample(index, fill: canvas.pixels(layout.cellSize)))
            }
            // The cover by the app's rule: the earliest landscape day.
            let choices = sample.map { day, index in
                WidgetCoverChoice(day: day, width: Photo.portrait.contains(index) ? 1024 : 1536,
                                  height: Photo.portrait.contains(index) ? 1536 : 1024)
            }
            let cover = WidgetCoverChoice.monthCoverDay(choices).flatMap { day in
                layout.slot.map { WidgetArt.sample(sample[day] ?? 0, fill: canvas.pixels($0.size)) }
            }
            scene = .calendar(WidgetCalendarScene(page: page, grid: grid, photos: photos, cover: cover,
                                                  previous: month.shifted(by: -1), next: month.shifted(by: 1)))
        case .album, .memories:
            let small = canvas.family == .systemSmall
            let picks = small ? [Photo.catLatte] : [Photo.friendAndDog, Photo.dogSunset, Photo.husky, Photo.mountainLake]
            let spines: [BookSpineColor] = [.vermilion, .meadow, .cobalt, .iris]
            let photos = picks.enumerated().map { index, sample in
                let yearsAgo = index == 0 ? 5 : index + 1
                let year = today.year - yearsAgo
                let day = min(today.day, PhotoCalendar.current.daysInMonth(year: year, month: today.month))
                let taken = MemoryCalendarDate(year: year, month: today.month, day: day)
                let item = WidgetMemoryItem(assetID: "sample-\(index)", takenDate: taken.isoString,
                                            year: taken.year, month: taken.month, day: taken.day,
                                            yearsAgo: yearsAgo, imageFileName: "")
                let target = index == 0 ? canvas.full : canvas.stackCard
                return WidgetMemoryPhoto(item: item, artwork: WidgetArt.sample(sample, fill: target), spine: spines[index])
            }
            scene = .memories(WidgetMemoryScene(kind: .onThisDay, photos: photos, nextID: photos.dropFirst().first?.id))
        case .shelf:
            // Six year books, so the next one peeks in where the widget has room for more than one.
            let covers = [Photo.mountainLake, Photo.catLatte, Photo.seaVillage, Photo.canal, Photo.maples, Photo.snowVillage]
            let spines: [BookSpineColor] = [.vermilion, .meadow, .cobalt, .iris, .saffron, .rose]
            let counts = [412, 1280, 960, 640, 300, 210]
            let (slots, row) = canvas.shelf(total: covers.count, count: min(covers.count, 3), withNext: true)
            let target = canvas.pixels(CGSize(width: row.bookWidth, height: row.bookHeight))
            let books = covers.indices.map { index in
                let year = today.year - 1 - index
                let book = WidgetShelfBook(id: BookID.year(year), title: String(year), kind: .year, year: year,
                                           spine: spines[index], photoCount: counts[index], cover: nil)
                return WidgetShelfScene.Book(book: book, artwork: WidgetArt.sample(covers[index], fill: target))
            }
            let page = Array(books.prefix(slots))
            scene = .shelf(WidgetShelfScene(books: page, next: books.count > slots ? books[slots] : nil, slots: slots))
        }
        return BookWidgetEntry(date: now, today: today, scene: scene, canTurn: false)
    }
}
