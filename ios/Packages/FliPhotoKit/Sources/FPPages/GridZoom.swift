import CoreGraphics
import Foundation

/// How dense the timeline grid is, like the system Photos grid: each level is a target cell
/// width, so the column count follows the room there is (the same level is 4 columns on a phone
/// and 11 on a 13-inch iPad in landscape).
public enum GridZoomLevel: Int, CaseIterable, Sendable {
    /// Big pictures, ≈ 360 pt.
    case l0
    case l1
    case l2
    /// The default, ≈ 115 pt: the grid's column rule before zooming existed.
    case l3
    case l4
    /// A whole year at a glance, ≈ 46 pt.
    case l5

    public static let standard = GridZoomLevel.l3

    /// Target cell width, points.
    var target: CGFloat {
        switch self {
        case .l0: return 360
        case .l1: return 220
        case .l2: return 150
        case .l3: return 115
        case .l4: return 76
        case .l5: return 46
        }
    }
}

/// One zoom level as laid out at a given width. Levels that would get the same column count as
/// their neighbour are merged into one rung (small screens).
struct GridZoomRung: Sendable, Equatable {
    /// The level this rung is known by (the default level if it is one of [levels]).
    let level: GridZoomLevel
    /// Every level that lands on this column count.
    let levels: [GridZoomLevel]
    let columns: Int
    let gap: CGFloat
    let side: CGFloat

    /// Badges (video length, …) only on cells at least this wide; below it the gap narrows to 1 pt.
    static let badgeMinimum: CGFloat = 70

    var showsBadges: Bool { side >= Self.badgeMinimum }
    /// The month headers fold into one small line on the year-at-a-glance level.
    var compactHeaders: Bool { levels.contains(.l5) }
}

/// The zoom levels at one width, from the biggest cells (index 0) to the smallest, and the maths
/// of pinching between them. A pinch moves a continuous position `z` along the rungs (1.5 is
/// halfway between rung 1 and rung 2 in the log of the cell size); past either end it stretches
/// with a rubber band.
struct GridZoomLadder: Sendable, Equatable {
    let width: CGFloat
    let rungs: [GridZoomRung]

    init(width: CGFloat) {
        self.width = width
        var columns: [Int] = []
        for level in GridZoomLevel.allCases {
            let raw = Self.columns(for: level, width: width)
            // Never fewer columns than a bigger level (the default rule has a floor of 4).
            let previous = columns.last ?? 1
            columns.append(max(raw, previous))
        }
        var rungs: [GridZoomRung] = []
        var start = 0
        let levels = GridZoomLevel.allCases
        while start < levels.count {
            var end = start
            while end + 1 < levels.count, columns[end + 1] == columns[start] { end += 1 }
            let merged = Array(levels[start...end])
            let kept = merged.contains(.standard) ? GridZoomLevel.standard : merged[0]
            rungs.append(Self.rung(level: kept, levels: merged, columns: columns[start], width: width))
            start = end + 1
        }
        self.rungs = rungs
    }

    /// round(width / target), at least 1; the default level keeps the grid's own rule.
    static func columns(for level: GridZoomLevel, width: CGFloat) -> Int {
        if level == .standard { return TimelineGeometry.columns(for: width) }
        let ratio = Double(width / level.target)
        return max(1, Int(ratio.rounded()))
    }

    private static func rung(level: GridZoomLevel, levels: [GridZoomLevel], columns: Int, width: CGFloat) -> GridZoomRung {
        let count = CGFloat(columns)
        let wide = TimelineGeometry.gap
        let sideWide = max(1, (width - (count - 1) * wide) / count)
        if sideWide >= GridZoomRung.badgeMinimum {
            return GridZoomRung(level: level, levels: levels, columns: columns, gap: wide, side: sideWide)
        }
        let narrow: CGFloat = 1
        let sideNarrow = max(1, (width - (count - 1) * narrow) / count)
        return GridZoomRung(level: level, levels: levels, columns: columns, gap: narrow, side: sideNarrow)
    }

    var count: Int { rungs.count }

    /// The rung a remembered level lands on at this width.
    func index(of level: GridZoomLevel) -> Int {
        if let exact = rungs.firstIndex(where: { $0.levels.contains(level) }) { return exact }
        return rungs.indices.min { a, b in
            abs(rungs[a].level.rawValue - level.rawValue) < abs(rungs[b].level.rawValue - level.rawValue)
        } ?? 0
    }

    /// Cell side at a continuous position (log-linear between rungs, clamped to the ends).
    func side(at z: Double) -> CGFloat {
        guard rungs.count > 1 else { return rungs.first?.side ?? 1 }
        let clamped = min(max(z, 0), Double(rungs.count - 1))
        let lower = min(Int(clamped.rounded(.down)), rungs.count - 2)
        let fraction = clamped - Double(lower)
        let a = Double(rungs[lower].side)
        let b = Double(rungs[lower + 1].side)
        let value: Double = a * pow(b / a, fraction)
        return CGFloat(value)
    }

    /// The position whose cells are [side] wide, and how far (log of the size ratio) the size is
    /// past the biggest (positive) or smallest (negative) rung.
    func position(forSide side: CGFloat) -> (z: Double, overshoot: Double) {
        guard let first = rungs.first, let last = rungs.last else { return (0, 0) }
        let s = Double(max(side, 0.001))
        let biggest = Double(first.side)
        let smallest = Double(last.side)
        if s >= biggest { return (0, log(s / biggest)) }
        if s <= smallest { return (Double(rungs.count - 1), log(s / smallest)) }
        for index in 0..<(rungs.count - 1) {
            let a = Double(rungs[index].side)
            let b = Double(rungs[index + 1].side)
            if s <= a, s >= b {
                let span = log(a / b)
                let part = span > 0 ? log(a / s) / span : 0
                return (Double(index) + part, 0)
            }
        }
        return (Double(rungs.count - 1), 0)
    }

    /// Where a released pinch settles: one of the two rungs around [z], the nearer one unless the
    /// fingers were still moving. [velocity] is how fast the cells were shrinking, in the log of
    /// their size per second (negative: growing); the size it would reach in ``projection``
    /// seconds decides. From a whole rung only a quick pinch (``stepSpeed``) goes one step.
    func target(from z: Double, velocity: Double) -> Int {
        guard rungs.count > 1 else { return 0 }
        let last = Double(rungs.count - 1)
        var clamped = min(max(z, 0), last)
        // A hair off a rung counts as on it.
        if abs(clamped - clamped.rounded()) < 0.02 { clamped = clamped.rounded() }
        let lower = clamped.rounded(.down)
        let upper = clamped.rounded(.up)
        let speed = lower == upper && abs(velocity) < Self.stepSpeed ? 0 : velocity
        let size = Double(side(at: clamped)) * exp(-speed * Self.projection)
        let reached = position(forSide: CGFloat(size)).z
        let chosen: Double
        if lower == upper {
            chosen = min(max(reached.rounded(), lower - 1), lower + 1)
        } else {
            chosen = reached < (lower + upper) / 2 ? lower : upper
        }
        return Int(min(max(chosen, 0), last))
    }

    /// Seconds of the release velocity that count toward the target.
    static let projection = 0.08
    /// Slowest pinch (log of the size per second) that steps on from a level it ends on.
    static let stepSpeed = 1.5

    /// Most the grid stretches past the ends (log of the scale): about 16 %.
    static let stretchLimit = log(1.16)
    /// Resistance at the start of the stretch (1 = none).
    static let stretchStiffness = 0.55

    /// Log scale shown for a pinch [overshoot] (log) past the ends: follows at first, then resists.
    static func rubberBand(_ overshoot: Double) -> Double {
        let limit = stretchLimit
        let magnitude = limit * (1 - exp(-stretchStiffness * abs(overshoot) / limit))
        return overshoot < 0 ? -magnitude : magnitude
    }

    /// The overshoot that shows as [stretch] (the inverse of ``rubberBand(_:)``).
    static func overshoot(forStretch stretch: Double) -> Double {
        let limit = stretchLimit
        let ratio = min(abs(stretch) / limit, 0.999_999)
        let magnitude = -(limit / stretchStiffness) * log(1 - ratio)
        return stretch < 0 ? -magnitude : magnitude
    }

    /// The scroll offset that puts a point of a cell (its top at [cellTop], [fraction] of the way
    /// down) at [screenY] from the top of the view, kept inside the content.
    static func anchoredOffset(cellTop: CGFloat, side: CGFloat, fraction: CGFloat, screenY: CGFloat,
                               contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let raw = cellTop + fraction * side - screenY
        let maxOffset = max(0, contentHeight - viewportHeight)
        return min(max(raw, 0), maxOffset)
    }

    /// Where a level's content (0, 0) goes on screen when it is drawn [scale] times its size with
    /// its point [anchor] (content coordinates) at [point] (screen): under the fingers where it
    /// can be, but never showing past the top or bottom of the content, nor leaving a gap at one
    /// side while the other is cut off. At scale 1 this is ``anchoredOffset`` (negated).
    static func origin(anchor: CGPoint, point: CGPoint, scale: CGFloat, width: CGFloat, contentHeight: CGFloat,
                       viewport: CGSize) -> CGPoint {
        let spareX = viewport.width - width * scale
        let rawX = point.x - anchor.x * scale
        let x = min(max(rawX, min(0, spareX)), max(0, spareX))
        let spareY = viewport.height - contentHeight * scale
        let rawY = point.y - anchor.y * scale
        let y = spareY < 0 ? min(max(rawY, spareY), 0) : 0
        return CGPoint(x: x, y: y)
    }

    /// The level whose layout a pinch at [z] (and [overshoot] past an end) shows, coming from
    /// [current]: the nearest one, switching only a little past the middle between two levels,
    /// so fingers resting near the middle do not make the grid flicker between them.
    func layoutRung(at z: Double, overshoot: Double, current: Int) -> Int {
        let last = rungs.count - 1
        guard last > 0 else { return 0 }
        if overshoot > 0 { return 0 }
        if overshoot < 0 { return last }
        var rung = min(max(current, 0), last)
        while rung < last, z > Double(rung) + 0.5 + Self.switchMargin { rung += 1 }
        while rung > 0, z < Double(rung) - 0.5 - Self.switchMargin { rung -= 1 }
        return rung
    }

    /// Past the middle between two levels by this much (in levels) before the layout switches.
    static let switchMargin = 0.05

    /// Settling time of a release or a step: quick for a short way, never over 280 ms.
    static func settleDuration(distance: Double) -> Double {
        min(0.28, 0.16 + 0.12 * min(abs(distance), 1))
    }
}
