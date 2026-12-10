#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI
import UIKit

public struct TimelineScreen: View {
    let photos: [Photo]
    let thumbnails: ThumbnailLoader
    let title: String?
    let focus: (year: Int, month: Int)?
    let navigation: TimelineNavigation?
    let onBack: () -> Void
    let onOpenPhoto: (Photo, CGRect) -> Void

    /// - Parameters:
    ///   - title: nil for 时间轴.
    ///   - focus: a month whose header starts pinned at the top.
    ///   - navigation: set when the grid is an expanded book; the back button then collapses
    ///     the grid into the book (`onBack`).
    public init(photos: [Photo], thumbnails: ThumbnailLoader, title: String? = nil,
                focus: (year: Int, month: Int)? = nil, navigation: TimelineNavigation? = nil,
                onBack: @escaping () -> Void,
                onOpenPhoto: @escaping (_ photo: Photo, _ cellFrame: CGRect) -> Void) {
        self.photos = photos
        self.thumbnails = thumbnails
        self.title = title
        self.focus = focus
        self.navigation = navigation
        self.onBack = onBack
        self.onOpenPhoto = onOpenPhoto
    }

    public var body: some View {
        PaperPage { layout in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: layout.pagesGutter * 0.75) {
                    backButton
                    titleText
                        .stageScaledText(StageType.title(size: 22), color: Stage.paper.ink)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("timeline.title")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, layout.pagesGutter)
                .padding(.top, layout.pagesGutter * 0.5)
                .padding(.bottom, layout.pagesGutter * 0.5)
                if photos.isEmpty {
                    Text("相册里还没有照片。", bundle: .module)
                        .stageScaledText(StageType.title(size: 18), color: Stage.paper.inkSoft, maximumScale: 2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(layout.pagesGutter)
                } else {
                    TimelineCollection(photos: photos, thumbnails: thumbnails,
                                       focus: focus.map { PhotoMonth(year: $0.year, month: $0.month) },
                                       navigation: navigation, onOpenPhoto: onOpenPhoto)
                        .clipped()
                }
            }
            .frame(width: layout.width, height: layout.height, alignment: .top)
        }
        .accessibilityAction(.escape, onBack)
    }

    @ViewBuilder private var backButton: some View {
        if let navigation {
            StageIconButton(systemImage: "book", label: Text("收回成书", bundle: .module), action: onBack)
                .accessibilityIdentifier("timeline.collapse")
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                    navigation.collapseButtonFrame = frame
                }
        } else {
            PageBackButton(action: onBack)
                .accessibilityIdentifier("timeline.back")
        }
    }

    private var titleText: Text {
        if let title { Text(verbatim: title) } else { Text("时间轴", bundle: .module) }
    }
}

private struct TimelineCollection: UIViewRepresentable {
    let photos: [Photo]
    let thumbnails: ThumbnailLoader
    let focus: PhotoMonth?
    let navigation: TimelineNavigation?
    let onOpenPhoto: (Photo, CGRect) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeUIView(context: Context) -> TimelineCollectionView { TimelineCollectionView() }

    func updateUIView(_ view: TimelineCollectionView, context: Context) {
        if let navigation {
            view.navigation = navigation
            navigation.grid = view
        }
        view.update(photos: photos, thumbnails: thumbnails,
                    textScale: StageType.dynamicScale(typeSize, maximum: 2), focus: focus, onOpenPhoto: onOpenPhoto)
    }

    static func dismantleUIView(_ view: TimelineCollectionView, coordinator: ()) { view.tearDown() }
}
#endif
