#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import os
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
        /// The one-line form of the year-at-a-glance level.
        let compact: NSAttributedString
        let bubbleWidth: CGFloat
    }

    private var input: [Photo] = []
    private var pendingAlbum: TimelineAlbum?
    private var grouping: Task<Void, Never>?
    private var album = TimelineAlbum([])
    private var titles: [MonthTitle] = []
    private var geometry = TimelineGeometry(width: 1, columns: 4, headerHeight: 0, counts: [])
    // Zoom (see the extension below).
    private var ladder = GridZoomLadder(width: 1)
    private var rungLevels: [TimelineGridLayout.Level] = []
    /// The rung on screen when no zoom is going on.
    private var rung = 0
    private var preferredLevel = GridZoomLevel.standard
    private var onZoomLevel: ((GridZoomLevel) -> Void)?
    private var reduceMotion = false
    private var zoomSession: ZoomSession?
    private var pendingPinch: (scale: CGFloat, point: CGPoint)?
    private lazy var zoomDriver = DisplayLinkDriver { [weak self] frame in self?.stepZoom(frame) ?? false }
    private let pinch = UIPinchGestureRecognizer()
    private let pinchRules = PinchRules()
    private weak var fadeSnapshot: UIView?
    private var smallTickets: [String: ThumbnailTicket] = [:]
    /// Burst landing: seconds into the burst while the cells that do not fly fade in, row by row.
    private var revealTime: Double?
    private var debugPinchState: DebugPinch?
    private lazy var debugPinchDriver = DisplayLinkDriver { [weak self] frame in self?.stepDebugPinch(frame) ?? false }
    /// Debug: zoom settling runs this many times slower.
    var debugTimeScale: Double = 1
    private var installedWidth: CGFloat = 0
    private var installedTextScale: CGFloat = 0
    private var textScale: CGFloat = 1
    private var installingLayout = false
    private var forceRelayout = false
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

    private let gridLayout = TimelineGridLayout(level: .init(geometry: TimelineGeometry(width: 1, columns: 4, headerHeight: 0,
                                                                                         counts: []),
                                                              compactHeaders: false, showsBadges: true))
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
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
        pinch.addTarget(self, action: #selector(pinched(_:)))
        pinchRules.scrolling = collection.panGestureRecognizer
        pinchRules.canBegin = { [weak self] in self?.canZoom ?? false }
        pinch.delegate = pinchRules
        collection.addGestureRecognizer(pinch)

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
                zoomLevel: GridZoomLevel, reduceMotion: Bool, onZoomLevel: ((GridZoomLevel) -> Void)?,
                onOpenPhoto: @escaping (Photo, CGRect) -> Void) {
        self.onOpenPhoto = onOpenPhoto
        self.onZoomLevel = onZoomLevel
        self.reduceMotion = reduceMotion
        if zoomLevel != preferredLevel, zoomSession == nil {
            preferredLevel = zoomLevel
            if !rungLevels.isEmpty, ladder.index(of: zoomLevel) != rung { setNeedsLayout(); forceRelayout = true }
        }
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
            || forceRelayout
        if geometryChanged {
            forceRelayout = false
            if zoomSession != nil { endZoomNow() }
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
        zoomDriver.stop()
        debugPinchDriver.stop()
        zoomSession = nil
        for ticket in smallTickets.values { ticket.cancel() }
        smallTickets = [:]
        endSeek()
        collection.stopScrollingAndZooming()
        for case let cell as TimelineCell in collection.visibleCells { cell.tile.clear() }
        onOpenPhoto = nil
    }

    private func installLayout(reloading: Bool) {
        let numeral = StageType.uiFont(.init(.numeral, size: 25 * textScale))
        let heading = StageType.uiFont(.init(.title, size: 16 * textScale))
        let small = StageType.uiFont(.init(.title, size: 12 * textScale))
        let bubbleFont = StageType.uiFont(.init(.title, size: 14 * textScale))
        let headingHeight = ceil(max(numeral.lineHeight, heading.lineHeight)) + 18
        let compactHeight = ceil(small.lineHeight) + 8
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
            let compact = NSAttributedString(string: title, attributes: [.font: small,
                                                                         .foregroundColor: Stage.paper.inkSoft.uiColor])
            let width = ceil((title as NSString).size(withAttributes: [.font: bubbleFont]).width) + 24
            return MonthTitle(string: title, heading: styled, compact: compact, bubbleWidth: width)
        }
        bubbleFontChanged(bubbleFont)
        displayedMonth = nil
        var index: [String: IndexPath] = [:]
        for (section, entry) in album.sections.enumerated() {
            for (item, photo) in entry.photos.enumerated() { index[photo.id] = IndexPath(item: item, section: section) }
        }
        itemIndex = index

        ladder = GridZoomLadder(width: bounds.width)
        let counts = album.sections.map { $0.photos.count }
        let width = bounds.width
        rungLevels = ladder.rungs.map { step in
            let height = step.compactHeaders ? compactHeight : headingHeight
            let geometry = TimelineGeometry(width: width, columns: step.columns, headerHeight: height, counts: counts,
                                            gap: step.gap)
            return TimelineGridLayout.Level(geometry: geometry, compactHeaders: step.compactHeaders,
                                            showsBadges: step.showsBadges)
        }
        rung = ladder.index(of: preferredLevel)
        let level = rungLevels[rung]
        geometry = level.geometry
        pinnedHeaderHeight = level.geometry.headerHeight
        if reloading { collection.reloadData() }
        gridLayout.install(level)
        collection.layoutIfNeeded()
        updateZoomValue()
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
        if cell.onZoom == nil {
            cell.onZoom = { [weak self] cell, delta in self?.zoom(by: delta, around: cell) ?? false }
        }
        prepare(cell, photo: photo)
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
        prepare(cell, photo: photo)
    }

    private func prepare(_ cell: TimelineCell, photo: Photo) {
        let hidden = hiddenIDs.contains(photo.id)
        cell.tile.alpha = hidden ? Self.standInAlpha : 1
        cell.tile.zoomPixels = zoomSession != nil ? smallPixels : nil
        cell.contentView.alpha = hidden ? 1 : revealAlpha(forTop: cell.frame.minY)
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: Self.headerID, for: indexPath)
        if let header = header as? TimelineMonthHeader {
            let title = titles[indexPath.section]
            header.label.attributedText = title.heading
            header.compactLabel.attributedText = title.compact
            header.accessibilityLabel = title.string
            header.reveal = revealAlpha(forTop: header.frame.minY)
            header.setNeedsLayout()
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard zoomSession == nil else { return }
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
        if !decelerate {
            reportSettledMonth()
            prefetchSmallThumbnails()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        reportSettledMonth()
        prefetchSmallThumbnails()
    }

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
            endZoomNow()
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
        endZoomNow()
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

// MARK: Zoom

/// Frame pacing of one zoom, per pair of neighbouring levels it went through (keyed by the
/// bigger level's rung).
struct ZoomFrameStats {
    struct Segment {
        var frames = 0
        var dropped = 0
        var maxInterval = 0.0
        var maxWork = 0.0
    }

    private(set) var segments: [Int: Segment] = [:]
    private(set) var expected = 0.0
    private var last: CFTimeInterval?

    /// [work]: seconds spent in the frame's callback (layout included).
    mutating func record(_ frame: DisplayFrame, work: Double, segment: Int) {
        let duration = frame.targetTimestamp - frame.timestamp
        if duration > 0 { expected = duration }
        var entry = segments[segment] ?? Segment()
        if let last {
            let interval = frame.timestamp - last
            entry.frames += 1
            entry.maxInterval = max(entry.maxInterval, interval)
            if expected > 0, interval > expected * 1.5 {
                let missed = Int((interval / expected).rounded()) - 1
                entry.dropped += max(1, missed)
            }
        }
        entry.maxWork = max(entry.maxWork, work)
        segments[segment] = entry
        last = frame.timestamp
    }
}

extension TimelineCollectionView {
    /// One pinch (or ⌘+ / ⌘− / VoiceOver step) from touch-down until the grid rests on a level.
    struct ZoomSession {
        enum Phase { case pinching, settling }

        var phase = Phase.pinching
        let startRung: Int
        /// The photo under the fingers, and the point of it (0…1 each way) that stays there.
        let anchor: GridCell
        let fraction: CGPoint
        /// Where that point is held on screen (follows the fingers' midpoint up and down).
        var anchorPoint: CGPoint
        /// Log of the anchor cell's side as the fingers ask for it (past the ends too, before the
        /// rubber band).
        var logSide: Double
        var gestureLogSide: Double
        /// The recognizer's scale when this pinch began (it starts a little past 1).
        var gestureScale: CGFloat = 1
        var gestureCentroid: CGPoint
        var gestureAnchor: CGPoint
        var touches: Int
        /// The scroll position, held still for the whole zoom.
        let hold: CGFloat
        /// Cells keep this size while zooming; a transform scales them.
        let baseSide: CGFloat
        /// Reduce Motion: no continuous zoom; the grid cross-fades to the nearest level.
        let reduced: Bool
        var shownRung: Int
        var samples: [(time: Double, logSide: Double)] = []
        /// Which level's layout is shown, in rungs (2.4: cells 40 % of the way from rung 2's places
        /// to rung 3's). It follows [layoutTarget], the level nearest the fingers, in a short
        /// reflow; the size follows the fingers.
        var shown: Double
        var shownSpeed = 0.0
        var layoutTarget: Int
        var target: Int
        var settleStart = 0.0
        var settleGoal = 0.0
        var settleFrom = 0.0
        var settleVelocity = 0.0
        var settleDuration = 0.0
        var dirty = true
        /// Stepped from the keyboard or VoiceOver (announce the result).
        var stepped = false
        var stats = ZoomFrameStats()

        /// d logSide / dt over the last 50 ms (0 when the fingers paused).
        func velocity(at now: Double) -> Double {
            guard let last = samples.last, now - last.time < 0.06 else { return 0 }
            guard let first = samples.first(where: { last.time - $0.time <= 0.05 }), last.time - first.time > 0.008 else {
                return 0
            }
            return (last.logSide - first.logSide) / (last.time - first.time)
        }
    }

    /// A pinch scripted for demos: from scale 1 to [scale] over [duration], at [point].
    struct DebugPinch {
        let scale: CGFloat
        let duration: Double
        let point: CGPoint
        var elapsed = 0.0
    }

    fileprivate static let zoomLog = Logger(subsystem: "app.fliphoto", category: "zoom")
    /// Spring sharpness of the settle: ω = this / duration (critically damped, no overshoot).
    private static let settleSharpness = 8.0
    /// Sharpness of the reflow from one level's layout to the next (ω, per second): ~0.2 s.
    /// After a release it is quicker, so the layout lands with the size (within the settle).
    private static let reflowSharpness = 24.0
    /// Burst landing: cells that do not fly fade in row by row, top row first.
    static let revealStart = 0.20
    static let revealSpread = 0.12
    static let revealFade = 0.08

    fileprivate var canZoom: Bool {
        rungLevels.count > 1 && !album.sections.isEmpty && dragStart == nil && revealTime == nil && window != nil
    }

    /// Pixels a tile asks for while the grid zooms (the smallest level's): no big decodes mid-zoom.
    var smallPixels: CGSize {
        let side = rungLevels.last?.geometry.cellSide ?? 46
        let scale = max(1, traitCollection.displayScale)
        return CGSize(width: side * scale, height: side * scale)
    }

    func updateZoomValue() {
        guard rungLevels.indices.contains(rung) else { return }
        let columns = rungLevels[rung].geometry.columns
        collection.accessibilityValue = String(localized: "每行 \(columns) 张", bundle: .module)
    }

    /// The level on screen (for tests and the keyboard).
    var currentZoomLevel: GridZoomLevel { ladder.rungs.indices.contains(rung) ? ladder.rungs[rung].level : preferredLevel }

    // MARK: Pinch

    @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            beginPinch(at: point, touches: recognizer.numberOfTouches, scale: recognizer.scale)
            pendingPinch = (recognizer.scale, point)
        case .changed:
            pendingPinch = (recognizer.scale, point)
            if var session = zoomSession, recognizer.numberOfTouches != session.touches {
                // A finger lifted or landed: the midpoint jumps, the photo must not.
                session.gestureCentroid = point
                session.gestureAnchor = session.anchorPoint
                session.touches = recognizer.numberOfTouches
                zoomSession = session
            }
        case .ended, .cancelled, .failed:
            if let pending = pendingPinch {
                pendingPinch = nil
                if var session = zoomSession { applyPinch(pending, to: &session, now: CACurrentMediaTime()); zoomSession = session }
            }
            releasePinch()
        default:
            break
        }
    }

    private func beginPinch(at point: CGPoint, touches: Int, scale: CGFloat) {
        if var session = zoomSession {
            // Caught while settling: carry on from what is on screen.
            if session.phase == .settling, !session.reduced {
                let shown = ladder.position(forSide: CGFloat(exp(session.logSide)))
                if shown.overshoot != 0 {
                    let edge = shown.overshoot > 0 ? 0 : rungLevels.count - 1
                    session.logSide = log(Double(rungLevels[edge].geometry.cellSide))
                        + GridZoomLadder.overshoot(forStretch: shown.overshoot)
                }
            }
            session.phase = .pinching
            session.gestureLogSide = session.logSide
            session.gestureScale = scale
            session.gestureCentroid = point
            session.gestureAnchor = session.anchorPoint
            session.touches = touches
            session.samples = []
            session.stepped = false
            zoomSession = session
        } else {
            guard var session = makeSession(at: point, touches: touches, reduced: reduceMotion) else { return }
            session.gestureScale = scale
            zoomSession = session
            if !session.reduced { enterZoom() } else { collection.isScrollEnabled = false }
        }
        zoomDriver.start()
    }

    private func makeSession(at point: CGPoint, touches: Int, reduced: Bool) -> ZoomSession? {
        guard rungLevels.indices.contains(rung), !album.sections.isEmpty else { return nil }
        flingDriver.stop()
        fling = nil
        let offset = min(max(collection.contentOffset.y, 0), maxOffset)
        collection.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        let content = CGPoint(x: point.x, y: point.y + offset)
        guard let item = anchorItem(near: content) else { return nil }
        let frame = geometry.itemFrame(section: item.section, item: item.item)
        let fx = min(max((content.x - frame.minX) / max(frame.width, 1), 0), 1)
        let fy = min(max((content.y - frame.minY) / max(frame.height, 1), 0), 1)
        let anchorPoint = CGPoint(x: frame.minX + fx * frame.width, y: frame.minY + fy * frame.height - offset)
        let logSide = log(Double(geometry.cellSide))
        return ZoomSession(startRung: rung, anchor: item, fraction: CGPoint(x: fx, y: fy), anchorPoint: anchorPoint,
                           logSide: logSide, gestureLogSide: logSide, gestureCentroid: point, gestureAnchor: anchorPoint,
                           touches: touches, hold: offset, baseSide: geometry.cellSide, reduced: reduced,
                           shownRung: rung, shown: Double(rung), layoutTarget: rung, target: rung)
    }

    /// The cell under a content point, or the nearest one in view (over a month header).
    private func anchorItem(near content: CGPoint) -> GridCell? {
        if let item = geometry.item(at: content) { return item }
        var best: GridCell?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for path in collection.indexPathsForVisibleItems {
            let frame = geometry.itemFrame(section: path.section, item: path.item)
            let distance = hypot(frame.midX - content.x, frame.midY - content.y)
            if distance < bestDistance {
                bestDistance = distance
                best = GridCell(section: path.section, item: path.item)
            }
        }
        return best
    }

    /// Hands the grid to the zoom: no scrolling, tiles keep the pictures they have.
    private func enterZoom() {
        collection.isScrollEnabled = false
        let pixels = smallPixels
        for case let cell as TimelineCell in collection.visibleCells { cell.tile.zoomPixels = pixels }
        showZoom()
    }

    private func applyPinch(_ pending: (scale: CGFloat, point: CGPoint), to session: inout ZoomSession, now: Double) {
        let relative = max(pending.scale, 0.01) / max(session.gestureScale, 0.01)
        session.logSide = session.gestureLogSide + log(Double(relative))
        session.anchorPoint = CGPoint(x: session.gestureAnchor.x + pending.point.x - session.gestureCentroid.x,
                                      y: session.gestureAnchor.y + pending.point.y - session.gestureCentroid.y)
        session.samples.append((now, session.logSide))
        if session.samples.count > 12 { session.samples.removeFirst(session.samples.count - 12) }
        session.dirty = true
    }

    private func releasePinch() {
        guard var session = zoomSession, session.phase == .pinching else { return }
        if session.reduced { return finishZoom() }
        let now = CACurrentMediaTime()
        let last = rungLevels.count - 1
        let position = ladder.position(forSide: CGFloat(exp(session.logSide)))
        let velocity = session.velocity(at: now)
        let target: Int
        var start = velocity
        if position.overshoot != 0 {
            // Back from the rubber band: what is shown becomes the start.
            target = position.overshoot > 0 ? 0 : last
            let edge = log(Double(rungLevels[target].geometry.cellSide))
            session.logSide = edge + GridZoomLadder.rubberBand(position.overshoot)
            start = 0
        } else {
            // The ladder wants how fast the cells shrink.
            target = ladder.target(from: position.z, velocity: -velocity)
        }
        let distance = abs(position.z - Double(target)) + abs(position.overshoot)
        settle(&session, to: target, velocity: start, now: now, duration: GridZoomLadder.settleDuration(distance: distance))
        zoomSession = session
        zoomDriver.start()
    }

    private func settle(_ session: inout ZoomSession, to target: Int, velocity: Double, now: Double, duration: Double) {
        session.phase = .settling
        session.target = target
        session.layoutTarget = target
        let goal = log(Double(rungLevels[target].geometry.cellSide))
        let from = session.logSide - goal
        let omega = Self.settleSharpness / duration
        var start = velocity
        if from == 0 || start * from > 0 {
            start = 0
        } else {
            // Toward the level, but never fast enough to pass it (no bounce).
            let limit = omega * abs(from)
            start = start < 0 ? max(start, -limit) : min(start, limit)
        }
        session.settleStart = now
        session.settleGoal = goal
        session.settleFrom = from
        session.settleVelocity = start
        session.settleDuration = duration
        session.dirty = true
    }

    /// Where the settle is at [now] (log side) and its speed; done past its duration.
    private func settlePosition(_ session: ZoomSession, at now: Double) -> (logSide: Double, velocity: Double, done: Bool) {
        let t = (now - session.settleStart) / max(debugTimeScale, 0.01)
        guard t < session.settleDuration else { return (session.settleGoal, 0, true) }
        let omega = Self.settleSharpness / session.settleDuration
        let a = session.settleFrom
        let b = session.settleVelocity + omega * a
        let decay = exp(-omega * max(t, 0))
        let x = (a + b * t) * decay
        let v = (session.settleVelocity - omega * b * t) * decay
        return (session.settleGoal + x, v / max(debugTimeScale, 0.01), false)
    }

    func stepZoom(_ frame: DisplayFrame) -> Bool {
        guard var session = zoomSession else { return false }
        let began = CACurrentMediaTime()
        let now = frame.targetTimestamp
        var sized = false
        switch session.phase {
        case .pinching:
            if let pending = pendingPinch {
                pendingPinch = nil
                applyPinch(pending, to: &session, now: CACurrentMediaTime())
            }
        case .settling:
            let state = settlePosition(session, at: now)
            session.logSide = state.logSide
            session.dirty = true
            sized = state.done
        }
        let last = rungLevels.count - 1
        let position = ladder.position(forSide: CGFloat(exp(session.logSide)))
        let segment = min(max(Int(position.z.rounded(.down)), 0), max(last - 1, 0))
        if session.reduced {
            let nearest = min(max(Int(position.z.rounded()), 0), last)
            if nearest != session.shownRung {
                crossFade(to: nearest, anchor: session.anchor, fraction: session.fraction, screenY: session.anchorPoint.y)
                session.shownRung = nearest
            }
            session.dirty = false
        } else {
            if session.phase == .pinching {
                session.layoutTarget = ladder.layoutRung(at: position.z, overshoot: position.overshoot,
                                                         current: session.layoutTarget)
            }
            if reflow(&session, by: frame.delta / max(debugTimeScale, 0.01)) { session.dirty = true }
            if session.dirty {
                session.dirty = false
                zoomSession = session
                showZoom()
            }
        }
        session.stats.record(frame, work: CACurrentMediaTime() - began, segment: segment)
        zoomSession = session
        let settled = sized && session.shown == Double(session.target)
        if settled || (session.reduced && session.phase == .settling) {
            finishZoom()
            return false
        }
        return true
    }

    /// Moves the shown layout toward its target level (critically damped); true if it moved.
    private func reflow(_ session: inout ZoomSession, by delta: Double) -> Bool {
        let goal = Double(session.layoutTarget)
        let from = session.shown - goal
        guard from != 0 || session.shownSpeed != 0 else { return false }
        let settling = session.phase == .settling
        let quick: Double = 9 / max(session.settleDuration, 0.05)
        let omega: Double = settling ? max(Self.reflowSharpness, quick) : Self.reflowSharpness
        let t = max(delta, 0)
        let b = session.shownSpeed + omega * from
        let decay = exp(-omega * t)
        var x = (from + b * t) * decay
        var v = (session.shownSpeed - omega * b * t) * decay
        if abs(x) < 0.002, abs(v) < 0.05 {
            x = 0
            v = 0
        }
        let last = Double(max(rungLevels.count - 1, 0))
        session.shown = min(max(goal + x, 0), last)
        session.shownSpeed = v
        return true
    }

    /// Lays the grid out for the session as it is now; returns the segment shown.
    @discardableResult
    private func showZoom() -> Int {
        guard let session = zoomSession else { return rung }
        let state = blend(for: session)
        gridLayout.show(state.blend)
        collection.layoutIfNeeded()
        return state.segment
    }

    /// [level] drawn with its cells [side] wide, the anchor's point at the session's place.
    private func placement(_ session: ZoomSession, level: TimelineGridLayout.Level,
                           side: CGFloat) -> TimelineGridLayout.Placement {
        let geometry = level.geometry
        let scale = side / max(geometry.cellSide, 0.01)
        let frame = geometry.itemFrame(section: session.anchor.section, item: session.anchor.item)
        let anchor = CGPoint(x: frame.minX + session.fraction.x * frame.width,
                             y: frame.minY + session.fraction.y * frame.height)
        let origin = GridZoomLadder.origin(anchor: anchor, point: session.anchorPoint, scale: scale,
                                           width: geometry.width, contentHeight: geometry.contentHeight,
                                           viewport: collection.bounds.size)
        return TimelineGridLayout.Placement(level: level, scale: scale, origin: origin)
    }

    private func blend(for session: ZoomSession) -> (blend: TimelineGridLayout.Blend, segment: Int) {
        let last = rungLevels.count - 1
        let asked = CGFloat(exp(session.logSide))
        let position = ladder.position(forSide: asked)
        var side = asked
        if position.overshoot != 0 || last == 0 {
            let edge = position.overshoot > 0 || last == 0 ? 0 : last
            // Pinching, the fingers stretch a rubber band; settling, what is shown relaxes.
            let shown = session.phase == .pinching ? GridZoomLadder.rubberBand(position.overshoot) : position.overshoot
            side = rungLevels[edge].geometry.cellSide * CGFloat(exp(shown))
        }
        let lower = last == 0 ? 0 : min(Int(session.shown.rounded(.down)), last - 1)
        let upper = min(lower + 1, last)
        let mix = CGFloat(min(max(session.shown - Double(lower), 0), 1))
        let from = placement(session, level: rungLevels[lower], side: side)
        let to = placement(session, level: rungLevels[upper], side: side)
        let blend = TimelineGridLayout.Blend(from: from, to: to, mix: upper == lower ? 0 : mix,
                                             baseSide: session.baseSide, hold: session.hold)
        return (blend, lower)
    }

    /// Puts rung [target] on screen at rest, the anchor's point at [screenY].
    private func show(rung target: Int, anchor: GridCell, fraction: CGPoint, screenY: CGFloat) {
        let level = rungLevels[target]
        let frame = level.geometry.itemFrame(section: anchor.section, item: anchor.item)
        let offset = GridZoomLadder.anchoredOffset(cellTop: frame.minY, side: frame.height, fraction: fraction.y,
                                                   screenY: screenY, contentHeight: level.geometry.contentHeight,
                                                   viewportHeight: collection.bounds.height)
        rung = target
        geometry = level.geometry
        pinnedHeaderHeight = level.geometry.headerHeight
        gridLayout.install(level)
        collection.contentOffset = CGPoint(x: 0, y: offset)
        collection.layoutIfNeeded()
    }

    /// Reduce Motion: the grid changes level under a short cross-fade.
    private func crossFade(to target: Int, anchor: GridCell, fraction: CGPoint, screenY: CGFloat) {
        fadeSnapshot?.removeFromSuperview()
        if let snapshot = collection.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = collection.frame
            snapshot.isUserInteractionEnabled = false
            insertSubview(snapshot, aboveSubview: collection)
            fadeSnapshot = snapshot
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                snapshot.alpha = 0
            } completion: { _ in
                snapshot.removeFromSuperview()
            }
        }
        show(rung: target, anchor: anchor, fraction: fraction, screenY: screenY)
    }

    private func finishZoom() {
        guard let session = zoomSession else { return }
        zoomSession = nil
        pendingPinch = nil
        zoomDriver.stop()
        let target = session.reduced ? session.shownRung : session.target
        if !session.reduced {
            show(rung: target, anchor: session.anchor, fraction: session.fraction, screenY: session.anchorPoint.y)
        }
        collection.isScrollEnabled = true
        let badges = rungLevels[target].showsBadges
        for case let cell as TimelineCell in collection.visibleCells {
            cell.tile.zoomPixels = nil
            if badges { cell.tile.fadeInBadge() }
        }
        logZoom(session, to: target)
        landed(at: target, announce: session.stepped)
    }

    /// Ends a zoom at once (the layout is about to change, the grid folds into the book…).
    func endZoomNow() {
        guard var session = zoomSession else { return }
        if session.phase == .pinching {
            pinch.isEnabled = false
            pinch.isEnabled = true
            if !session.reduced {
                let position = ladder.position(forSide: CGFloat(exp(session.logSide)))
                session.target = min(max(Int(position.z.rounded()), 0), rungLevels.count - 1)
            }
        }
        zoomSession = session
        finishZoom()
    }

    private func landed(at target: Int, announce: Bool) {
        let level = ladder.rungs[target].level
        preferredLevel = level
        onZoomLevel?(level)
        updateZoomValue()
        updateHandle()
        reportSettledMonth()
        prefetchSmallThumbnails()
        if announce || UIAccessibility.isVoiceOverRunning, let value = collection.accessibilityValue {
            let message = NSAttributedString(string: value, attributes: [.accessibilitySpeechQueueAnnouncement: true])
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    private func logZoom(_ session: ZoomSession, to target: Int) {
        let from = ladder.rungs[session.startRung].level.rawValue
        let to = ladder.rungs[target].level.rawValue
        let expected = session.stats.expected * 1000
        let kind = session.reduced ? "fade" : (session.stepped ? "step" : "pinch")
        for (segment, entry) in session.stats.segments.sorted(by: { $0.key < $1.key }) {
            let a = ladder.rungs[segment].level.rawValue
            let b = ladder.rungs[min(segment + 1, ladder.count - 1)].level.rawValue
            Self.zoomLog.info("zoom \(kind, privacy: .public) L\(from)->L\(to) segment=L\(a)-L\(b) columns=\(self.rungLevels[segment].geometry.columns) frames=\(entry.frames) dropped=\(entry.dropped) expectedMs=\(expected, format: .fixed(precision: 2)) maxIntervalMs=\(entry.maxInterval * 1000, format: .fixed(precision: 2)) maxWorkMs=\(entry.maxWork * 1000, format: .fixed(precision: 2))")
        }
    }

    // MARK: Keyboard and VoiceOver

    /// One level bigger (-1) or smaller (+1) cells, about [cell] or the middle of the view.
    @discardableResult
    func zoom(by delta: Int, around cell: UICollectionViewCell? = nil) -> Bool {
        guard canZoom || zoomSession != nil else { return false }
        if let session = zoomSession, session.phase == .pinching { return false }
        let current = zoomSession?.target ?? rung
        let target = min(max(current + delta, 0), rungLevels.count - 1)
        guard target != current else { return false }
        let viewport = cellViewport
        var point = CGPoint(x: viewport.midX, y: viewport.midY - collection.contentOffset.y)
        if let cell, zoomSession == nil, cell.superview != nil {
            point = convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), from: cell)
        }
        if reduceMotion {
            endZoomNow()
            guard let session = makeSession(at: point, touches: 0, reduced: true) else { return false }
            crossFade(to: target, anchor: session.anchor, fraction: session.fraction, screenY: session.anchorPoint.y)
            landed(at: target, announce: true)
            return true
        }
        if zoomSession == nil {
            guard let session = makeSession(at: point, touches: 0, reduced: false) else { return false }
            zoomSession = session
            enterZoom()
        }
        guard var session = zoomSession else { return false }
        let now = CACurrentMediaTime()
        let speed = session.phase == .settling ? settlePosition(session, at: now).velocity : 0
        session.stepped = true
        settle(&session, to: target, velocity: speed, now: now, duration: GridZoomLadder.settleDuration(distance: 1))
        zoomSession = session
        zoomDriver.start()
        return true
    }

    // MARK: Small thumbnails

    /// Loads small thumbnails of what the smallest level would show around the middle of the
    /// view, so a pinch toward it finds pictures for the cells that come in.
    func prefetchSmallThumbnails() {
        guard let thumbnails, zoomSession == nil, window != nil, rungLevels.count > 1, rung < rungLevels.count - 1,
              let level = rungLevels.last else { return }
        let height = collection.bounds.height
        let middle = CGPoint(x: bounds.midX, y: collection.contentOffset.y + height / 2)
        guard let item = anchorItem(near: middle) else { return }
        let frame = level.geometry.itemFrame(section: item.section, item: item.item)
        let offset = GridZoomLadder.anchoredOffset(cellTop: frame.minY, side: frame.height, fraction: 0.5,
                                                   screenY: height / 2, contentHeight: level.geometry.contentHeight,
                                                   viewportHeight: height)
        guard let range = level.geometry.items(from: offset, to: offset + height) else { return }
        var wanted: [String: Bool] = [:]
        for section in range.first.section...range.last.section {
            let photos = album.sections[section].photos
            guard !photos.isEmpty else { continue }
            let low = section == range.first.section ? range.first.item : 0
            let high = section == range.last.section ? min(range.last.item, photos.count - 1) : photos.count - 1
            guard low <= high else { continue }
            for index in low...high { wanted[photos[index].id] = true }
        }
        for (id, ticket) in smallTickets where wanted[id] == nil { ticket.cancel() }
        smallTickets = smallTickets.filter { wanted[$0.key] != nil }
        let pixels = smallPixels
        for id in wanted.keys where smallTickets[id] == nil {
            smallTickets[id] = thumbnails.request(id, pixelSize: pixels) { _, _ in }
        }
    }

    // MARK: Burst landing

    /// How far a cell or header whose top is at [top] (content coordinates) has faded in.
    func revealAlpha(forTop top: CGFloat) -> CGFloat {
        guard let time = revealTime else { return 1 }
        let viewport = cellViewport
        let pitch = max(geometry.rowPitch, 1)
        let rows = max(1, Int(ceil(viewport.height / pitch)))
        let row = min(max(Int(floor((top - viewport.minY + 1) / pitch)), 0), rows - 1)
        let share = rows > 1 ? Double(row) / Double(rows - 1) : 0
        let start = Self.revealStart + Self.revealSpread * share
        let shown = min(max((time - start) / Self.revealFade, 0), 1)
        // Never quite 0: the cell stays composited, so it costs nothing to show.
        return max(CGFloat(shown), Self.standInAlpha)
    }

    /// Burst landing: [time] seconds into the burst (nil: everything shown).
    func setReveal(_ time: Double?) {
        guard time != revealTime else { return }
        revealTime = time
        for case let cell as TimelineCell in collection.visibleCells {
            let hidden = cell.photo.map { hiddenIDs.contains($0.id) } ?? false
            cell.contentView.alpha = hidden ? 1 : revealAlpha(forTop: cell.frame.minY)
        }
        for case let header as TimelineMonthHeader in collection.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            header.reveal = revealAlpha(forTop: header.frame.minY)
        }
    }

    // MARK: Debug

    /// Debug: a scripted pinch through the real zoom path (demos; settling slowed by
    /// ``debugTimeScale``).
    func debugPinch(to scale: CGFloat, duration: Double, at point: CGPoint? = nil) {
        guard zoomSession == nil || zoomSession?.phase == .settling else { return }
        let viewport = cellViewport
        let at = point ?? CGPoint(x: viewport.midX, y: viewport.midY - collection.contentOffset.y)
        debugPinchState = DebugPinch(scale: scale, duration: duration * max(debugTimeScale, 0.01), point: at)
        beginPinch(at: at, touches: 2, scale: 1)
        pendingPinch = (1, at)
        debugPinchDriver.start()
    }

    /// The pinch scale from the level on screen to [level]'s cells.
    func debugScale(to level: GridZoomLevel) -> CGFloat? {
        guard rungLevels.indices.contains(rung) else { return nil }
        let target = rungLevels[ladder.index(of: level)].geometry.cellSide
        return target / rungLevels[rung].geometry.cellSide
    }

    func stepDebugPinch(_ frame: DisplayFrame) -> Bool {
        guard var state = debugPinchState, zoomSession != nil else { return false }
        state.elapsed += frame.delta
        let x = min(state.elapsed / max(state.duration, 0.01), 1)
        // Ease in and out in the log of the scale, like fingers that speed up and slow down.
        let eased = x * x * (3 - 2 * x)
        let scale = CGFloat(exp(log(Double(state.scale)) * eased))
        pendingPinch = (scale, state.point)
        debugPinchState = state
        if x >= 1 {
            debugPinchState = nil
            if var session = zoomSession, let pending = pendingPinch {
                pendingPinch = nil
                applyPinch(pending, to: &session, now: CACurrentMediaTime())
                zoomSession = session
            }
            releasePinch()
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
    /// The grid is an expanded book (its back button folds it back); otherwise the plain timeline.
    public let collapsesIntoBook: Bool
    /// Called when scrolling comes to rest, with the month pinned at the top.
    public var onSettledMonth: ((_ year: Int, _ month: Int) -> Void)?
    /// The collapse button, in window coordinates, once laid out.
    public internal(set) var collapseButtonFrame: CGRect?

    public init(collapsesIntoBook: Bool = true) {
        self.collapsesIntoBook = collapsesIntoBook
    }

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

    /// Stops a fling (or a zoom) where it is (the grid is about to fold back into the book).
    public func stopScrolling() { grid?.stopScrolling() }

    /// Burst landing: [time] seconds into the burst, the cells that do not fly fading in row by
    /// row; nil shows everything.
    public func reveal(at time: Double?) { grid?.setReveal(time) }

    /// One zoom level bigger (-1) or smaller (+1) cells (⌘+ / ⌘−). False when there is none.
    @discardableResult
    public func zoom(by delta: Int) -> Bool { grid?.zoom(by: delta) ?? false }

    /// Debug: a scripted pinch to [level] (a little past it, [overshoot]) over [duration]
    /// seconds, everything [slow] times slower.
    public func debugPinch(to level: GridZoomLevel, overshoot: CGFloat = 1.04, duration: Double, slow: Double = 1) {
        guard let grid, let scale = grid.debugScale(to: level) else { return }
        grid.debugTimeScale = slow
        let past = scale < 1 ? scale / overshoot : scale * overshoot
        grid.debugPinch(to: past, duration: duration)
    }

    /// The level the grid shows (nil before it is laid out).
    public var zoomLevel: GridZoomLevel? { grid?.currentZoomLevel }

    public func debugFling(velocity: CGFloat) { grid?.debugFling(velocity: velocity) }
}

private final class TimelineCell: UICollectionViewCell {
    let tile = PhotoTileView()
    private(set) var photo: Photo?
    private var open: ((TimelineCell) -> Void)?
    /// Steps the grid's zoom (VoiceOver's 放大 / 缩小): -1 bigger cells, +1 smaller.
    var onZoom: ((TimelineCell, Int) -> Bool)?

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

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        if let attributes = layoutAttributes as? TimelineCellAttributes { tile.setBadgeAlpha(attributes.badgeAlpha) }
    }

    /// The layout decides every cell's size.
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes)
        -> UICollectionViewLayoutAttributes { layoutAttributes }

    override func prepareForReuse() {
        super.prepareForReuse()
        photo = nil
        open = nil
        accessibilityIdentifier = nil
        contentView.alpha = 1
        tile.clear()
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard onZoom != nil else { return nil }
            let bigger = UIAccessibilityCustomAction(name: String(localized: "放大", bundle: .module)) { [weak self] _ in
                guard let self, let onZoom = self.onZoom else { return false }
                return onZoom(self, -1)
            }
            let smaller = UIAccessibilityCustomAction(name: String(localized: "缩小", bundle: .module)) { [weak self] _ in
                guard let self, let onZoom = self.onZoom else { return false }
                return onZoom(self, 1)
            }
            return [bigger, smaller]
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        guard let open else { return false }
        open(self)
        return true
    }
}

private final class TimelineMonthHeader: UICollectionReusableView {
    let label = UILabel()
    /// The one-line form on the year-at-a-glance level.
    let compactLabel = UILabel()
    private let content = UIView()
    /// Burst landing: the header fades in with its row.
    var reveal: CGFloat {
        get { content.alpha }
        set { content.alpha = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Stage.paper.bg.uiColor
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.65
        compactLabel.adjustsFontSizeToFitWidth = true
        compactLabel.minimumScaleFactor = 0.8
        compactLabel.alpha = 0
        content.isUserInteractionEnabled = false
        content.addSubview(label)
        content.addSubview(compactLabel)
        addSubview(content)
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    required init?(coder: NSCoder) { nil }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        guard let attributes = layoutAttributes as? TimelineHeaderAttributes else { return }
        label.alpha = 1 - attributes.compact
        compactLabel.alpha = attributes.compact
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes)
        -> UICollectionViewLayoutAttributes { layoutAttributes }

    override func prepareForReuse() {
        super.prepareForReuse()
        content.alpha = 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.frame = bounds
        label.frame = bounds.insetBy(dx: 16, dy: 0)
        compactLabel.frame = bounds.insetBy(dx: 12, dy: 0)
    }
}

/// When the grid's pinch may start: with the scroll view's pan (which it then stops), and not
/// while the month handle is dragged.
private final class PinchRules: NSObject, UIGestureRecognizerDelegate {
    weak var scrolling: UIGestureRecognizer?
    var canBegin: (() -> Bool)?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { canBegin?() ?? false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === scrolling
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
