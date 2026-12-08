#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI
import UIKit

public struct TimelineScreen: View {
    let photos: [Photo]
    let thumbnails: ThumbnailLoader
    let onBack: () -> Void
    let onOpenPhoto: (Photo, CGRect) -> Void

    public init(photos: [Photo], thumbnails: ThumbnailLoader, onBack: @escaping () -> Void,
                onOpenPhoto: @escaping (_ photo: Photo, _ cellFrame: CGRect) -> Void) {
        self.photos = photos
        self.thumbnails = thumbnails
        self.onBack = onBack
        self.onOpenPhoto = onOpenPhoto
    }

    public var body: some View {
        PaperPage { layout in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: layout.pagesGutter * 0.75) {
                    PageBackButton(action: onBack)
                        .accessibilityIdentifier("timeline.back")
                    Text("时间轴", bundle: .module)
                        .stageScaledText(StageType.title(size: 22), color: Stage.paper.ink)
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
                    TimelineCollection(photos: photos, thumbnails: thumbnails, onOpenPhoto: onOpenPhoto)
                        .clipped()
                }
            }
            .frame(width: layout.width, height: layout.height, alignment: .top)
        }
        .accessibilityAction(.escape, onBack)
    }
}

private struct TimelineCollection: UIViewRepresentable {
    let photos: [Photo]
    let thumbnails: ThumbnailLoader
    let onOpenPhoto: (Photo, CGRect) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeUIView(context: Context) -> TimelineCollectionView { TimelineCollectionView() }

    func updateUIView(_ view: TimelineCollectionView, context: Context) {
        view.update(photos: photos, thumbnails: thumbnails,
                    textScale: StageType.dynamicScale(typeSize, maximum: 2), onOpenPhoto: onOpenPhoto)
    }

    static func dismantleUIView(_ view: TimelineCollectionView, coordinator: ()) { view.tearDown() }
}
#endif
