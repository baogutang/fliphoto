import AVFoundation
import CoreGraphics
import CoreText
import FPCore
import Foundation

/// The 演示相册: a generated library of coloured placeholder pictures. PhotoKit is never touched
/// (no permission prompt), so every screen can be shown on a fresh simulator or in a screenshot.
///
/// Deterministic for a given count and `now`: ~3 years of photos, newest first, with bursts of
/// near-identical shots (similar grouping), photos on today's date in earlier years (那年今日),
/// videos, screenshots and favourites. Deleting and favouriting work in memory.
public final class DemoSource: MediaSource, @unchecked Sendable {
    private let state: LockedBox<State>
    private let renderQueue = DispatchQueue(label: "fliphoto.demo.render", qos: .userInitiated, attributes: .concurrent)

    private struct State {
        var items: [Photo] {
            didSet { index = Self.positions(of: items) }
        }
        /// Position of each id in [items] (a large demo library is looked up per thumbnail).
        private(set) var index: [String: Int]
        var handler: (@Sendable (MediaLibraryChange) -> Void)?

        init(items: [Photo]) {
            self.items = items
            index = Self.positions(of: items)
        }

        func photo(_ id: String) -> Photo? { index[id].map { items[$0] } }

        private static func positions(of items: [Photo]) -> [String: Int] {
            var result: [String: Int] = [:]
            result.reserveCapacity(items.count)
            for (position, photo) in items.enumerated() where result[photo.id] == nil { result[photo.id] = position }
            return result
        }
    }

    public init(count: Int = 240, now: Date = Date(), calendar: PhotoCalendar = .current) {
        state = LockedBox(State(items: Self.generate(count: count, now: now, calendar: calendar)))
    }

    public func currentAccess() -> LibraryAccess { .full }
    public func requestAccess() async -> LibraryAccess { .full }
    public func loadAll() async -> [Photo] { state.withLock { $0.items } }

    public func setChangeHandler(_ handler: @escaping @Sendable (MediaLibraryChange) -> Void) {
        state.withLock { $0.handler = handler }
    }

    // MARK: Images

    public func requestImage(_ request: MediaImageRequest, progress: (@Sendable (Double) -> Void)?,
                             handler: @escaping @Sendable (MediaImageResult) -> Void) -> MediaRequestToken {
        guard let photo = state.withLock({ s in s.photo(request.id) }) else {
            handler(MediaImageResult(image: nil, error: MediaError.notFound(request.id)))
            return .done
        }
        let cancelled = LockedBox(false)
        renderQueue.async {
            guard !cancelled.withLock({ $0 }) else { return }
            if progress != nil, case .full = request.quality { progress?(1) }
            let image = Self.render(photo, targetPixels: request.targetPixels, mode: request.mode)
            guard !cancelled.withLock({ $0 }) else { return }
            handler(MediaImageResult(image: image))
        }
        return MediaRequestToken { cancelled.withLock { $0 = true } }
    }

    public func startCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {}
    public func stopCaching(_ ids: [String], targetPixels: CGSize, mode: ImageContentMode) {}
    public func stopCachingAll() {}

    @MainActor
    public func requestPlayerItem(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                                  completion: @escaping @MainActor (AVPlayerItem?, (any Error)?) -> Void) -> MediaRequestToken {
        // Demo videos have a poster only.
        completion(nil, MediaError.unavailable)
        return .done
    }

    // MARK: Sharing and details

    /// Writes the placeholder picture as a JPEG (videos: their poster).
    public func exportFile(for id: String, allowNetwork: Bool, progress: (@Sendable (Double) -> Void)?,
                           completion: @escaping @Sendable (Result<MediaShareFile, MediaError>) -> Void) -> MediaRequestToken {
        guard let photo = state.withLock({ s in s.photo(id) }) else {
            completion(.failure(.notFound(id)))
            return .done
        }
        let cancelled = LockedBox(false)
        renderQueue.async {
            let long = 2048.0
            let size = photo.aspectRatio >= 1 ? CGSize(width: long, height: long / photo.aspectRatio)
                                              : CGSize(width: long * photo.aspectRatio, height: long)
            guard !cancelled.withLock({ $0 }) else { return }
            guard let image = Self.render(photo, targetPixels: size, mode: .fit),
                  let folder = try? MediaShareFile.makeFolder() else {
                completion(.failure(.unavailable))
                return
            }
            let url = folder.appendingPathComponent("FliPhoto-\(Self.index(of: photo.id)).jpg")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
                completion(.failure(.unavailable))
                return
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                completion(.failure(.unavailable))
                return
            }
            progress?(1)
            guard !cancelled.withLock({ $0 }) else { return MediaShareFile(url: url).discard() }
            completion(.success(MediaShareFile(url: url)))
        }
        return MediaRequestToken { cancelled.withLock { $0 = true } }
    }

    public func details(for id: String) async -> PhotoDetails? {
        guard let photo = state.withLock({ s in s.photo(id) }) else { return nil }
        let n = Self.index(of: photo.id)
        if photo.isVideo {
            return PhotoDetails(fileName: String(format: "DEMO_%04d.MOV", n), pixelWidth: photo.pixelWidth,
                                pixelHeight: photo.pixelHeight, duration: photo.duration)
        }
        return PhotoDetails(
            fileName: String(format: "DEMO_%04d.HEIC", n), pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight,
            cameraMake: photo.isScreenshot ? nil : "Apple", cameraModel: photo.isScreenshot ? nil : String(localized: "演示相机", bundle: .module),
            focalLength: photo.isScreenshot ? nil : 6.86, focalLength35mm: photo.isScreenshot ? nil : 24,
            aperture: photo.isScreenshot ? nil : 1.78, exposureTime: photo.isScreenshot ? nil : 1.0 / Double(60 + n % 5 * 60),
            iso: photo.isScreenshot ? nil : 50 + n % 8 * 25
        )
    }

    // MARK: Facts and changes

    public func byteSize(of id: String) async -> Int64? {
        state.withLock { s in s.photo(id) }.map(Self.byteSize)
    }

    /// Deterministic, plausible file size (HEIC ≈ 0.45 MB / MP, video ≈ 1.6 MB / s).
    static func byteSize(_ p: Photo) -> Int64 {
        p.isVideo ? Int64(max(p.duration, 1) * 1_600_000) : Int64(max(p.megapixels, 0.3) * 450_000)
    }

    /// Demo deletes need no confirmation.
    public func delete(_ ids: [String]) async throws -> Bool {
        let drop = Set(ids)
        mutate { items in items.removeAll { drop.contains($0.id) } }
        return true
    }

    public func setFavorite(_ ids: [String], _ favorite: Bool) async throws {
        let set = Set(ids)
        mutate { items in
            for i in items.indices where set.contains(items[i].id) { items[i] = items[i].withFavorite(favorite) }
        }
    }

    private func mutate(_ body: (inout [Photo]) -> Void) {
        let (change, handler) = state.withLock { s -> (MediaLibraryChange, (@Sendable (MediaLibraryChange) -> Void)?) in
            let old = s.items
            body(&s.items)
            return (LibraryDiff.compare(old: old, new: s.items), s.handler)
        }
        if !(change.removed.isEmpty && change.changed.isEmpty && change.inserted.isEmpty) { handler?(change) }
    }

    // MARK: Generation

    /// The demo library, newest first.
    public static func generate(count: Int, now: Date, calendar: PhotoCalendar) -> [Photo] {
        var rng = DemoRNG(seed: 0x4650_4844_454D_4F31) // "FPHDEMO1"
        let today = (y: calendar.year(now), m: calendar.month(now), d: calendar.day(now))
        let span: TimeInterval = 3 * 365 * 86_400
        var out: [Photo] = []
        out.reserveCapacity(count)
        while out.count < count {
            let n = out.count
            var date: Date
            if n % 40 == 7 {
                // 那年今日: today's month and day, one to three years ago.
                let years = 1 + (n / 40) % 3
                date = calendar.date(year: today.y - years, month: today.m, day: min(today.d, 28), hour: 9 + n % 10) ?? now
            } else {
                date = now.addingTimeInterval(-span * Double(n) / Double(max(count, 1)) - Double(rng.next() % 40_000))
            }
            // Every 9th slot starts a burst of near-identical shots seconds apart.
            let burst = n % 9 == 0 ? 3 : 1
            for k in 0..<burst where out.count < count {
                let index = out.count
                let isVideo = burst == 1 && index % 11 == 5
                let isShot = burst == 1 && !isVideo && index % 17 == 3
                let portrait = burst == 1 && index % 3 == 1
                let (w, h): (Int, Int) = isShot ? (1179, 2556) : isVideo ? (1920, 1080) : portrait ? (3024, 4032) : (4032, 3024)
                let shotDate = date.addingTimeInterval(-Double(k) * 4)
                out.append(Photo(
                    id: "demo/\(index)",
                    date: shotDate,
                    modified: shotDate,
                    pixelWidth: k == 2 ? w * 3 / 2 : w,
                    pixelHeight: k == 2 ? h * 3 / 2 : h,
                    kind: isVideo ? .video : .image,
                    duration: isVideo ? Double(6 + index % 115) : 0,
                    isScreenshot: isShot,
                    isFavorite: index % 13 == 2,
                    burstID: burst > 1 ? "demo-burst/\(n)" : nil
                ))
            }
        }
        // Stable newest-first order.
        return out.enumerated().sorted { a, b in
            a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset
        }.map(\.element)
    }

    /// Seed index of a demo id ("demo/12" → 12, "demo/12#r3" → 12).
    static func index(of id: String) -> Int {
        let digits = id.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits) ?? abs(id.hashValue % 1000)
    }

    /// A placeholder picture: a two-colour gradient, a soft disc, the date in big type. Shots of
    /// one burst share their colours, so they look alike.
    static func render(_ photo: Photo, targetPixels: CGSize, mode: ImageContentMode) -> CGImage? {
        let aspect = photo.aspectRatio
        var w = max(targetPixels.width, 8), h = max(targetPixels.height, 8)
        switch mode {
        case .fit:
            if w / h > aspect { w = h * aspect } else { h = w / aspect }
        case .fill:
            if w / h > aspect { h = w / aspect } else { w = h * aspect }
        }
        w = min(w.rounded(), 2048)
        h = min(h.rounded(), 2048)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let seed = index(of: photo.id) / 3 // bursts of three share a look
        let hue = Double((seed * 47) % 360) / 360
        let c1 = hsb(hue, 0.55, 0.92), c2 = hsb((hue + 0.12).truncatingRemainder(dividingBy: 1), 0.75, 0.62)
        if let g = CGGradient(colorsSpace: space, colors: [c1, c2] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        }
        let r = min(w, h) * (0.22 + 0.1 * Double(seed % 4) / 3)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
        ctx.fillEllipse(in: CGRect(x: w * 0.62 - r, y: h * 0.62 - r, width: 2 * r, height: 2 * r))
        // Date label, e.g. "8.22", and year centred inside the aspect-fill safe zone below a cover band.
        let cal = PhotoCalendar.current
        let label = "\(cal.month(photo.date)).\(cal.day(photo.date))"
        let safeWidth = min(w, h) * 0.54
        drawCenteredText(label, maxWidth: safeWidth, maxSize: min(w, h) * 0.16, y: h * 0.24, width: w, in: ctx)
        drawCenteredText(photo.isVideo ? "▶︎ \(cal.year(photo.date))" : "\(cal.year(photo.date))",
                         maxWidth: safeWidth, maxSize: min(w, h) * 0.068, y: h * 0.44, width: w, in: ctx)
        return ctx.makeImage()
    }

    private static func hsb(_ h: Double, _ s: Double, _ v: Double) -> CGColor {
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        let (r, g, b): (Double, Double, Double) = switch i {
        case 0: (v, t, p)
        case 1: (q, v, p)
        case 2: (p, v, t)
        case 3: (p, q, v)
        case 4: (t, p, v)
        default: (v, p, q)
        }
        return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    /// Text with its baseline at [y], horizontally centred and scaled to fit [maxWidth] (y up).
    private static func drawCenteredText(_ text: String, maxWidth: CGFloat, maxSize: CGFloat, y: CGFloat, width: CGFloat, in ctx: CGContext) {
        func makeLine(_ size: CGFloat) -> CTLine {
            let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92),
            ]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        }
        var line = makeLine(maxSize)
        var lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if lineWidth > maxWidth, lineWidth > 0 {
            line = makeLine(max(1, maxSize * maxWidth / lineWidth))
            lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        ctx.textPosition = CGPoint(x: (width - lineWidth) / 2, y: y)
        CTLineDraw(line, ctx)
    }
}

/// SplitMix64: tiny deterministic generator for the demo album.
struct DemoRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
