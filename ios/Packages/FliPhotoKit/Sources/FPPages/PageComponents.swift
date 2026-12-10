#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI
import UIKit

struct PaperPage<Content: View>: View {
    var upright = false
    @ViewBuilder var content: (StageLayout) -> Content

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presentedOrientation: StageOrientation?
    @State private var hiddenForRotation = false

    var body: some View {
        let requested = upright ? orientation : .portrait
        let turn = reduceMotion ? (presentedOrientation ?? requested) : requested
        // SwiftUI sizes this reader inside the window's safe area, including the keyboard.
        // Turn that rectangle so the content still clears the hardware edges.
        GeometryReader { proxy in
            let layout = StageLayout(size: proxy.size).rotated(for: turn)
            StageUpright(turn) {
                content(layout)
                    .frame(width: layout.width, height: layout.height)
                    .environment(\.stageLayout, layout)
            }
            .opacity(reduceMotion && hiddenForRotation ? 0 : 1)
            .allowsHitTesting(!hiddenForRotation || !reduceMotion)
            .accessibilityHidden(hiddenForRotation && reduceMotion)
        }
        .task(id: RotationChange(orientation: requested, reduceMotion: reduceMotion)) {
            guard reduceMotion, let presentedOrientation, presentedOrientation != requested else {
                presentedOrientation = requested
                hiddenForRotation = false
                return
            }
            let duration = Stage.Motion.transitionMin
            withAnimation(.easeOut(duration: duration)) { hiddenForRotation = true }
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self.presentedOrientation = requested
            withAnimation(.easeIn(duration: duration)) { hiddenForRotation = false }
        }
        .background { PaperBackdrop().ignoresSafeArea() }
        .stageAtmosphere(Stage.paper)
    }

    private struct RotationChange: Equatable {
        let orientation: StageOrientation
        let reduceMotion: Bool
    }
}

extension StageLayout {
    var pagesContentWidth: CGFloat {
        let limit: CGFloat = switch sizeClass {
        case .phone: 600
        case .medium: 760
        case .large: 960
        }
        return min(width, limit)
    }

    var pagesGutter: CGFloat { min(max(u(0.04), 12), 28) }
}

struct PageBackButton: View {
    let action: () -> Void

    var body: some View {
        StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module), action: action)
    }
}

struct SpineColorPicker: View {
    let color: BookSpineColor
    let width: CGFloat
    let onSelect: (BookSpineColor) -> Void

    var body: some View {
        let columns = width >= stageMinimumHitTarget * 8 ? 8 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: stageMinimumHitTarget), spacing: 0), count: columns), spacing: 0) {
            ForEach(BookSpineColor.allCases, id: \.self) { option in
                Button {
                    onSelect(option)
                } label: {
                    Circle()
                        .fill(Stage.spine(option).color)
                        .frame(width: 24, height: 24)
                        .padding(4)
                        .overlay {
                            if option == color {
                                Circle().strokeBorder(Stage.paper.ink.color, lineWidth: 2)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: stageMinimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("书脊色：\(option.pageLabel)", bundle: .module))
                .accessibilityAddTraits(option == color ? .isSelected : [])
            }
        }
    }
}

private extension BookSpineColor {
    var pageLabel: String {
        switch self {
        case .saffron: String(localized: "暖黄", bundle: .module)
        case .vermilion: String(localized: "朱红", bundle: .module)
        case .meadow: String(localized: "森绿", bundle: .module)
        case .cobalt: String(localized: "钴蓝", bundle: .module)
        case .iris: String(localized: "鸢尾", bundle: .module)
        case .tangerine: String(localized: "橘橙", bundle: .module)
        case .rose: String(localized: "绯红", bundle: .module)
        case .obsidian: String(localized: "曜黑", bundle: .module)
        }
    }
}

struct PageSelectionMark: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.52, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Stage.selected.color, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

struct PhotoPickGrid: View {
    let photos: [Photo]
    let selectedIDs: Set<String>
    let thumbnails: ThumbnailLoader
    let onPick: (Photo) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 4), spacing: 3) {
            ForEach(photos) { photo in
                let selected = selectedIDs.contains(photo.id)
                Button {
                    onPick(photo)
                } label: {
                    PhotoTile(photo: photo, thumbnails: thumbnails)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 4))
                        .overlay(alignment: .topTrailing) {
                            if selected { PageSelectionMark(size: 22).padding(4) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: photo.pageAccessibilityLabel))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

extension Photo {
    var pageAccessibilityLabel: String {
        let day = date.formatted(date: .abbreviated, time: .shortened)
        if isVideo {
            return String(localized: "视频，\(day)，时长 \(StageFormat.duration(duration))", bundle: .module)
        }
        return String(localized: "照片，\(day)", bundle: .module)
    }
}

private struct PhotoTile: UIViewRepresentable {
    let photo: Photo
    let thumbnails: ThumbnailLoader

    func makeUIView(context: Context) -> PhotoTileView { PhotoTileView() }

    func updateUIView(_ view: PhotoTileView, context: Context) {
        view.configure(photo, thumbnails: thumbnails)
    }

    static func dismantleUIView(_ view: PhotoTileView, coordinator: ()) { view.clear() }
}

/// A fixed layer for thumbnail delivery. The same view backs reusable timeline cells and picker tiles.
final class PhotoTileView: UIView {
    private var photo: Photo?
    private var thumbnails: ThumbnailLoader?
    private var ticket: ThumbnailTicket?
    private var bucket: Int?
    private var requestGeneration = 0
    private let thumbnail = CALayer()
    private let videoDuration = UILabel()
    private let showsDuration: Bool
    /// The grid hides badges on small cells and while it zooms.
    private var badgeAlpha: CGFloat = 1

    /// While the grid zooms the tile is scaled by a transform: it keeps the picture it has and
    /// only asks for one (at [zoomPixels]) if it has none. Back to normal, it asks for its size.
    var zoomPixels: CGSize? {
        didSet {
            if zoomPixels == nil, oldValue != nil { setNeedsLayout() }
        }
    }

    init(showsDuration: Bool = true) {
        self.showsDuration = showsDuration
        super.init(frame: .zero)
        backgroundColor = Stage.paper.inkFaint.withAlpha(0.25).uiColor
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        thumbnail.contentsGravity = .resizeAspectFill
        layer.addSublayer(thumbnail)
        clipsToBounds = true
        videoDuration.textAlignment = .center
        videoDuration.textColor = StageColor.white.uiColor
        videoDuration.backgroundColor = StageColor.black.withAlpha(0.68).uiColor
        videoDuration.adjustsFontSizeToFitWidth = true
        videoDuration.minimumScaleFactor = 0.7
        videoDuration.clipsToBounds = true
        addSubview(videoDuration)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ photo: Photo, thumbnails: ThumbnailLoader) {
        guard self.photo != photo || self.thumbnails !== thumbnails else { return }
        clear()
        self.photo = photo
        self.thumbnails = thumbnails
        videoDuration.text = photo.isVideo ? StageFormat.duration(photo.duration) : nil
        videoDuration.isHidden = !photo.isVideo || !showsDuration
        setNeedsLayout()
    }

    /// Fades the duration badge in: the tile has just taken over from a flying copy without one.
    func fadeInBadge() {
        guard !videoDuration.isHidden, badgeAlpha > 0 else { return }
        videoDuration.alpha = 0
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.videoDuration.alpha = self.badgeAlpha
        }
    }

    /// Shows or hides the badges (at once).
    func setBadgeAlpha(_ alpha: CGFloat) {
        guard alpha != badgeAlpha else { return }
        badgeAlpha = alpha
        videoDuration.layer.removeAllAnimations()
        videoDuration.alpha = alpha
    }

    /// The thumbnail on screen right now.
    var image: CGImage? {
        guard let contents = thumbnail.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    /// Shows [image] (the same photo, already decoded elsewhere) until the tile's own delivery.
    func seed(_ image: CGImage) {
        guard thumbnail.contents == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbnail.contents = image
        CATransaction.commit()
    }

    func clear() {
        stopRequest()
        photo = nil
        thumbnails = nil
        thumbnail.contents = nil
        videoDuration.isHidden = true
    }

    private func stopRequest() {
        requestGeneration &+= 1
        ticket?.cancel()
        ticket = nil
        bucket = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopRequest()
        } else {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbnail.frame = bounds
        CATransaction.commit()
        if !videoDuration.isHidden {
            let base = StageType.uiFont(.init(.body, size: 11))
            videoDuration.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: base, maximumPointSize: 19,
                                                                                 compatibleWith: traitCollection)
            let textSize = videoDuration.sizeThatFits(bounds.size)
            let width = min(max(0, bounds.width - 8), textSize.width + 12)
            let height = min(max(0, bounds.height - 8), textSize.height + 4)
            videoDuration.frame = CGRect(x: bounds.width - width - 4, y: bounds.height - height - 4, width: width, height: height)
            videoDuration.layer.cornerRadius = height / 2
        }
        guard window != nil, let photo, let thumbnails, !bounds.isEmpty else { return }
        if zoomPixels != nil, thumbnail.contents != nil { return }
        let scale = max(1, traitCollection.displayScale)
        let pixels = zoomPixels ?? CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let size = ThumbnailSize.bucket(for: pixels)
        guard size != bucket else { return }
        stopRequest()
        bucket = size
        let generation = requestGeneration
        ticket = thumbnails.request(photo.id, pixelSize: pixels) { [weak self] image, _ in
            guard let self, self.requestGeneration == generation else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.thumbnail.contents = image
            CATransaction.commit()
        }
    }
}
#endif
