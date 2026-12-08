#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import FPWheel
import SwiftUI

/// Browse and clean in one wheel (Android `PhotoWheelScreen`, REPORT-D).
///
/// - Photos already in `media.deleteQueue` are not on the wheel.
/// - Right-drag on the selected card marks it (`deleteQueue.mark`), plays `trashWhoosh` and a heavy
///   `bookThud`; tap opens the detail inside this screen (its own flight, ``ZoomableMediaView``).
/// - `onCommitDeletes()`: the pending pill's 移到最近删除, and also when leaving with a non-empty
///   queue, **immediately followed by** `onBack()`. The system confirmation therefore runs at the
///   route root (F), not in this screen.
/// - `similar.groups(for:)` runs in the background after entry; groups show 「N 张相似」 and a star.
///
/// **Placeholder body**: part D replaces it with the wheel; the signature is final.
public struct PhotoWheelScreen: View {
    let request: PhotoWheelRequest
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let similar: any SimilarIndexing
    let onBack: () -> Void
    let onCommitDeletes: () -> Void
    @State private var order: PhotoWheelOrder = .newestFirst
    @State private var detail: Photo?

    public init(
        request: PhotoWheelRequest,
        store: AtelierStore,
        media: MediaServices,
        sensory: Sensory,
        similar: any SimilarIndexing,
        onBack: @escaping () -> Void,
        onCommitDeletes: @escaping () -> Void
    ) {
        self.request = request
        self.store = store
        self.media = media
        self.sensory = sensory
        self.similar = similar
        self.onBack = onBack
        self.onCommitDeletes = onCommitDeletes
    }

    private var items: [Photo] {
        order.sorted(request.items.filter { !media.deleteQueue.contains($0.id) })
    }

    public var body: some View {
        ZStack {
            Stage.night.bg.color.ignoresSafeArea()
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(items) { photo in
                        PlaceholderCard(photo: photo, thumbnails: media.thumbnails)
                            .onTapGesture { detail = photo }
                            .contextMenu {
                                Button(role: .destructive) { mark(photo) } label: { Text("删除", bundle: .module) }
                            }
                    }
                }
                .padding(.vertical, 80)
            }
            chrome
            if let detail {
                PhotoDetailScreen(photo: detail, store: store, media: media, sensory: sensory,
                                  isMarkedForDelete: media.deleteQueue.contains(detail.id),
                                  onDismiss: { self.detail = nil }, onKeep: { self.detail = nil },
                                  onDelete: { mark(detail); self.detail = nil })
            }
        }
        .stageAtmosphere(Stage.night)
    }

    private func mark(_ photo: Photo) {
        media.deleteQueue.mark(photo)
        sensory.sound.playDelete()
        sensory.haptics.bookThud(heavy: true)
    }

    private var chrome: some View {
        VStack {
            HStack {
                StagePill(Text(verbatim: request.scopeTitle), systemImage: "chevron.left") {
                    if !media.deleteQueue.isEmpty { onCommitDeletes() }
                    onBack()
                }
                Spacer()
                StageIconButton(systemImage: "arrow.up.arrow.down", label: Text("排序", bundle: .module)) { order = order.toggled }
            }
            Spacer()
            if !media.deleteQueue.isEmpty {
                HStack(spacing: 10) {
                    StagePill(Text("撤销上一项", bundle: .module)) { _ = media.deleteQueue.undoLast() }
                    StagePill(Text("移到最近删除 \(media.deleteQueue.count)", bundle: .module), fill: Stage.delete,
                              ink: StageColor(argb: 0xFFFF_FFFF), action: onCommitDeletes)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct PlaceholderCard: View {
    let photo: Photo
    let thumbnails: ThumbnailLoader
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?

    var body: some View {
        let ymd = PhotoCalendar.current.ymd(photo.date)
        HStack(spacing: 16) {
            Text(verbatim: StageFormat.monthDot(month: ymd.month, day: ymd.day))
                .stageText(StageType.numeral(size: 28), color: Stage.night.ink)
                .frame(width: 90)
            ZStack {
                if let image { Image(decorative: image, scale: scale).resizable().scaledToFill() }
            }
            .frame(width: 180, height: 180 / max(photo.aspectRatio, 0.4))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .task(id: photo.id) {
            image = await thumbnails.image(photo.id, pixelSize: CGSize(width: 180 * scale, height: 320 * scale))
        }
    }
}
#endif
