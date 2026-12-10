import FPBook
import FPCore
import FPPages
import FPPhysics
import FPStage
import UIKit

/// The open book bursting into the month grid, and the grid collapsing back into the book.
///
/// Only photos the reader can see take part: up to ``maxProxies`` flying copies made from
/// images already in memory (the thumbnail the book drew, the thumbnail a grid cell shows). The
/// rest of the screen is the two pages cross-fading underneath.
///
/// Burst (book → grid), seconds:
///  - 0…0.09: the book (shell, chrome) fades and shrinks a little; each copy lifts off its cell
///    and shoots out from the spread centre (centre first, ≤ 45 ms stagger).
///  - from ~0.04: a damped spring carries each copy to its grid cell, landing by ~0.39.
///  - 0.24…0.36: the grid fades in under the copies; their own cells stay hidden until the
///    copies, exactly on top, are removed in the last frame.
/// Collapse (grid → book) runs the springs the other way: the grid fades first, the book comes
/// back as the copies drop into their day cells, the covers turning back into the page's own
/// pixels on landing.
/// Any time during the burst, ``reverse(at:)`` sends every copy back from where it is, with its
/// velocity.
@MainActor
final class BurstFlight {
    struct Pose {
        var center: CGPoint
        var size: CGSize
        var angle: Double
    }

    nonisolated static let maxProxies = 20
    nonisolated static let maxStagger = 0.045
    nonisolated static let kickRise = 0.085
    nonisolated static let legDelay = 0.035
    nonisolated static let blendStart = 0.23
    nonisolated static let blendEnd = 0.30
    nonisolated static let spring = SpringParameters(stiffness: 560, dampingRatio: 0.78)
    nonisolated static let lift = 0.08
    nonisolated static let shellScale = 0.955
    /// How far a path that would cross the spread centre bows out around it (fraction of its length).
    nonisolated static let bow = 0.22
    /// Extra scale at mid-flight for the longest flight: the copy rises toward the reader.
    nonisolated static let depth = 0.14
    /// Lean into the curve at mid-flight (radians, full bow).
    nonisolated static let tilt = 0.10

    let opening: Bool
    /// Holds the copies (stacked by flight length, longest on top); the caller places it.
    let container = CALayer()
    private(set) var reversed = false
    private(set) var time = 0.0
    private(set) var proxies: [BurstProxy] = []
    let spreadCenter: CGPoint
    private weak var navigation: TimelineNavigation?
    private weak var space: UIView?
    private var resolved = false
    private var abandoned = false
    private(set) var shellOpacity: Tween
    private(set) var shellScaleTween: Tween
    private(set) var gridOpacity: Tween
    /// Days whose cells are empty on the page while their copies fly.
    let liftedDays: Set<Int>

    // MARK: Burst

    init(burst snapshot: BookBurstSnapshot, navigation: TimelineNavigation?, space: UIView) {
        opening = true
        self.navigation = navigation
        self.space = space
        let spreadCenter = CGPoint(x: snapshot.spreadBounds.midX, y: snapshot.spreadBounds.midY)
        self.spreadCenter = spreadCenter
        // The newest days land at the top of the month in the grid: they are the ones in view.
        let cells = snapshot.cells.filter { $0.image != nil || $0.face != nil }
            .sorted { $0.day > $1.day }
            .prefix(Self.maxProxies)
        let reach = cells.map { Self.distance($0.center, spreadCenter) }.max() ?? 1
        let span = max(snapshot.spreadBounds.width, snapshot.spreadBounds.height)
        let proxies: [BurstProxy] = cells.map { cell in
            let r = Self.distance(cell.center, spreadCenter)
            let ratio = reach > 0 ? r / reach : 0
            let pose = Pose(center: cell.center, size: cell.size, angle: cell.angle)
            let proxy = BurstProxy(id: cell.photo.id, day: cell.day, isCover: true, book: pose, start: pose,
                                   delay: Self.maxStagger * ratio, direction: Self.unit(from: spreadCenter, to: cell.center),
                                   kick: CGFloat(0.06 * span * (0.55 + 0.45 * ratio)),
                                   image: cell.image ?? cell.face, face: cell.face)
            proxy.faceOpacity = Tween(from: 1, to: 0, start: proxy.delay, duration: 0.10, curve: .easeOut)
            return proxy
        }
        self.proxies = proxies
        liftedDays = Set(proxies.map(\.day))
        container.frame = space.bounds
        for proxy in proxies { container.addSublayer(proxy.layer) }
        shellOpacity = Tween(from: 1, to: 0, start: 0, duration: 0.09, curve: .easeOut)
        shellScaleTween = Tween(from: 1, to: Self.shellScale, start: 0, duration: 0.16, curve: .easeOut)
        gridOpacity = Tween(from: 0, to: 1, start: 0.24, duration: 0.12, curve: .smooth)
    }

    // MARK: Collapse

    init(collapse snapshot: BookBurstSnapshot, items: [TimelineVisibleItem], navigation: TimelineNavigation?,
         space: UIView, calendar: PhotoCalendar = .current) {
        opening = false
        self.navigation = navigation
        self.space = space
        let spreadCenter = CGPoint(x: snapshot.spreadBounds.midX, y: snapshot.spreadBounds.midY)
        self.spreadCenter = spreadCenter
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
        let reach = chosen.map { Self.distance(CGPoint(x: $0.item.frame.midX, y: $0.item.frame.midY), spreadCenter) }.max() ?? 1
        let proxies: [BurstProxy] = chosen.map { entry in
            let frame = entry.item.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let ratio = reach > 0 ? Self.distance(center, spreadCenter) / reach : 0
            let grid = Pose(center: center, size: frame.size, angle: 0)
            let book = Pose(center: entry.cell.center, size: entry.cell.size, angle: entry.cell.angle)
            let proxy = BurstProxy(id: entry.item.photo.id, day: entry.cell.day, isCover: entry.cover, book: book, start: grid,
                                   delay: Self.maxStagger * ratio, direction: .zero, kick: 0,
                                   image: entry.item.image, face: entry.cover ? entry.cell.face : nil)
            proxy.grid = grid
            proxy.faceOpacity = Tween(from: 0, to: 1, start: proxy.delay + 0.20, duration: 0.08, curve: .smooth)
            if !entry.cover {
                // Other photos of the day sink into the cell under its cover.
                proxy.opacity = Tween(from: 1, to: 0, start: proxy.delay + 0.13, duration: 0.13, curve: .easeIn)
            }
            return proxy
        }
        self.proxies = proxies
        liftedDays = Set(proxies.filter(\.isCover).map(\.day))
        container.frame = space.bounds
        for proxy in proxies { container.addSublayer(proxy.layer) }
        Self.plan(proxies, toBook: true, center: spreadCenter)
        resolved = true
        shellOpacity = Tween(from: 0, to: 1, start: 0.10, duration: 0.20, curve: .smooth)
        shellScaleTween = Tween(from: Self.shellScale, to: 1, start: 0.05, duration: 0.32, curve: .easeOut)
        gridOpacity = Tween(from: 1, to: 0, start: 0, duration: 0.12, curve: .easeOut)
        navigation?.hide(Set(proxies.map(\.id)))
    }

    // MARK: Frames

    func advance(by delta: Double) {
        time += delta
        if opening, !resolved, !reversed { resolve() }
        for proxy in proxies where proxy.leg == nil {
            if reversed {
                proxy.leg = BurstLeg(start: time, from: proxy.kicked(at: time), velocity: proxy.kickVelocity(at: time), to: proxy.book)
            } else if opening {
                guard let grid = proxy.grid, time >= proxy.delay + Self.legDelay else { continue }
                // The spring takes over from the kick, momentum included: out, then home.
                proxy.leg = BurstLeg(start: time, from: proxy.kicked(at: time), velocity: proxy.kickVelocity(at: time),
                                     to: grid, arc: proxy.arc)
                proxy.decayStart = time + 0.03
            } else if time >= proxy.delay {
                proxy.leg = BurstLeg(start: time, from: proxy.start, velocity: nil, to: proxy.book, arc: proxy.arc)
                proxy.decayStart = time + 0.08
            }
        }
        if opening, !resolved, !abandoned, time > 0.30 {
            // The grid never reported its cells: let the copies go with the book.
            abandoned = true
            for proxy in proxies { proxy.opacity = Tween(from: 1, to: 0, start: time, duration: 0.12, curve: .easeOut) }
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
                proxy.opacity = Tween(from: 1, to: 0, start: time, duration: 0.10, curve: .easeOut)
            }
        }
        Self.plan(proxies, toBook: false, center: spreadCenter)
        navigation.hide(Set(proxies.map(\.id)))
        var images: [String: CGImage] = [:]
        for proxy in proxies { if let image = proxy.image { images[proxy.id] = image } }
        navigation.seed(images)
    }

    /// Sends every copy back to the book from wherever it is (burst interrupted).
    func reverse() {
        guard opening, !reversed else { return }
        reversed = true
        for proxy in proxies {
            if let leg = proxy.leg {
                let current = leg.pose(at: time)
                proxy.settleFlight(at: time)
                proxy.leg = BurstLeg(start: time, from: current, velocity: leg.velocity(at: time), to: proxy.book)
            } else {
                proxy.leg = BurstLeg(start: time, from: proxy.kicked(at: time), velocity: proxy.kickVelocity(at: time),
                                     to: proxy.book)
            }
            if proxy.decayStart == nil || proxy.decayStart! > time { proxy.decayStart = time }
            proxy.faceOpacity.retarget(to: 1, at: time, delay: 0.17, duration: 0.10, curve: .smooth)
        }
        shellOpacity.retarget(to: 1, at: time, delay: 0.05, duration: 0.20, curve: .smooth)
        shellScaleTween.retarget(to: 1, at: time, delay: 0, duration: 0.30, curve: .easeOut)
        gridOpacity.retarget(to: 0, at: time, delay: 0, duration: 0.08, curve: .easeOut)
    }

    var isComplete: Bool {
        let tweens = shellOpacity.isDone(at: time) && shellScaleTween.isDone(at: time) && gridOpacity.isDone(at: time)
        guard tweens else { return false }
        if opening, !resolved, !abandoned { return false }
        return proxies.allSatisfy { proxy in
            if proxy.opacity.to == 0, proxy.opacity.isDone(at: time) { return true }
            return proxy.leg?.isLanded(at: time) == true
        }
    }

    /// 0 = book, 1 = grid (for callers that need a single number).
    var progress: Double { gridOpacity.value(at: time) }

    /// Poses the flying copies (the caller owns the transaction).
    func applyProxies() {
        for proxy in proxies { proxy.apply(at: time) }
    }

    /// Removes the copies; on a completed burst the grid cells take over in the same frame.
    func tearDown() {
        container.removeFromSuperlayer()
        navigation?.hide([])
    }

    /// The calendar runs oldest first and the grid newest first, so the paths cross. Each path
    /// bows away from where they bunch up (the middle of all the paths) instead of all passing
    /// through it, and the copies stack and rise by how far they go, so a crossing reads as one
    /// photo passing over another.
    private static func plan(_ proxies: [BurstProxy], toBook: Bool, center _: CGPoint) {
        var lengths: [Double] = []
        var sumX = 0.0
        var sumY = 0.0
        var flying = 0.0
        for proxy in proxies {
            guard let grid = proxy.grid else { lengths.append(0); continue }
            lengths.append(distance(grid.center, proxy.book.center))
            sumX += Double(grid.center.x + proxy.book.center.x) / 2
            sumY += Double(grid.center.y + proxy.book.center.y) / 2
            flying += 1
        }
        guard flying > 0 else { return }
        let center = CGPoint(x: sumX / flying, y: sumY / flying)
        let longest = max(lengths.max() ?? 1, 1)
        for (proxy, length) in zip(proxies, lengths) {
            guard let grid = proxy.grid, length > 1 else { continue }
            let from = toBook ? grid.center : proxy.book.center
            let to = toBook ? proxy.book.center : grid.center
            let dx = Double(to.x - from.x) / length
            let dy = Double(to.y - from.y) / length
            // Normal to the path, and which side of it the centre lies on.
            let nx = -dy
            let ny = dx
            var side = Double(center.x - from.x) * nx + Double(center.y - from.y) * ny
            let along = Double(center.x - from.x) * dx + Double(center.y - from.y) * dy
            if abs(side) < 1 { side = Double(from.x - center.x) >= 0 ? -1 : 1 }
            // Only paths that pass near the centre (between their ends) need to bow.
            let reach = 0.6 * length
            let passes = along > 0 && along < length
            let closeness = passes ? max(0, 1 - abs(side) / reach) : 0
            let amount = bow * length * closeness
            let sign: Double = side > 0 ? -1 : 1
            proxy.arc = CGVector(dx: nx * amount * sign, dy: ny * amount * sign)
            proxy.depth = depth * length / longest
            proxy.lean = tilt * closeness * sign
            proxy.layer.zPosition = CGFloat(length / longest)
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x)
        let dy = Double(a.y - b.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    private static func unit(from a: CGPoint, to b: CGPoint) -> CGVector {
        let length = distance(a, b)
        guard length > 0.5 else { return CGVector(dx: 0, dy: -1) }
        return CGVector(dx: Double(b.x - a.x) / length, dy: Double(b.y - a.y) / length)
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
    let start: BurstFlight.Pose
    let delay: Double
    let direction: CGVector
    let kick: CGFloat
    let image: CGImage?
    var leg: BurstLeg?
    var decayStart: Double?
    /// Mid-flight sideways offset, extra scale and lean (see ``BurstFlight/plan``).
    var arc = CGVector.zero
    var depth = 0.0
    var lean = 0.0
    /// After a reversal: the rise and lean the copy had, easing back out.
    private var settling: (scale: Double, angle: Double, start: Double)?
    var faceOpacity = Tween(from: 0, to: 0, start: 0, duration: 0, curve: .linear)
    var opacity = Tween(from: 1, to: 1, start: 0, duration: 0, curve: .linear)

    init(id: String, day: Int, isCover: Bool, book: BurstFlight.Pose, start: BurstFlight.Pose, delay: Double,
         direction: CGVector, kick: CGFloat, image: CGImage?, face: CGImage?) {
        self.id = id
        self.day = day
        self.isCover = isCover
        self.book = book
        self.start = start
        self.delay = delay
        self.direction = direction
        self.kick = kick
        self.image = image
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.allowsEdgeAntialiasing = book.angle != 0
        if let face {
            faceLayer.contents = face
            faceLayer.contentsGravity = .resizeAspectFill
            layer.addSublayer(faceLayer)
        }
        apply(at: 0)
    }

    /// Where the kick has pushed the copy by [t] (before its spring leg starts).
    func kicked(at t: Double) -> BurstFlight.Pose {
        let push = kick * CGFloat(Tween.ease(.easeOut, (t - delay) / BurstFlight.kickRise))
        var pose = start
        pose.center.x += direction.dx * push
        pose.center.y += direction.dy * push
        return pose
    }

    /// The kick's speed at [t], for the spring that takes over.
    func kickVelocity(at t: Double) -> BurstLeg.Velocity {
        let x = (t - delay) / BurstFlight.kickRise
        guard x > 0, x < 1 else { return BurstLeg.Velocity() }
        let rest = 1 - x
        let speed = Double(kick) * 3 * rest * rest / BurstFlight.kickRise
        return BurstLeg.Velocity(x: Double(direction.dx) * speed, y: Double(direction.dy) * speed)
    }

    /// Lift-off envelope: rises over the kick, falls back to 0 while the spring carries the copy.
    private func envelope(at t: Double) -> Double {
        let rise = Tween.ease(.easeOut, (t - delay) / BurstFlight.kickRise)
        guard let decayStart else { return rise }
        return rise * (1 - Tween.ease(.smooth, (t - decayStart) / 0.20))
    }

    /// Extra scale and angle of the flight itself at [t].
    private func flight(at t: Double) -> (scale: Double, angle: Double) {
        if let settling {
            let keep = 1 - Tween.ease(.smooth, (t - settling.start) / 0.24)
            return (settling.scale * keep, settling.angle * keep)
        }
        let bump = leg?.bump(at: t) ?? 0
        return (depth * bump, lean * bump)
    }

    /// Freezes the flight's rise and lean where they are, to ease out from (the path changed).
    func settleFlight(at t: Double) {
        let current = flight(at: t)
        settling = (current.scale, current.angle, t)
    }

    func apply(at t: Double) {
        let pose = leg?.pose(at: t) ?? kicked(at: t)
        let env = envelope(at: t)
        let extra = flight(at: t)
        let scale = 1 + BurstFlight.lift * env + extra.scale
        let size = CGSize(width: max(1, pose.size.width), height: max(1, pose.size.height))
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.position = pose.center
        layer.setAffineTransform(CGAffineTransform(rotationAngle: pose.angle + extra.angle).scaledBy(x: scale, y: scale))
        layer.opacity = Float(opacity.value(at: t))
        if faceLayer.superlayer != nil {
            faceLayer.frame = layer.bounds
            faceLayer.opacity = Float(faceOpacity.value(at: t))
        }
    }
}

/// One spring flight of a copy toward a pose, blended onto it exactly at the end so the
/// hand-off to a real cell never jumps.
struct BurstLeg {
    let start: Double
    let target: BurstFlight.Pose
    /// Sideways offset at mid-flight, nothing at either end.
    let arc: CGVector
    /// The axis with the longer travel measures how far along the flight is.
    private let progressAlongX: Bool
    private let travel: Double
    private let x: SpringCurve
    private let y: SpringCurve
    private let w: SpringCurve
    private let h: SpringCurve
    private let a: SpringCurve

    struct Velocity {
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0, a = 0.0
    }

    init(start: Double, from: BurstFlight.Pose, velocity: Velocity?, to target: BurstFlight.Pose, arc: CGVector = .zero) {
        self.start = start
        self.target = target
        self.arc = arc
        let travelX = Double(target.center.x - from.center.x)
        let travelY = Double(target.center.y - from.center.y)
        progressAlongX = abs(travelX) >= abs(travelY)
        travel = progressAlongX ? travelX : travelY
        let v = velocity ?? Velocity()
        let k = BurstFlight.spring.stiffness
        let zeta = BurstFlight.spring.dampingRatio
        x = SpringCurve(start: Double(from.center.x), velocity: v.x, target: Double(target.center.x), stiffness: k, dampingRatio: zeta)
        y = SpringCurve(start: Double(from.center.y), velocity: v.y, target: Double(target.center.y), stiffness: k, dampingRatio: zeta)
        // Size and angle settle without overshoot: a photo that grows past its cell reads as a wobble.
        w = SpringCurve(start: Double(from.size.width), velocity: v.w, target: Double(target.size.width), stiffness: k, dampingRatio: 1)
        h = SpringCurve(start: Double(from.size.height), velocity: v.h, target: Double(target.size.height), stiffness: k, dampingRatio: 1)
        a = SpringCurve(start: from.angle, velocity: v.a, target: target.angle, stiffness: k, dampingRatio: 1)
    }

    private func blend(at t: Double) -> Double {
        Tween.ease(.smooth, (t - start - BurstFlight.blendStart) / (BurstFlight.blendEnd - BurstFlight.blendStart))
    }

    /// 0 at either end of the flight, 1 halfway.
    func bump(at t: Double) -> Double {
        guard abs(travel) > 0.5 else { return 0 }
        let local = max(0, t - start)
        let curve = progressAlongX ? x : y
        let progress = 1 - (curve.value(at: local) - curve.end) / -travel
        let clamped = min(max(progress, 0), 1)
        return sin(Double.pi * clamped) * (1 - blend(at: t))
    }

    func pose(at t: Double) -> BurstFlight.Pose {
        let local = max(0, t - start)
        let b = blend(at: t)
        func mix(_ curve: SpringCurve) -> Double {
            let value = curve.value(at: local)
            return value + (curve.end - value) * b
        }
        let bow = bump(at: t)
        let center = CGPoint(x: mix(x) + Double(arc.dx) * bow, y: mix(y) + Double(arc.dy) * bow)
        return BurstFlight.Pose(center: center, size: CGSize(width: mix(w), height: mix(h)), angle: mix(a))
    }

    func velocity(at t: Double) -> Velocity {
        let local = max(0, t - start)
        let keep = 1 - blend(at: t)
        return Velocity(x: x.velocity(at: local) * keep, y: y.velocity(at: local) * keep, w: w.velocity(at: local) * keep,
                        h: h.velocity(at: local) * keep, a: a.velocity(at: local) * keep)
    }

    func isLanded(at t: Double) -> Bool { t - start >= BurstFlight.blendEnd }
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
