import CoreGraphics
import SwiftUI

/// One soft light blob (Android `StageBlob`). [x] and [radius] are fractions of the stage width,
/// [y] a fraction of the stage height.
///
/// [drift] scales the backdrop shift for this blob: 0 keeps it pinned (the warm glow behind the
/// focused wheel label), 1 follows the shift fully.
public struct StageBlob: Hashable, Sendable {
    public var color: StageColor
    public var x: CGFloat
    public var y: CGFloat
    public var radius: CGFloat
    public var alpha: CGFloat
    public var drift: CGFloat

    public init(_ color: StageColor, x: CGFloat, y: CGFloat, radius: CGFloat, alpha: CGFloat = 0.9, drift: CGFloat = 1) {
        self.color = color
        self.x = x
        self.y = y
        self.radius = radius
        self.alpha = alpha
        self.drift = drift
    }

    /// Gradient stops: full alpha at the centre, 55 % at 0.45, clear at the rim.
    public var stops: [(location: CGFloat, color: StageColor)] {
        [
            (0, color.withAlpha(Double(alpha))),
            (0.45, color.withAlpha(Double(alpha * 0.55))),
            (1, color.withAlpha(0)),
        ]
    }

    /// Square the blob's gradient fills in a [size] stage, before shift.
    public func frame(in size: CGSize) -> CGRect {
        let r = size.width * radius
        return CGRect(x: size.width * x - r, y: size.height * y - r, width: 2 * r, height: 2 * r)
    }

    /// Offset of this blob for a backdrop [shift].
    public func offset(for shift: CGPoint) -> CGPoint {
        CGPoint(x: shift.x * drift, y: shift.y * drift)
    }
}

extension StageBlob {
    /// Blob layout behind the open book (violet behind the title, lemon and pink below).
    public static let defaultBook: [StageBlob] = [
        StageBlob(Stage.blobViolet, x: 0.40, y: 0.275, radius: 0.26),
        StageBlob(Stage.blobLemon, x: 0.58, y: 0.36, radius: 0.24, alpha: 0.8),
        StageBlob(Stage.blobViolet, x: 0.56, y: 0.66, radius: 0.26, alpha: 0.55),
        StageBlob(Stage.blobLemon, x: 0.40, y: 0.75, radius: 0.26, alpha: 0.85),
        StageBlob(Stage.blobPink, x: 0.55, y: 0.855, radius: 0.22),
    ]

    /// Blob layout behind the home book wheel: a warm glow pinned behind the focused label,
    /// violet above it, pink and lemon below, all very soft.
    public static let homeWheel: [StageBlob] = [
        StageBlob(Stage.blobPeach, x: 0.33, y: 0.53, radius: 0.33, alpha: 0.85, drift: 0),
        StageBlob(Stage.blobViolet, x: 0.36, y: 0.275, radius: 0.24, alpha: 0.80),
        StageBlob(Stage.blobLemon, x: 0.60, y: 0.38, radius: 0.17, alpha: 0.70, drift: 0.6),
        StageBlob(Stage.blobPink, x: 0.64, y: 0.635, radius: 0.20, alpha: 0.60, drift: 0.8),
        StageBlob(Stage.blobLemon, x: 0.30, y: 0.755, radius: 0.23, alpha: 0.80),
        StageBlob(Stage.blobPink, x: 0.58, y: 0.885, radius: 0.18, alpha: 0.45, drift: 0.6),
    ]

    /// Home wheel parallax (Android `HomeWheelScreen`): blobs bob opposite to the turn and are
    /// back in place on every detent. [position] is the wheel position in items.
    public static func homeWheelShift(position: Double, width: CGFloat) -> CGPoint {
        CGPoint(x: 0, y: -CGFloat(sin(position * 2 * .pi)) * width * 0.022)
    }
}

#if canImport(UIKit)
import UIKit

/// The Paper stage for UIKit engines: flat `Stage.paper.bg` plus soft radial blobs, one
/// `CAGradientLayer` each. The gradients render once per size; ``setShift(_:)`` only moves
/// layers (no redraw), so tying it to a wheel position per frame is free.
public final class PaperBackdropView: UIView {
    public var blobs: [StageBlob] {
        didSet { rebuild() }
    }

    private var blobLayers: [CAGradientLayer] = []
    private var shift: CGPoint = .zero

    public init(blobs: [StageBlob] = StageBlob.defaultBook) {
        self.blobs = blobs
        super.init(frame: .zero)
        backgroundColor = Stage.paper.bg.uiColor
        isUserInteractionEnabled = false
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Moves every blob by `shift × drift` (points). Call from a frame callback.
    public func setShift(_ shift: CGPoint) {
        guard shift != self.shift else { return }
        self.shift = shift
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeLayers()
        CATransaction.commit()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeLayers()
        CATransaction.commit()
    }

    private func rebuild() {
        blobLayers.forEach { $0.removeFromSuperlayer() }
        blobLayers = blobs.map { blob in
            let g = CAGradientLayer()
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            let stops = blob.stops
            g.colors = stops.map { $0.color.cgColor }
            g.locations = stops.map { NSNumber(value: Double($0.location)) }
            layer.addSublayer(g)
            return g
        }
        setNeedsLayout()
    }

    private func placeLayers() {
        let size = bounds.size
        for (blob, g) in zip(blobs, blobLayers) {
            let frame = blob.frame(in: size)
            let offset = blob.offset(for: shift)
            g.bounds = CGRect(origin: .zero, size: frame.size)
            g.position = CGPoint(x: frame.midX + offset.x, y: frame.midY + offset.y)
        }
    }
}

/// SwiftUI wrapper of ``PaperBackdropView`` for screens whose backdrop does not move per frame.
public struct PaperBackdrop: UIViewRepresentable {
    public var blobs: [StageBlob]
    public var shift: CGPoint

    public init(blobs: [StageBlob] = StageBlob.defaultBook, shift: CGPoint = .zero) {
        self.blobs = blobs
        self.shift = shift
    }

    public func makeUIView(context: Context) -> PaperBackdropView { PaperBackdropView(blobs: blobs) }

    public func updateUIView(_ view: PaperBackdropView, context: Context) {
        if view.blobs != blobs { view.blobs = blobs }
        view.setShift(shift)
    }
}
#else

/// macOS stand-in (tests and previews only): same drawing with a Canvas.
public struct PaperBackdrop: View {
    public var blobs: [StageBlob]
    public var shift: CGPoint

    public init(blobs: [StageBlob] = StageBlob.defaultBook, shift: CGPoint = .zero) {
        self.blobs = blobs
        self.shift = shift
    }

    public var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Stage.paper.bg.color))
            for blob in blobs {
                let f = blob.frame(in: size).offsetBy(dx: blob.offset(for: shift).x, dy: blob.offset(for: shift).y)
                let gradient = Gradient(stops: blob.stops.map { .init(color: $0.color.color, location: $0.location) })
                ctx.fill(Path(ellipseIn: f), with: .radialGradient(gradient, center: CGPoint(x: f.midX, y: f.midY), startRadius: 0, endRadius: f.width / 2))
            }
        }
    }
}
#endif
