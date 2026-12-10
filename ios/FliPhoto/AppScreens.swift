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
    /// A book burst into the ordinary month grid ([focus]: the month that was open).
    case bookGrid(String, focus: GridFocus?)
    case detail(String)
    case settings
    /// The kinds of cleanup in a scope: the whole library, a month, a year or a book.
    case cleanup(CleanupScope)
    case cleanupStats
    case recentlyDeleted
    case coverPicker(String)
    /// Page A: similar photos or bursts by group, within a scope.
    case cleanupGroups(CleanupCategory, CleanupScope)
    /// Page B: screenshots, long videos or large files, within a scope.
    case cleanupGrid(CleanupCategory, CleanupScope)
    /// Page C: review the picks, the only place that deletes.
    case cleanupBasket
    /// A photo held on a cleanup page: its red button picks (where: the source).
    case cleanupPhoto(String, CleanupSource)
    /// A whole group side by side: category, scope, the group's id and its photos when opened.
    case cleanupCompare(CleanupCategory, CleanupScope, String, [String])

    var isNight: Bool {
        switch self {
        case .photoWheel, .detail, .cleanupPhoto, .cleanupCompare: true
        default: false
        }
    }

    /// Pages where picks are made or reviewed: moving between them keeps the picks; leaving them
    /// with anything still pending asks first (review or discard).
    var isCleanupWork: Bool {
        switch self {
        case .photoWheel, .cleanup, .cleanupGroups, .cleanupGrid, .cleanupBasket, .cleanupPhoto, .cleanupCompare: true
        default: false
        }
    }

    /// Leaving this page with picks pending asks first. A wheel opened only to look at photos (a
    /// day of the calendar) picks nothing, so leaving it never asks; it still counts as a cleanup
    /// page for the review page above it.
    var asksBeforeLeaving: Bool {
        if case .photoWheel(let request, _) = self { return request.mode.decides }
        return isCleanupWork
    }

    var isCleanupBasket: Bool {
        if case .cleanupBasket = self { return true }
        return false
    }

    var bookID: String? {
        if case .book(let id) = self { return id }
        return nil
    }

    @MainActor func isAvailable(in model: AppModel) -> Bool {
        switch self {
        case .book(let id), .coverPicker(let id), .bookGrid(let id, _):
            model.books.contains { $0.id == id }
        case .detail(let id), .cleanupPhoto(let id, _):
            model.media.library.photo(id: id) != nil
        case .cleanup(let scope), .cleanupGroups(_, let scope), .cleanupGrid(_, let scope):
            // A book scope whose book is gone (all its photos deleted, the book removed).
            scope.bookID.map { id in model.books.contains { $0.id == id } } ?? true
        case .cleanupCompare(let category, let scope, let groupID, let ids):
            // A group that changed under the comparison (a photo deleted elsewhere or no longer
            // accessible, groups being worked out again) closes it, back to the group page.
            model.compareGroup(category, scope: scope, groupID: groupID, ids: ids) != nil
        default:
            true
        }
    }

}

@MainActor
private func currentWheelRequest(_ request: PhotoWheelRequest, in model: AppModel) -> PhotoWheelRequest {
    let library = model.media.library
    guard library.reloadCount > 0 else { return request }
    var current = request
    switch request.deleteSession {
    case .book(let id):
        current.items = model.books.first { $0.id == id }?.photos ?? []
    case .bookMonth(let id, let month, _):
        // Opening a day positions the wheel within the entire month.
        current.items = model.books.first { $0.id == id }?.months.first { $0.monthKey == month }?.photos ?? []
    case .cleanupScope(let scope):
        current.items = model.scopePhotos(scope) ?? []
    default:
        let calendar = PhotoCalendar.current
        current.items = request.items.compactMap { original in
            guard let photo = library.photo(id: original.id) else { return nil }
            switch request.deleteSession {
            case .cleanupCategory(let category):
                // The Similar entry supplies the results of its scan as the request's items.
                guard category.matches(photo, byteSize: model.media.sizes.size(of: photo.id),
                                       isSimilar: category == .similar) else { return nil }
            case .widgetDay(let year, let month, _):
                let date = calendar.ymd(photo.date)
                guard date.year == year, date.month == month else { return nil }
            default: break
            }
            return photo
        }
    }
    return current
}

struct GridFocus: Hashable {
    let year: Int
    let month: Int

    /// The month open at [page], or the newest month with photos when the book is closed.
    static func of(_ book: BookCollection, page: Int) -> GridFocus? {
        let month = book.months.indices.contains(page - 1) ? book.months[page - 1]
            : book.months.filter { !$0.isEmpty }.max { ($0.year, $0.month) < ($1.year, $1.month) }
        return month.map { GridFocus(year: $0.year, month: $0.month) }
    }

    /// The page of [book] showing this month, or the nearest month the book has.
    func page(in book: BookCollection) -> Int? {
        let key = year * 12 + month
        let nearest = book.months.indices.min { a, b in
            abs(book.months[a].year * 12 + book.months[a].month - key) < abs(book.months[b].year * 12 + book.months[b].month - key)
        }
        return nearest.map { $0 + 1 }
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
                                onOpenCleanup: { push(.cleanup(.all)) })
            }
        case .book(let id):
            if let index = model.books.firstIndex(where: { $0.id == id }) {
                let book = model.books[index]
                BookScreen(book: book, bookIndexHint: index, store: model.store, thumbnails: model.media.thumbnails,
                           sensory: model.sensory, state: model.bookState(for: id), onBack: back,
                           onOpenDay: { month, day, _ in
                               openMonth(month, day: day, session: .bookMonth(bookID: id, month: month.monthKey, day: day))
                           },
                           onOpenAllPhotos: {
                               push(.bookGrid(id, focus: GridFocus.of(book, page: model.bookState(for: id).currentPage)))
                           },
                           onCleanMonth: { month in
                               // A month of the book, or on the cover the whole book: its kinds of cleanup.
                               push(.cleanup(CleanupScope.forBook(id: book.id, kind: book.kind, bookYear: book.year,
                                                                  monthYear: month?.year, month: month?.month)))
                           },
                           onSpreadPlaced: { rect in if let entry { host?.spreadPlaced(rect, for: entry) } },
                           showsBackdrop: false,
                           onInteraction: { host?.bookTouched(id) })
            } else { unavailable }
        case .photoWheel(let request, _):
            // Cleaning, every 留着 / 待删 counts toward its book's (or the library's) progress;
            // viewing, the detail's delete moves that one photo to Recently Deleted.
            let progressKey = request.deleteSession.progressKey
            PhotoWheelScreen(request: currentWheelRequest(request, in: model),
                             store: model.store, media: model.media, sensory: model.sensory,
                             similar: model.similar, onBack: back, onReview: openReview,
                             onDecided: { photo in if let progressKey { model.progress.record(progressKey, photo: photo) } },
                             onUndone: { photo in if let progressKey { model.progress.forget(progressKey, photo: photo) } },
                             onDeleteNow: { photo in model.deleteNow(photo) },
                             navigation: wheelNavigation)
        case .timeline:
            TimelineScreen(photos: model.media.library.items, thumbnails: model.media.thumbnails,
                           navigation: entry?.timelineNavigation, zoomLevel: gridZoomLevel,
                           onZoomLevel: rememberGridZoom, onBack: back,
                           onOpenPhoto: { photo, _ in push(.detail(photo.id)) })
        case .bookGrid(let id, let focus):
            if let book = model.books.first(where: { $0.id == id }) {
                // A year book opens onto the whole timeline; other books show only their photos.
                TimelineScreen(photos: book.isYearBook ? model.media.library.items : book.photos,
                               thumbnails: model.media.thumbnails, title: book.isYearBook ? nil : book.title,
                               focus: focus.map { ($0.year, $0.month) }, navigation: entry?.timelineNavigation,
                               zoomLevel: gridZoomLevel, onZoomLevel: rememberGridZoom,
                               onBack: back, onOpenPhoto: { photo, _ in push(.detail(photo.id)) })
            } else { unavailable }
        case .detail(let id):
            if let photo = model.media.library.photo(id: id) {
                // The timeline's own delete: this one photo, straight to the system confirmation,
                // without touching the cleanup picks.
                // Only looking: no 留着.
                PhotoDetailScreen(photo: photo, store: model.store, media: model.media, sensory: model.sensory,
                                  isMarkedForDelete: false, onDismiss: back, onKeep: back,
                                  onDelete: { model.deleteNow(photo) },
                                  commitsDeletion: true, offersKeep: false, navigation: entry?.detailNavigation)
            } else { unavailable }
        case .settings:
            SettingsScreen(store: model.store, library: model.media.library, thumbnails: model.media.thumbnails,
                           appVersion: model.appVersion, onBack: back, onManageLimitedAccess: model.presentLimitedPicker,
                           onOpenCleanupStats: { push(.cleanupStats) },
                           onOpenRecentlyDeleted: { push(.recentlyDeleted) })
        case .cleanup(let scope):
            if let photos = model.scopePhotos(scope) {
                CleanupCategoryScreen(media: model.media, catalog: model.catalog, store: model.store, scope: scope,
                                      scopePhotos: scope.isAll ? nil : photos, bookTitle: model.bookTitle(scope),
                                      progress: model.progress, active: isTop, onBack: back,
                                      onSelect: { category, photos in
                    switch category {
                    case .similar, .bursts:
                        model.catalog.resetBatch(for: category, in: scope)
                        push(.cleanupGroups(category, scope))
                    case .screenshots, .longVideos, .largeFiles:
                        push(.cleanupGrid(category, scope))
                    case .all:
                        openWheel(photos, title: CleanupCategoryScreen.title(for: category), session: .cleanupCategory(category))
                    }
                }, onOneByOne: { fromStart in openScopeWheel(scope, fromStart: fromStart) }, onReview: openReview)
            } else { unavailable }
        case .cleanupGroups(let category, let scope):
            CleanupGroupsScreen(category: category, scope: scope, scopePhotos: model.scopePhotos(scope) ?? [],
                                bookTitle: model.bookTitle(scope), catalog: model.catalog, store: model.store,
                                media: model.media, active: isTop, onBack: back, onReview: openReview,
                                onCompare: { group in
                                    push(.cleanupCompare(category, scope, group.id, group.photos.map(\.id)))
                                },
                                onPreview: { photo in push(.cleanupPhoto(photo.id, CleanupSource(category))) })
        case .cleanupGrid(let category, let scope):
            CleanupGridScreen(category: category, scope: scope,
                              scopePhotos: scope.isAll ? nil : model.scopePhotos(scope) ?? [],
                              bookTitle: model.bookTitle(scope), store: model.store, media: model.media, active: isTop,
                              onBack: back, onReview: openReview,
                              onPreview: { photo in push(.cleanupPhoto(photo.id, CleanupSource(category))) })
        case .cleanupBasket:
            CleanupBasketScreen(store: model.store, media: model.media, onBack: back,
                                onCommit: { model.commitPicks() },
                                onPreview: { photo, source in push(.cleanupPhoto(photo.id, source)) },
                                onTouched: { model.catalog.touched($0) })
        case .cleanupPhoto(let id, let source):
            if let photo = model.media.library.photo(id: id) {
                // Touch and hold on a cleanup page: 留着 takes the photo out of the picks, 待删 /
                // 取消待删 puts it in or takes it out; nothing is deleted here.
                let queue = model.media.deleteQueue
                PhotoDetailScreen(photo: photo, store: model.store, media: model.media, sensory: model.sensory,
                                  isMarkedForDelete: queue.contains(id), onDismiss: back,
                                  onKeep: {
                                      model.catalog.touched(id)
                                      queue.unmark(id)
                                      back()
                                  },
                                  onDelete: {
                                      model.catalog.touched(id)
                                      if queue.contains(id) { queue.unmark(id) } else { queue.mark(photo, source: source) }
                                      back()
                                  },
                                  pickWording: true, navigation: entry?.detailNavigation)
            } else { unavailable }
        case .cleanupCompare(let category, let scope, let groupID, let ids):
            if let group = model.compareGroup(category, scope: scope, groupID: groupID, ids: ids) {
                let queue = model.media.deleteQueue
                GroupCompareScreen(photos: group.photos, bestID: group.group.bestID,
                                   bestIsSharpest: group.group.bestIsSharpest,
                                   title: category == .bursts ? Text("对比连拍照片") : Text("对比相似照片"),
                                   media: model.media, navigation: entry?.detailNavigation,
                                   onToggle: { photo in
                                       model.catalog.touched(photo.id)
                                       if queue.contains(photo.id) { queue.unmark(photo.id) }
                                       else { queue.mark(photo, source: CleanupSource(category)) }
                                   },
                                   onBack: back)
                    .task(id: model.media.library.revision) { model.catalog.prepare() }
            } else { unavailable }
        case .cleanupStats:
            // A month of the record: that month's kinds of cleanup.
            CleanupStatsScreen(store: model.store, photos: model.media.library.items, onBack: back,
                               onStart: { push(.cleanup(.all)) }) { month, _ in
                push(.cleanup(CleanupScope(year: month.year, month: month.month)))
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

    /// The timeline grid's density, as it was last left.
    private var gridZoomLevel: GridZoomLevel { GridZoomLevel(rawValue: model.store.gridZoomLevel) ?? .standard }

    private func rememberGridZoom(_ level: GridZoomLevel) {
        model.store.setGridZoomLevel(level.rawValue)
    }

    /// This page is the one on top (passing tips show only there).
    private var isTop: Bool { entry.map { model.topRoute == ObjectIdentifier($0) } ?? true }

    private func openReview() { if let entry { host?.openReview(from: entry) } }

    private func push(_ route: Route, from pose: WheelItemPose? = nil) {
        if let entry { host?.push(route, from: entry, position: pose) }
    }

    private func openWheel(_ photos: [Photo], start: String? = nil, title: String,
                           monthKey: String? = nil, curtain: CurtainCopy? = nil, session: DeleteSession) {
        push(.photoWheel(PhotoWheelRequest(items: photos, startPhotoID: start, scopeTitle: title,
                                           monthKey: monthKey, deleteSession: session), curtain))
    }

    /// "逐张翻看本月" (or the year, or the book): the scope's photos one by one, starting on the
    /// newest one neither looked at nor picked yet, or on the first with "从头再看一遍".
    private func openScopeWheel(_ scope: CleanupScope, fromStart: Bool) {
        let photos = model.scopePhotos(scope) ?? []
        let start = fromStart ? nil : CleanupRules.firstUnseen(photos, seen: model.progress.ledger.seen(scope.progressKey),
                                                               pending: model.media.deleteQueue.pendingIDs)?.id
        openWheel(photos, start: start, title: model.wheelTitle(scope), session: .cleanupScope(scope))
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
