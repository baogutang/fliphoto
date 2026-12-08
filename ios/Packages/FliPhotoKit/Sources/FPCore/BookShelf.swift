import Foundation

/// Turns the photo library into the shelf of books. A line-by-line port of Android
/// `PhotoRepository.buildBookShelf` / `buildYearMonths`; the order and contents must match it.
///
/// Shelf order:
///  1. custom books (as stored, newest created first),
///  2. 那年今日 (photos from today's month and day in earlier years), if any,
///  3. one book per year, newest year first, each with all 12 months,
///  4. 收藏 (favourites: `Photo.isFavorite`, i.e. the system Photos hearts), if any,
///  5. 全部回忆 (everything), only when the library spans at least two years.
public enum BookShelf {

    public static func build(
        photos: [Photo],
        customBooks: [CustomBookRecord] = [],
        now: Date = Date(),
        calendar: PhotoCalendar = .current
    ) -> [BookCollection] {
        guard !photos.isEmpty else { return [] }
        var byID: [String: Photo] = [:]
        byID.reserveCapacity(photos.count)
        for p in photos where byID[p.id] == nil { byID[p.id] = p }
        var books: [BookCollection] = []

        // 1. Custom books.
        for rec in customBooks {
            let resolved = rec.photoIDs.compactMap { byID[$0] }
            guard let cover = pickBestCover(resolved) else { continue }
            books.append(BookCollection(
                id: rec.id,
                kind: .custom,
                title: rec.title,
                wheelLabel: String(rec.title.prefix(4)),
                subtitle: String(localized: "\(resolved.count) 张精选照片", bundle: .module),
                year: nil,
                photos: resolved,
                months: spreadsForMixed(resolved, calendar: calendar),
                defaultCover: cover
            ))
        }

        // 2. On this day.
        let today = onThisDay(photos, now: now, calendar: calendar)
        if let cover = pickBestCover(today) {
            let t = calendar.ymd(now)
            books.append(BookCollection(
                id: BookID.onThisDay,
                kind: .onThisDay,
                title: String(localized: "那年今日", bundle: .module),
                wheelLabel: String(localized: "今日", bundle: .module),
                subtitle: CalendarText.monthDay(month: t.month, day: t.day),
                year: nil,
                photos: today,
                months: spreadsForMixed(today, calendar: calendar),
                defaultCover: cover
            ))
        }

        // 3. Year books, newest first.
        let byYear = Dictionary(grouping: photos) { calendar.year($0.date) }
        for year in byYear.keys.sorted(by: >) {
            let sorted = stableSorted(byYear[year] ?? [], newestFirst: true)
            guard let cover = pickBestCover(sorted) else { continue }
            books.append(BookCollection(
                id: BookID.year(year),
                kind: .year,
                title: String(year),
                wheelLabel: String(year),
                subtitle: String(localized: "\(sorted.count) 张照片", bundle: .module),
                year: year,
                photos: sorted,
                months: yearMonths(year: year, photos: sorted, calendar: calendar),
                defaultCover: cover
            ))
        }

        // 4. Favourites (library order).
        let favs = photos.filter(\.isFavorite)
        if let cover = pickBestCover(favs) {
            books.append(BookCollection(
                id: BookID.favorites,
                kind: .favorites,
                title: String(localized: "收藏", bundle: .module),
                wheelLabel: String(localized: "收藏", bundle: .module),
                subtitle: String(localized: "\(favs.count) 张收藏", bundle: .module),
                year: nil,
                photos: favs,
                months: spreadsForMixed(favs, calendar: calendar),
                defaultCover: cover
            ))
        }

        // 5. Everything, when there are at least two years.
        if byYear.count >= 2, let cover = pickBestCover(photos) {
            books.append(BookCollection(
                id: BookID.anthology,
                kind: .anthology,
                title: String(localized: "全部回忆", bundle: .module),
                wheelLabel: String(localized: "全部", bundle: .module),
                subtitle: String(localized: "\(photos.count) 张照片", bundle: .module),
                year: nil,
                photos: photos,
                months: spreadsForMixed(photos, calendar: calendar),
                defaultCover: cover
            ))
        }
        return books
    }

    /// A year book's months: always January...December, empty months included.
    public static func yearMonths(year: Int, photos: [Photo], calendar: PhotoCalendar = .current) -> [MonthSpread] {
        let grouped = Dictionary(grouping: photos) { calendar.month($0.date) }
        return (1...12).map { month in
            monthSpread(year: year, month: month, photos: grouped[month] ?? [], calendar: calendar)
        }
    }

    /// Months that have photos, newest first (books other than year books).
    public static func spreadsForMixed(_ photos: [Photo], calendar: PhotoCalendar = .current) -> [MonthSpread] {
        struct YM: Hashable { let y: Int; let m: Int }
        let grouped = Dictionary(grouping: photos) { p -> YM in
            let c = calendar.ymd(p.date)
            return YM(y: c.year, m: c.month)
        }
        return grouped.keys
            .sorted { $0.y != $1.y ? $0.y > $1.y : $0.m > $1.m }
            .map { monthSpread(year: $0.y, month: $0.m, photos: grouped[$0] ?? [], calendar: calendar) }
    }

    public static func monthSpread(year: Int, month: Int, photos: [Photo], calendar: PhotoCalendar = .current) -> MonthSpread {
        let sorted = stableSorted(photos, newestFirst: false)
        var days: [Int: [Photo]] = [:]
        for p in sorted { days[calendar.day(p.date), default: []].append(p) }
        return MonthSpread(
            year: year,
            month: month,
            photos: sorted,
            days: days,
            daysInMonth: calendar.daysInMonth(year: year, month: month),
            firstWeekdayMondayBased: calendar.firstWeekdayMondayBased(year: year, month: month)
        )
    }

    /// Photos taken on today's month and day in an earlier year (library order).
    public static func onThisDay(_ photos: [Photo], now: Date = Date(), calendar: PhotoCalendar = .current) -> [Photo] {
        let t = calendar.ymd(now)
        return photos.filter {
            let c = calendar.ymd($0.date)
            return c.month == t.month && c.day == t.day && c.year < t.year
        }
    }

    /// Default cover: first non-screenshot at least 1000 px both ways, else first non-screenshot,
    /// else the first photo. Nil for an empty list.
    public static func pickBestCover(_ photos: [Photo]) -> Photo? {
        photos.first { !$0.isScreenshot && $0.pixelWidth >= 1000 && $0.pixelHeight >= 1000 }
            ?? photos.first { !$0.isScreenshot }
            ?? photos.first
    }

    /// Sort by date keeping the incoming order for equal dates (Kotlin's sortedBy is stable).
    static func stableSorted(_ photos: [Photo], newestFirst: Bool) -> [Photo] {
        photos.enumerated()
            .sorted { a, b in
                if a.element.date != b.element.date {
                    return newestFirst ? a.element.date > b.element.date : a.element.date < b.element.date
                }
                return a.offset < b.offset
            }
            .map(\.element)
    }
}

/// Book id formats. Same strings as Android, so the stored cover configs keep their meaning.
public enum BookID {
    public static let onThisDay = "special:onthisday"
    public static let favorites = "special:favorites"
    public static let anthology = "special:anthology"
    public static let customPrefix = "custom:"
    public static func year(_ year: Int) -> String { "year:\(year)" }
}
