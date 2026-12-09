import CoreGraphics
import FPPhysics
import FPStage

/// Where the photo detail puts things (Android `DetailLayout` + `detailMediaFrame`). Pure, so the
/// photo wheel's card-to-detail flight ends exactly where the detail draws the media.
///
/// Everything is in **content space**: the upright space the detail is laid out in. Portrait: the
/// window. Landscape on a phone (content turned by `StageOrientation.contentRotation`): the window
/// with width and height swapped (``contentSize(window:orientation:)``), as `StageUpright` lays it
/// out. ``screenPose(of:window:orientation:)`` maps a content-space rect back to the screen.
public enum DetailLayout {
    /// The media rect fills the viewport as far as its aspect ratio allows.
    public static func mediaFrame(in size: CGSize, aspectRatio: Double) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let a = CGFloat(aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 0.75)
        let width = min(size.width, size.height * a)
        let height = width / a
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    // Chrome geometry is relative to the upright safe area; the media uses the whole viewport.
    struct Chrome {
        let safe: CGRect
        let isVideo: Bool
        private let row = stageMinimumHitTarget
        private let gap: CGFloat = 8

        var margin: CGFloat { max(8, StageLayout(size: safe.size).u(0.025)) }
        var top: CGFloat { safe.minY + row / 2 + gap }
        var bottom: CGFloat { safe.maxY - row / 2 - gap }
        var actionWidth: CGFloat { min(max(0, safe.width - 2 * margin), max(280, StageLayout(size: safe.size).unit)) }

        var videoBar: CGRect {
            let width = min(max(0, safe.width - 2 * margin), 480)
            return CGRect(x: safe.midX - width / 2, y: bottom - row * 1.5 - gap, width: width, height: row)
        }

        var infoCard: CGRect {
            let width = min(max(0, safe.width - 2 * margin), max(240, StageLayout(size: safe.size).unit))
            let preferredHeight = safe.height * 0.38
            let upper = top + row / 2 + gap
            let lower = (isVideo ? videoBar.minY : bottom - row / 2) - gap
            let height = max(0, min(preferredHeight, lower - upper))
            let y = max(upper, min(safe.minY + safe.height * 0.60 - height / 2, lower - height))
            return CGRect(x: safe.midX - width / 2, y: y, width: width, height: height)
        }
    }

    /// Content-space size for a window: swapped when a phone shows landscape content.
    public static func contentSize(window: CGSize, orientation: StageOrientation) -> CGSize {
        orientation.isLandscape ? CGSize(width: window.height, height: window.width) : window
    }

    /// The on-screen pose of a content-space [rect]: centre in window coordinates, rotation =
    /// the content rotation, scale 1, size = the rect's size.
    public static func screenPose(of rect: CGRect, window: CGSize, orientation: StageOrientation) -> WheelItemPose {
        let content = contentSize(window: window, orientation: orientation)
        let local = CGPoint(x: rect.midX - content.width / 2, y: rect.midY - content.height / 2)
        let turned = local.applying(CGAffineTransform(rotationAngle: orientation.contentRotation))
        return WheelItemPose(center: CGPoint(x: window.width / 2 + turned.x, y: window.height / 2 + turned.y),
                             rotation: orientation.contentRotation, scale: 1, size: rect.size)
    }
}
