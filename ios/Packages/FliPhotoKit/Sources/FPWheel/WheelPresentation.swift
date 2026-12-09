import CoreGraphics
import FPCore
import FPPhysics
import FPStage

/// Sliding slot window. The spare slot leads the scroll so content enters before its label
/// becomes visible. Hysteresis keeps a spring landing from rebinding the edge slots twice.
struct WheelSlotWindow {
    private var anchor: Int?

    mutating func reset() { anchor = nil }

    mutating func indices(position: Double, count: Int, radius: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let position = min(max(position, 0), Double(count - 1))
        if let anchor, position >= Double(anchor) - 0.05, position < Double(anchor) + 1.05 {
            return Self.indices(anchor: anchor, count: count, radius: radius)
        }
        let anchor = Int(position.rounded(.down))
        self.anchor = anchor
        return Self.indices(anchor: anchor, count: count, radius: radius)
    }

    private static func indices(anchor: Int, count: Int, radius: Int) -> Range<Int> {
        let first = max(0, anchor - radius)
        let last = min(count - 1, anchor + radius + 1)
        return first..<(last + 1)
    }
}

/// In Reduce Motion the positions change at zero opacity. The fade uses the same display clock
/// as the wheel, independently of drag tracking and without slide or rotation between layouts.
struct WheelFade {
    private(set) var progress = 0.0

    init() {}
    init(fadingInFrom opacity: Double) { progress = (1 + opacity) / 2 }

    var opacity: Double { abs(2 * progress - 1) }
    var hasReachedMidpoint: Bool { progress >= 0.5 }
    var isFinished: Bool { progress >= 1 }

    mutating func step(_ delta: Double) {
        progress = min(1, progress + delta / Motion.transitionMin)
    }
}

enum HomeWheelLayout {
    static func selection(in books: [BookCollection], preferredID: String?) -> Int? {
        if let preferredID, let index = books.firstIndex(where: { $0.id == preferredID }) { return index }
        return books.indices.filter { books[$0].isYearBook }
            .max { (books[$0].year ?? 0) < (books[$1].year ?? 0) } ?? books.indices.first
    }

    /// A portrait stage stays centered in every window size. Chrome uses the safe window edges.
    static func chromeInset(for layout: StageLayout) -> CGFloat {
        switch layout.sizeClass {
        case .phone: min(16, layout.u(0.04))
        case .medium: 20
        case .large: 24
        }
    }

    /// On iPad, scale the wheel up within the centered stage while leaving phone geometry unchanged.
    static func wheelUnit(for layout: StageLayout) -> CGFloat? {
        guard layout.sizeClass != .phone else { return nil }
        return min(layout.width * 0.92, layout.height / 1.55)
    }
}
