#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import UIKit

final class TimelineCollectionView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let cellID = "photo"
    private static let headerID = "month"

    private struct Anchor {
        let month: PhotoMonth
        let progress: CGFloat
    }

    private struct MonthTitle {
        let string: String
        let heading: NSAttributedString
        let bubbleWidth: CGFloat
    }

    private var input: [Photo] = []
    private var pendingAlbum: TimelineAlbum?
    private var grouping: Task<Void, Never>?
    private var album = TimelineAlbum([])
    private var titles: [MonthTitle] = []
    private var geometry = TimelineGeometry(width: 1, columns: 4, headerHeight: 0, counts: [])
    private var installedWidth: CGFloat = 0
    private var installedTextScale: CGFloat = 0
    private var textScale: CGFloat = 1
    private var installingLayout = false
    private var thumbnails: ThumbnailLoader?
    private var reloadCells = false
    private var onOpenPhoto: ((Photo, CGRect) -> Void)?
    /// Month whose header is pinned to the top once the album is first laid out (burst landing).
    private var focus: PhotoMonth?
    private(set) var landedOnFocus = false
    private var itemIndex: [String: IndexPath] = [:]
    private var hiddenIDs: Set<String> = []
    private var pinnedHeaderHeight: CGFloat = 0
    weak var navigation: TimelineNavigation?
    private var fling: (velocity: CGFloat, elapsed: Double)?
    private lazy var flingDriver = DisplayLinkDriver { [weak self] frame in self?.stepFling(frame.delta) ?? false }

    private let collection = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private let handle = TimelineScrollHandle()
    private let bubble = UILabel()
    private var bubbleWidths: [CGFloat] = []
    private var displayedMonth: Int?
    private var dragStart: CGFloat?
    private var pendingProgress: CGFloat?
    private lazy var seekDriver = DisplayLinkDriver { [weak self] _ in
        guard let self, dragStart != nil else { return false }
        applyPendingSeek()
        return true
    }

    init() {
        super.init(frame: .zero)
        collection.backgroundColor = Stage.paper.bg.uiColor
        collection.accessibilityIdentifier = "timeline.grid"
        collection.contentInsetAdjustmentBehavior = .never
        collection.showsVerticalScrollIndicator = false
        collection.register(TimelineCell.self, forCellWithReuseIdentifier: Self.cellID)
        collection.register(TimelineMonthHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                            withReuseIdentifier: Self.headerID)
        collection.dataSource = self
        collection.delegate = self
        addSubview(collection)

        bubble.backgroundColor = Stage.keep.uiColor
        bubble.textColor = StageColor.white.uiColor
        bubble.textAlignment = .center
        bubble.adjustsFontSizeToFitWidth = true
        bubble.minimumScaleFactor = 0.7
        bubble.clipsToBounds = true
        bubble.isUserInteractionEnabled = false
        bubble.isAccessibilityElement = false
        bubble.isHidden = true
        addSubview(bubble)

        handle.accessibilityIdentifier = "timeline.handle"
        handle.accessibilityLabel = String(localized: "按月快速滚动", bundle: .module)
        handle.adjust = { [weak self] distance in self?.adjustMonth(by: distance) }
        handle.onTouchDown = { [weak self] in self?.collection.stopScrollingAndZooming() }
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragHandle(_:))))
        handle.isHidden = true
        addSubview(handle)
        accessibilityElements = [handle, collection]
    }

    required init?(coder: NSCoder) { nil }

    func update(photos: [Photo], thumbnails: ThumbnailLoader, textScale: CGFloat, focus: PhotoMonth? = nil,
                onOpenPhoto: @escaping (Photo, CGRect) -> Void) {
        self.onOpenPhoto = onOpenPhoto
        if !landedOnFocus, self.focus == nil, let focus { self.focus = focus }
        if input != photos {
            input = photos
            grouping?.cancel()
            pendingAlbum = nil
            if self.focus != nil, !landedOnFocus, photos.count <= Self.synchronousGroupingLimit {
                // The burst needs its landing cells in the first frame; a library this size
                // groups in a few milliseconds.
                pendingAlbum = TimelineAlbum(photos)
                setNeedsLayout()
            } else {
                grouping = Task { [weak self] in
                    let job = Task.detached(priority: .userInitiated) { TimelineAlbum(photos) }
                    let album = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                    guard let self, !Task.isCancelled else { return }
                    self.grouping = nil
                    self.pendingAlbum = album
                    self.setNeedsLayout()
                }
            }
        }
        if self.thumbnails !== thumbnails {
            self.thumbnails = thumbnails
            reloadCells = true
            setNeedsLayout()
        }
        if self.textScale != textScale {
            self.textScale = textScale
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let geometryChanged = pendingAlbum != nil || installedWidth != bounds.width || installedTextScale != textScale
        if geometryChanged {
            let oldAnchor = currentAnchor()
            endSeek()
            installingLayout = true
            collection.frame = bounds
            let changedItems = pendingAlbum != nil || reloadCells || installedTextScale != textScale
            if let pendingAlbum {
                album = pendingAlbum
                self.pendingAlbum = nil
            }
            installedWidth = bounds.width
            installedTextScale = textScale
            installLayout(reloading: changedItems)
            if let focus, !landedOnFocus, !album.sections.isEmpty {
                self.focus = nil
                landedOnFocus = true
                jump(to: geometry.monthStarts[sectionIndex(nearest: focus)])
                collection.layoutIfNeeded()
            } else if let oldAnchor, let index = album.indices[oldAnchor.month] {
                let offset = geometry.monthStarts[index] + geometry.monthHeight(at: index) * oldAnchor.progress
                jump(to: offset)
            }
            installingLayout = false
        } else {
            collection.frame = bounds
            if reloadCells { collection.reloadData() }
        }
        reloadCells = false
        updateHandle()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { endSeek() }
    }

    func tearDown() {
        grouping?.cancel()
        grouping = nil
        flingDriver.stop()
        fling = nil
        endSeek()
        collection.stopScrollingAndZooming()
        for case let cell as TimelineCell in collection.visibleCells { cell.tile.clear() }
        onOpenPhoto = nil
    }

    private func installLayout(reloading: Bool) {
        let numeral = StageType.uiFont(.init(.numeral, size: 25 * textScale))
        let heading = StageType.uiFont(.init(.title, size: 16 * textScale))
        let bubbleFont = StageType.uiFont(.init(.title, size: 14 * textScale))
        let headingHeight = ceil(max(numeral.lineHeight, heading.lineHeight)) + 18
        titles = album.sections.map { section in
            let year = String(section.month.year)
            let month = String(section.month.month)
            let title = String(localized: "\(year) 年 \(month) 月", bundle: .module)
            let attributes: [NSAttributedString.Key: Any] = [.font: heading, .foregroundColor: Stage.paper.ink.uiColor]
            let styled = NSMutableAttributedString(string: title, attributes: attributes)
            let nsTitle = title as NSString
            let yearRange = nsTitle.range(of: year)
            if yearRange.location != NSNotFound {
                styled.addAttribute(.font, value: numeral, range: yearRange)
            }
            let parts = title.ranges(of: month)
            if let range = parts.lazy.map({ NSRange($0, in: title) }).first(where: { NSIntersectionRange($0, yearRange).length == 0 }) {
                styled.addAttributes([.font: numeral, .foregroundColor: Stage.monthColor(section.month.month)
                    .mixed(with: Stage.paper.ink, 0.4).uiColor], range: range)
            }
            let width = ceil((title as NSString).size(withAttributes: [.font: bubbleFont]).width) + 24
            return MonthTitle(string: title, heading: styled, bubbleWidth: width)
        }
        bubbleFontChanged(bubbleFont)
        displayedMonth = nil
        var index: [String: IndexPath] = [:]
        for (section, entry) in album.sections.enumerated() {
            for (item, photo) in entry.photos.enumerated() { index[photo.id] = IndexPath(item: item, section: section) }
        }
        itemIndex = index
        pinnedHeaderHeight = headingHeight
        geometry = TimelineGeometry(width: bounds.width, columns: TimelineGeometry.columns(for: bounds.width),
                                    headerHeight: headingHeight, counts: album.sections.map { $0.photos.count })

        let metrics = geometry
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.contentInsetsReference = .none
        let layout = UICollectionViewCompositionalLayout(sectionProvider: { _, _ in
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(metrics.columns)),
                                                               heightDimension: .fractionalHeight(1)))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                           heightDimension: .absolute(metrics.cellSide)),
                                                         repeatingSubitem: item, count: metrics.columns)
            row.interItemSpacing = .fixed(TimelineGeometry.gap)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = TimelineGeometry.gap
            let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                       heightDimension: .absolute(headingHeight)),
                                                                     elementKind: UICollectionView.elementKindSectionHeader,
                                                                     alignment: .top)
            header.pinToVisibleBounds = true
            header.zIndex = 2
            section.boundarySupplementaryItems = [header]
            return section
        }, configuration: config)

        if reloading { collection.reloadData() }
        collection.setCollectionViewLayout(layout, animated: false)
        collection.layoutIfNeeded()
    }

    private func bubbleFontChanged(_ font: UIFont) {
        bubble.font = font
        let height = ceil(font.lineHeight) + 16
        bubble.layer.cornerRadius = height * 0.5
        bubbleWidths = titles.map { min($0.bubbleWidth, max(1, bounds.width - stageMinimumHitTarget)) }
        bubble.bounds.size.height = height
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { album.sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        album.sections[section].photos.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.cellID, for: indexPath)
        guard let cell = cell as? TimelineCell, let thumbnails else { return cell }
        let photo = album.sections[indexPath.section].photos[indexPath.item]
        cell.configure(photo, thumbnails: thumbnails) { [weak self] cell in
            self?.open(cell)
        }
        cell.tile.alpha = hiddenIDs.contains(photo.id) ? Self.standInAlpha : 1
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? TimelineCell)?.tile.clear()
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // UICollectionView can display a retained cell again without asking for it from the data source.
        guard let cell = cell as? TimelineCell, let thumbnails else { return }
        let photo = album.sections[indexPath.section].photos[indexPath.item]
        cell.tile.configure(photo, thumbnails: thumbnails)
        cell.tile.alpha = hiddenIDs.contains(photo.id) ? Self.standInAlpha : 1
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: Self.headerID, for: indexPath)
        if let header = header as? TimelineMonthHeader {
            let title = titles[indexPath.section]
            header.label.attributedText = title.heading
            header.accessibilityLabel = title.string
            header.setNeedsLayout()
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if let cell = collectionView.cellForItem(at: indexPath) as? TimelineCell { open(cell) }
    }

    private func open(_ cell: TimelineCell) {
        guard let photo = cell.photo, let window = cell.window else { return }
        onOpenPhoto?(photo, cell.convert(cell.bounds, to: window))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !installingLayout { updateHandle() }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        flingDriver.stop()
        fling = nil
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { reportSettledMonth() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { reportSettledMonth() }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { reportSettledMonth() }

    private var maxOffset: CGFloat { max(0, collection.contentSize.height - collection.bounds.height) }
    private var track: CGFloat { max(0, bounds.height - handle.bounds.height - 12) }

    private func currentAnchor() -> Anchor? {
        let offset = collection.contentOffset.y
        guard let index = geometry.monthIndex(at: offset) else { return nil }
        let progress = (offset - geometry.monthStarts[index]) / max(1, geometry.monthHeight(at: index))
        return Anchor(month: album.sections[index].month, progress: min(max(0, progress), 1))
    }

    private func updateHandle() {
        let span = maxOffset
        let hidden = span <= 0 || bounds.height <= handle.bounds.height + 12
        if handle.isHidden != hidden { handle.isHidden = hidden }
        guard !hidden else { return }
        let offset = min(max(collection.contentOffset.y, 0), span)
        let fraction = offset / span
        let centerY = 6 + handle.bounds.height * 0.5 + track * fraction
        let month = offset >= span ? titles.indices.last : geometry.monthIndex(at: offset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        handle.layer.position = CGPoint(x: bounds.width - handle.bounds.width * 0.5, y: centerY)
        if displayedMonth != month, let month {
            displayedMonth = month
            let title = titles[month].string
            handle.accessibilityValue = title
            bubble.text = title
            bubble.bounds.size.width = bubbleWidths[month]
        }
        if !bubble.isHidden {
            let halfHeight = bubble.bounds.height * 0.5
            bubble.layer.position = CGPoint(x: handle.frame.minX - bubble.bounds.width * 0.5,
                                            y: min(max(halfHeight, centerY), bounds.height - halfHeight))
        }
        CATransaction.commit()
    }

    @objc private func dragHandle(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            collection.stopScrollingAndZooming()
            dragStart = collection.contentOffset.y / max(maxOffset, 1)
            bubble.isHidden = false
            updateHandle()
            queueSeek(recognizer)
            seekDriver.start()
        case .changed:
            queueSeek(recognizer)
        case .ended:
            queueSeek(recognizer)
            applyPendingSeek()
            endSeek()
        case .cancelled, .failed:
            endSeek()
        default:
            break
        }
    }

    private func queueSeek(_ recognizer: UIPanGestureRecognizer) {
        guard let dragStart else { return }
        pendingProgress = dragStart + recognizer.translation(in: self).y / max(track, 1)
    }

    private func applyPendingSeek() {
        guard let progress = pendingProgress else { return }
        pendingProgress = nil
        jump(to: progress * maxOffset)
    }

    private func endSeek() {
        if dragStart != nil { seekDriver.stop(); reportSettledMonth() }
        dragStart = nil
        pendingProgress = nil
        bubble.isHidden = true
    }

    private func jump(to offset: CGFloat) {
        let target = CGPoint(x: 0, y: min(max(offset, 0), maxOffset))
        if collection.contentOffset != target { collection.setContentOffset(target, animated: false) }
    }

    private func adjustMonth(by delta: Int) {
        guard let current = displayedMonth else { return }
        let index = current + delta
        guard geometry.monthStarts.indices.contains(index) else { return }
        collection.stopScrollingAndZooming()
        jump(to: geometry.monthStarts[index])
        // Several short months can be visible at the bottom, where contentOffset is clamped.
        displayedMonth = index
        handle.accessibilityValue = titles[index].string
    }
}

// MARK: Burst landing and collapse

extension TimelineCollectionView {
    static let synchronousGroupingLimit = 30_000
    /// A cell under its flying copy: invisible, but still drawn, so taking over costs nothing.
    static let standInAlpha: CGFloat = 0.004

    private func sectionIndex(nearest month: PhotoMonth) -> Int {
        if let index = album.indices[month] { return index }
        // Sections run newest first: the first one not newer than [month].
        let key = month.year * 12 + month.month
        return album.sections.firstIndex { $0.month.year * 12 + $0.month.month <= key } ?? max(0, album.sections.count - 1)
    }

    /// The month in view: the one of the topmost row that shows whole below the pinned header
    /// (the pinned header's month when its rows have all slid under it).
    var topMonth: PhotoMonth? {
        guard !album.sections.isEmpty else { return nil }
        let viewport = cellViewport
        let first = collection.indexPathsForVisibleItems.sorted().first { path in
            guard let frame = collection.layoutAttributesForItem(at: path)?.frame else { return false }
            let shown = frame.intersection(viewport)
            return !shown.isNull && shown.height >= 0.8 * frame.height
        }
        if let first, album.sections.indices.contains(first.section) { return album.sections[first.section].month }
        guard let index = geometry.monthIndex(at: collection.contentOffset.y + 1) else { return nil }
        return album.sections[min(index, album.sections.count - 1)].month
    }

    private func reportSettledMonth() {
        guard let month = topMonth else { return }
        navigation?.onSettledMonth?(month.year, month.month)
    }

    /// Cell frames of [ids] in [space] (laid out or not; nil entries are photos not in the grid).
    func frames(for ids: [String], in space: UIView) -> [String: CGRect] {
        var result: [String: CGRect] = [:]
        for id in ids {
            guard let path = itemIndex[id], let attributes = collection.layoutAttributesForItem(at: path) else { continue }
            result[id] = collection.convert(attributes.frame, to: space)
        }
        return result
    }

    /// Where cells show: the grid's viewport below the pinned month header.
    var cellViewport: CGRect {
        let bounds = collection.bounds
        let header = min(pinnedHeaderHeight, bounds.height)
        return CGRect(x: bounds.minX, y: bounds.minY + header, width: bounds.width, height: bounds.height - header)
    }

    /// Cells (almost) wholly in view, top to bottom.
    func visibleItems(in space: UIView) -> [TimelineVisibleItem] {
        let viewport = cellViewport
        return collection.indexPathsForVisibleItems.sorted().compactMap { path in
            guard let cell = collection.cellForItem(at: path) as? TimelineCell, let photo = cell.photo else { return nil }
            let shown = cell.frame.intersection(viewport)
            guard !shown.isNull, shown.height >= 0.8 * cell.frame.height else { return nil }
            return TimelineVisibleItem(photo: photo, frame: collection.convert(cell.frame, to: space), image: cell.tile.image)
        }
    }

    func visibleRect(in space: UIView) -> CGRect {
        collection.convert(cellViewport, to: space)
    }

    func stopScrolling() {
        flingDriver.stop()
        fling = nil
        collection.setContentOffset(collection.contentOffset, animated: false)
    }

    func setHidden(_ ids: Set<String>) {
        let previous = hiddenIDs
        hiddenIDs = ids
        for case let cell as TimelineCell in collection.visibleCells {
            guard let id = cell.photo?.id else { continue }
            let hidden = ids.contains(id)
            cell.tile.alpha = hidden ? Self.standInAlpha : 1
            if !hidden, previous.contains(id) { cell.tile.fadeInBadge() }
        }
    }

    func seed(_ images: [String: CGImage]) {
        for case let cell as TimelineCell in collection.visibleCells {
            if let id = cell.photo?.id, let image = images[id] { cell.tile.seed(image) }
        }
    }

    /// Debug: a finger flick (a short drag, then UIScrollView's normal deceleration).
    func debugFling(velocity: CGFloat) {
        collection.stopScrollingAndZooming()
        fling = (velocity, 0)
        flingDriver.start()
    }

    private func stepFling(_ delta: Double) -> Bool {
        guard var state = fling else { return false }
        state.elapsed += delta
        let drag = 0.12
        let decay: CGFloat = state.elapsed < drag ? 1 : CGFloat(pow(0.998, (state.elapsed - drag) * 1000))
        let speed = state.velocity * decay
        let next = collection.contentOffset.y + speed * CGFloat(delta)
        let clamped = min(max(next, 0), maxOffset)
        collection.contentOffset = CGPoint(x: 0, y: clamped)
        fling = state
        if clamped != next || abs(speed) < 20 {
            fling = nil
            reportSettledMonth()
            return false
        }
        return true
    }
}

/// A grid cell on screen: what the collapse flies back into the book.
public struct TimelineVisibleItem {
    public let photo: Photo
    /// In the coordinate space that was asked for.
    public let frame: CGRect
    /// The thumbnail the cell shows (already decoded).
    public let image: CGImage?
}

/// Talks to the grid of an expanded book: where its cells are, which month is on top.
@MainActor
public final class TimelineNavigation {
    weak var grid: TimelineCollectionView?
    /// Called when scrolling comes to rest, with the month pinned at the top.
    public var onSettledMonth: ((_ year: Int, _ month: Int) -> Void)?
    /// The collapse button, in window coordinates, once laid out.
    public internal(set) var collapseButtonFrame: CGRect?

    public init() {}

    /// True once the album is laid out with the focus month on top.
    public var isReady: Bool { grid?.landedOnFocus == true }

    public var topMonth: (year: Int, month: Int)? {
        grid?.topMonth.map { ($0.year, $0.month) }
    }

    public func frames(for ids: [String], in space: UIView) -> [String: CGRect] {
        grid?.frames(for: ids, in: space) ?? [:]
    }

    public func visibleItems(in space: UIView) -> [TimelineVisibleItem] {
        grid?.visibleItems(in: space) ?? []
    }

    /// Hides the cells of [ids] while their flying copies stand in for them.
    public func hide(_ ids: Set<String>) { grid?.setHidden(ids) }

    /// Gives cells that have no thumbnail yet the flying copy's image.
    public func seed(_ images: [String: CGImage]) { grid?.seed(images) }

    /// The part of [space] where grid cells show (below the pinned month header).
    public func visibleRect(in space: UIView) -> CGRect? {
        grid?.visibleRect(in: space)
    }

    /// Stops a fling where it is (the grid is about to fold back into the book).
    public func stopScrolling() { grid?.stopScrolling() }

    public func debugFling(velocity: CGFloat) { grid?.debugFling(velocity: velocity) }
}

private final class TimelineCell: UICollectionViewCell {
    let tile = PhotoTileView()
    private(set) var photo: Photo?
    private var open: ((TimelineCell) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(tile)
        isAccessibilityElement = true
        accessibilityTraits = [.button, .image]
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ photo: Photo, thumbnails: ThumbnailLoader, open: @escaping (TimelineCell) -> Void) {
        self.photo = photo
        self.open = open
        accessibilityIdentifier = "timeline.cell.\(photo.id)"
        accessibilityLabel = photo.pageAccessibilityLabel
        tile.configure(photo, thumbnails: thumbnails)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        tile.frame = contentView.bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        photo = nil
        open = nil
        accessibilityIdentifier = nil
        tile.clear()
    }

    override func accessibilityActivate() -> Bool {
        guard let open else { return false }
        open(self)
        return true
    }
}

private final class TimelineMonthHeader: UICollectionReusableView {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Stage.paper.bg.uiColor
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.65
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 16, dy: 0)
    }
}

private final class TimelineScrollHandle: UIView {
    var adjust: ((Int) -> Void)?
    var onTouchDown: (() -> Void)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: stageMinimumHitTarget, height: 64))
        let grip = CALayer()
        grip.frame = CGRect(x: bounds.width - 10, y: 10, width: 6, height: bounds.height - 20)
        grip.backgroundColor = Stage.paper.ink.withAlpha(0.72).cgColor
        grip.borderColor = StageColor.white.cgColor
        grip.borderWidth = 1
        grip.cornerRadius = 3
        layer.addSublayer(grip)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchDown?()
        super.touchesBegan(touches, with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Trackpad and mouse wheel scrolling over the handle scroll the grid underneath; the
        // handle itself is dragged by a finger or a pointer click-and-drag.
        if event?.type == .scroll { return false }
        return super.point(inside: point, with: event)
    }

    override func accessibilityIncrement() { adjust?(1) }
    override func accessibilityDecrement() { adjust?(-1) }
}
#endif
