import Foundation
import QuartzCore

/// One display frame handed to an engine.
public struct DisplayFrame: Sendable, Hashable {
    /// Presentation time of the previous frame (`CADisplayLink.timestamp`), seconds.
    public var timestamp: CFTimeInterval
    /// When the frame being prepared will be shown (`targetTimestamp`). Evaluate motion here.
    public var targetTimestamp: CFTimeInterval
    /// Seconds since the previous callback's target, clamped to ``DisplayFrame/maxStep``
    /// (0 on the first frame after start).
    public var delta: CFTimeInterval

    public init(timestamp: CFTimeInterval, targetTimestamp: CFTimeInterval, delta: CFTimeInterval) {
        self.timestamp = timestamp
        self.targetTimestamp = targetTimestamp
        self.delta = delta
    }

    /// Longest step an engine is handed after a stall (a hitch must not make things jump).
    public static let maxStep: CFTimeInterval = 1.0 / 20

    /// Step between two targets, clamped. Pure (testable).
    public static func step(from previous: CFTimeInterval?, to target: CFTimeInterval) -> CFTimeInterval {
        guard let previous else { return 0 }
        return min(max(target - previous, 0), maxStep)
    }
}

#if canImport(UIKit)
import UIKit

/// Runs a per-frame callback on the main thread at up to 120 Hz (ProMotion needs
/// `CADisableMinimumFrameDurationOnPhone` in Info.plist; the app has it).
///
///     driver = DisplayLinkDriver { [weak self] frame in
///         guard let self else { return false }
///         return self.step(frame)          // true: keep running, false: stop (settled)
///     }
///     driver.start()                        // on touch down / fling / programmatic move
///
/// Not running costs nothing: start it when motion begins, let the callback return `false` when
/// everything has settled. The link holds the driver weakly; releasing the driver stops it.
@MainActor
public final class DisplayLinkDriver {
    public typealias Callback = @MainActor (DisplayFrame) -> Bool

    /// Frame rate request. Default: as fast as the screen goes, at least 80 Hz when it can.
    public var frameRateRange: CAFrameRateRange {
        didSet { link?.preferredFrameRateRange = frameRateRange }
    }

    public private(set) var isRunning = false

    private let callback: Callback
    private var link: CADisplayLink?
    private var lastTarget: CFTimeInterval?

    public static let defaultRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

    public init(frameRateRange: CAFrameRateRange = DisplayLinkDriver.defaultRange, callback: @escaping Callback) {
        self.frameRateRange = frameRateRange
        self.callback = callback
    }

    /// Starts the link if it is not running. The first callback comes on the next vsync.
    public func start() {
        guard !isRunning else { return }
        isRunning = true
        lastTarget = nil
        let link = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick(_:)))
        link.preferredFrameRateRange = frameRateRange
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        link?.invalidate()
        link = nil
        lastTarget = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard isRunning else { return }
        let frame = DisplayFrame(
            timestamp: link.timestamp,
            targetTimestamp: link.targetTimestamp,
            delta: DisplayFrame.step(from: lastTarget, to: link.targetTimestamp)
        )
        lastTarget = link.targetTimestamp
        if !callback(frame) { stop() }
    }

    /// Breaks the CADisplayLink → target retain. A released driver's link invalidates itself on
    /// its next tick.
    /// (The link is on the main run loop, so the callback arrives on the main thread.)
    @MainActor
    private final class Proxy: NSObject {
        weak var driver: DisplayLinkDriver?
        init(_ driver: DisplayLinkDriver) { self.driver = driver }

        @objc func tick(_ link: CADisplayLink) {
            if let driver { driver.tick(link) } else { link.invalidate() }
        }
    }
}
#endif
