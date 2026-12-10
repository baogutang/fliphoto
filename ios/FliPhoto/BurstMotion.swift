import FPBook
import FPCore
import FPPages
import UIKit

/// Numbers of the choreography, in seconds and fractions.
enum BurstTuning {
    /// Flight of the photos that land first (top row of the grid), iPad / iPhone.
    static let padFlight = 0.42
    static let phoneFlight = 0.37
    /// Later rows land later, as a wave down the grid, at most this much after the first.
    static let wave = 0.08
    /// How far a photo shoots out, as a fraction of the spread's width (nearest the centre …
    /// farthest), and how much it grows at the peak.
    static let kickNear = 0.12
    static let kickFar = 0.18
    static let popNear = 0.10
    static let popFar = 0.18
    /// The landing: the swing round is done by this much of the flight, the shoot-out and the
    /// month's spread just after, so neighbours come in side by side, not across each other
    /// (≤ 6 % overlap in the last 100 ms on the demo months).
    static let kickEnd = 0.80
    static let swingEnd = 0.78
    static let shapeEnd = 0.82
    /// Lean of the longest flights into the turn (≈ 4°); short flights stay upright.
    static let lean = 0.066
    /// The book's flash when it bursts: shell growth, fade, and a faint brightening behind.
    static let shellGrowth = 1.05
    static let shellFade = 0.12
    static let flash = 0.07
    static let flashLength = 0.20
}

/// The open book bursting into the month grid, and the grid collapsing back into the book.
///
/// Only photos the reader can see take part: up to ``maxProxies`` flying copies made from
/// images already in memory (the thumbnail the book drew, the thumbnail a grid cell shows).
/// Every copy follows a fixed path from its day cell (progress 0) to its grid cell (progress 1);
/// the burst runs it forwards, the collapse backwards, and an interruption turns the progress
/// round where it is, so the copy goes back the way it came with no jump in speed.
///
/// Burst: all copies leave together as the book flashes out (grows a little and fades in
/// 120 ms, the background brightens faintly); the top row of the grid lands first and the rows
/// below follow within 80 ms, while the grid fades in under them.
/// Collapse: the same paths backwards, the bottom rows leaving first, everything arriving in
/// the book together as it fades back in.
@MainActor
final class BurstFlight {
    struct Pose {
        var center: CGPoint
        var size: CGSize
        var angle: Double
    }

    nonisolated static let maxProxies = 20

    let opening: Bool
    /// Holds the copies (the farthest from the centre on top) and the flash under them.
    let container = CALayer()
    private let flashLayer = CALayer()
    private(set) var reversed = false
    private(set) var time = 0.0
    private(set) var proxies: [BurstProxy] = []
    let spreadCenter: CGPoint
    private let spreadWidth: Double
    private let flight: Double
    private weak var navigation: TimelineNavigation?
    private weak var space: UIView?
    private var resolved = false
    private var abandoned = false
    private(set) var shellOpacity: Tween
    private(set) var shellScaleTween: Tween
    private(set) var gridOpacity: Tween
    private var flashStart = 0.0
    private var reversedAt = 0.0
    /// Largest overlap of two copies in their last 100 ms before landing, as a share of the
    /// smaller one (worked out from the paths when a burst starts; logged), and which two.
    private(set) var landingOverlap = 0.0
    private(set) var landingOverlapDetail = ""
    /// Days whose cells are empty on the page while their copies fly.
    let liftedDays: Set<Int>

    // MARK: Burst

    init(burst snapshot: BookBurstSnapshot, navigation: TimelineNavigation?, space: UIView) {
        opening = true
        self.navigation = navigation
        self.space = space
        let center = CGPoint(x: snapshot.spreadBounds.midX, y: snapshot.spreadBounds.midY)
        spreadCenter = center
        spreadWidth = Double(max(snapshot.spreadBounds.width, snapshot.spreadBounds.height))
        flight = space.traitCollection.userInterfaceIdiom == .pad ? BurstTuning.padFlight : BurstTuning.phoneFlight
        // The newest days land at the top of the month in the grid: they are the ones in view.
        let cells = snapshot.cells.filter { $0.image != nil || $0.face != nil }
            .sorted { $0.day > $1.day }
            .prefix(Self.maxProxies)
        proxies = cells.map { cell in
            let pose = Pose(center: cell.center, size: cell.size, angle: cell.angle)
            let proxy = BurstProxy(id: cell.photo.id, day: cell.day, isCover: true, book: pose,
                                   image: cell.image ?? cell.face, face: cell.face)
            proxy.faceOpacity = Tween(from: 1, to: 0, start: 0.02, duration: 0.10, curve: .easeOut)
            return proxy
        }
        liftedDays = Set(proxies.map(\.day))
        shellOpacity = Tween(from: 1, to: 0, start: 0, duration: BurstTuning.shellFade, curve: .easeOut)
        shellScaleTween = Tween(from: 1, to: BurstTuning.shellGrowth, start: 0, duration: 0.16, curve: .easeOut)
        // The page comes in early; its cells that do not fly fade in row by row after it
        // (`revealTime`), so the copies never land in an empty grid.
        gridOpacity = Tween(from: 0, to: 1, start: 0.18, duration: 0.10, curve: .smooth)
        setUpContainer(in: space)
    }

    // MARK: Collapse

    init(collapse snapshot: BookBurstSnapshot, items: [TimelineVisibleItem],
         navigation: TimelineNavigation?, space: UIView, calendar: PhotoCalendar = .current) {
        opening = false
        self.navigation = navigation
        self.space = space
        let center = CGPoint(x: snapshot.spreadBounds.midX, y: snapshot.spreadBounds.midY)
        spreadCenter = center
        spreadWidth = Double(max(snapshot.spreadBounds.width, snapshot.spreadBounds.height))
        flight = space.traitCollection.userInterfaceIdiom == .pad ? BurstTuning.padFlight : BurstTuning.phoneFlight
        var cellsByDay: [Int: BookBurstCell] = [:]
        for cell in snapshot.cells { cellsByDay[cell.day] = cell }
        var picked: [(item: TimelineVisibleItem, cell: BookBurstCell, cover: Bool)] = []
        if let month = snapshot.month {
            for item in items where item.image != nil {
                let date = calendar.ymd(item.photo.date)
                guard date.year == month.year, date.month == month.month, let cell = cellsByDay[date.day] else { continue }
                picked.append((item, cell, cell.photo.id == item.photo.id))
            }
        }
        // Covers first: they become the page's own cells on landing.
        let chosen = (picked.filter(\.cover) + picked.filter { !$0.cover }).prefix(Self.maxProxies)
        proxies = chosen.map { entry in
            let frame = entry.item.frame
            let book = Pose(center: entry.cell.center, size: entry.cell.size, angle: entry.cell.angle)
            let proxy = BurstProxy(id: entry.item.photo.id, day: entry.cell.day, isCover: entry.cover, book: book,
                                   image: entry.item.image, face: entry.cover ? entry.cell.face : nil)
            proxy.grid = Pose(center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size, angle: 0)
            return proxy
        }
        liftedDays = Set(proxies.filter(\.isCover).map(\.day))
        let arrival = flight + BurstTuning.wave
        shellOpacity = Tween(from: 0, to: 1, start: arrival - 0.16, duration: 0.14, curve: .smooth)
        shellScaleTween = Tween(from: BurstTuning.shellGrowth, to: 1, start: arrival - 0.22, duration: 0.22, curve: .easeOut)
        gridOpacity = Tween(from: 1, to: 0, start: 0, duration: 0.14, curve: .easeOut)
        flashStart = -1
        setUpContainer(in: space)
        planPaths()
        // The same paths backwards: the rows that land last on the way out leave first, so
        // everything arrives in the book at once.
        for proxy in proxies {
            let duration = proxy.duration
            let depart = arrival - duration
            proxy.clock = .backward(start: depart, duration: duration)
            proxy.faceOpacity = Tween(from: 0, to: 1, start: arrival - 0.08, duration: 0.08, curve: .smooth)
            if !proxy.isCover {
                // Other photos of the day sink into the cell under its cover.
                proxy.opacity = Tween(from: 1, to: 0, start: depart + 0.45 * duration, duration: 0.14, curve: .easeIn)
            }
        }
        resolved = true
        navigation?.hide(Set(proxies.map(\.id)))
    }

    private func setUpContainer(in space: UIView) {
        container.frame = space.bounds
        flashLayer.frame = space.bounds
        flashLayer.backgroundColor = UIColor.white.cgColor
        flashLayer.opacity = 0
        container.addSublayer(flashLayer)
        for proxy in proxies { container.addSublayer(proxy.layer) }
    }

    // MARK: Frames

    func advance(by delta: Double) {
        time += delta
        if opening, !resolved, !reversed { resolve() }
        if opening, !resolved, !abandoned, time > 0.25 {
            // The grid never reported its cells: let the copies go with the book.
            abandoned = true
            for proxy in proxies {
                proxy.path = BurstPath(book: proxy.book, grid: nil, center: spreadCenter,
                                       fit: .identity, spread: spreadWidth, reach: 1, longest: 1)
                proxy.clock = .forward(start: time, duration: flight)
                proxy.opacity = Tween(from: 1, to: 0, start: time, duration: 0.12, curve: .easeOut)
            }
        }
    }

    /// Finds the landing cells as soon as the grid has laid out its focus month.
    private func resolve() {
        guard let navigation, let space, navigation.isReady else { return }
        resolved = true
        let frames = navigation.frames(for: proxies.map(\.id), in: space)
        let visible = navigation.visibleRect(in: space) ?? space.bounds
        for proxy in proxies {
            if let frame = frames[proxy.id], visible.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                proxy.grid = Pose(center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size, angle: 0)
            } else {
                // Lands outside the grid's window: it goes with the book instead of flying off screen.
                proxy.opacity = Tween(from: 1, to: 0, start: time, duration: 0.12, curve: .easeOut)
            }
        }
        planPaths()
        for proxy in proxies { proxy.clock = .forward(start: time, duration: proxy.duration) }
        measureLanding()
        flashStart = time
        navigation.hide(Set(proxies.map(\.id)))
        var images: [String: CGImage] = [:]
        for proxy in proxies { if let image = proxy.image { images[proxy.id] = image } }
        navigation.seed(images)
    }

    /// One fit for the whole month (how the grid is the calendar turned and spread), then a path,
    /// a flight time (lower rows of the grid take longer) and a stacking order per copy.
    private func planPaths() {
        let pairs = proxies.compactMap { proxy in proxy.grid.map { (proxy.book.center, $0.center) } }
        let fit = BurstFit(pairs: pairs, center: spreadCenter)
        let middle = CGPoint(x: spreadCenter.x + fit.source.dx, y: spreadCenter.y + fit.source.dy)
        var reach = 1.0
        var longest = 1.0
        var top = Double.greatestFiniteMagnitude
        var bottom = -Double.greatestFiniteMagnitude
        for proxy in proxies {
            reach = max(reach, Self.distance(proxy.book.center, middle))
            guard let grid = proxy.grid else { continue }
            longest = max(longest, Self.distance(proxy.book.center, grid.center))
            top = min(top, Double(grid.center.y))
            bottom = max(bottom, Double(grid.center.y))
        }
        let rows = bottom - top
        for proxy in proxies {
            proxy.path = BurstPath(book: proxy.book, grid: proxy.grid, center: spreadCenter, fit: fit,
                                   spread: spreadWidth, reach: reach, longest: longest)
            var row = 0.0
            if let grid = proxy.grid, rows > 1 { row = (Double(grid.center.y) - top) / rows }
            proxy.duration = flight + BurstTuning.wave * row
            proxy.layer.zPosition = CGFloat(Self.distance(proxy.book.center, middle) / reach)
        }
    }

    /// Sends every copy back to the book from wherever it is (burst interrupted), along its path.
    func reverse() {
        guard opening, !reversed else { return }
        reversed = true
        reversedAt = time
        var arrival = time
        for proxy in proxies {
            let progress = proxy.clock?.progress(at: time) ?? 0
            let rate = proxy.clock?.rate(at: time) ?? 0
            let duration = (0.16 + 0.26 * progress) * flight / BurstTuning.padFlight
            proxy.clock = .turn(start: time, from: progress, rate: 0.7 * rate, duration: duration)
            arrival = max(arrival, time + duration)
            proxy.faceOpacity.retarget(to: 1, at: time, delay: max(0, duration - 0.08), duration: 0.08, curve: .smooth)
        }
        let back = arrival - time
        shellOpacity.retarget(to: 1, at: time, delay: max(0, back - 0.16), duration: 0.14, curve: .smooth)
        shellScaleTween.retarget(to: 1, at: time, delay: 0, duration: max(0.12, back), curve: .easeOut)
        gridOpacity.retarget(to: 0, at: time, delay: 0, duration: 0.08, curve: .easeOut)
    }

    var isComplete: Bool {
        let tweens = shellOpacity.isDone(at: time) && shellScaleTween.isDone(at: time) && gridOpacity.isDone(at: time)
        guard tweens, flashStart < 0 || time >= flashStart + BurstTuning.flashLength else { return false }
        if opening, !resolved, !abandoned { return false }
        return proxies.allSatisfy { proxy in
            if proxy.opacity.to == 0, proxy.opacity.isDone(at: time) { return true }
            return proxy.clock?.isDone(at: time) == true
        }
    }

    /// 0 = book, 1 = grid (for callers that need a single number).
    var progress: Double { gridOpacity.value(at: time) }

    /// Seconds into the burst for the grid's row-by-row fade (held where an interruption caught
    /// it); nil on the way back into the book.
    var revealTime: Double? {
        guard opening else { return nil }
        return reversed ? reversedAt : time
    }

    /// Poses the flying copies and the flash (the caller owns the transaction).
    func applyProxies() {
        if flashStart >= 0 {
            let x = (time - flashStart) / BurstTuning.flashLength
            flashLayer.opacity = Float(BurstTuning.flash * BurstPath.kick(x))
        }
        for proxy in proxies { proxy.apply(at: time) }
    }

    /// How much copies about to land cover each other (the landing must stay ≤ 15 % of a cell):
    /// every 5 ms of the flight, the copies in their last 100 ms before landing, compared pairwise
    /// (the larger overlap as a share of the smaller copy).
    private func measureLanding() {
        let landing = proxies.filter { $0.grid != nil && $0.opacity.to > 0 && $0.path != nil }
        let ends: [Double] = landing.map { proxy in
            guard case let .forward(start, duration) = proxy.clock else { return -1 }
            return start + duration
        }
        guard let first = ends.filter({ $0 >= 0 }).min(), let last = ends.max() else { return }
        var t = first - 0.1
        while t <= last {
            var rects: [CGRect] = []
            var names: [String] = []
            for (proxy, end) in zip(landing, ends) where end >= 0 && end - t <= 0.1 && end - t > 0 {
                guard let path = proxy.path, let clock = proxy.clock else { continue }
                let pose = path.sample(clock.progress(at: t))
                let width = pose.size.width * pose.scale
                let height = pose.size.height * pose.scale
                rects.append(CGRect(x: pose.center.x - width / 2, y: pose.center.y - height / 2, width: width, height: height))
                names.append("d\(proxy.day)@\(Int((end - t) * 1000))ms")
            }
            if rects.count > 1 {
                for i in 0..<(rects.count - 1) {
                    for j in (i + 1)..<rects.count {
                        let shared = rects[i].intersection(rects[j])
                        guard !shared.isNull, shared.width > 0, shared.height > 0 else { continue }
                        let smaller = min(rects[i].width * rects[i].height, rects[j].width * rects[j].height)
                        let ratio = Double(shared.width * shared.height / max(smaller, 1))
                        if ratio > landingOverlap {
                            landingOverlap = ratio
                            landingOverlapDetail = names[i] + "," + names[j]
                        }
                    }
                }
            }
            t += 0.005
        }
    }

    /// Removes the copies; on a completed burst the grid cells take over in the same frame.
    func tearDown() {
        container.removeFromSuperlayer()
        navigation?.hide([])
        navigation?.reveal(at: nil)
    }

    nonisolated static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x)
        let dy = Double(a.y - b.y)
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// How the grid cells sit relative to the day cells. Measured in each side's own proportions
/// (the spread is wide and short, the grid's month wider still), the grid is the calendar turned
/// about half a turn: the calendar runs oldest first, the grid newest first. Turning in those
/// proportions keeps the month inside an ellipse of its current size all the way round, instead
/// of standing a wide spread on end halfway.
struct BurstFit {
    /// Middle of the flying day cells and of their landing cells, relative to the spread centre.
    /// The month turns about the first while it drifts to the second (turning about the spread
    /// centre instead would swing the whole bunch round it when only part of the month flies).
    var source: CGVector
    var target: CGVector
    var turn: Double
    /// Spread of the day cells about the spread centre, and of the grid cells about their middle.
    var bookSize: CGSize
    var gridSize: CGSize

    static let identity = BurstFit(source: .zero, target: .zero, turn: 0, bookSize: CGSize(width: 1, height: 1),
                                   gridSize: CGSize(width: 1, height: 1))

    init(source: CGVector, target: CGVector, turn: Double, bookSize: CGSize, gridSize: CGSize) {
        self.source = source
        self.target = target
        self.turn = turn
        self.bookSize = bookSize
        self.gridSize = gridSize
    }

    /// `pairs`: (day cell centre, grid cell centre) in the same space; `center`: the spread's.
    init(pairs: [(CGPoint, CGPoint)], center: CGPoint) {
        let n = Double(pairs.count)
        guard n >= 1 else { self = .identity; return }
        var sx = 0.0
        var sy = 0.0
        var mx = 0.0
        var my = 0.0
        for (book, grid) in pairs {
            sx += Double(book.x - center.x)
            sy += Double(book.y - center.y)
            mx += Double(grid.x - center.x)
            my += Double(grid.y - center.y)
        }
        sx /= n
        sy /= n
        mx /= n
        my /= n
        var bx2 = 0.0
        var by2 = 0.0
        var gx2 = 0.0
        var gy2 = 0.0
        for (book, grid) in pairs {
            let bx = Double(book.x - center.x) - sx
            let by = Double(book.y - center.y) - sy
            let gx = Double(grid.x - center.x) - mx
            let gy = Double(grid.y - center.y) - my
            bx2 += bx * bx
            by2 += by * by
            gx2 += gx * gx
            gy2 += gy * gy
        }
        let floor = 24.0
        let bookSize = CGSize(width: max((bx2 / n).squareRoot(), floor), height: max((by2 / n).squareRoot(), floor))
        let gridSize = CGSize(width: max((gx2 / n).squareRoot(), floor), height: max((gy2 / n).squareRoot(), floor))
        var real = 0.0
        var imaginary = 0.0
        for (book, grid) in pairs {
            let ax = (Double(book.x - center.x) - sx) / Double(bookSize.width)
            let ay = (Double(book.y - center.y) - sy) / Double(bookSize.height)
            let bx = (Double(grid.x - center.x) - mx) / Double(gridSize.width)
            let by = (Double(grid.y - center.y) - my) / Double(gridSize.height)
            real += bx * ax + by * ay
            imaginary += by * ax - bx * ay
        }
        let turn = abs(real) + abs(imaginary) > 1e-6 ? atan2(imaginary, real) : 0
        self.init(source: CGVector(dx: sx, dy: sy), target: CGVector(dx: mx, dy: my), turn: turn, bookSize: bookSize,
                  gridSize: gridSize)
    }

    /// The month's size at progress `open` (0 = the spread's, 1 = the grid's).
    func size(_ open: Double) -> (width: Double, height: Double) {
        let w0 = Double(bookSize.width)
        let h0 = Double(bookSize.height)
        return (w0 + (Double(gridSize.width) - w0) * open, h0 + (Double(gridSize.height) - h0) * open)
    }
}

/// Where a copy is at progress τ: 0 is its day cell, 1 its grid cell, exactly. Every part of
/// the motion comes to rest by τ = 1 (zero speed), so the grid takes over without a bump.
/// Each photo shoots straight out from the middle of the burst, then swings round a pivot that
/// drifts from the spread centre to the middle of the landing cells, in the month's own
/// proportions (see ``BurstFit``), so the month stays spread out all the way round and no path
/// crosses the middle. The shoot-out, the swing and the month's spread are spent before the
/// end (``BurstTuning/kickEnd`` …), so the last stretch is a straight glide into the cell.
struct BurstPath {
    private let book: BurstFlight.Pose
    private let grid: BurstFlight.Pose?
    private let center: CGPoint
    private let fit: BurstFit
    /// Day cell relative to the middle of the flying cells, and the same in the month's proportions.
    private let offset: CGVector
    private let unitOffset: CGVector
    /// Polar start and end in the month's proportions, and the swing between them.
    private let startRadius: Double
    private let endRadius: Double
    private let startAngle: Double
    private let swing: Double
    private let kick: Double
    private let pop: Double
    private let lean: Double

    init(book: BurstFlight.Pose, grid: BurstFlight.Pose?, center: CGPoint, fit: BurstFit,
         spread: Double, reach: Double, longest: Double) {
        self.book = book
        self.grid = grid
        self.center = center
        self.fit = fit
        let dx = Double(book.center.x - center.x) - Double(fit.source.dx)
        let dy = Double(book.center.y - center.y) - Double(fit.source.dy)
        offset = CGVector(dx: dx, dy: dy)
        let ux = dx / Double(fit.bookSize.width)
        let uy = dy / Double(fit.bookSize.height)
        unitOffset = CGVector(dx: ux, dy: uy)
        startRadius = (ux * ux + uy * uy).squareRoot()
        startAngle = atan2(uy, ux)
        let ratio = min(1, (dx * dx + dy * dy).squareRoot() / max(reach, 1))
        kick = spread * (BurstTuning.kickNear + (BurstTuning.kickFar - BurstTuning.kickNear) * ratio)
        guard let grid else {
            endRadius = startRadius
            swing = 0
            pop = BurstTuning.popNear
            lean = 0
            return
        }
        let gx = Double(grid.center.x - center.x) - Double(fit.target.dx)
        let gy = Double(grid.center.y - center.y) - Double(fit.target.dy)
        let vx = gx / Double(fit.gridSize.width)
        let vy = gy / Double(fit.gridSize.height)
        endRadius = (vx * vx + vy * vy).squareRoot()
        // The short way round, except near half a turn, where every copy turns the month's way
        // so that neighbours stay together.
        var raw = atan2(vy, vx) - startAngle
        while raw > Double.pi { raw -= 2 * Double.pi }
        while raw <= -Double.pi { raw += 2 * Double.pi }
        let preferred: Double = fit.turn >= 0 ? 1 : -1
        if abs(raw) > 0.6 * Double.pi, raw * preferred < 0 { raw += 2 * Double.pi * preferred }
        swing = raw
        let travelX = Double(grid.center.x - book.center.x)
        let travelY = Double(grid.center.y - book.center.y)
        let travel = (travelX * travelX + travelY * travelY).squareRoot()
        let long = min(max((travel / max(longest, 1) - 0.55) / 0.45, 0), 1)
        let direction: Double = raw >= 0 ? 1 : -1
        lean = BurstTuning.lean * long * direction
        pop = BurstTuning.popNear + (BurstTuning.popFar - BurstTuning.popNear) * ratio
    }

    /// Centre, size, angle and extra scale at progress τ (clamped to 0…1).
    func sample(_ raw: Double) -> (center: CGPoint, size: CGSize, angle: Double, scale: Double) {
        let t = min(max(raw, 0), 1)
        let burst = Self.kick(t / BurstTuning.kickEnd)
        let shape = min(t / BurstTuning.shapeEnd, 1)
        guard let grid else {
            // No cell to go to: out from the spread and away (the copy fades meanwhile).
            let away = outward
            let push = kick * Tween.ease(.easeOut, t)
            let point = CGPoint(x: Double(book.center.x) + Double(away.dx) * push, y: Double(book.center.y) + Double(away.dy) * push)
            return (point, book.size, book.angle, 1 + pop * burst)
        }
        let drift = Tween.ease(.smooth, shape)
        let pivot = CGPoint(x: Double(center.x) + Double(fit.source.dx) + Double(fit.target.dx - fit.source.dx) * drift,
                            y: Double(center.y) + Double(fit.source.dy) + Double(fit.target.dy - fit.source.dy) * drift)
        let point = radial(t, shape: shape, pivot: pivot, burst: burst)
        let grow = Tween.ease(.easeOut, shape)
        let width = Double(book.size.width) + Double(grid.size.width - book.size.width) * grow
        let height = Double(book.size.height) + Double(grid.size.height - book.size.height) * grow
        let settle = Tween.ease(.smooth, t)
        let bank = sin(Double.pi * t)
        let angle = book.angle + (grid.angle - book.angle) * settle + lean * bank * bank
        return (point, CGSize(width: width, height: height), angle, 1 + pop * burst)
    }

    /// Away from the middle of the flying cells, on screen.
    private var outward: CGVector {
        let length = (Double(offset.dx) * Double(offset.dx) + Double(offset.dy) * Double(offset.dy)).squareRoot()
        guard length > 0.5 else { return CGVector(dx: 0, dy: -1) }
        return CGVector(dx: Double(offset.dx) / length, dy: Double(offset.dy) / length)
    }

    /// Straight out from the middle of the burst first, then round the pivot: the kick shoots out and
    /// settles, the angle only starts to swing once the photo is clear of the book.
    private func radial(_ t: Double, shape: Double, pivot: CGPoint, burst: Double) -> CGPoint {
        let radius = startRadius + (endRadius - startRadius) * Tween.ease(.smooth, shape)
        let swingStart = 0.12
        let angle = startAngle + swing * Tween.ease(.smooth, (t - swingStart) / (BurstTuning.swingEnd - swingStart))
        let size = fit.size(Tween.ease(.easeOut, shape))
        let away = outward
        let push = kick * burst
        return CGPoint(x: Double(pivot.x) + size.width * radius * cos(angle) + Double(away.dx) * push,
                       y: Double(pivot.y) + size.height * radius * sin(angle) + Double(away.dy) * push)
    }

    /// Fast rise from 0, peak 1 at a third, easing back to rest at 1: the burst's shape.
    nonisolated static func kick(_ raw: Double) -> Double {
        guard raw > 0, raw < 1 else { return 0 }
        let rest = 1 - raw
        return 6.75 * raw * rest * rest
    }
}

/// How a copy's progress moves with time.
enum BurstClock {
    /// 0 → 1 at a steady rate (the path itself eases).
    case forward(start: Double, duration: Double)
    /// 1 → 0, slowing into the book.
    case backward(start: Double, duration: Double)
    /// From wherever it is, with its speed, back to 0 (an interrupted burst).
    case turn(start: Double, from: Double, rate: Double, duration: Double)

    func progress(at t: Double) -> Double {
        switch self {
        case let .forward(start, duration):
            return min(max((t - start) / duration, 0), 1)
        case let .backward(start, duration):
            let x = min(max((t - start) / duration, 0), 1)
            return pow(1 - x, 1.35)
        case let .turn(start, from, rate, duration):
            let x = min(max((t - start) / duration, 0), 1)
            let h00 = 2 * x * x * x - 3 * x * x + 1
            let h10 = x * x * x - 2 * x * x + x
            return from * h00 + rate * duration * h10
        }
    }

    func rate(at t: Double) -> Double {
        switch self {
        case let .forward(start, duration):
            return t > start && t < start + duration ? 1 / duration : 0
        case let .backward(start, duration):
            let x = (t - start) / duration
            guard x > 0, x < 1 else { return 0 }
            return -1.35 * pow(1 - x, 0.35) / duration
        case let .turn(start, from, rate, duration):
            let x = (t - start) / duration
            guard x > 0, x < 1 else { return 0 }
            let d00 = 6 * x * x - 6 * x
            let d10 = 3 * x * x - 4 * x + 1
            return (from * d00 + rate * duration * d10) / duration
        }
    }

    func isDone(at t: Double) -> Bool {
        switch self {
        case let .forward(start, duration), let .backward(start, duration): return t >= start + duration
        case let .turn(start, _, _, duration): return t >= start + duration
        }
    }
}

/// One flying copy.
@MainActor
final class BurstProxy {
    let id: String
    let day: Int
    let isCover: Bool
    let layer = CALayer()
    let faceLayer = CALayer()
    let book: BurstFlight.Pose
    var grid: BurstFlight.Pose?
    let image: CGImage?
    var path: BurstPath?
    var clock: BurstClock?
    var duration = BurstTuning.padFlight
    var faceOpacity = Tween(from: 0, to: 0, start: 0, duration: 0, curve: .linear)
    var opacity = Tween(from: 1, to: 1, start: 0, duration: 0, curve: .linear)

    init(id: String, day: Int, isCover: Bool, book: BurstFlight.Pose, image: CGImage?, face: CGImage?) {
        self.id = id
        self.day = day
        self.isCover = isCover
        self.book = book
        self.image = image
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.allowsEdgeAntialiasing = true
        if let face {
            faceLayer.contents = face
            faceLayer.contentsGravity = .resizeAspectFill
            layer.addSublayer(faceLayer)
        }
        apply(at: 0)
    }

    func apply(at t: Double) {
        let pose: (center: CGPoint, size: CGSize, angle: Double, scale: Double)
        if let path, let clock {
            pose = path.sample(clock.progress(at: t))
        } else {
            pose = (book.center, book.size, book.angle, 1)
        }
        let size = CGSize(width: max(1, pose.size.width), height: max(1, pose.size.height))
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.position = pose.center
        layer.setAffineTransform(CGAffineTransform(rotationAngle: pose.angle).scaledBy(x: pose.scale, y: pose.scale))
        layer.opacity = Float(opacity.value(at: t))
        if faceLayer.superlayer != nil {
            faceLayer.frame = layer.bounds
            faceLayer.opacity = Float(faceOpacity.value(at: t))
        }
    }
}

/// A value easing from one number to another over a time window; retargetable from wherever it is.
struct Tween {
    enum Curve { case linear, smooth, easeOut, easeIn }

    private(set) var from: Double
    private(set) var to: Double
    private(set) var start: Double
    private(set) var duration: Double
    private(set) var curve: Curve

    init(from: Double, to: Double, start: Double, duration: Double, curve: Curve) {
        self.from = from
        self.to = to
        self.start = start
        self.duration = duration
        self.curve = curve
    }

    func value(at t: Double) -> Double {
        guard duration > 0 else { return t >= start ? to : from }
        return from + (to - from) * Self.ease(curve, (t - start) / duration)
    }

    func isDone(at t: Double) -> Bool { t >= start + duration }

    mutating func retarget(to target: Double, at t: Double, delay: Double, duration: Double, curve: Curve) {
        from = value(at: t)
        to = target
        start = t + delay
        self.duration = duration
        self.curve = curve
    }

    static func ease(_ curve: Curve, _ raw: Double) -> Double {
        let x = min(max(raw, 0), 1)
        switch curve {
        case .linear: return x
        case .smooth: return x * x * (3 - 2 * x)
        case .easeOut:
            let r = 1 - x
            return 1 - r * r * r
        case .easeIn: return x * x * x
        }
    }
}
