import FPBook
import FPCore
import FPMedia
import FPPages
import FPPhotoWheel
import FPStage
import FPWheel
import SwiftUI

/// The app's root: onboarding, home, and the route stack on top. **Skeleton routing**: screens are
/// swapped without transitions; integration (F) adds the three transitions, the edge-swipe back
/// and the push/pop of the secondary pages (ARCHITECTURE.md §集成).
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Stage.paper.bg.color.ignoresSafeArea()
            if let screen = model.options.screen {
                DebugRouter(screen: screen)
            } else if !model.media.library.access.canRead {
                PermissionScreen(access: model.media.library.access,
                                 onRequest: { Task { await model.requestAccess() } },
                                 onOpenSettings: model.openSystemSettings)
            } else if model.media.library.items.isEmpty && !model.media.library.isLoading {
                EmptyLibraryScreen(access: model.media.library.access, onChooseMore: model.presentLimitedPicker)
            } else {
                home
                if let route = model.path.last {
                    screen(for: route)
                        .transition(.identity)
                        .zIndex(1)
                }
            }
            SceneAdopter { scene in model.adopt(scene) }
                .frame(width: 0, height: 0)
        }
        .task { await model.start() }
        .task(id: SensorySettings(sound: model.store.soundEnabled, haptics: model.store.hapticsEnabled)) {
            model.sensory.apply(soundEnabled: model.store.soundEnabled, hapticsEnabled: model.store.hapticsEnabled)
        }
        .onChange(of: model.media.library.access) { _, access in
            if access.canRead { Task { await model.media.library.reload() } }
        }
    }

    private var home: some View {
        HomeWheelScreen(
            books: model.books,
            store: model.store,
            thumbnails: model.media.thumbnails,
            sensory: model.sensory,
            state: model.home,
            onOpenBook: { book, _ in model.push(.book(book.id)) },
            onPickCover: { book in model.push(.coverPicker(book.id)) },
            onOpenTimeline: { model.push(.timeline) },
            onOpenSettings: { model.push(.settings) },
            onOpenCleanup: {
                model.push(.photoWheel(PhotoWheelRequest(items: model.media.library.items, startPhotoID: nil,
                                                         scopeTitle: String(localized: "全部"))))
            }
        )
    }

    @ViewBuilder
    private func screen(for route: Route) -> some View {
        switch route {
        case .book(let id):
            if let index = model.books.firstIndex(where: { $0.id == id }) {
                let book = model.books[index]
                BookScreen(
                    book: book, bookIndexHint: index, store: model.store, thumbnails: model.media.thumbnails,
                    sensory: model.sensory, state: model.bookState(for: id),
                    onBack: model.pop,
                    onOpenDay: { month, day, _ in
                        let photos = month.photos
                        model.push(.photoWheel(PhotoWheelRequest(items: photos, startPhotoID: month.photos(on: day).first?.id,
                                                                 scopeTitle: month.title, monthKey: month.monthKey)))
                    },
                    onOpenAllPhotos: {
                        model.push(.photoWheel(PhotoWheelRequest(items: book.photos, startPhotoID: nil, scopeTitle: book.coverTitle())))
                    },
                    onCleanMonth: { month in
                        let items = month?.photos ?? book.photos
                        model.push(.photoWheel(PhotoWheelRequest(items: items, startPhotoID: nil,
                                                                 scopeTitle: month?.title ?? book.coverTitle(), monthKey: month?.monthKey)))
                    }
                )
            }
        case .photoWheel(let request):
            PhotoWheelScreen(request: request, store: model.store, media: model.media, sensory: model.sensory,
                             similar: model.similar, onBack: model.pop,
                             onCommitDeletes: { model.commitDeletes(monthKey: request.monthKey) })
        case .timeline:
            TimelineScreen(photos: model.media.library.items, thumbnails: model.media.thumbnails, onBack: model.pop,
                           onOpenPhoto: { photo, _ in model.push(.detail(photo.id)) })
        case .detail(let id):
            if let photo = model.media.library.photo(id: id) {
                PhotoDetailScreen(photo: photo, store: model.store, media: model.media, sensory: model.sensory,
                                  isMarkedForDelete: model.media.deleteQueue.contains(id),
                                  onDismiss: model.pop, onKeep: model.pop,
                                  onDelete: {
                                      if model.media.deleteQueue.contains(id) { model.media.deleteQueue.unmark(id) } else { model.media.deleteQueue.mark(photo) }
                                  })
            }
        case .settings:
            SettingsScreen(store: model.store, library: model.media.library, thumbnails: model.media.thumbnails,
                           appVersion: model.appVersion, onBack: model.pop, onManageLimitedAccess: model.presentLimitedPicker)
        case .coverPicker(let id):
            if let index = model.books.firstIndex(where: { $0.id == id }) {
                CoverPickerScreen(book: model.books[index], bookIndexHint: index, store: model.store,
                                  thumbnails: model.media.thumbnails, sensory: model.sensory, onDone: model.pop)
            }
        }
    }

    private struct SensorySettings: Hashable {
        var sound: Bool
        var haptics: Bool
    }
}
