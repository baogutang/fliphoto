import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// One haptic, platform neutral (what the engine asks the Taptic Engine for).
public enum HapticPrimitive: Hashable, Sendable {
    public enum ImpactStyle: Hashable, Sendable { case light, medium, heavy, soft, rigid }

    /// `UISelectionFeedbackGenerator`: the system picker detent.
    case selection
    /// `UIImpactFeedbackGenerator(style:)` at an intensity 0...1.
    case impact(ImpactStyle, intensity: Double)
}

/// The four moments of FliPhoto and what each feels like. Android composes vibration
/// primitives (LOW_TICK, TICK, THUD, CLICK); these are the nearest iOS generators.
public enum HapticPlan {
    /// Default detent strength (Android `wheelDetent()`).
    public static let defaultDetent: Double = 0.45

    /// Watch-crown detent as a book or photo passes the pointer. Light detents are the system
    /// picker tick; stronger ones (the photo wheel's "keep", 0.7) a rigid tap.
    public static func wheelDetent(intensity: Double = defaultDetent) -> HapticPrimitive {
        intensity <= 0.5 ? .selection : .impact(.rigid, intensity: min(max(intensity, 0.2), 1))
    }

    /// A page coming to rest, with the land sound. [strength] 0...1 from the landing speed.
    public static func pageLand(strength: Double = 0.7) -> HapticPrimitive {
        .impact(.soft, intensity: 0.3 + 0.45 * min(max(strength, 0), 1))
    }

    /// Hardcover thud: closing a book, a photo going to the bin (heavy).
    public static func bookThud(heavy: Bool = false) -> HapticPrimitive {
        .impact(.heavy, intensity: heavy ? 0.88 : 0.62)
    }

    /// Light crisp click for chrome buttons and toggles.
    public static func tapClick() -> HapticPrimitive {
        .impact(.light, intensity: 0.55)
    }
}

/// Drops detents that come faster than the Taptic Engine can render distinctly (a fast spin
/// passes 60+ items a second). Pure; time in seconds.
public struct DetentThrottle: Sendable {
    public static let minimumInterval: Double = 1.0 / 40

    private var last: Double?

    public init() {}

    public mutating func allow(at now: Double) -> Bool {
        if let last, now - last < Self.minimumInterval { return false }
        last = now
        return true
    }
}

/// Haptics (Android `HapticEngine`). Generators are created lazily and kept; ``prepare()`` on
/// touch down makes the first tap of a gesture land on time.
@MainActor
public final class HapticEngine {
    public var isEnabled = true

    /// Every request, before it is played (or dropped). Debug / tests.
    public var onPlay: ((HapticPrimitive, _ played: Bool) -> Void)?

    private var throttle = DetentThrottle()

    public init() {}

    /// Wakes the Taptic Engine (call on touch down of a wheel or a page).
    public func prepare() {
        #if canImport(UIKit)
        guard isEnabled else { return }
        selection.prepare()
        impact(.rigid).prepare()
        impact(.soft).prepare()
        #endif
    }

    public func wheelDetent(intensity: Double = HapticPlan.defaultDetent) {
        let allowed = throttle.allow(at: ProcessInfo.processInfo.systemUptime)
        fire(HapticPlan.wheelDetent(intensity: intensity), allowed: allowed)
    }

    public func pageLand(strength: Double = 0.7) { fire(HapticPlan.pageLand(strength: strength)) }

    public func bookThud(heavy: Bool = false) { fire(HapticPlan.bookThud(heavy: heavy)) }

    public func tapClick() { fire(HapticPlan.tapClick()) }

    private func fire(_ primitive: HapticPrimitive, allowed: Bool = true) {
        let play = isEnabled && allowed
        onPlay?(primitive, play)
        guard play else { return }
        #if canImport(UIKit)
        switch primitive {
        case .selection:
            selection.selectionChanged()
        case let .impact(style, intensity):
            impact(style).impactOccurred(intensity: CGFloat(intensity))
        }
        #endif
    }

    #if canImport(UIKit)
    private lazy var selection = UISelectionFeedbackGenerator()
    private var impacts: [HapticPrimitive.ImpactStyle: UIImpactFeedbackGenerator] = [:]

    private func impact(_ style: HapticPrimitive.ImpactStyle) -> UIImpactFeedbackGenerator {
        if let g = impacts[style] { return g }
        let g = UIImpactFeedbackGenerator(style: style.uiStyle)
        impacts[style] = g
        return g
    }
    #endif
}

#if canImport(UIKit)
extension HapticPrimitive.ImpactStyle {
    var uiStyle: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .light: .light
        case .medium: .medium
        case .heavy: .heavy
        case .soft: .soft
        case .rigid: .rigid
        }
    }
}
#endif
