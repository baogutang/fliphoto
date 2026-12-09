import Foundation

/// Still image or video.
public enum MediaKind: String, Sendable, Hashable, Codable {
    case image
    case video
}

/// One item of the photo library (a still or a video), as cheap facts read from the library index.
///
/// Mirrors Android `data/Photo.kt`, with iOS-native fields:
///  - [id] is the PhotoKit `localIdentifier` (a string, not a MediaStore row id). Demo items use
///    `demo/<n>`; repeated debug data appends `#r<k>`.
///  - The file size is not here: PhotoKit has no cheap size column. Ask
///    `FPMedia.ByteSizeIndex` (async, cached) when a size must be shown.
///  - [isScreenshot] comes from the asset's subtype, not from the file name.
///  - [pixelWidth] / [pixelHeight] are the size as displayed (orientation already applied).
///  - [isFavorite] is the system Photos favourite (`PHAsset.isFavorite`). FliPhoto keeps no
///    favourites of its own: toggling goes through `FPMedia.MediaLibrary.setFavorite`, which writes
///    `PHAssetChangeRequest.isFavorite`, so the heart is the same in both apps.
public struct Photo: Identifiable, Hashable, Sendable {
    public let id: String
    /// Capture date (PhotoKit `creationDate`, falling back to `modificationDate`).
    public let date: Date
    /// Last edit; together with [id] the cache key for derived data (similarity vectors).
    public let modified: Date?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let kind: MediaKind
    /// Video length in seconds; 0 for stills.
    public let duration: TimeInterval
    public let isScreenshot: Bool
    /// Identifier shared by captures from the same system burst.
    public let burstID: String?
    /// System Photos favourite.
    public let isFavorite: Bool

    public init(
        id: String,
        date: Date,
        modified: Date? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        kind: MediaKind = .image,
        duration: TimeInterval = 0,
        isScreenshot: Bool = false,
        isFavorite: Bool = false,
        burstID: String? = nil
    ) {
        self.id = id
        self.date = date
        self.modified = modified
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.kind = kind
        self.duration = duration
        self.isScreenshot = isScreenshot
        self.burstID = burstID
        self.isFavorite = isFavorite
    }

    public var isVideo: Bool { kind == .video }

    /// Width / height as displayed; 0.75 when the size is unknown (same default as Android).
    public var aspectRatio: Double {
        pixelWidth > 0 && pixelHeight > 0 ? Double(pixelWidth) / Double(pixelHeight) : 0.75
    }

    public var megapixels: Double { Double(pixelWidth) * Double(pixelHeight) / 1_000_000 }

    /// Same item with another id (used by the debug `-repeat N` data multiplier).
    public func withID(_ newID: String) -> Photo {
        Photo(
            id: newID, date: date, modified: modified, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            kind: kind, duration: duration, isScreenshot: isScreenshot, isFavorite: isFavorite, burstID: burstID
        )
    }

    /// Same item with the favourite flag replaced (optimistic update before PhotoKit confirms).
    public func withFavorite(_ favorite: Bool) -> Photo {
        Photo(
            id: id, date: date, modified: modified, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            kind: kind, duration: duration, isScreenshot: isScreenshot, isFavorite: favorite, burstID: burstID
        )
    }
}
