import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Tileable material textures (Android `StageTexture`). The images are neutral mid-grey and are
/// laid over a surface with the overlay blend mode: the surface keeps its colour and gains grain.
///
/// Use on static surfaces (a page, a cover board) that are rasterised once. Never on something
/// that redraws every frame.
public enum StageTexture: String, CaseIterable, Sendable {
    /// Fine paper fibre for calendar pages.
    case paper
    /// Book cloth weave for hard covers and spine boards.
    case cloth

    public var defaultAlpha: Double {
        switch self {
        case .paper: 0.35
        case .cloth: 0.45
        }
    }

    var resourceName: String {
        switch self {
        case .paper: "tex_paper"
        case .cloth: "tex_cloth"
        }
    }

    /// The decoded tile (512 × 512 grey). Decoded once per process, thread-safe.
    public var image: CGImage? {
        switch self {
        case .paper: StageTextures.paper
        case .cloth: StageTextures.cloth
        }
    }

    /// Tile edge in points. Android draws the 512 px tile 1:1 on a ~3× screen, so ≈ 171 pt.
    public static let tilePoints: CGFloat = 512.0 / 3.0
}

enum StageTextures {
    static let paper: CGImage? = load("tex_paper")
    static let cloth: CGImage? = load("tex_cloth")

    static func load(_ name: String) -> CGImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: true] as CFDictionary)
    }
}

extension StageTexture {
    /// Lays the texture over [rect] of a context that already holds the surface (overlay blend).
    /// The context may be y-down or y-up; tiles start at the rect origin.
    public func overlay(in ctx: CGContext, rect: CGRect, alpha: Double? = nil, tilePoints: CGFloat = StageTexture.tilePoints) {
        guard let image, rect.width > 0, rect.height > 0 else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setBlendMode(.overlay)
        ctx.setAlpha(CGFloat(alpha ?? defaultAlpha))
        ctx.draw(image, in: CGRect(x: rect.minX, y: rect.minY, width: tilePoints, height: tilePoints), byTiling: true)
        ctx.restoreGState()
    }
}

// MARK: - SwiftUI

private struct StageGrainModifier: ViewModifier {
    let texture: StageTexture
    let alpha: Double

    func body(content: Content) -> some View {
        if let image = texture.image {
            content
                .overlay {
                    Image(decorative: image, scale: 3)
                        .resizable(resizingMode: .tile)
                        .blendMode(.overlay)
                        .opacity(alpha)
                        .allowsHitTesting(false)
                }
                .compositingGroup()
        } else {
            content
        }
    }
}

extension View {
    /// Overlays a material texture on a static SwiftUI surface (Android `paperGrain` / `clothGrain`).
    public func stageGrain(_ texture: StageTexture, alpha: Double? = nil) -> some View {
        modifier(StageGrainModifier(texture: texture, alpha: alpha ?? texture.defaultAlpha))
    }
}
