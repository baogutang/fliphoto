#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import SwiftUI
import UIKit

/// The zoomable media of the photo detail (Android `ZoomableMedia`), as a UIKit engine view.
///
/// Contract (part C implements it; part D embeds it in its own card ↔ detail flight):
///  - Fills its bounds; draws the media in `DetailLayout.mediaFrame(in: bounds.size, ...)` at 1×.
///    Its bounds are content space: put it inside the upright (rotated) container in landscape.
///  - Stills: the screen-sized image first (`FullImageLoader.screenImage`, never network), then,
///    once zoomed past 1×, the original (`FullImageLoader.original`, iCloud only when the 设置
///    switch allows, progress reported through ``onOriginalProgress``, cancelled when leaving).
///  - Pinch from 1× (two fingers always zoom), 1...5×, double tap 1× ↔ 2.5× around the tap,
///    pan with edges and momentum when zoomed.
///  - Videos: `MediaSource.requestPlayerItem`, plays on appear and loops; thin progress bar,
///    pause button, remaining time, scrubbing (when ``showsVideoControls``).
///  - At 1×, a downward drag shrinks the media with the finger and fades the background
///    (``onDismissProgress`` 0...1, 1 at 30 % of the height); release past the threshold or with
///    downward speed calls ``onDismiss`` immediately with the media's current frame (the caller
///    flies it home from there); otherwise it springs back. With ``dismissEnabled`` false the
///    drag goes to ``onSwipe`` instead; at 1× an upward swipe calls ``onSwipe(true)``.
@MainActor
public final class ZoomableMediaView: UIView {
    public let photo: Photo
    public var dismissEnabled = true
    public var showsVideoControls = true
    /// Release decided "close": the media's frame (in this view) where the finger left it.
    public var onDismiss: ((CGRect) -> Void)?
    /// Vertical swipe at 1×: true = up (info card), false = down (when dismiss is off).
    public var onSwipe: ((Bool) -> Void)?
    /// 0...1 while dragging down to close; drive the background fade from it.
    public var onDismissProgress: ((Double) -> Void)?
    /// iCloud original download: 0...1 while loading, nil when done or not needed.
    public var onOriginalProgress: ((Double?) -> Void)?
    public private(set) var zoomScale: CGFloat = 1
    public var isZoomed: Bool { zoomScale > 1.01 }

    private let media: MediaServices
    private let imageView = UIImageView()
    private var loadTask: Task<Void, Never>?

    public init(photo: Photo, media: MediaServices) {
        self.photo = photo
        self.media = media
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The media rect at 1× in this view's coordinates.
    public var mediaFrame: CGRect { DetailLayout.mediaFrame(in: bounds.size, aspectRatio: photo.aspectRatio) }

    public override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = mediaFrame
        imageView.layer.cornerRadius = bounds.width * DetailLayout.cornerRadius
        if loadTask == nil, bounds.width > 0 { load() }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            loadTask?.cancel()
            loadTask = nil
        }
    }

    /// Back to 1×, centred.
    public func reset(animated: Bool) {
        zoomScale = 1
        imageView.transform = .identity
    }

    /// Lets the media continue off screen after ``onDismiss`` (when the caller does not fly it home).
    public func flingOut(completion: @escaping () -> Void = {}) {
        UIView.animate(withDuration: 0.25, animations: {
            self.imageView.transform = CGAffineTransform(translationX: 0, y: self.bounds.height)
            self.imageView.alpha = 0
        }, completion: { _ in completion() })
    }

    // Placeholder: screen image only. Part C adds zoom, the original, video and the dismiss drag.
    private func load() {
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let px = CGSize(width: mediaFrame.width * scale, height: mediaFrame.height * scale)
        let id = photo.id
        loadTask = Task { [weak self, media] in
            if let thumb = await media.thumbnails.image(id, pixelSize: px) { self?.imageView.image = UIImage(cgImage: thumb) }
            if let full = try? await media.fullImages.screenImage(id, pixelSize: px) { self?.imageView.image = UIImage(cgImage: full.image) }
        }
    }
}

/// Date line, 封面 pill and file size, centred above the media (Android `DetailTopInfo`).
/// [byteSize] nil shows nothing (sizes are fetched asynchronously, `ByteSizeIndex`).
public struct DetailTopInfo: View {
    let photo: Photo
    let byteSize: Int64?
    let isCover: Bool
    let originalProgress: Double?
    let onToggleCover: () -> Void
    let onInfo: () -> Void

    public init(photo: Photo, byteSize: Int64?, isCover: Bool, originalProgress: Double? = nil,
                onToggleCover: @escaping () -> Void, onInfo: @escaping () -> Void = {}) {
        self.photo = photo
        self.byteSize = byteSize
        self.isCover = isCover
        self.originalProgress = originalProgress
        self.onToggleCover = onToggleCover
        self.onInfo = onInfo
    }

    public var body: some View {
        let ymd = PhotoCalendar.current.ymd(photo.date)
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text(CalendarText.monthDay(month: ymd.month, day: ymd.day))
                    .stageText(StageType.title(size: 22), color: Stage.night.ink)
                StagePill(Text("封面", bundle: .module), fill: isCover ? Stage.favorite : nil, height: 30, action: onToggleCover)
            }
            Button(action: onInfo) {
                Text(byteSize.map(StageFormat.bytes) ?? " ")
                    .stageText(StageType.body(size: 13), color: Stage.night.inkSoft)
            }
            .buttonStyle(.plain)
            if let originalProgress {
                ProgressView(value: originalProgress).frame(width: 80).tint(Stage.night.inkSoft.color)
            }
        }
    }
}

/// 收藏 · 分享 · 留着 · 删除 (Android `DetailActionBar`). Buttons are at least 48 pt.
public struct DetailActionBar: View {
    let isFavorite: Bool
    let isMarkedForDelete: Bool
    let onFavorite: () -> Void
    let onShare: () -> Void
    let onKeep: () -> Void
    let onDelete: () -> Void

    public init(isFavorite: Bool, isMarkedForDelete: Bool, onFavorite: @escaping () -> Void, onShare: @escaping () -> Void,
                onKeep: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.isFavorite = isFavorite
        self.isMarkedForDelete = isMarkedForDelete
        self.onFavorite = onFavorite
        self.onShare = onShare
        self.onKeep = onKeep
        self.onDelete = onDelete
    }

    public var body: some View {
        HStack(spacing: 12) {
            StageIconButton(systemImage: isFavorite ? "heart.fill" : "heart", label: Text("收藏", bundle: .module),
                            tint: isFavorite ? Stage.favorite : nil, action: onFavorite)
            StageIconButton(systemImage: "square.and.arrow.up", label: Text("分享", bundle: .module), action: onShare)
            StagePill(Text("留着", bundle: .module), fill: Stage.keep, ink: StageColor(argb: 0xFFFF_FFFF), action: onKeep)
            StagePill(isMarkedForDelete ? Text("撤销删除", bundle: .module) : Text("删除", bundle: .module),
                      fill: Stage.delete, ink: StageColor(argb: 0xFFFF_FFFF), action: onDelete)
        }
    }
}

/// Capture facts, a few quiet lines (Android `DetailInfoCard`). [details] nil while loading.
public struct DetailInfoCard: View {
    let details: PhotoDetails?

    public init(details: PhotoDetails?) { self.details = details }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let d = details {
                if let model = d.cameraModel { Text(verbatim: model) }
                if let lens = d.lensModel { Text(verbatim: lens) }
                Text(verbatim: "\(d.pixelWidth) × \(d.pixelHeight)")
                if let name = d.fileName { Text(verbatim: name) }
            }
        }
        .stageText(StageType.body(size: 13), color: Stage.night.inkSoft)
    }
}

/// The whole-screen detail used by the timeline (Android `PhotoDetailScreen`). Favourite writes the
/// system Photos heart (`MediaLibrary.toggleFavorite`); 封面 writes `AtelierStore.setDayCoverPhoto`.
/// `onDelete` toggles: the caller marks or unmarks the photo in the delete queue.
///
/// **Placeholder layout**: part C builds the real one; the signature is final.
public struct PhotoDetailScreen: View {
    let photo: Photo
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let isMarkedForDelete: Bool
    let onDismiss: () -> Void
    let onKeep: () -> Void
    let onDelete: () -> Void

    public init(photo: Photo, store: AtelierStore, media: MediaServices, sensory: Sensory, isMarkedForDelete: Bool,
                onDismiss: @escaping () -> Void, onKeep: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.photo = photo
        self.store = store
        self.media = media
        self.sensory = sensory
        self.isMarkedForDelete = isMarkedForDelete
        self.onDismiss = onDismiss
        self.onKeep = onKeep
        self.onDelete = onDelete
    }

    private var current: Photo { media.library.photo(id: photo.id) ?? photo }

    private var isCover: Bool {
        let ymd = PhotoCalendar.current.ymd(photo.date)
        return store.dayCoverPhotoID(year: ymd.year, month: ymd.month, day: ymd.day) == photo.id
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Stage.night.bg.color.ignoresSafeArea()
                ZoomableMediaRepresentable(photo: photo, media: media, onDismiss: onDismiss)
                DetailTopInfo(photo: current, byteSize: media.sizes.size(of: photo.id), isCover: isCover, onToggleCover: toggleCover)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * DetailLayout.titleCenterY)
                DetailActionBar(isFavorite: current.isFavorite, isMarkedForDelete: isMarkedForDelete,
                                onFavorite: { Task { _ = try? await media.library.toggleFavorite(photo.id) } },
                                onShare: {}, onKeep: onKeep, onDelete: onDelete)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * DetailLayout.actionBarCenterY)
            }
        }
        .stageAtmosphere(Stage.night)
        .task { _ = await media.sizes.resolve(photo.id) }
    }

    private func toggleCover() {
        let ymd = PhotoCalendar.current.ymd(photo.date)
        if isCover {
            store.clearDayCoverPhoto(year: ymd.year, month: ymd.month, day: ymd.day)
        } else {
            store.setDayCoverPhoto(year: ymd.year, month: ymd.month, day: ymd.day, photoID: photo.id)
        }
    }
}

struct ZoomableMediaRepresentable: UIViewRepresentable {
    let photo: Photo
    let media: MediaServices
    let onDismiss: () -> Void

    func makeUIView(context: Context) -> ZoomableMediaView {
        let view = ZoomableMediaView(photo: photo, media: media)
        view.onDismiss = { _ in onDismiss() }
        return view
    }

    func updateUIView(_ view: ZoomableMediaView, context: Context) {}
}
#endif
