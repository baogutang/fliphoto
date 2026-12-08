import FPBook
import FPCore
import FPMedia
import FPPages
import FPPhysics
import FPPhotoWheel
import FPStage
import FPWheel
import SwiftUI

enum Route {
    case home
    case book(String)
    case photoWheel(PhotoWheelRequest, CurtainCopy?)
    case timeline
    case detail(String)
    case settings
    case cleanup
    case cleanupStats
    case recentlyDeleted
    case coverPicker(String)

    var isNight: Bool {
        switch self {
        case .photoWheel, .detail: true
        default: false
        }
    }

    var bookID: String? {
        if case .book(let id) = self { return id }
        return nil
    }

    var deleteSession: DeleteSession? {
        switch self {
        case .photoWheel(let request, _): request.deleteSession
        case .detail: .timelineDetail
        default: nil
        }
    }

    @MainActor func isAvailable(in model: AppModel) -> Bool {
        switch self {
        case .book(let id), .coverPicker(let id):
            model.books.contains { $0.id == id }
        case .detail(let id):
            model.media.library.photo(id: id) != nil
        default:
            true
        }
    }

}

struct CurtainCopy {
    let headline: String
    let subhead: String
    let color: StageColor
}

struct AppScreen: View {
    let model: AppModel
    let route: Route
    let wheelNavigation: PhotoWheelNavigation?
    weak var entry: RouteEntry?
    weak var host: RouteHostController?

    var body: some View {
        content
            .stageOrientation(model.orientation)
            .environment(\.colorScheme, route.isNight ? .dark : .light)
            .onChange(of: route.isAvailable(in: model), initial: true) { _, available in
                if !available, let entry { host?.screenDataDisappeared(entry) }
            }
    }

    @ViewBuilder private var content: some View {
        switch route {
        case .home:
            if model.media.library.items.isEmpty {
                EmptyLibraryScreen(access: model.media.library.access, onChooseMore: model.presentLimitedPicker)
                    .overlay(alignment: .topTrailing) {
                        StageIconButton(systemImage: "gearshape", label: Text("设置"),
                                        iconRotation: .radians(model.orientation.orientation.contentRotation)) {
                            push(.settings)
                        }
                        .accessibilityIdentifier("home.settings")
                        .stageAtmosphere(Stage.paper)
                        .padding(12)
                    }
            } else {
                HomeWheelScreen(books: model.books, store: model.store, thumbnails: model.media.thumbnails,
                                sensory: model.sensory, state: model.home,
                                onOpenBook: { book, pose in push(.book(book.id), from: pose) },
                                onPickCover: { book in push(.coverPicker(book.id)) },
                                onOpenTimeline: { push(.timeline) }, onOpenSettings: { push(.settings) },
                                onOpenCleanup: { push(.cleanup) })
            }
        case .book(let id):
            if let index = model.books.firstIndex(where: { $0.id == id }) {
                let book = model.books[index]
                BookScreen(book: book, bookIndexHint: index, store: model.store, thumbnails: model.media.thumbnails,
                           sensory: model.sensory, state: model.bookState(for: id), onBack: back,
                           onOpenDay: { month, day, _ in
                               openMonth(month, day: day, session: .bookMonth(bookID: id, month: month.monthKey, day: day))
                           },
                           onOpenAllPhotos: { openBookPhotos(book) },
                           onCleanMonth: { month in
                               if let month { openMonth(month, session: .bookMonth(bookID: id, month: month.monthKey, day: nil)) }
                               else { openBookPhotos(book) }
                           },
                           onSpreadPlaced: { rect in if let entry { host?.spreadPlaced(rect, for: entry) } },
                           showsBackdrop: false,
                           onInteraction: { host?.bookTouched(id) })
            } else { unavailable }
        case .photoWheel(let request, _):
            PhotoWheelScreen(request: request, store: model.store, media: model.media, sensory: model.sensory,
                             similar: model.similar, onBack: back,
                             onCommitDeletes: { model.commitDeletes(session: request.deleteSession) },
                             navigation: wheelNavigation)
        case .timeline:
            TimelineScreen(photos: model.media.library.items, thumbnails: model.media.thumbnails, onBack: back,
                           onOpenPhoto: { photo, _ in push(.detail(photo.id)) })
        case .detail(let id):
            if let photo = model.media.library.photo(id: id) {
                PhotoDetailScreen(photo: photo, store: model.store, media: model.media, sensory: model.sensory,
                                  isMarkedForDelete: model.media.deleteQueue.contains(id),
                                  onDismiss: back, onKeep: {
                                      model.media.deleteQueue.unmark(id)
                                      back()
                                  },
                                  onDelete: {
                                      if model.media.deleteQueue.contains(id) { model.media.deleteQueue.unmark(id) }
                                      else {
                                          model.media.deleteQueue.mark(photo)
                                          model.commitDeletes(limitingTo: [id], session: .timelineDetail)
                                      }
                                  }, commitsDeletion: true)
            } else { unavailable }
        case .settings:
            SettingsScreen(store: model.store, library: model.media.library, thumbnails: model.media.thumbnails,
                           appVersion: model.appVersion, onBack: back, onManageLimitedAccess: model.presentLimitedPicker,
                           onOpenCleanupStats: { push(.cleanupStats) },
                           onOpenRecentlyDeleted: { push(.recentlyDeleted) })
        case .cleanup:
            CleanupCategoryScreen(media: model.media, similar: model.similar, onBack: back) { category, photos in
                openWheel(photos, title: CleanupCategoryScreen.title(for: category), session: .cleanupCategory(category))
            }
        case .cleanupStats:
            CleanupStatsScreen(store: model.store, photos: model.media.library.items, onBack: back,
                               onStart: { push(.cleanup) }) { month, photos in
                let spread = BookShelf.monthSpread(year: month.year, month: month.month, photos: photos)
                openMonth(spread, session: .cleanupStats(month: spread.monthKey))
            }
        case .recentlyDeleted:
            RecentlyDeletedScreen(onBack: back)
        case .coverPicker(let id):
            if let index = model.books.firstIndex(where: { $0.id == id }) {
                CoverPickerScreen(book: model.books[index], bookIndexHint: index, store: model.store,
                                  thumbnails: model.media.thumbnails, sensory: model.sensory, onDone: back)
            } else { unavailable }
        }
    }

    private var unavailable: some View {
        StageIconButton(systemImage: "chevron.backward", label: Text("返回"), action: back)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .stageAtmosphere(route.isNight ? Stage.night : Stage.paper)
    }

    private func back() { if let entry { host?.pop(from: entry) } }

    private func push(_ route: Route, from pose: WheelItemPose? = nil) {
        if let entry { host?.push(route, from: entry, position: pose) }
    }

    private func openWheel(_ photos: [Photo], start: String? = nil, title: String,
                           monthKey: String? = nil, curtain: CurtainCopy? = nil, session: DeleteSession) {
        push(.photoWheel(PhotoWheelRequest(items: photos, startPhotoID: start, scopeTitle: title,
                                           monthKey: monthKey, deleteSession: session), curtain))
    }

    private func openBookPhotos(_ book: BookCollection) {
        let title = book.coverTitle()
        let curtain = CurtainCopy(headline: book.year.map(String.init) ?? title,
                                  subhead: String(localized: "全部照片"), color: Stage.night.inkSoft)
        openWheel(book.photos, title: title, curtain: curtain, session: .book(book.id))
    }

    private func openMonth(_ month: MonthSpread, day: Int? = nil, session: DeleteSession) {
        let text = day.map { CalendarText.monthDay(month: month.month, day: $0) } ?? month.title
        let first = day.flatMap { month.photos(on: $0).max(by: { $0.date < $1.date })?.id }
        let curtain = CurtainCopy(headline: String(month.year), subhead: text, color: Stage.monthColor(month.month))
        openWheel(month.photos, start: first, title: month.title, monthKey: month.monthKey, curtain: curtain, session: session)
    }
}
