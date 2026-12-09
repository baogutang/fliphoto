import CoreGraphics
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// How the content of a screen must be turned so it reads upright (Android `StageOrientation`).
///
/// On a phone the window is locked to portrait and screens that support landscape turn their own
/// content by ``contentRotation`` (the scene is never torn down by a system rotation). Where the
/// window follows the system (iPad, unfolded foldables) this is always ``portrait``.
public enum StageOrientation: String, Sendable, CaseIterable, Hashable {
    case portrait
    /// Device rotated counter-clockwise (top edge points left, `UIDeviceOrientation.landscapeLeft`).
    /// Content turns +90° (clockwise).
    case landscapeLeft
    /// Device rotated clockwise (top edge points right). Content turns −90°.
    case landscapeRight

    /// Clockwise-positive degrees, as `CGAffineTransform(rotationAngle:)` and SwiftUI
    /// `rotationEffect` read them in a y-down space.
    public var contentRotationDegrees: Double {
        switch self {
        case .portrait: 0
        case .landscapeLeft: 90
        case .landscapeRight: -90
        }
    }

    /// ``contentRotationDegrees`` in radians.
    public var contentRotation: Double { contentRotationDegrees * .pi / 180 }

    public var contentAngle: Angle { .degrees(contentRotationDegrees) }

    public var isLandscape: Bool { self != .portrait }

    #if canImport(UIKit)
    public var interfaceOrientationMask: UIInterfaceOrientationMask {
        switch self {
        case .portrait: .portrait
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        }
    }
    #endif

    /// Parses `-orient` (`portrait|p|left|l|right|r`).
    public init?(launchValue: String) {
        switch launchValue.lowercased() {
        case "portrait", "p", "up": self = .portrait
        case "left", "l", "landscapeleft": self = .landscapeLeft
        case "right", "r", "landscaperight": self = .landscapeRight
        default: return nil
        }
    }
}

/// A reading of the device attitude, platform neutral (mirrors `UIDeviceOrientation`).
public enum DeviceOrientationSample: Sendable, Hashable {
    case portrait, portraitUpsideDown, landscapeLeft, landscapeRight, faceUp, faceDown, unknown
}

extension StageOrientation {
    /// Next orientation after a `UIDevice` reading. Flat, unknown and upside-down readings keep
    /// the current orientation (Android ignores upside-down too). `UIDevice` already debounces.
    public static func resolve(current: StageOrientation, sample: DeviceOrientationSample) -> StageOrientation {
        switch sample {
        case .portrait: .portrait
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .portraitUpsideDown, .faceUp, .faceDown, .unknown: current
        }
    }

    /// Android's hysteresis on a raw angle (0 = upright, 90 = device turned clockwise,
    /// 270 = counter-clockwise; negative = unknown). For a Core Motion source.
    public static func resolve(current: StageOrientation, degrees: Int) -> StageOrientation {
        guard degrees >= 0 else { return current }
        let d = degrees % 360
        switch current {
        case .portrait:
            if (60...120).contains(d) { return .landscapeRight }
            if (240...300).contains(d) { return .landscapeLeft }
            return .portrait
        case .landscapeRight:
            if d <= 30 || d >= 330 { return .portrait }
            if (240...300).contains(d) { return .landscapeLeft }
            return .landscapeRight
        case .landscapeLeft:
            if d <= 30 || d >= 330 { return .portrait }
            if (60...120).contains(d) { return .landscapeRight }
            return .landscapeLeft
        }
    }
}

/// The kind of device, platform neutral (mirrors `UIUserInterfaceIdiom`).
public enum StageDevice: Sendable, Hashable {
    case phone, pad, other
}

/// Owns the stage orientation of the app.
///
/// - ``Policy/contentRotates``: the window is portrait-only; ``orientation`` follows the device
///   (or ``forced``), screens turn their content. Phones.
/// - ``Policy/followsSystem``: the window rotates, splits and resizes like any iPad app;
///   ``orientation`` is always portrait. iPads and unfolded foldables.
///
/// The app creates one, injects it with ``View/stageOrientation(_:)``, returns
/// ``supportedInterfaceOrientations`` from the app delegate and calls ``adopt(_:)`` whenever the
/// window scene changes size (fold / unfold).
@MainActor
@Observable
public final class StageOrientationController {

    public enum Policy: Sendable, Hashable {
        case contentRotates
        case followsSystem
    }

    public private(set) var policy: Policy
    /// Debug pin (`-orient left`). On iPad / unfolded foldables, requests a window geometry update
    /// first and falls back to content rotation if the window refuses (e.g. multitasking).
    public var forced: StageOrientation? {
        didSet {
            if forced != oldValue {
                forcedContentFallback = false
                #if canImport(UIKit)
                applyForcedGeometry()
                #endif
            }
        }
    }
    /// Last orientation read from the device.
    public private(set) var sensed: StageOrientation = .portrait
    private var forcedContentFallback = false

    /// What screens must turn their content by.
    public var orientation: StageOrientation {
        if policy == .followsSystem {
            return forcedContentFallback ? (forced ?? .portrait) : .portrait
        }
        return forced ?? sensed
    }

    public init(policy: Policy, forced: StageOrientation? = nil) {
        self.policy = policy
        self.forced = forced
    }

    /// Phones turn content; iPads follow the system; a phone-idiom device whose screen is not
    /// phone-sized (an unfolded foldable) follows the system too.
    public nonisolated static func policy(device: StageDevice, screenSize: CGSize) -> Policy {
        switch device {
        case .pad, .other: return .followsSystem
        case .phone: return StageSizeClass.classify(screenSize) == .phone ? .contentRotates : .followsSystem
        }
    }

    public func setPolicy(_ policy: Policy) {
        guard policy != self.policy else { return }
        self.policy = policy
        #if canImport(UIKit)
        policyDidChange()
        #endif
    }

    /// Feeds one device reading (tests, or a custom source).
    public func ingest(_ sample: DeviceOrientationSample) {
        let next = StageOrientation.resolve(current: sensed, sample: sample)
        if next != sensed { sensed = next }
    }

    #if canImport(UIKit)
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private var geometryCheck: Task<Void, Never>?

    /// Policy from the current device only (the screen size is learnt in ``adopt(_:)``).
    public convenience init(forced: StageOrientation? = nil) {
        let device = StageDevice(UIDevice.current.userInterfaceIdiom)
        self.init(policy: device == .phone ? .contentRotates : .followsSystem, forced: forced)
    }

    /// Mask for `application(_:supportedInterfaceOrientationsFor:)`.
    public var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if policy == .contentRotates { return .portrait }
        if let forced { return forced.interfaceOrientationMask }
        return .all
    }

    /// Re-evaluates the policy from the scene's screen (call on first appearance and on every
    /// size change: a foldable changes screens).
    public func adopt(_ scene: UIWindowScene) {
        let isNewScene = self.scene !== scene
        self.scene = scene
        let device = StageDevice(scene.traitCollection.userInterfaceIdiom)
        let nextPolicy = Self.policy(device: device, screenSize: scene.screen.bounds.size)
        let policyChanged = nextPolicy != policy
        setPolicy(nextPolicy)
        if policy == .followsSystem, let forced {
            if sceneMatchesForced(scene, forced: forced) {
                forcedContentFallback = false
                geometryCheck?.cancel()
                geometryCheck = nil
            } else if isNewScene || policyChanged {
                applyForcedGeometry()
            }
        }
    }

    /// Starts reading the device orientation. Respects the user's rotation lock (UIDevice stops
    /// reporting landscape while it is on), unlike Android, which ignores it.
    public func start() {
        guard observer == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        observer = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.ingest(DeviceOrientationSample(UIDevice.current.orientation)) }
        }
        ingest(DeviceOrientationSample(UIDevice.current.orientation))
    }

    public func stop() {
        guard let observer else { return }
        NotificationCenter.default.removeObserver(observer)
        self.observer = nil
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    private func policyDidChange() {
        applyForcedGeometry()
    }

    private func applyForcedGeometry() {
        geometryCheck?.cancel()
        geometryCheck = nil
        guard let scene else { return }
        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        if policy == .contentRotates {
            forcedContentFallback = false
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            return
        }
        guard let forced else {
            forcedContentFallback = false
            return
        }
        if sceneMatchesForced(scene, forced: forced) {
            forcedContentFallback = false
            return
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: forced.interfaceOrientationMask)) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.policy == .followsSystem, self.forced == forced else { return }
                self.forcedContentFallback = true
            }
        }
        geometryCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, self.policy == .followsSystem, self.forced == forced,
                  let scene = self.scene else { return }
            if !self.sceneMatchesForced(scene, forced: forced) {
                self.forcedContentFallback = true
            }
        }
    }

    private func sceneMatchesForced(_ scene: UIWindowScene, forced: StageOrientation) -> Bool {
        let current = scene.effectiveGeometry.interfaceOrientation
        return forced.isLandscape ? current.isLandscape : current.isPortrait
    }
    #endif
}

#if canImport(UIKit)
extension StageDevice {
    public init(_ idiom: UIUserInterfaceIdiom) {
        switch idiom {
        case .phone: self = .phone
        case .pad: self = .pad
        default: self = .other
        }
    }
}

extension DeviceOrientationSample {
    public init(_ o: UIDeviceOrientation) {
        switch o {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        case .faceUp: self = .faceUp
        case .faceDown: self = .faceDown
        default: self = .unknown
        }
    }
}
#endif

// MARK: - SwiftUI

private struct StageOrientationKey: EnvironmentKey {
    static let defaultValue: StageOrientation = .portrait
}

extension EnvironmentValues {
    /// How the screen must turn its content (always portrait where the window follows the system).
    public var stageOrientation: StageOrientation {
        get { self[StageOrientationKey.self] }
        set { self[StageOrientationKey.self] = newValue }
    }
}

extension View {
    /// Publishes the controller's orientation as ``EnvironmentValues/stageOrientation``.
    public func stageOrientation(_ controller: StageOrientationController) -> some View {
        environment(\.stageOrientation, controller.orientation)
    }

    /// Pins ``EnvironmentValues/stageOrientation`` (labs, previews).
    public func stageOrientation(_ orientation: StageOrientation) -> some View {
        environment(\.stageOrientation, orientation)
    }
}

/// Turns a whole page upright when the phone is held sideways (Android `UprightPage`).
///
/// The page is laid out in the swapped size (a landscape page) and rotated onto the portrait
/// window. Safe-area padding belongs inside, from `layout.rotated(for:)`: the hardware edges do
/// not move.
public struct StageUpright<Content: View>: View {
    private let orientation: StageOrientation
    private let content: Content

    public init(_ orientation: StageOrientation, @ViewBuilder content: () -> Content) {
        self.orientation = orientation
        self.content = content()
    }

    public var body: some View {
        UprightLayout(swap: orientation.isLandscape) {
            content.rotationEffect(orientation.contentAngle)
        }
    }
}

private struct UprightLayout: Layout {
    var swap: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = swap ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(size))
        }
    }
}
