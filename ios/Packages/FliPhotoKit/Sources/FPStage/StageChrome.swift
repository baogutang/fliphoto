import SwiftUI

/// Minimum hit target of every chrome control (Android 48 dp; above Apple's 44 pt).
public let stageMinimumHitTarget: CGFloat = 48

/// Press feedback of the chrome: a quick scale, no highlight.
public struct StagePressStyle: ButtonStyle {
    public var pressedScale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(pressedScale: CGFloat = 0.92) { self.pressedScale = pressedScale }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.78 : 1)
            .animation(reduceMotion ? nil : Stage.Motion.pressAnimation, value: configuration.isPressed)
    }
}

/// Round icon button (Android `StageIconButton`). Icons are SF Symbols.
///
/// Colours come from ``EnvironmentValues/stageAtmosphere`` unless overridden. [iconRotation] lets
/// landscape screens keep the button where it is and turn only the glyph.
public struct StageIconButton: View {
    private let systemImage: String
    private let label: Text
    private let size: CGFloat
    private let iconRotation: Angle
    private let tint: StageColor?
    private let fill: StageColor?
    private let action: () -> Void

    @Environment(\.stageAtmosphere) private var atmosphere

    public init(
        systemImage: String,
        label: Text,
        size: CGFloat = 44,
        iconRotation: Angle = .zero,
        tint: StageColor? = nil,
        fill: StageColor? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.label = label
        self.size = size
        self.iconRotation = iconRotation
        self.tint = tint
        self.fill = fill
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint ?? atmosphere.chromeInk)
                .rotationEffect(iconRotation)
                .frame(width: size, height: size)
                .background(Circle().fill(fill ?? atmosphere.chromeFill))
                .stageChromeShadow(atmosphere)
                .frame(minWidth: stageMinimumHitTarget, minHeight: stageMinimumHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(StagePressStyle(pressedScale: 0.92))
        .accessibilityLabel(label)
    }
}

/// Pill button (Android `StagePill`): optional SF Symbol and support for longer titles.
public struct StagePill: View {
    private let title: Text
    private let systemImage: String?
    private let fill: StageColor?
    private let ink: StageColor?
    private let height: CGFloat
    private let minWidth: CGFloat?
    private let allowsWrapping: Bool
    private let action: () -> Void

    @Environment(\.stageAtmosphere) private var atmosphere

    public init(
        _ title: Text,
        systemImage: String? = nil,
        fill: StageColor? = nil,
        ink: StageColor? = nil,
        height: CGFloat = 44,
        minWidth: CGFloat? = nil,
        allowsWrapping: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.fill = fill
        self.ink = ink
        self.height = height
        self.minWidth = minWidth
        self.allowsWrapping = allowsWrapping
        self.action = action
    }

    public var body: some View {
        let ink = ink ?? atmosphere.chromeInk
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityHidden(true)
                }
                title
                    .stageScaledText(StageType.title(size: 15), maximumScale: 1.2)
                    .lineLimit(allowsWrapping ? 2 : 1)
                    .layoutPriority(1)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 16)
            .padding(.vertical, allowsWrapping ? 6 : 0)
            .frame(minWidth: minWidth, minHeight: height)
            .background(Capsule().fill(fill ?? atmosphere.chromeFill))
            .stageChromeShadow(atmosphere)
            .frame(minHeight: stageMinimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(StagePressStyle(pressedScale: 0.95))
    }
}

extension View {
    /// The soft shadow under chrome on Paper (Android elevation 10 dp, 8 % black); none on Night.
    public func stageChromeShadow(_ atmosphere: Stage.Atmosphere) -> some View {
        shadow(color: atmosphere.isDark ? .clear : atmosphere.chromeShadow.color, radius: 8, x: 0, y: 3)
    }
}
