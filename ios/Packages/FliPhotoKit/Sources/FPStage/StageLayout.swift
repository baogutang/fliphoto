import CoreGraphics
import SwiftUI

/// Safe-area insets in points, platform neutral.
public struct StageInsets: Hashable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static let zero = StageInsets()

    public init(_ insets: EdgeInsets) {
        self.init(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing)
    }

    public var edgeInsets: EdgeInsets { EdgeInsets(top: top, leading: left, bottom: bottom, trailing: right) }

    /// The insets as seen by content that is turned upright with ``StageOrientation/contentRotation``
    /// while the window stays portrait (iPhone). The hardware edges do not move, so a notch at
    /// the device top ends up on the left of content held [landscapeLeft], on the right of
    /// content held [landscapeRight].
    public func rotated(for orientation: StageOrientation) -> StageInsets {
        switch orientation {
        case .portrait: self
        // Device top edge points left: content left = device top.
        case .landscapeLeft: StageInsets(top: right, left: top, bottom: left, right: bottom)
        // Device top edge points right: content right = device top.
        case .landscapeRight: StageInsets(top: left, left: bottom, bottom: right, right: top)
        }
    }
}

/// Three window sizes (decided by the window, not the device: an iPad split view column is a
/// phone-sized window).
public enum StageSizeClass: Int, Comparable, Sendable, CaseIterable {
    /// Every iPhone, iPad Slide Over and narrow Split View columns. Shorter side < 600 pt.
    case phone
    /// Unfolded foldables, iPad mini, 11" iPads, half of a 13" iPad. Shorter side 600–899 pt.
    case medium
    /// 13" iPads full screen. Shorter side ≥ 900 pt.
    case large

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public static let mediumMinimum: CGFloat = 600
    public static let largeMinimum: CGFloat = 900

    public static func classify(_ size: CGSize) -> StageSizeClass {
        let short = min(size.width, size.height)
        if short >= largeMinimum { return .large }
        if short >= mediumMinimum { return .medium }
        return .phone
    }
}

/// The geometry every screen lays itself out with.
///
/// **Unit.** Android sizes everything by the screen width W of a portrait phone. Here
/// `unit = min(width, height / 1.75)`: on every iPhone in portrait (height/width ≥ 2) that is the
/// width, so phone layouts are the Android ones unchanged; on wide or short windows (iPad, Stage
/// Manager, a landscape iPad) the height bounds it, so a scene designed for a tall portrait
/// stage still fits. Lengths in FPPhysics geometries are fractions of this unit.
///
/// **Stage rect.** A `unit`-wide, full-height column centred in the window. Parts that were
/// designed for a portrait phone (wheel, book) place their scene in it; backdrops and chrome
/// use the whole window.
public struct StageLayout: Hashable, Sendable {
    /// Height / unit below which the unit is bounded by height.
    public static let stageAspect: CGFloat = 1.75

    /// The window (or the upright content box, see ``rotated(for:)``) in points.
    public var size: CGSize
    public var safeArea: StageInsets

    public init(size: CGSize, safeArea: StageInsets = .zero) {
        self.size = size
        self.safeArea = safeArea
    }

    public var width: CGFloat { size.width }
    public var height: CGFloat { size.height }

    public var unit: CGFloat { max(0, min(size.width, size.height / Self.stageAspect)) }

    public var sizeClass: StageSizeClass { .classify(size) }

    public var isLandscapeWindow: Bool { size.width > size.height }

    public var bounds: CGRect { CGRect(origin: .zero, size: size) }

    public var stageRect: CGRect {
        let u = unit
        return CGRect(x: (size.width - u) / 2, y: 0, width: u, height: size.height)
    }

    /// The bounds minus the safe area.
    public var safeRect: CGRect {
        CGRect(x: safeArea.left, y: safeArea.top,
               width: max(0, size.width - safeArea.left - safeArea.right),
               height: max(0, size.height - safeArea.top - safeArea.bottom))
    }

    /// Layout for content turned upright inside a portrait-locked window (iPhone held sideways):
    /// width and height swap, the safe area follows the hardware.
    public func rotated(for orientation: StageOrientation) -> StageLayout {
        guard orientation.isLandscape else { return self }
        return StageLayout(size: CGSize(width: size.height, height: size.width), safeArea: safeArea.rotated(for: orientation))
    }

    /// Points for a length given as a fraction of the unit.
    public func u(_ fraction: CGFloat) -> CGFloat { fraction * unit }
}

// MARK: - Environment

private struct StageLayoutKey: EnvironmentKey {
    static let defaultValue = StageLayout(size: CGSize(width: 393, height: 852))
}

extension EnvironmentValues {
    /// Layout of the screen being drawn. Set by ``StageLayoutReader``.
    public var stageLayout: StageLayout {
        get { self[StageLayoutKey.self] }
        set { self[StageLayoutKey.self] = newValue }
    }
}

/// Measures the whole window (it ignores the safe area) and publishes it as
/// ``EnvironmentValues/stageLayout``. The content is edge to edge, like Android: pad with
/// `layout.safeArea` where chrome must clear the notch / home indicator. The app puts one at
/// the root; a screen that turns its content upright passes `layout.rotated(for:)` down itself.
public struct StageLayoutReader<Content: View>: View {
    private let content: (StageLayout) -> Content

    public init(@ViewBuilder content: @escaping (StageLayout) -> Content) {
        self.content = content
    }

    public var body: some View {
        GeometryReader { safe in
            GeometryReader { full in
                let layout = StageLayout(size: full.size, safeArea: StageInsets(safe.safeAreaInsets))
                content(layout)
                    .frame(width: layout.width, height: layout.height)
                    .environment(\.stageLayout, layout)
            }
            .ignoresSafeArea()
        }
    }
}
