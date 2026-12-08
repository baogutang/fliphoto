#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import FPWheel
import SwiftUI

/// Pick a book's cover photo and spine colour (Android `CoverPickerScreen`, REPORT-E).
///
/// 确认 writes `store.saveCoverConfig(config.with(spineColor, customPhotoID), for: book.id)` then
/// calls `onDone()`; back calls `onDone()` without saving. Picking the book's default cover stores
/// `customPhotoID = nil` (stays automatic). Candidates: current cover first, then five stills from
/// different months (favourites, non-screenshots, high resolution first); 换一批 shows five others;
/// the last cell (自定义) opens a grid of all the book's photos.
///
/// **Placeholder body**: part E replaces it; the signature is final.
public struct CoverPickerScreen: View {
    let book: BookCollection
    let bookIndexHint: Int
    let store: AtelierStore
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let onDone: () -> Void
    @State private var spine: BookSpineColor?

    public init(book: BookCollection, bookIndexHint: Int, store: AtelierStore, thumbnails: ThumbnailLoader,
                sensory: Sensory, onDone: @escaping () -> Void) {
        self.book = book
        self.bookIndexHint = bookIndexHint
        self.store = store
        self.thumbnails = thumbnails
        self.sensory = sensory
        self.onDone = onDone
    }

    public var body: some View {
        let saved = store.coverConfig(for: book.id, indexHint: bookIndexHint)
        var config = saved
        config.spineColor = spine ?? saved.spineColor
        return VStack(spacing: 24) {
            HStack {
                StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module), action: onDone)
                Spacer()
                StagePill(Text("确认", bundle: .module)) {
                    store.saveCoverConfig(config, for: book.id)
                    onDone()
                }
            }
            CoverFaceView(CoverContent(book: book, config: config), thumbnails: thumbnails)
                .frame(maxWidth: 220)
            HStack(spacing: 10) {
                ForEach(BookSpineColor.allCases, id: \.self) { color in
                    Circle()
                        .fill(Stage.spine(color).color)
                        .frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Stage.paper.ink.color, lineWidth: color == config.spineColor ? 2 : 0).padding(-4))
                        .onTapGesture { spine = color }
                        .accessibilityLabel(Text(verbatim: color.label))
                }
            }
            Spacer()
        }
        .padding(16)
        .background(Stage.paper.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.paper)
    }
}
#endif
