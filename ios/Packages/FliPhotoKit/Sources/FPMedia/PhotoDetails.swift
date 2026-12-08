import Foundation
import ImageIO

/// Capture facts for the photo detail's info card (Android: `PhotoRepository.readExif`).
///
/// Built from ImageIO properties (`CGImageSourceCopyPropertiesAtIndex`) plus what PhotoKit knows.
/// Formatting into Chinese lines is the detail page's job; this type only carries values.
public struct PhotoDetails: Sendable, Hashable {
    /// Original file name, e.g. "IMG_0421.HEIC".
    public var fileName: String?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    /// Millimetres (actual).
    public var focalLength: Double?
    /// Millimetres, 35 mm equivalent.
    public var focalLength35mm: Int?
    /// f-number.
    public var aperture: Double?
    /// Seconds.
    public var exposureTime: Double?
    public var iso: Int?
    /// Seconds; videos only.
    public var duration: TimeInterval?

    public init(
        fileName: String? = nil, pixelWidth: Int = 0, pixelHeight: Int = 0,
        cameraMake: String? = nil, cameraModel: String? = nil, lensModel: String? = nil,
        focalLength: Double? = nil, focalLength35mm: Int? = nil, aperture: Double? = nil,
        exposureTime: Double? = nil, iso: Int? = nil, duration: TimeInterval? = nil
    ) {
        self.fileName = fileName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.focalLength = focalLength
        self.focalLength35mm = focalLength35mm
        self.aperture = aperture
        self.exposureTime = exposureTime
        self.iso = iso
        self.duration = duration
    }

    /// Fills the camera fields from an image file's properties (the dictionary of
    /// `CGImageSourceCopyPropertiesAtIndex`). Missing keys leave fields untouched.
    public mutating func apply(imageProperties props: [CFString: Any]) {
        if let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, pixelWidth == 0 {
            // Raw pixel size; orientation 5...8 means the picture is shown turned by 90°.
            let turned = ((props[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
            pixelWidth = turned ? h : w
            pixelHeight = turned ? w : h
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            cameraMake = Self.text(tiff[kCGImagePropertyTIFFMake]) ?? cameraMake
            cameraModel = Self.text(tiff[kCGImagePropertyTIFFModel]) ?? cameraModel
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            lensModel = Self.text(exif[kCGImagePropertyExifLensModel]) ?? lensModel
            focalLength = Self.number(exif[kCGImagePropertyExifFocalLength]) ?? focalLength
            focalLength35mm = Self.number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]).map { Int($0.rounded()) } ?? focalLength35mm
            aperture = Self.number(exif[kCGImagePropertyExifFNumber]) ?? aperture
            exposureTime = Self.number(exif[kCGImagePropertyExifExposureTime]) ?? exposureTime
            if let list = exif[kCGImagePropertyExifISOSpeedRatings] as? [Any], let first = list.first.flatMap(Self.number) {
                iso = Int(first.rounded())
            }
        }
    }

    /// Reads [data] (a whole image file) with ImageIO.
    public mutating func apply(imageData data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return }
        apply(imageProperties: props)
    }

    /// "1/120 s", "0.5 s", "2 s".
    public static func exposureText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        if seconds < 0.5 { return "1/\(Int((1 / seconds).rounded())) s" }
        if seconds < 1 { return String(format: "%.1f s", seconds) }
        return String(format: "%g s", (seconds * 10).rounded() / 10)
    }

    /// "f/1.8" (one decimal, trailing zero dropped).
    public static func apertureText(_ f: Double) -> String {
        String(format: "f/%g", (f * 10).rounded() / 10)
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let d = value as? Double { return d }
        return nil
    }
}
