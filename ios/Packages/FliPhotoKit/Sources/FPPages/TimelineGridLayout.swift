#if canImport(UIKit)
import UIKit

/// A grid cell's place, plus whether its badges show.
final class TimelineCellAttributes: UICollectionViewLayoutAttributes {
    nonisolated(unsafe) var badgeAlpha: CGFloat = 1

    override func copy(with zone: NSZone? = nil) -> Any {
        let copy = super.copy(with: zone)
        (copy as? TimelineCellAttributes)?.badgeAlpha = badgeAlpha
        return copy
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TimelineCellAttributes, other.badgeAlpha == badgeAlpha else { return false }
        return super.isEqual(object)
    }
}

/// A month header's place, plus how far it has folded into its one-line form (0 … 1).
final class TimelineHeaderAttributes: UICollectionViewLayoutAttributes {
    nonisolated(unsafe) var compact: CGFloat = 0

    override func copy(with zone: NSZone? = nil) -> Any {
        let copy = super.copy(with: zone)
        (copy as? TimelineHeaderAttributes)?.compact = compact
        return copy
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TimelineHeaderAttributes, other.compact == compact else { return false }
        return super.isEqual(object)
    }
}

/// The timeline grid: each month's square cells under its header, the header pinned to the top
/// while its month scrolls under it. Laid out at one zoom rung — or, while a zoom is going on,
/// between two of them (see ``Blend``).
final class TimelineGridLayout: UICollectionViewLayout {
    /// One rung as laid out.
    struct Level: Equatable {
        var geometry: TimelineGeometry
        var compactHeaders: Bool
        var showsBadges: Bool
    }

    /// One level drawn as a rigid picture: its content scaled by [scale], content (0, 0) at
    /// [origin] on screen.
    struct Placement {
        var level: Level
        var scale: CGFloat
        var origin: CGPoint

        /// Content y at the top of the screen (what the level would be scrolled to).
        var contentTop: CGFloat { -origin.y / max(scale, 0.01) }

        func screen(_ rect: CGRect) -> CGRect {
            CGRect(x: origin.x + rect.minX * scale, y: origin.y + rect.minY * scale,
                   width: rect.width * scale, height: rect.height * scale)
        }
    }

    /// A zoom on screen: both levels around the fingers' size, each a rigid grid scaled about the
    /// photo under the fingers, every cell [mix] of the way from its place in [from] to its
    /// place in [to]. Screen coordinates; the scroll position stays at [hold] for the whole zoom.
    struct Blend {
        var from: Placement
        var to: Placement
        var mix: CGFloat
        /// Cells keep this size (and are scaled by a transform), so nothing re-lays out inside them.
        var baseSide: CGFloat
        var hold: CGFloat
    }

    private(set) var level: Level
    private(set) var blend: Blend?

    init(level: Level) {
        self.level = level
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override class var layoutAttributesClass: AnyClass { TimelineCellAttributes.self }

    /// Shows one rung (ends any zoom).
    func install(_ level: Level) {
        self.level = level
        blend = nil
        invalidateLayout()
    }

    /// Shows a zoom between two rungs.
    func show(_ blend: Blend) {
        self.blend = blend
        invalidateLayout()
    }

    private var viewHeight: CGFloat { collectionView?.bounds.height ?? 0 }

    override var collectionViewContentSize: CGSize {
        let width = level.geometry.width
        guard let blend else { return CGSize(width: width, height: level.geometry.contentHeight) }
        let tallest = max(blend.from.level.geometry.contentHeight, blend.to.level.geometry.contentHeight)
        return CGSize(width: width, height: max(tallest, blend.hold + viewHeight))
    }

    // MARK: Elements

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        if let blend { return blendedElements(blend, in: rect) }
        let geometry = level.geometry
        guard let range = geometry.items(from: rect.minY, to: rect.maxY) else {
            return headers(in: rect)
        }
        var result: [UICollectionViewLayoutAttributes] = []
        result.reserveCapacity(64)
        let badge: CGFloat = level.showsBadges ? 1 : 0
        for section in range.first.section...range.last.section {
            let count = geometry.counts[section]
            guard count > 0 else { continue }
            let low = section == range.first.section ? range.first.item : 0
            let high = section == range.last.section ? range.last.item : count - 1
            guard low <= high else { continue }
            for item in low...high {
                let frame = geometry.itemFrame(section: section, item: item)
                guard frame.intersects(rect) else { continue }
                let attributes = TimelineCellAttributes(forCellWith: IndexPath(item: item, section: section))
                attributes.frame = frame
                attributes.badgeAlpha = badge
                result.append(attributes)
            }
        }
        result.append(contentsOf: headers(in: rect))
        return result
    }

    private func headers(in rect: CGRect) -> [UICollectionViewLayoutAttributes] {
        let geometry = level.geometry
        guard let first = geometry.monthIndex(at: rect.minY) else { return [] }
        var result: [UICollectionViewLayoutAttributes] = []
        var section = first
        while section < geometry.counts.count, geometry.monthStarts[section] <= rect.maxY {
            let attributes = header(section)
            if attributes.frame.intersects(rect) { result.append(attributes) }
            section += 1
        }
        return result
    }

    private func header(_ section: Int) -> TimelineHeaderAttributes {
        let offset = collectionView?.bounds.minY ?? 0
        let attributes = TimelineHeaderAttributes(forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                                  with: IndexPath(item: 0, section: section))
        attributes.frame = level.geometry.headerFrame(section: section, pinnedTo: offset)
        attributes.zIndex = 2
        attributes.compact = level.compactHeaders ? 1 : 0
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        if let blend { return blendedItem(blend, section: indexPath.section, item: indexPath.item) }
        let geometry = level.geometry
        guard geometry.counts.indices.contains(indexPath.section),
              indexPath.item < geometry.counts[indexPath.section] else { return nil }
        let attributes = TimelineCellAttributes(forCellWith: indexPath)
        attributes.frame = geometry.itemFrame(section: indexPath.section, item: indexPath.item)
        attributes.badgeAlpha = level.showsBadges ? 1 : 0
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: String,
                                                       at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard level.geometry.counts.indices.contains(indexPath.section) else { return nil }
        if let blend { return blendedHeader(blend, section: indexPath.section) }
        return header(indexPath.section)
    }

    // MARK: Scrolling

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let bounds = collectionView?.bounds else { return false }
        if newBounds.width != bounds.width { return true }
        return blend == nil && newBounds.minY != bounds.minY
    }

    override func invalidationContext(forBoundsChange newBounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        guard let bounds = collectionView?.bounds, newBounds.width == bounds.width else { return context }
        // Scrolling moves only the pinned headers.
        let geometry = level.geometry
        let top = min(bounds.minY, newBounds.minY)
        let bottom = max(bounds.maxY, newBounds.maxY)
        guard let first = geometry.monthIndex(at: top) else { return context }
        var paths: [IndexPath] = []
        var section = first
        while section < geometry.counts.count, geometry.monthStarts[section] <= bottom {
            paths.append(IndexPath(item: 0, section: section))
            section += 1
        }
        context.invalidateSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader, at: paths)
        return context
    }

    // MARK: Zooming

    private func blendedElements(_ blend: Blend, in rect: CGRect) -> [UICollectionViewLayoutAttributes] {
        let screen = rect.offsetBy(dx: 0, dy: -blend.hold)
        let a = Self.items(of: blend.from, in: screen)
        let b = blend.mix > 0 ? Self.items(of: blend.to, in: screen) : nil
        var result: [UICollectionViewLayoutAttributes] = []
        if let range = Self.union(a, b) {
            result.reserveCapacity(256)
            let counts = blend.from.level.geometry.counts
            for section in range.first.section...range.last.section {
                let count = counts[section]
                guard count > 0 else { continue }
                let low = section == range.first.section ? range.first.item : 0
                let high = section == range.last.section ? range.last.item : count - 1
                guard low <= high else { continue }
                for item in low...high {
                    let shown = blendedFrame(blend, section: section, item: item)
                    guard shown.intersects(screen) else { continue }
                    result.append(cellAttributes(blend, section: section, item: item, shown: shown))
                }
            }
        }
        for section in Self.sections(blend, in: screen) {
            let attributes = blendedHeader(blend, section: section)
            if attributes.frame.offsetBy(dx: 0, dy: -blend.hold).intersects(screen) { result.append(attributes) }
        }
        return result
    }

    /// Cells of a placement that show in a screen rect.
    private static func items(of placement: Placement, in screen: CGRect) -> (first: GridCell, last: GridCell)? {
        let scale = max(placement.scale, 0.01)
        let top = (screen.minY - placement.origin.y) / scale
        let bottom = (screen.maxY - placement.origin.y) / scale
        return placement.level.geometry.items(from: top - 1, to: bottom + 1)
    }

    private static func union(_ a: (first: GridCell, last: GridCell)?,
                              _ b: (first: GridCell, last: GridCell)?) -> (first: GridCell, last: GridCell)? {
        switch (a, b) {
        case let (a?, b?): return (min(a.first, b.first), max(a.last, b.last))
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    private static func sections(_ blend: Blend, in screen: CGRect) -> ClosedRange<Int> {
        var low = Int.max
        var high = Int.min
        for placement in [blend.from, blend.to] {
            let scale = max(placement.scale, 0.01)
            let geometry = placement.level.geometry
            let top = geometry.monthIndex(at: (screen.minY - placement.origin.y) / scale) ?? 0
            let bottom = geometry.monthIndex(at: (screen.maxY - placement.origin.y) / scale) ?? top
            low = min(low, top)
            high = max(high, bottom)
        }
        return low...max(low, high)
    }

    /// Screen frame of a cell in the zoom.
    private func blendedFrame(_ blend: Blend, section: Int, item: Int) -> CGRect {
        let a = blend.from.screen(blend.from.level.geometry.itemFrame(section: section, item: item))
        guard blend.mix > 0 else { return a }
        let b = blend.to.screen(blend.to.level.geometry.itemFrame(section: section, item: item))
        let m = blend.mix
        return CGRect(x: a.minX + (b.minX - a.minX) * m, y: a.minY + (b.minY - a.minY) * m,
                      width: a.width + (b.width - a.width) * m, height: a.height + (b.height - a.height) * m)
    }

    private func cellAttributes(_ blend: Blend, section: Int, item: Int, shown: CGRect) -> TimelineCellAttributes {
        let attributes = TimelineCellAttributes(forCellWith: IndexPath(item: item, section: section))
        let base = max(blend.baseSide, 1)
        attributes.size = CGSize(width: base, height: base)
        attributes.center = CGPoint(x: shown.midX, y: shown.midY + blend.hold)
        let scale = shown.width / base
        attributes.transform = CGAffineTransform(scaleX: scale, y: scale)
        attributes.badgeAlpha = 0
        return attributes
    }

    private func blendedItem(_ blend: Blend, section: Int, item: Int) -> UICollectionViewLayoutAttributes? {
        let counts = blend.from.level.geometry.counts
        guard counts.indices.contains(section), item < counts[section] else { return nil }
        return cellAttributes(blend, section: section, item: item, shown: blendedFrame(blend, section: section, item: item))
    }

    private func blendedHeader(_ blend: Blend, section: Int) -> TimelineHeaderAttributes {
        let a = blend.from.level.geometry.headerFrame(section: section, pinnedTo: blend.from.contentTop)
        let b = blend.to.level.geometry.headerFrame(section: section, pinnedTo: blend.to.contentTop)
        let sa = blend.from.screen(a)
        let sb = blend.to.screen(b)
        let m = blend.mix
        let scale = blend.from.scale + (blend.to.scale - blend.from.scale) * m
        let height = a.height + (b.height - a.height) * m
        let attributes = TimelineHeaderAttributes(forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                                  with: IndexPath(item: 0, section: section))
        attributes.size = CGSize(width: a.width, height: height)
        attributes.center = CGPoint(x: sa.midX + (sb.midX - sa.midX) * m, y: sa.midY + (sb.midY - sa.midY) * m + blend.hold)
        attributes.transform = CGAffineTransform(scaleX: scale, y: scale)
        attributes.zIndex = 2
        let fromCompact: CGFloat = blend.from.level.compactHeaders ? 1 : 0
        let toCompact: CGFloat = blend.to.level.compactHeaders ? 1 : 0
        attributes.compact = fromCompact + (toCompact - fromCompact) * m
        return attributes
    }
}
#endif
