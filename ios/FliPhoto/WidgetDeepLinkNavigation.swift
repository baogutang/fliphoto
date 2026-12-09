import FPBook
import FPCore
import FPPhotoWheel
import FPStage

@MainActor
enum WidgetDeepLinkNavigation {
    static func route(for destination: WidgetDeepLink.Destination, model: AppModel,
                      didSetPage: (String) -> Void) -> Route? {
        switch destination {
        case .home:
            return nil
        case .book(let id, let page):
            guard let book = model.books.first(where: { $0.id == id }) else { return nil }
            if let page, (0...book.months.count).contains(page) {
                model.bookState(for: id).snapTo(page)
                didSetPage(id)
            }
            return .book(id)
        case .month(let month):
            return route(for: .book(id: BookID.year(month.year), page: month.month),
                         model: model, didSetPage: didSetPage)
        case .day(let day, let assetID):
            if let assetID, let photo = model.media.library.photo(id: assetID) {
                let taken = MemoryCalendarDate(date: photo.date)
                let spread = yearSpread(for: taken, model: model)
                    ?? BookShelf.monthSpread(year: taken.year, month: taken.month, photos: [photo])
                return wheel(for: photo, day: taken, in: spread)
            }
            if assetID == nil, let spread = yearSpread(for: day, model: model),
               let photo = spread.photos(on: day.day).max(by: { $0.date < $1.date }) {
                return wheel(for: photo, day: day, in: spread)
            }
            if let month = WidgetMonth(year: day.year, month: day.month) {
                return route(for: .month(month), model: model, didSetPage: didSetPage)
            }
            return nil
        }
    }

    private static func yearSpread(for day: MemoryCalendarDate, model: AppModel) -> MonthSpread? {
        model.books.first { $0.id == BookID.year(day.year) }?.months.first { $0.month == day.month && !$0.isEmpty }
    }

    private static func wheel(for photo: Photo, day: MemoryCalendarDate, in spread: MonthSpread) -> Route {
        let request = PhotoWheelRequest(items: spread.photos, startPhotoID: photo.id, scopeTitle: spread.title,
                                        monthKey: spread.monthKey,
                                        deleteSession: .widgetDay(year: day.year, month: day.month, day: day.day))
        let curtain = CurtainCopy(headline: String(spread.year),
                                  subhead: CalendarText.monthDay(month: spread.month, day: day.day),
                                  color: Stage.monthColor(spread.month))
        return .photoWheel(request, curtain)
    }
}
