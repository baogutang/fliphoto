#if canImport(UIKit)
import FPCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// "待删 N 项 · 约 X · 去复核" at the bottom of every cleanup page while anything is pending (Android
/// `ReviewBar`); a tap opens the review page. On the first pick ever, a passing tip floats above it
/// saying that nothing has been deleted yet (``CleanupPassingTip``: once, only on the page on top,
/// [active]).
public struct CleanupReviewBar<Leading: View>: View {
    private let count: Int
    private let bytes: Int64
    private let active: Bool
    private let tipSeen: Bool
    private let onTipShown: () -> Void
    private let onReview: () -> Void
    private let leading: Leading

    @Environment(\.stageAtmosphere) private var atmosphere
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(count: Int, bytes: Int64, active: Bool, tipSeen: Bool, onTipShown: @escaping () -> Void,
                onReview: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
        self.count = count
        self.bytes = bytes
        self.active = active
        self.tipSeen = tipSeen
        self.onTipShown = onTipShown
        self.onReview = onReview
        self.leading = leading()
    }

    public var body: some View {
        let dark = atmosphere.isDark
        ZStack {
            if count > 0 {
                HStack(spacing: 10) {
                    leading
                    // The colour is set on the text itself: StagePill's text keeps the page's own ink.
                    StagePill(Text("待删 \(count) 项 · 约 \(StageFormat.bytes(bytes, decimal: true)) · 去复核", bundle: .module)
                                .foregroundStyle(StageColor.white.color),
                              systemImage: "trash", fill: dark ? atmosphere.chromeFill : Stage.keep, ink: .white,
                              height: 48, allowsWrapping: true, action: onReview)
                        .accessibilityIdentifier("cleanup.review")
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.8), value: count > 0)
        .overlay(alignment: .top) {
            CleanupPassingTip(show: count > 0 && active && !tipSeen, onShown: onTipShown,
                              text: Text("只是先记下，到「去复核」里统一移到最近删除。", bundle: .module),
                              announcement: String(localized: "只是先记下，到「去复核」里统一移到最近删除。", bundle: .module),
                              ink: dark ? Stage.night.bg : StageColor.white, fill: dark ? StageColor.white : Stage.keep,
                              identifier: "cleanup.markTip")
        }
    }
}

/// Counts touches anywhere in the app (trackpad and mouse clicks included), so a passing tip can
/// go at the next one. Installed on the window by the first ``CleanupPassingTip``.
@MainActor @Observable
public final class CleanupTouches {
    public static let shared = CleanupTouches()
    public private(set) var count = 0

    fileprivate func touched() { count &+= 1 }
}

/// How long a passing tip stays when nothing is touched (Android `PassingTipMillis`).
public let cleanupPassingTipSeconds: Double = 4

/// A one-time tip (Android `PassingTip`). The first time [show] is true it appears and [onShown]
/// records it as seen, so it never comes back; it fades out after four seconds or at the next touch,
/// whichever comes first. It takes no room: it floats above where it is placed, so nothing moves
/// when it comes or goes.
public struct CleanupPassingTip: View {
    private let show: Bool
    private let onShown: () -> Void
    private let text: Text
    private let announcement: String
    private let ink: StageColor
    private let fill: StageColor
    private let identifier: String
    private let gap: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var started = false
    @State private var touchesAtStart = 0

    public init(show: Bool, onShown: @escaping () -> Void, text: Text, announcement: String, ink: StageColor,
                fill: StageColor, identifier: String, gap: CGFloat = 10) {
        self.show = show
        self.onShown = onShown
        self.text = text
        self.announcement = announcement
        self.ink = ink
        self.fill = fill
        self.identifier = identifier
        self.gap = gap
    }

    private var fade: Animation? {
        guard !reduceMotion else { return nil }
        let seconds: Double = visible ? 0.18 : 0.32
        return .easeInOut(duration: seconds)
    }

    public var body: some View {
        let touches = CleanupTouches.shared.count
        ZStack {
            if visible {
                text
                    .stageScaledText(StageType.body(size: 13), color: ink, maximumScale: 1.6)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: 320)
                    .background(fill.color, in: .rect(cornerRadius: 14))
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityIdentifier(identifier)
            }
        }
        .alignmentGuide(.top) { dimensions in dimensions[.bottom] + gap }
        .animation(fade, value: visible)
        .background(TouchCounterInstaller().frame(width: 0, height: 0).accessibilityHidden(true))
        .onChange(of: show, initial: true) { _, now in
            guard now, !started else { return }
            started = true
            touchesAtStart = CleanupTouches.shared.count
            onShown()
            visible = true
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
        .task(id: visible) {
            guard visible else { return }
            try? await Task.sleep(for: .seconds(cleanupPassingTipSeconds))
            if !Task.isCancelled { visible = false }
        }
        .onChange(of: touches) { _, now in
            if visible, now != touchesAtStart { visible = false }
        }
    }
}

/// Adds the touch counter to the window once.
private struct TouchCounterInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> InstallerView { InstallerView() }
    func updateUIView(_ view: InstallerView, context: Context) {}

    final class InstallerView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchCounterRecognizer }) else { return }
            window.addGestureRecognizer(TouchCounterRecognizer())
        }
    }
}

/// Sees every touch without claiming it.
private final class TouchCounterRecognizer: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        MainActor.assumeIsolated { CleanupTouches.shared.touched() }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

extension CleanupReviewBar where Leading == EmptyView {
    public init(count: Int, bytes: Int64, active: Bool, tipSeen: Bool, onTipShown: @escaping () -> Void,
                onReview: @escaping () -> Void) {
        self.init(count: count, bytes: bytes, active: active, tipSeen: tipSeen, onTipShown: onTipShown,
                  onReview: onReview) { EmptyView() }
    }
}

/// A question over the page (Android `CleanupQuestion`): a title, a message, a primary and a
/// secondary choice. A tap beside the card, Escape or the VoiceOver escape gesture dismisses it.
public struct CleanupQuestion: View {
    private let title: Text
    private let message: Text
    private let primary: Text
    private let secondary: Text
    private let primaryFill: StageColor
    private let identifier: String
    private let onPrimary: () -> Void
    private let onSecondary: () -> Void
    private let onDismiss: () -> Void

    public init(title: Text, message: Text, primary: Text, secondary: Text, primaryFill: StageColor = Stage.keep,
                identifier: String, onPrimary: @escaping () -> Void, onSecondary: @escaping () -> Void,
                onDismiss: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.primary = primary
        self.secondary = secondary
        self.primaryFill = primaryFill
        self.identifier = identifier
        self.onPrimary = onPrimary
        self.onSecondary = onSecondary
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                title
                    .stageScaledText(StageType.title(size: 22), color: Stage.paper.ink, maximumScale: 1.6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("\(identifier).title")
                message
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 1.6)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    StageWidePill(primary, fill: primaryFill, ink: .white, action: onPrimary)
                        .accessibilityIdentifier("\(identifier).primary")
                    StageWidePill(secondary, fill: Stage.paper.bg, ink: Stage.paper.ink, action: onSecondary)
                        .accessibilityIdentifier("\(identifier).secondary")
                }
                .padding(.top, 8)
            }
            .padding(22)
            .frame(maxWidth: 360)
            .background(Stage.paper.chromeFill.color, in: .rect(cornerRadius: 26))
            .padding(28)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onDismiss)
        }
        .stageAtmosphere(Stage.paper)
        .environment(\.colorScheme, .light)
    }
}

/// A pill as wide as its slot (the main buttons of cleanup questions and the review page).
public struct StageWidePill: View {
    private let title: Text
    private let systemImage: String?
    private let fill: StageColor
    private let ink: StageColor
    private let height: CGFloat
    private let action: () -> Void

    public init(_ title: Text, systemImage: String? = nil, fill: StageColor, ink: StageColor, height: CGFloat = 48,
                action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.fill = fill
        self.ink = ink
        self.height = height
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityHidden(true)
                }
                title
                    .stageScaledText(StageType.title(size: 15), color: ink, maximumScale: 1.4)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .foregroundStyle(ink.color)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Capsule().fill(fill.color))
            .contentShape(Capsule())
        }
        .buttonStyle(StagePressStyle(pressedScale: 0.97))
    }
}
#endif
