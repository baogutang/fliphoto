import FPPhysics
import Foundation

/// A leaf has the right half of spread k on its front and the left half of k+1 on its back.
struct BookTurn {
    enum Event: Equatable {
        case lift(leaf: Int, side: Int, duration: Double, riffle: Bool)
        case coverClosing
        case land(strength: Double, closedCover: Bool)
    }

    struct Leaf {
        enum Mode { case rest, held, flying }

        var mode = Mode.rest
        var position: Double
        var velocity = 0.0
        var target: Int
        var origin: Int
        var flight: LeafFlight?
        var start = 0.0
        var liftPending = false
        var closePending = false
        var riffle = false
        var wasFlying = false

        init(side: Int) {
            position = Double(side)
            target = side
            origin = side
        }

        var returning: Bool { origin == target }
    }

    struct Boundary {
        let side: Int
        var angle = 0.0
        var releaseTime: Double?
        var releaseAngle = 0.0
    }

    private(set) var page: Int
    private(set) var leaves: [Leaf]
    private(set) var positions: [Double]
    private(set) var leftPress = LandingPress()
    private(set) var rightPress = LandingPress()
    private(set) var boundary: Boundary?
    private(set) var activeRange: ClosedRange<Int>?
    private(set) var time = 0.0

    init(count: Int, page: Int) {
        self.page = min(max(page, 0), max(0, count - 1))
        let settledPage = self.page
        leaves = (0..<max(0, count - 1)).map { Leaf(side: $0 < settledPage ? 1 : 0) }
        positions = leaves.map(\.position)
    }

    var lastPage: Int { leaves.count }

    /// Where a held leaf's edge is (book x) when it is picked up [radius] from the spine.
    static func dragAnchor(_ g: BookGeometry, radius: Double, position: Double) -> Double {
        g.leafX(u: radius, angle: g.angle(ofPosition: position))
    }

    /// The leaf position for a horizontal drag of [distance] book points from where it was picked
    /// up: the point [radius] from the spine stays under the finger (or the trackpad's synthetic one).
    static func dragPosition(_ g: BookGeometry, anchor: Double, radius: Double, distance: Double) -> Double {
        let angle: Double = g.solveLeafAngle(x: anchor + distance, u: radius)
        return g.position(ofAngle: angle)
    }
    var isTurning: Bool { activeRange != nil || boundary != nil }
    var isBusy: Bool { isTurning || leftPress.isActive || rightPress.isActive }
    var needsFrames: Bool {
        leftPress.isActive || rightPress.isActive || boundary?.releaseTime != nil
            || leaves.contains { $0.mode == .flying }
    }

    mutating func snap(to page: Int) {
        self = BookTurn(count: lastPage + 1, page: page)
    }

    mutating func turn(to page: Int) {
        retarget(page, programmatic: true)
        if boundary != nil { releaseBoundary() }
        updatePositions()
    }

    mutating func grab(_ index: Int) {
        leaves[index].position = positions[index]
        leaves[index].wasFlying = leaves[index].mode == .flying
        leaves[index].mode = .held
        updatePositions()
    }

    func caughtFlying(_ index: Int, toward side: Int) -> Bool {
        let leaf = leaves[index]
        return leaf.mode == .held && leaf.wasFlying && leaf.target == side
    }

    mutating func resume(_ index: Int) {
        let leaf = leaves[index]
        guard leaf.mode == .held, leaf.wasFlying else { return }
        schedule(index, side: leaf.target, duration: releaseDuration(leaf, toward: leaf.target))
        updatePositions()
    }

    mutating func drag(_ index: Int, to value: Double) {
        let upper = index > 0 ? positions[index - 1] : 1
        let lower = index < lastPage - 1 ? positions[index + 1] : 0
        leaves[index].position = min(max(value, lower), upper)
        updatePositions()
    }

    mutating func release(_ index: Int, velocity: Double, forcedSide: Int? = nil) {
        let side = forcedSide ?? (positions[index] > 0.5 ? 1 : 0)
        let before = leaves[index]
        leaves[index].velocity = min(max(velocity, -8), 8)
        if side != before.target {
            leaves[index].liftPending = side != before.origin
            leaves[index].closePending = index == 0 && side == 0 && side != before.origin
            leaves[index].riffle = hasOtherFlights(except: index)
        }
        let targetPage = side == 1 ? max(page, index + 1) : min(page, index)
        schedule(index, side: side, duration: releaseDuration(leaves[index], toward: side))
        retarget(targetPage, programmatic: false)
        updatePositions()
    }

    mutating func grabBoundary(_ side: Int) {
        if boundary?.side == side {
            boundary?.releaseTime = nil
        } else {
            boundary = Boundary(side: side)
        }
    }

    mutating func dragBoundary(to angle: Double) {
        boundary?.angle = min(max(angle, 0), BookGeometry.maxLift)
    }

    mutating func releaseBoundary() {
        guard let boundary, boundary.releaseTime == nil else { return }
        self.boundary?.releaseAngle = boundary.angle
        self.boundary?.releaseTime = time
    }

    mutating func step(_ delta: Double, closeLead: Double, emit: (Event) -> Void) {
        time += delta
        leftPress.advance(to: time)
        rightPress.advance(to: time)
        if let range = activeRange {
            // Forward leaves land in ascending order. Backward leaves land in descending order.
            for index in range where leaves[index].target == 1 {
                advance(index, closeLead: closeLead, emit: emit)
            }
            for index in range.reversed() where leaves[index].target == 0 {
                advance(index, closeLead: closeLead, emit: emit)
            }
        }
        if let boundary, let release = boundary.releaseTime {
            let spring = BookMotion.settleSpring(x0: boundary.releaseAngle, v0: 0, t: time - release)
            if spring.x <= 0 || (abs(spring.x) < 0.0015 && abs(spring.v) < 0.02) {
                self.boundary = nil
                if boundary.releaseAngle > 0.01 {
                    land(side: boundary.side, strength: BookMotion.returnStrength, dim: 0)
                    emit(.land(strength: BookMotion.returnStrength, closedCover: false))
                }
            } else {
                self.boundary?.angle = spring.x
            }
        }
        updatePositions()
    }

    private mutating func advance(_ index: Int, closeLead: Double, emit: (Event) -> Void) {
        let leaf = leaves[index]
        guard leaf.mode == .flying, let flight = leaf.flight else { return }
        let elapsed = time - leaf.start
        guard elapsed > 0 else { return }
        let remaining = flight.duration - elapsed
        let neighbor = index + (leaf.target == 1 ? -1 : 1)
        let blocked = leaves.indices.contains(neighbor) && leaves[neighbor].mode != .rest

        if leaf.liftPending {
            leaves[index].liftPending = false
            emit(.lift(leaf: index, side: leaf.target, duration: max(remaining, 0), riffle: leaf.riffle))
        }
        if leaf.closePending, remaining <= closeLead {
            leaves[index].closePending = false
            emit(.coverClosing)
        }
        let progress = flight.progress(elapsed: elapsed)
        leaves[index].position = flight.position(at: progress)
        leaves[index].velocity = flight.velocity(at: progress)
        guard progress == 1, !blocked else { return }

        let strength = leaf.returning ? BookMotion.returnStrength : BookMotion.landStrength(speed: flight.landingSpeed)
        land(side: leaf.target, strength: strength, dim: leaf.returning ? 0 : BookMotion.landDim)
        leaves[index] = Leaf(side: leaf.target)
        emit(.land(strength: strength, closedCover: index == 0 && leaf.target == 0 && !leaf.returning))
    }

    private mutating func land(side: Int, strength: Double, dim: Double) {
        if side == 1 {
            leftPress.land(at: time, strength: strength, dim: dim)
        } else {
            rightPress.land(at: time, strength: strength, dim: dim)
        }
    }

    private mutating func retarget(_ value: Int, programmatic: Bool) {
        page = min(max(value, 0), lastPage)
        func needsTurn(_ index: Int, side: Int) -> Bool {
            leaves[index].mode != .held && leaves[index].target != side
        }
        // Programmatic turns can only be requested in one direction from the committed spread.
        let forward = 0..<page
        let backward = (page..<lastPage).reversed()
        let count = forward.reduce(0) { $0 + (needsTurn($1, side: 1) ? 1 : 0) }
            + backward.reduce(0) { $0 + (needsTurn($1, side: 0) ? 1 : 0) }
        guard count > 0 else { return }
        let stagger = programmatic ? BookMotion.programmaticStagger(count: count) : 0
        var order = 0
        var isRiffle = hasOtherFlights(except: nil)
        for index in forward where needsTurn(index, side: 1) {
            send(index, side: 1, programmatic: programmatic, riffle: count > 1,
                 gainReduced: isRiffle, delay: Double(order) * stagger)
            order += 1
            isRiffle = true
        }
        for index in backward where needsTurn(index, side: 0) {
            send(index, side: 0, programmatic: programmatic, riffle: count > 1,
                 gainReduced: isRiffle, delay: Double(order) * stagger)
            order += 1
            isRiffle = true
        }
    }

    private mutating func send(_ index: Int, side: Int, programmatic: Bool, riffle: Bool,
                               gainReduced: Bool, delay: Double) {
        let leaf = leaves[index]
        leaves[index].position = positions[index]
        leaves[index].liftPending = side != leaf.origin
        leaves[index].closePending = index == 0 && side == 0 && side != leaf.origin
        leaves[index].riffle = gainReduced
        let duration = programmatic
            ? BookMotion.programmaticDuration(distance: abs(Double(side) - positions[index]), riffle: riffle)
            : releaseDuration(leaves[index], toward: side)
        schedule(index, side: side, duration: duration, delay: delay)
    }

    private mutating func schedule(_ index: Int, side: Int, duration: Double, delay: Double = 0) {
        let leaf = leaves[index]
        let start = time + delay
        var span = duration
        let ahead = index + (side == 1 ? -1 : 1)
        if leaves.indices.contains(ahead), leaves[ahead].mode == .flying, leaves[ahead].target == side,
           let flight = leaves[ahead].flight {
            // Preserve the stacking order even when a later flick starts with a faster release.
            let end = leaves[ahead].start + flight.duration
            span = max(span, end + 0.016 - start)
        }
        leaves[index].flight = LeafFlight(from: leaf.position, target: side, velocity: leaf.velocity,
                                         duration: span, delayed: delay > 0)
        leaves[index].start = start
        leaves[index].target = side
        leaves[index].mode = .flying
    }

    private func releaseDuration(_ leaf: Leaf, toward side: Int) -> Double {
        BookMotion.flightDuration(distance: abs(Double(side) - leaf.position),
                                  velocityToward: leaf.velocity * (side == 1 ? 1 : -1))
    }

    private func hasOtherFlights(except index: Int?) -> Bool {
        leaves.indices.contains { $0 != index && leaves[$0].mode == .flying && !leaves[$0].returning }
    }

    private mutating func updatePositions() {
        var ceiling = 1.0
        var first: Int?
        var last = 0
        for index in leaves.indices {
            ceiling = min(ceiling, leaves[index].position)
            positions[index] = ceiling
            if leaves[index].mode != .rest {
                if first == nil { first = index }
                last = index
            }
        }
        activeRange = first.map { $0...last }
    }
}
