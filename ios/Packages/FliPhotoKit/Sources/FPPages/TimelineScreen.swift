#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI

/// All photos by month (Android `TimelineScreen`, REPORT-E): 4 square columns, 2 pt gaps, pinned
/// month headers 「2026 年 8 月」, video durations, a draggable fast-scroll handle with a year-month
/// bubble. Decided: a `UICollectionView` with a compositional layout (pinned boundary supplementary
/// headers), wrapped for SwiftUI; cells draw a thumbnail layer and cancel their request when reused.
///
/// `onOpenPhoto(photo, cellFrame)`: [cellFrame] is the cell in window coordinates.
///
/// **Placeholder body** (a LazyVGrid): part E replaces it; the signature is final.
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
        VStack(alignment: .leading, spacing: 0) {
            StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module), action: onBack)
                .padding(.horizontal, 8)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                    ForEach(photos) { photo in
                        GridThumb(photo: photo, thumbnails: thumbnails, onTap: onOpenPhoto)
                    }
                }
            }
        }
        .background(Stage.paper.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.paper)
    }
}

struct GridThumb: View {
    let photo: Photo
    let thumbnails: ThumbnailLoader
    let onTap: (Photo, CGRect) -> Void
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Stage.paper.inkFaint.color
                if let image { Image(decorative: image, scale: scale).resizable().scaledToFill() }
            }
            .frame(width: proxy.size.width, height: proxy.size.width)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { onTap(photo, proxy.frame(in: .global)) }
            .task(id: photo.id) {
                image = await thumbnails.image(photo.id, pixelSize: CGSize(width: proxy.size.width * scale, height: proxy.size.width * scale))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
#endif
