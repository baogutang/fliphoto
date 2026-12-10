#if canImport(UIKit)
import CoreGraphics
import FPCore

/// One photo on the open spread, where the reader sees it. The burst into the grid starts its
/// flying copies here, and the collapse lands them here.
public struct BookBurstCell {
    public let photo: Photo
    public let day: Int
    /// Photos on that day (the cell shows one of them).
    public let count: Int
    /// Centre in window coordinates.
    public let center: CGPoint
    /// Size along the book's own axes (perspective bounding box of the photo area).
    public let size: CGSize
    /// Rotation of the book on screen: 0 upright, ±π/2 for a phone held sideways.
    public let angle: Double
    /// The photo as already decoded for this cell (thumbnail cache), if it is still in memory.
    public let image: CGImage?
    /// The cell exactly as the page draws it (date and badges included), cropped from the
    /// installed spread raster (both halves for a cell across the spine); nil until the page
    /// has its photos.
    public let face: CGImage?
}

public struct BookBurstSnapshot {
    /// 0 = cover.
    public let page: Int
    public let month: MonthSpread?
    /// The open spread at rest, in window coordinates.
    public let spreadBounds: CGRect
    /// Every day of the month that has photos.
    public let cells: [BookBurstCell]
}

extension BookState {
    /// Geometry and pixels of the open spread for the burst. Nil while a page is turning or the
    /// book is not on screen.
    public func burstSnapshot() -> BookBurstSnapshot? {
        (engine as? BookEngineView)?.burstSnapshot()
    }

    /// Whether the open month already shows its photos (the collapse waits briefly for it).
    public var showsPhotos: Bool {
        (engine as? BookEngineView)?.showsPhotos ?? false
    }

    /// Leaves empty slots where the photos of [days] sit while their copies are in the air.
    public func liftPhotos(days: Set<Int>) {
        let engine = engine as? BookEngineView
        if days.isEmpty { engine?.clearLift() } else { engine?.lift(days: days) }
    }
}
#endif
