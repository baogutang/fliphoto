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
    /// Horizontal margin of the media (× content width).
    public static let sideInset: CGFloat = 0.06
    /// Band above the media kept for the date line (× content height).
    public static let topReserve: CGFloat = 0.18
    /// Band below the media kept for the action bar (× content height).
    public static let bottomReserve: CGFloat = 0.18
    /// Media corner radius (× content width).
    public static let cornerRadius: CGFloat = 0.03
    /// Centre line of the date / size block (× content height).
    public static let titleCenterY: CGFloat = 0.135
    /// Centre line of the action bar (× content height).
    public static let actionBarCenterY: CGFloat = 0.925

    /// The media rect: as large as fits between the side margins and the two bands, aspect kept,
    /// centred. [aspectRatio] is width / height as displayed (`Photo.aspectRatio`).
    public static func mediaFrame(in size: CGSize, aspectRatio: Double) -> CGRect {
        let availW = size.width * (1 - 2 * sideInset)
        let availH = size.height * (1 - topReserve - bottomReserve)
        guard availW > 0, availH > 0 else { return .zero }
        let a = CGFloat(aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 0.75)
        var w = availW, h = availW / a
        if h > availH { h = availH; w = availH * a }
        let midY = size.height * (topReserve + (1 - topReserve - bottomReserve) / 2)
        return CGRect(x: (size.width - w) / 2, y: midY - h / 2, width: w, height: h)
    }

    static func topChromeCenter(height: CGFloat, hitTarget: CGFloat) -> CGFloat {
        let half = hitTarget / 2
        return max(half, min(height * titleCenterY, height * topReserve - half))
    }

    static func bottomChromeCenter(height: CGFloat, hitTarget: CGFloat) -> CGFloat {
        min(height - hitTarget / 2, height * actionBarCenterY)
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
