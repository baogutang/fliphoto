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

struct TimelineGeometry: Sendable {
    static let gap: CGFloat = 2
    let columns: Int
    let cellSide: CGFloat
    let monthStarts: [CGFloat]
    let contentHeight: CGFloat

    init(width: CGFloat, columns: Int, headerHeight: CGFloat, counts: [Int]) {
        self.columns = columns
        let side = max(1, (width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns))
        cellSide = side
        var offset: CGFloat = 0
        monthStarts = counts.map { count in
            let start = offset
            let rows = (count + columns - 1) / columns
            offset += headerHeight + CGFloat(rows) * side + CGFloat(max(0, rows - 1)) * Self.gap
            return start
        }
        contentHeight = offset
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
