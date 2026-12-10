import FPBook
import FPPhysics
import FPStage
import UIKit

@MainActor
final class RouteMotion {
    enum Style { case push, fade, book, curtain, burst, softFade }

    let under: RouteEntry
    let over: RouteEntry
    let style: Style
    var opening: Bool
    let startedOpening: Bool
    var progress: Double
    var flight: BookFlight?
    var curtain: RouteCurtain?
    var burst: BurstFlight?
    /// Waiting for the book to show its photos before the collapse starts.
    var preparing = false
    var mountingWheel = false
    var playedClose = false

    private var start: Double
    private var target: Double
    private var elapsed = 0.0
    private var duration: Double
    private var spring: SpringCurve

    init(under: RouteEntry, over: RouteEntry, style: Style, opening: Bool) {
        self.under = under
        self.over = over
        self.style = style
        self.opening = opening
        startedOpening = opening
        start = opening ? 0 : 1
        target = opening ? 1 : 0
        progress = start
        duration = Self.duration(for: style)
        spring = Self.spring(from: start, velocity: 0, to: target)
    }

    func nearingEnd(by lead: Double) -> Bool { elapsed >= duration - lead }

    func reverse() {
        guard opening else { return }
        opening = false
        if style == .curtain { return }
        if style == .burst {
            burst?.reverse()
            return
        }
        target = 0
        let velocity = style == .book && progress < 1 ? spring.velocity(at: elapsed) : 0
        start = progress
        spring = Self.spring(from: start, velocity: velocity, to: 0)
        elapsed = 0
        duration = Self.duration(for: style) * max(0.45, start)
    }

    /// Curtain progress is measured on the same timeline in both directions. The hold has no
    /// moving layers and can be skipped on the way back.
    func advance(by delta: Double) {
        if style == .burst {
            if let burst, !preparing {
                burst.advance(by: delta)
                progress = burst.progress
            }
            return
        }
        if style == .curtain {
            if opening {
                progress = min(1, progress + delta)
            } else {
                let time = progress > 0.66 ? progress : min(progress, 0.26)
                progress = max(0, time - delta * (time > 0.66 ? 1.65 : 1))
            }
            return
        }
        elapsed += delta
        if elapsed >= duration { progress = target }
        else if style == .book { progress = min(1, max(0, spring.value(at: elapsed))) }
        else { progress = mix(start, target, smooth(elapsed / duration)) }
    }

    var isComplete: Bool {
        if style == .burst { return burst?.isComplete ?? false }
        if style == .curtain { return opening ? progress == 1 : progress == 0 }
        return elapsed >= duration
    }

    private static func duration(for style: Style) -> Double {
        switch style {
        case .book: 0.45
        case .fade: Motion.transitionMin
        case .push: 0.30
        case .curtain: 1
        case .burst: 0.40
        case .softFade: 0.18
        }
    }

    private static func spring(from start: Double, velocity: Double, to target: Double) -> SpringCurve {
        SpringCurve(start: start, velocity: velocity, target: target,
                    stiffness: Motion.settleStiffness, dampingRatio: Motion.settleDamping)
    }
}

@MainActor
final class BookFlight {
    let proxy = CALayer()
    private let source: WheelItemPose
    private let destination: CGRect
    private let destinationAngle: CGFloat
    private let openSize: CGSize

    init(pose: WheelItemPose, rect: CGRect, orientation: StageOrientation, image: CGImage) {
        source = pose
        destination = rect
        destinationAngle = orientation.contentRotation
        openSize = orientation.isLandscape ? CGSize(width: rect.height, height: rect.width) : rect.size
        proxy.bounds = CGRect(origin: .zero, size: pose.size)
        proxy.contents = image
    }

    func apply(_ progress: Double, state: BookState) {
        let x = mix(source.center.x, destination.midX, progress)
        let y = mix(source.center.y, destination.midY, progress)
        let height = mix(source.size.height * source.scale, openSize.height, progress)
        let aspect = mix(source.size.width / source.size.height, openSize.width / openSize.height,
                         smooth((progress - 0.27) / 0.68))
        let width = height * aspect
        let angle = mix(source.rotation, destinationAngle, progress)
        proxy.position = CGPoint(x: x, y: y)
        proxy.setAffineTransform(CGAffineTransform(rotationAngle: angle)
            .scaledBy(x: width / source.size.width, y: height / source.size.height))
        proxy.opacity = Float(1 - spreadOpacity(progress))
        // Scale in the book's own axes so the same flight works with a sideways phone.
        let transform = CGAffineTransform(rotationAngle: -destinationAngle)
            .concatenating(CGAffineTransform(scaleX: width / openSize.width, y: height / openSize.height))
            .concatenating(CGAffineTransform(rotationAngle: angle))
        state.presentFlight(transform: transform, offset: CGVector(dx: x - destination.midX, dy: y - destination.midY))
    }

    func spreadOpacity(_ progress: Double) -> Double { smooth((progress - 0.33) / 0.54) }
}

@MainActor
final class RouteCurtain {
    let layer = CALayer()
    private let caption = CALayer()
    private let orientation: StageOrientation
    private var captionTask: Task<Void, Never>?

    init(copy: CurtainCopy, size: CGSize, scale: CGFloat, orientation: StageOrientation, textScale: CGFloat) {
        self.orientation = orientation
        layer.backgroundColor = UIColor.black.cgColor
        layer.masksToBounds = true
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.addSublayer(caption)
        let unit = StageLayout(size: size).unit
        let captionSize = CGSize(width: min(unit, orientation.isLandscape ? size.height : size.width),
                                 height: unit * 0.43)
        caption.bounds = CGRect(origin: .zero, size: captionSize)
        caption.contentsScale = scale
        captionTask = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                StageRaster.image(size: captionSize, scale: scale) { context in
                    let style = Int(copy.headline) != nil
                        ? StageType.numeral(size: unit * 0.20 * textScale)
                        : StageType.title(size: unit * 0.105 * textScale)
                    let head = StageText.line(copy.headline, style: style, color: StageColor.white.cgColor)
                    let title = StageText.truncated(head, width: captionSize.width * 0.9,
                                                    color: StageColor.white.cgColor, font: StageType.ctFont(style))
                    let subtitle = StageText.line(copy.subhead, style: StageType.title(size: unit * 0.058 * textScale),
                                                  color: copy.color.cgColor)
                    StageText.draw(title, centeredIn: CGRect(x: 0, y: 0, width: captionSize.width,
                                                             height: unit * 0.29), context: context)
                    StageText.draw(subtitle, centeredIn: CGRect(x: 0, y: unit * 0.29, width: captionSize.width,
                                                                height: unit * 0.10), context: context)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.caption.contents = image
            CATransaction.commit()
        }
    }

    func remove() {
        captionTask?.cancel()
        layer.removeFromSuperlayer()
    }

    func apply(_ progress: Double, showsCopy: Bool) -> Float {
        let rise = smooth(progress / 0.26)
        let reveal = smooth((progress - 0.66) / 0.34)
        let size = layer.bounds.size
        let shift = size.height * (1 - rise)
        layer.position = CGPoint(x: size.width / 2, y: size.height / 2 + shift)
        caption.position = CGPoint(x: size.width / 2, y: size.height * (0.47 - 0.06 * reveal) - shift)
        caption.setAffineTransform(CGAffineTransform(rotationAngle: orientation.contentRotation))
        caption.opacity = showsCopy ? Float(smooth((rise - 0.4) / 0.45) * (1 - reveal)) : 0
        return Float(reveal)
    }
}

private func mix(_ a: Double, _ b: Double, _ fraction: Double) -> Double { a + (b - a) * fraction }

func smooth(_ value: Double) -> Double {
    let x = min(max(value, 0), 1)
    return x * x * (3 - 2 * x)
}
