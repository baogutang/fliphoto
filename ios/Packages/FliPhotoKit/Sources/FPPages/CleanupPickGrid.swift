#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI
import UIKit

/// What the bottom-left corner of a cleanup thumbnail says.
enum PickBadge: Hashable {
    case keep(KeepReason)
    case pending
    case suggested

    var text: String {
        switch self {
        case .keep(.best): String(localized: "留 · 最清晰", bundle: .module)
        case .keep(.favorite): String(localized: "留 · 已收藏", bundle: .module)
        case .keep(.cover): String(localized: "留 · 封面", bundle: .module)
        case .keep(.suggested): String(localized: "留 · 建议保留", bundle: .module)
        case .pending: String(localized: "待删", bundle: .module)
        case .suggested: String(localized: "建议删", bundle: .module)
        }
    }
}

/// How one thumbnail of a cleanup grid looks: [badge] bottom left, [caption] bottom right, a star
/// for favourites, the pick mark top right; [faded] for photos taken out of the picks.
struct PickLook: Hashable {
    var badge: PickBadge?
    var caption: String?
    var favorite = false
    var showsMark = true
    var dimsPicked = true
    var faded = false
    var label: String
}

/// One run of thumbnails with an optional SwiftUI header above it.
struct PickGridSection {
    let id: String
    let header: AnyView?
    let photos: [Photo]
}

/// Columns and touch handling of a cleanup grid.
struct PickGridConfig {
    /// About how wide a thumbnail is kept (``CleanupRules/columns(width:gap:target:minimum:)``).
    var target: CGFloat = CleanupRules.groupCellTarget
    var minimumColumns = 3
    /// Touch and hold, then drag, picks a range (page B); otherwise touch and hold only previews.
    var allowsDragPick = false
    /// Space above the first and below the last row (the review bar floats over the bottom).
    var topInset: CGFloat = 8
    var bottomInset: CGFloat = 120
    /// Gap under each grid section.
    var sectionSpacing: CGFloat = 0
    var contentWidth: CGFloat = 600
    var identifier = "cleanup.grid"
}

/// The thumbnail grid of the cleanup pages (Android `PickThumb` lists), as a collection view: lazy
/// cells on the shared thumbnail pipeline, a tap picks, touch and hold previews, and on page B
/// touch and hold then drag (or click and drag with a trackpad or mouse) picks everything between.
struct CleanupPickGrid: UIViewRepresentable {
    let sections: [PickGridSection]
    let pending: Set<String>
    let thumbnails: ThumbnailLoader
    let config: PickGridConfig
    let look: (Photo, Bool) -> PickLook
    let onTap: (Photo) -> Void
    let onPreview: (Photo) -> Void
    /// Drag picking: the photos to pick and to take out. Never asked to pick a [skipsDragPick] one.
    var onDragPick: ([Photo], [Photo]) -> Void = { _, _ in }
    var skipsDragPick: (Photo) -> Bool = { _ in false }

    func makeUIView(context: Context) -> PickGridView { PickGridView() }

    func updateUIView(_ view: PickGridView, context: Context) {
        view.update(self)
    }

    static func dismantleUIView(_ view: PickGridView, coordinator: ()) { view.tearDown() }
}

private enum PickItem: Hashable {
    case header(String)
    case photo(String)
}

@MainActor
final class PickGridView: UIView, UICollectionViewDelegate, UIGestureRecognizerDelegate {
    private var grid: CleanupPickGrid?
    private var collection: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, PickItem>!
    private var structure: [String] = []
    private var photosByID: [String: Photo] = [:]
    private var headers: [String: AnyView] = [:]
    /// Every photo in page order (drag ranges run across sections).
    private var flat: [Photo] = []
    private var flatIndex: [String: Int] = [:]
    /// Per layout section: a header (true) or a run of thumbnails.
    private var sectionIsHeader: [Bool] = []
    private var laidOutWidth: CGFloat = 0
    private let hold = UILongPressGestureRecognizer()
    private let pointerDrag = UIPanGestureRecognizer()
    private var drag: DragState?
    private var autoScroll: CADisplayLink?
    private var autoSpeed: CGFloat = 0
    private var lastFinger: CGPoint = .zero
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    private struct DragState {
        var anchor: Int
        var current: Int
        var visited: ClosedRange<Int>
        var select: Bool
        var original: [Int: Bool]
        var dragged: Bool
        var start: CGPoint
        var pointer: Bool
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            self?.layoutSection(index, environment: environment)
        }
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.alwaysBounceVertical = true
        collection.keyboardDismissMode = .none
        collection.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collection)
        NSLayoutConstraint.activate([
            collection.leadingAnchor.constraint(equalTo: leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: trailingAnchor),
            collection.topAnchor.constraint(equalTo: topAnchor),
            collection.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let headerCell = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            cell.contentConfiguration = UIHostingConfiguration { self?.headers[id] ?? AnyView(EmptyView()) }
                .margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let photoCell = UICollectionView.CellRegistration<PickCell, String> { [weak self] cell, _, id in
            guard let self, let grid = self.grid, let photo = self.photosByID[id] else { return }
            let picked = grid.pending.contains(photo.id)
            cell.configure(photo, thumbnails: grid.thumbnails, look: grid.look(photo, picked), picked: picked)
            cell.onPreview = { [weak self] in self?.grid?.onPreview(photo) }
        }
        dataSource = UICollectionViewDiffableDataSource<String, PickItem>(collectionView: collection) { view, indexPath, item in
            switch item {
            case .header(let id): view.dequeueConfiguredReusableCell(using: headerCell, for: indexPath, item: id)
            case .photo(let id): view.dequeueConfiguredReusableCell(using: photoCell, for: indexPath, item: id)
            }
        }

        hold.minimumPressDuration = 0.4
        hold.delegate = self
        hold.addTarget(self, action: #selector(held(_:)))
        collection.addGestureRecognizer(hold)
        pointerDrag.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerDrag.allowedScrollTypesMask = []
        pointerDrag.maximumNumberOfTouches = 1
        pointerDrag.delegate = self
        pointerDrag.addTarget(self, action: #selector(pointerDragged(_:)))
        collection.addGestureRecognizer(pointerDrag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func tearDown() {
        stopAutoScroll()
        grid = nil
    }

    // MARK: Data

    func update(_ next: CleanupPickGrid) {
        let previous = grid
        grid = next
        collection.accessibilityIdentifier = next.config.identifier
        collection.contentInset.bottom = next.config.bottomInset
        collection.verticalScrollIndicatorInsets.bottom = next.config.bottomInset
        let dragPick = next.config.allowsDragPick
        pointerDrag.isEnabled = dragPick
        // A trackpad or mouse drag picks here instead of scrolling; two-finger scrolling still scrolls.
        collection.panGestureRecognizer.allowedTouchTypes = dragPick
            ? [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            : [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue),
               NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]

        var shape: [String] = []
        var byID: [String: Photo] = [:]
        var all: [Photo] = []
        var heads: [String: AnyView] = [:]
        for section in next.sections {
            if let header = section.header {
                heads[section.id] = header
                shape.append("h:" + section.id)
            }
            shape.append("g:" + section.id)
            for photo in section.photos {
                byID[photo.id] = photo
                all.append(photo)
                shape.append(photo.id)
            }
        }
        headers = heads
        photosByID = byID
        if shape != structure {
            structure = shape
            flat = all
            var index: [String: Int] = [:]
            index.reserveCapacity(all.count)
            for (offset, photo) in all.enumerated() { index[photo.id] = offset }
            flatIndex = index
            var snapshot = NSDiffableDataSourceSnapshot<String, PickItem>()
            var kinds: [Bool] = []
            for section in next.sections {
                if section.header != nil {
                    kinds.append(true)
                    snapshot.appendSections(["h:" + section.id])
                    snapshot.appendItems([.header(section.id)], toSection: "h:" + section.id)
                }
                kinds.append(false)
                snapshot.appendSections(["g:" + section.id])
                snapshot.appendItems(section.photos.map { .photo($0.id) }, toSection: "g:" + section.id)
            }
            sectionIsHeader = kinds
            dataSource.apply(snapshot, animatingDifferences: false)
        } else {
            refreshVisible()
        }
        if previous?.config.contentWidth != next.config.contentWidth || previous?.config.target != next.config.target {
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    /// Pending state, captions and headers changed: only the visible cells are touched.
    private func refreshVisible() {
        guard let grid else { return }
        for indexPath in collection.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: indexPath), let cell = collection.cellForItem(at: indexPath) else { continue }
            switch item {
            case .header(let id):
                cell.contentConfiguration = UIHostingConfiguration { headers[id] ?? AnyView(EmptyView()) }.margins(.all, 0)
            case .photo(let id):
                guard let photo = photosByID[id], let cell = cell as? PickCell else { continue }
                let picked = grid.pending.contains(id)
                cell.configure(photo, thumbnails: grid.thumbnails, look: grid.look(photo, picked), picked: picked)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != laidOutWidth {
            laidOutWidth = bounds.width
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    // MARK: Layout

    private func layoutSection(_ index: Int, environment: any NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        let config = grid?.config ?? PickGridConfig()
        let kinds = sectionIsHeader
        guard index < kinds.count else { return nil }
        let full: CGFloat = environment.container.effectiveContentSize.width
        let width: CGFloat = min(full, config.contentWidth)
        let side: CGFloat = max(0, ((full - width) / 2).rounded(.down))
        let isFirst = index == 0
        let isLast = index == kinds.count - 1
        if kinds[index] {
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(56))
            let item = NSCollectionLayoutItem(layoutSize: size)
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: isFirst ? config.topInset : 0, leading: side,
                                                            bottom: 0, trailing: side)
            return section
        }
        let gap: CGFloat = 4
        let count = CleanupRules.columns(width: width, gap: gap, target: config.target, minimum: config.minimumColumns)
        let gaps: CGFloat = gap * CGFloat(count - 1)
        let cell: CGFloat = max(1, ((width - gaps) / CGFloat(count)).rounded(.down))
        let itemSize = NSCollectionLayoutSize(widthDimension: .absolute(cell), heightDimension: .absolute(cell))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let rowSize = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .absolute(cell))
        let row = NSCollectionLayoutGroup.horizontal(layoutSize: rowSize, repeatingSubitem: item, count: count)
        row.interItemSpacing = .fixed(gap)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = gap
        let top: CGFloat = isFirst ? config.topInset : 4
        let bottom: CGFloat = isLast ? 0 : config.sectionSpacing
        section.contentInsets = NSDirectionalEdgeInsets(top: top, leading: side, bottom: bottom, trailing: side)
        return section
    }

    // MARK: Taps

    // Highlighting must stay allowed: a collection view only asks about selection after it; the
    // cell draws no highlight of its own.
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .photo(let id) = dataSource.itemIdentifier(for: indexPath), let photo = photosByID[id] {
            grid?.onTap(photo)
        }
        return false
    }

    // MARK: Touch and hold, drag picking

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pointerDrag {
            let location = pointerDrag.location(in: collection)
            let translation = pointerDrag.translation(in: collection)
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            return photoIndex(at: start) != nil
        }
        if gestureRecognizer === hold {
            return photoIndex(at: hold.location(in: collection)) != nil
        }
        return true
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: collection)
        switch gesture.state {
        case .began:
            guard let index = photoIndex(at: location) else { return }
            feedback.impactOccurred()
            beginDrag(at: index, location: location, pointer: false)
            if grid?.config.allowsDragPick == true { collection.panGestureRecognizer.isEnabled = false }
        case .changed:
            guard var state = drag, grid?.config.allowsDragPick == true else { return }
            let moved = hypot(location.x - state.start.x, location.y - state.start.y)
            if !state.dragged && moved < 8 { return }
            state.dragged = true
            drag = state
            follow(location, in: gesture)
        case .ended:
            let state = drag
            endDrag()
            if let state, !state.dragged, state.anchor < flat.count { grid?.onPreview(flat[state.anchor]) }
        default:
            endDrag()
        }
    }

    @objc private func pointerDragged(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: collection)
        switch gesture.state {
        case .began:
            let translation = gesture.translation(in: collection)
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            guard let index = photoIndex(at: start) else { return }
            beginDrag(at: index, location: start, pointer: true)
            drag?.dragged = true
            follow(location, in: gesture)
        case .changed:
            follow(location, in: gesture)
        default:
            endDrag()
        }
    }

    private func beginDrag(at index: Int, location: CGPoint, pointer: Bool) {
        guard let grid, index < flat.count else { return }
        let select = !grid.pending.contains(flat[index].id)
        drag = DragState(anchor: index, current: -1, visited: index...index, select: select, original: [:],
                         dragged: false, start: location, pointer: pointer)
    }

    private func follow(_ location: CGPoint, in gesture: UIGestureRecognizer) {
        lastFinger = gesture.location(in: self)
        reach(location)
        let edge: CGFloat = 72
        let y = lastFinger.y
        let height = bounds.height
        if y < edge {
            autoSpeed = -min(max((edge - y) / edge, 0), 1) * 28
        } else if y > height - edge {
            autoSpeed = min(max((y - (height - edge)) / edge, 0), 1) * 28
        } else {
            autoSpeed = 0
        }
        if autoSpeed != 0 { startAutoScroll() } else { stopAutoScroll() }
    }

    /// The finger is over [location] (collection coordinates): pick the range up to it.
    private func reach(_ location: CGPoint) {
        guard var state = drag, let grid, let index = photoIndex(at: location), index != state.current else { return }
        if state.current == -1 && index == state.anchor && !state.dragged { return }
        state.current = index
        let pending = grid.pending
        var original = state.original
        let targets = CleanupRules.dragPickStates(anchor: state.anchor, current: index, visited: state.visited,
                                                  select: state.select) { i in
            if let known = original[i] { return known }
            let value = i < flat.count && pending.contains(flat[i].id)
            original[i] = value
            return value
        }
        state.visited = min(state.visited.lowerBound, index)...max(state.visited.upperBound, index)
        state.original = original
        drag = state
        var pick: [Photo] = []
        var unpick: [Photo] = []
        for i in targets.keys.sorted() {
            guard i < flat.count, let want = targets[i] else { continue }
            let photo = flat[i]
            // Dragging never picks a favourite (a tap still can); it can take one out.
            if want && grid.skipsDragPick(photo) { continue }
            if want != pending.contains(photo.id) {
                if want { pick.append(photo) } else { unpick.append(photo) }
            }
        }
        if !pick.isEmpty || !unpick.isEmpty {
            UISelectionFeedbackGenerator().selectionChanged()
            grid.onDragPick(pick, unpick)
        }
    }

    private func endDrag() {
        drag = nil
        stopAutoScroll()
        collection.panGestureRecognizer.isEnabled = true
    }

    private func startAutoScroll() {
        guard autoScroll == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(autoScrollStep))
        link.add(to: .main, forMode: .common)
        autoScroll = link
    }

    private func stopAutoScroll() {
        autoScroll?.invalidate()
        autoScroll = nil
        autoSpeed = 0
    }

    @objc private func autoScrollStep() {
        guard drag != nil, autoSpeed != 0 else { return }
        let inset = collection.adjustedContentInset
        let minY: CGFloat = -inset.top
        let maxY: CGFloat = max(minY, collection.contentSize.height + inset.bottom - collection.bounds.height)
        var offset = collection.contentOffset
        let next: CGFloat = min(max(offset.y + autoSpeed, minY), maxY)
        guard next != offset.y else { return }
        offset.y = next
        collection.contentOffset = offset
        reach(convert(lastFinger, to: collection))
    }

    private func photoIndex(at location: CGPoint) -> Int? {
        guard let indexPath = collection.indexPathForItem(at: location),
              case .photo(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return flatIndex[id]
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}

/// One square thumbnail: the photo, dimmed with a red frame when picked, the pick mark, a star
/// for favourites, the badge and the caption.
final class PickCell: UICollectionViewCell {
    private let tile = PhotoTileView(showsDuration: false)
    private let dim = UIView()
    private let mark = UIView()
    private let tick = UIImageView(image: UIImage(systemName: "checkmark"))
    private let star = UIImageView(image: UIImage(systemName: "star.fill"))
    private let badge = PaddedLabel()
    private let caption = PaddedLabel()
    private var look: PickLook?
    private var picked = false
    var onPreview: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 6
        contentView.clipsToBounds = true
        contentView.addSubview(tile)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        dim.layer.borderColor = Stage.delete.uiColor.cgColor
        dim.layer.cornerRadius = 6
        contentView.addSubview(dim)
        star.tintColor = Stage.favorite.uiColor
        star.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        star.contentMode = .center
        star.clipsToBounds = true
        contentView.addSubview(star)
        mark.clipsToBounds = true
        tick.tintColor = .white
        tick.contentMode = .center
        mark.addSubview(tick)
        contentView.addSubview(mark)
        for label in [badge, caption] {
            label.clipsToBounds = true
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.75
            contentView.addSubview(label)
        }
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        tile.clear()
        onPreview = nil
    }

    func configure(_ photo: Photo, thumbnails: ThumbnailLoader, look: PickLook, picked: Bool) {
        tile.configure(photo, thumbnails: thumbnails)
        accessibilityIdentifier = "pick.\(photo.id)"
        guard look != self.look || picked != self.picked else { return }
        self.look = look
        self.picked = picked
        contentView.alpha = look.faded ? 0.5 : 1
        dim.isHidden = !(picked && look.dimsPicked)
        star.isHidden = !look.favorite
        mark.isHidden = !look.showsMark
        tick.isHidden = !picked
        mark.backgroundColor = picked ? Stage.delete.uiColor : UIColor.black.withAlphaComponent(0.13)
        mark.layer.borderColor = UIColor.white.withAlphaComponent(0.92).cgColor
        mark.layer.borderWidth = picked ? 0 : 2
        if let value = look.badge {
            badge.isHidden = false
            badge.text = value.text
            switch value {
            case .keep:
                badge.backgroundColor = Stage.keep.uiColor.withAlphaComponent(0.9)
                badge.textColor = .white
            case .pending:
                badge.backgroundColor = Stage.delete.uiColor
                badge.textColor = .white
            case .suggested:
                badge.backgroundColor = UIColor.white.withAlphaComponent(0.88)
                badge.textColor = Stage.delete.uiColor
            }
        } else {
            badge.isHidden = true
        }
        caption.isHidden = look.caption == nil
        caption.text = look.caption
        caption.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        caption.textColor = .white
        accessibilityLabel = look.label
        accessibilityTraits = picked ? [.button, .selected] : [.button]
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "看大图", bundle: .module)) { [weak self] _ in
                self?.onPreview?()
                return true
            },
        ]
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        tile.frame = bounds
        dim.frame = bounds
        let scale: CGFloat = CleanupRules.thumbScale(bounds.width)
        dim.layer.borderWidth = 3 * scale
        let markSide: CGFloat = 22 * scale
        let inset: CGFloat = 6 * scale
        mark.frame = CGRect(x: bounds.width - markSide - inset, y: inset, width: markSide, height: markSide)
        mark.layer.cornerRadius = markSide / 2
        tick.frame = mark.bounds
        tick.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11 * scale, weight: .bold)
        let starSide: CGFloat = 18 * scale
        let starInset: CGFloat = 5 * scale
        star.frame = CGRect(x: starInset, y: starInset, width: starSide, height: starSide)
        star.layer.cornerRadius = starSide / 2
        star.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10 * scale, weight: .semibold)
        let font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: UIFont.systemFont(ofSize: 11 * scale, weight: .semibold), maximumPointSize: 16 * scale,
            compatibleWith: traitCollection)
        let pad: CGFloat = 5 * scale
        let room: CGFloat = max(0, bounds.width - 2 * pad)
        place(badge, font: font, horizontal: 7 * scale, room: room) { size in
            CGRect(x: pad, y: bounds.height - size.height - pad, width: size.width, height: size.height)
        }
        place(caption, font: font, horizontal: 6 * scale, room: room) { size in
            CGRect(x: bounds.width - size.width - pad, y: bounds.height - size.height - pad, width: size.width, height: size.height)
        }
        if !badge.isHidden, !caption.isHidden, badge.frame.maxX > caption.frame.minX - 2 {
            // Both do not fit side by side: the caption sits above the badge.
            caption.frame.origin.y = badge.frame.minY - caption.frame.height - 3
        }
    }

    private func place(_ label: PaddedLabel, font: UIFont, horizontal: CGFloat, room: CGFloat,
                       frame: (CGSize) -> CGRect) {
        guard !label.isHidden else { return }
        label.font = font
        label.horizontalPadding = horizontal
        let fitted = label.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude))
        let size = CGSize(width: min(room, fitted.width), height: fitted.height)
        label.frame = frame(size)
        label.layer.cornerRadius = size.height / 2
    }
}

/// A label with horizontal padding inside its pill.
final class PaddedLabel: UILabel {
    var horizontalPadding: CGFloat = 6

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let inner = super.sizeThatFits(CGSize(width: max(0, size.width - 2 * horizontalPadding), height: size.height))
        return CGSize(width: inner.width + 2 * horizontalPadding, height: inner.height + 4)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: horizontalPadding, dy: 0))
    }
}
#endif
