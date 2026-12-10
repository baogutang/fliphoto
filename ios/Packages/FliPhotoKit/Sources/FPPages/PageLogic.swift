import FPCore
import Foundation

struct PhotoMonth: Hashable, Sendable {
    let year: Int
    let month: Int

    init(_ date: Date, calendar: PhotoCalendar) {
        let parts = calendar.ymd(date)
        year = parts.year
        month = parts.month
    }

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }
}

struct CoverDraft {
    let original: BookCoverConfig
    var spine: BookSpineColor
    private(set) var selected: Photo
    private(set) var pinned: Photo
    private(set) var candidates: [Photo] = []
    private var shown: Set<String> = []
    private var batch = 0
    private var defaultID: String
    private static let candidateCount = 5

    init(book: BookCollection, config: BookCoverConfig) {
        original = config
        spine = config.spineColor
        selected = book.coverPhoto(config)
        pinned = selected
        defaultID = book.defaultCover.id
        refill(from: book.photos)
    }

    func configuration(defaultCover: Photo) -> BookCoverConfig {
        var result = original
        result.spineColor = spine
        result.customPhotoID = selected.id == defaultCover.id ? nil : selected.id
        return result
    }

    func canRefresh(in photos: [Photo]) -> Bool {
        let visible = Set(([pinned] + candidates).map(\.id))
        return Self.pool(from: photos, keeping: selected.id).contains { !visible.contains($0.id) }
    }

    mutating func refresh(from photos: [Photo]) {
        pinned = selected
        batch += 1
        refill(from: photos)
    }

    mutating func select(_ photo: Photo, custom: Bool = false, from photos: [Photo]) {
        selected = photo
        if custom, pinned.id != photo.id {
            pinned = photo
            refill(from: photos)
        }
    }

    mutating func updateBook(_ book: BookCollection) {
        var updated = original
        updated.customPhotoID = selected.id == defaultID ? nil : selected.id
        defaultID = book.defaultCover.id
        selected = book.coverPhoto(updated)
        pinned = selected
        refill(from: book.photos)
    }

    private mutating func refill(from photos: [Photo]) {
        let pool = Self.pool(from: photos, keeping: pinned.id)
        let lastBatch = Set(candidates.map(\.id))
        let fresh = pool.filter { !shown.contains($0.id) }
        var picks = Array(Self.rank(fresh, seed: batch).prefix(Self.candidateCount))
        if picks.count < Self.candidateCount {
            let previous = pool.filter { shown.contains($0.id) && !lastBatch.contains($0.id) }
            picks += Self.rank(previous, seed: batch).prefix(Self.candidateCount - picks.count)
        }
        if picks.count < Self.candidateCount {
            let recent = pool.filter { lastBatch.contains($0.id) }
            picks += Self.rank(recent, seed: batch).prefix(Self.candidateCount - picks.count)
        }
        candidates = picks
        shown.formUnion(candidates.map(\.id))
    }

    private static func pool(from photos: [Photo], keeping pinnedID: String) -> [Photo] {
        var seen = Set<String>()
        let stills = photos.filter { !$0.isVideo && $0.id != pinnedID && seen.insert($0.id).inserted }
        let ordinary = stills.filter { !$0.isScreenshot }
        return ordinary.count >= candidateCount ? ordinary : stills
    }

    private static func rank(_ pool: [Photo], seed: Int) -> [Photo] {
        let calendar = PhotoCalendar.current
        var groups: [PhotoMonth: [(photo: Photo, score: Double)]] = [:]
        for photo in pool {
            let photoHash = photo.id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
                ($0 ^ UInt64($1)) &* 1_099_511_628_211
            }
            // Seeded variation within the Android score range.
            var bits = photoHash &+ UInt64(seed) &* 0x9E3779B97F4A7C15
            bits = (bits ^ (bits >> 30)) &* 0xBF58476D1CE4E5B9
            bits = (bits ^ (bits >> 27)) &* 0x94D049BB133111EB
            let jitter = Double((bits ^ (bits >> 31)) >> 11) / 9_007_199_254_740_992 * 0.7
            let score = (photo.isFavorite ? 1.0 : 0) + min(max(photo.megapixels, 0), 12) / 12 * 0.8 + jitter
            groups[PhotoMonth(photo.date, calendar: calendar), default: []].append((photo, score))
        }
        let precedes: ((photo: Photo, score: Double), (photo: Photo, score: Double)) -> Bool = {
            $0.score == $1.score ? $0.photo.id < $1.photo.id : $0.score > $1.score
        }
        let months = groups.values.map { $0.sorted(by: precedes) }.sorted { precedes($0[0], $1[0]) }
        var ranked: [Photo] = []
        // Only the first five in any month can appear in a batch of five.
        for round in 0..<candidateCount {
            for month in months where month.indices.contains(round) {
                ranked.append(month[round].photo)
            }
        }
        return ranked
    }
}

struct BookDeletionConfirmation {
    static let window: Duration = .seconds(4)
    private(set) var deadline: ContinuousClock.Instant?

    mutating func tap(at time: ContinuousClock.Instant) -> Bool {
        if let deadline, time <= deadline {
            self.deadline = nil
            return true
        }
        deadline = time.advanced(by: Self.window)
        return false
    }

    mutating func expire(at time: ContinuousClock.Instant) {
        if let deadline, time >= deadline { self.deadline = nil }
    }
}

struct TimelineAlbum: Sendable {
    struct Section: Sendable {
        let month: PhotoMonth
        var photos: [Photo]
    }

    let sections: [Section]
    let indices: [PhotoMonth: Int]

    init(_ photos: [Photo], calendar: PhotoCalendar = .current) {
        var seen = Set<String>()
        let sorted = photos.filter { seen.insert($0.id).inserted }.sorted { $0.date > $1.date }
        var sections: [Section] = []
        var indices: [PhotoMonth: Int] = [:]
        for photo in sorted {
            let month = PhotoMonth(photo.date, calendar: calendar)
            if let index = indices[month] {
                sections[index].photos.append(photo)
            } else {
                indices[month] = sections.count
                sections.append(Section(month: month, photos: [photo]))
            }
        }
        self.sections = sections
        self.indices = indices
    }
}

struct TimelineGeometry: Sendable, Equatable {
    static let gap: CGFloat = 2
    let width: CGFloat
    let columns: Int
    let cellSide: CGFloat
    /// Space between cells (1 pt on the smallest zoom levels).
    let gap: CGFloat
    let headerHeight: CGFloat
    let counts: [Int]
    let monthStarts: [CGFloat]
    let contentHeight: CGFloat

    init(width: CGFloat, columns: Int, headerHeight: CGFloat, counts: [Int], gap: CGFloat = TimelineGeometry.gap) {
        self.width = width
        self.columns = max(1, columns)
        self.gap = gap
        self.headerHeight = headerHeight
        self.counts = counts
        let columnCount = CGFloat(self.columns)
        let side = max(1, (width - (columnCount - 1) * gap) / columnCount)
        cellSide = side
        var offset: CGFloat = 0
        var starts: [CGFloat] = []
        starts.reserveCapacity(counts.count)
        for count in counts {
            starts.append(offset)
            let rows = (count + self.columns - 1) / self.columns
            let rowCount = CGFloat(rows)
            offset += headerHeight + rowCount * side + CGFloat(max(0, rows - 1)) * gap
        }
        monthStarts = starts
        contentHeight = offset
    }

    /// Distance from one row's top to the next.
    var rowPitch: CGFloat { cellSide + gap }

    func rows(in section: Int) -> Int { (counts[section] + columns - 1) / columns }

    /// A cell's frame in content coordinates.
    func itemFrame(section: Int, item: Int) -> CGRect {
        let row = item / columns
        let column = item % columns
        let top = monthStarts[section] + headerHeight + CGFloat(row) * rowPitch
        let left = CGFloat(column) * (cellSide + gap)
        return CGRect(x: left, y: top, width: cellSide, height: cellSide)
    }

    /// A month header's frame in content coordinates; pinned to [offset] (the top of the view)
    /// while its month is scrolled under it, pushed up by the next month's header.
    func headerFrame(section: Int, pinnedTo offset: CGFloat?) -> CGRect {
        var top = monthStarts[section]
        if let offset {
            let end = section + 1 < monthStarts.count ? monthStarts[section + 1] : contentHeight
            top = min(max(top, offset), max(top, end - headerHeight))
        }
        return CGRect(x: 0, y: top, width: width, height: headerHeight)
    }

    /// The cells that show in content rows [top, bottom]: the first and last (section, item),
    /// in reading order (nil when none do).
    func items(from top: CGFloat, to bottom: CGFloat) -> (first: GridCell, last: GridCell)? {
        guard bottom >= top, let firstSection = monthIndex(at: top) else { return nil }
        var first: GridCell?
        var last: GridCell?
        var section = firstSection
        while section < counts.count, monthStarts[section] <= bottom {
            let count = counts[section]
            if count > 0 {
                let rowsTop = monthStarts[section] + headerHeight
                let rowCount = rows(in: section)
                let firstRow = max(0, Int(floor((top - rowsTop) / rowPitch)))
                let lastRow = min(rowCount - 1, Int(floor((bottom - rowsTop) / rowPitch)))
                if firstRow <= lastRow, lastRow >= 0 {
                    let low = GridCell(section: section, item: min(count - 1, firstRow * columns))
                    let high = GridCell(section: section, item: min(count - 1, (lastRow + 1) * columns - 1))
                    if first == nil { first = low }
                    last = high
                }
            }
            section += 1
        }
        guard let first, let last else { return nil }
        return (first, last)
    }

    /// The cell at a content point, or the nearest one in its row (nil over a header or past the end).
    func item(at point: CGPoint) -> GridCell? {
        guard let section = monthIndex(at: point.y), counts.indices.contains(section), counts[section] > 0 else { return nil }
        let rowsTop = monthStarts[section] + headerHeight
        guard point.y >= rowsTop else { return nil }
        let row = min(rows(in: section) - 1, Int(floor((point.y - rowsTop) / rowPitch)))
        let column = min(columns - 1, max(0, Int(floor(point.x / (cellSide + gap)))))
        return GridCell(section: section, item: min(counts[section] - 1, row * columns + column))
    }

    func monthIndex(at offset: CGFloat) -> Int? {
        guard !monthStarts.isEmpty else { return nil }
        var first = 0
        var end = monthStarts.count
        while first + 1 < end {
            let mid = (first + end) / 2
            if monthStarts[mid] <= offset { first = mid } else { end = mid }
        }
        return first
    }

    func monthHeight(at index: Int) -> CGFloat {
        let end = index + 1 < monthStarts.count ? monthStarts[index + 1] : contentHeight
        return end - monthStarts[index]
    }

    static func columns(for width: CGFloat) -> Int {
        min(max(Int((width + gap) / 122), 4), 12)
    }
}

/// A cell of the timeline grid: its month (section) and place in the month.
struct GridCell: Hashable, Comparable, Sendable {
    let section: Int
    let item: Int

    static func < (lhs: GridCell, rhs: GridCell) -> Bool {
        lhs.section != rhs.section ? lhs.section < rhs.section : lhs.item < rhs.item
    }
}
