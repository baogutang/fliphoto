#if canImport(UIKit)
import CoreText
import FPCore
import FPMedia
import FPStage
import UIKit

/// Pooled independently of the wheel slots. A list edit reparents these layers by photo identity.
@MainActor
final class WheelCardArtwork {
    let card = CALayer()
    let bitmap = CALayer()
    let badges = CALayer()
    let label = CALayer()
    private(set) var photo: Photo?
    private(set) var image: CGImage?
    var lastUse = 0
    private var unit: CGFloat = 0
    private var scale: CGFloat = 0
    private var labelSize: CGSize = .zero
    private var cardSize: CGSize = .zero
    private var metadata: Metadata?
    private var renderTask: Task<Void, Never>?
    private var thumbnail: ThumbnailTicket?
    private var thumbnailBucket: Int?
    private var version = 0
    private var imageVersion = 0

    struct Metadata: Equatable, Sendable {
        let date: String
        let secondary: String
        let comparison: String?
        let cover: String?
        let star: Bool
        let duration: String?
    }

    init() {
        card.masksToBounds = true
        card.backgroundColor = Stage.night.chromeFill.cgColor
        bitmap.contentsGravity = .resizeAspect
        card.addSublayer(bitmap)
        card.addSublayer(badges)
    }

    func assign(_ photo: Photo) {
        guard self.photo?.id != photo.id || self.photo?.modified != photo.modified else {
            self.photo = photo
            return
        }
        self.photo = photo
        imageVersion += 1
        version += 1
        thumbnail?.cancel()
        thumbnail = nil
        renderTask?.cancel()
        renderTask = nil
        metadata = nil
        image = nil
        bitmap.contents = nil
        label.contents = nil
        badges.contents = nil
    }

    /// Slot changes may happen on a detent. This only moves existing layers.
    func attach(cardParent: CALayer, labelParent: CALayer) {
        if card.superlayer !== cardParent { cardParent.addSublayer(card) }
        if label.superlayer !== labelParent { labelParent.addSublayer(label) }
    }

    func prepare(unit: CGFloat, scale: CGFloat, focusedScale: CGFloat, labelSize: CGSize, metadata: Metadata,
                 thumbnails: ThumbnailLoader) {
        guard let photo, unit > 0, scale > 0 else { return }
        let size = PhotoWheelLogic.cardSize(aspect: photo.aspectRatio, unit: unit)
        let resized = size != cardSize || self.scale != scale
        let needsRaster = resized || self.labelSize != labelSize || self.metadata != metadata
        if resized || self.unit != unit || self.labelSize != labelSize {
            self.unit = unit
            self.scale = scale
            self.labelSize = labelSize
            cardSize = size
            let box = PhotoWheelLogic.box.size(unit: unit)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            card.bounds = CGRect(origin: .zero, size: size)
            card.position = CGPoint(x: box.width / 2, y: box.height / 2)
            card.cornerRadius = unit * 0.03
            bitmap.frame = card.bounds
            badges.frame = card.bounds
            badges.contentsScale = scale
            label.frame = CGRect(origin: .zero, size: labelSize)
            label.contentsScale = scale
            CATransaction.commit()
        }
        let pixels = CGSize(width: size.width * scale * focusedScale, height: size.height * scale * focusedScale)
        let bucket = ThumbnailSize.bucket(for: pixels)
        if bucket != thumbnailBucket || thumbnail == nil {
            thumbnail?.cancel()
            thumbnailBucket = bucket
            imageVersion += 1
            let imageVersion = imageVersion
            thumbnail = thumbnails.request(photo.id, pixelSize: pixels, mode: .fit) { [weak self] image, _ in
                guard let self, self.imageVersion == imageVersion else { return }
                self.image = image
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.bitmap.contents = image
                CATransaction.commit()
            }
        }
        guard needsRaster else { return }
        self.metadata = metadata
        renderTask?.cancel()
        version += 1
        let version = version
        renderTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                Self.rasterize(metadata, cardSize: size, labelSize: labelSize, unit: unit, scale: scale)
            }.value
            guard let self, !Task.isCancelled, self.version == version else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.badges.contents = rendered.badges
            self.label.contents = rendered.label
            CATransaction.commit()
        }
    }

    private nonisolated static func rasterize(_ metadata: Metadata, cardSize: CGSize, labelSize: CGSize,
                                              unit: CGFloat, scale: CGFloat) -> (badges: CGImage?, label: CGImage?) {
        let white = Stage.night.ink.cgColor
        let gray = StageColor(argb: 0xFFA1_A1A6).cgColor
        let yellow = Stage.favorite.cgColor
        let label = StageRaster.image(size: labelSize, scale: scale) { context in
            let hasComparison = metadata.comparison != nil
            let dateHeight = labelSize.height * (hasComparison ? 0.48 : 0.65)
            let sizeHeight = labelSize.height * (hasComparison ? 0.23 : 0.35)
            StageText.draw(StageText.line(metadata.date, style: StageType.numeral(size: unit * (hasComparison ? 0.072 : 0.085)), color: white),
                           centeredIn: CGRect(x: 0, y: 0, width: labelSize.width, height: dateHeight), context: context)
            StageText.draw(StageText.line(metadata.secondary, style: StageType.body(size: unit * 0.036), color: gray),
                           centeredIn: CGRect(x: 0, y: dateHeight, width: labelSize.width, height: sizeHeight), context: context)
            if let comparison = metadata.comparison {
                StageText.draw(StageText.line(comparison, style: StageType.title(size: unit * 0.030), color: white),
                               centeredIn: CGRect(x: 0, y: dateHeight + sizeHeight, width: labelSize.width,
                                                  height: labelSize.height - dateHeight - sizeHeight), context: context)
            }
        }
        guard metadata.cover != nil || metadata.star || metadata.duration != nil else { return (nil, label) }

        let badges = StageRaster.image(size: cardSize, scale: scale) { context in
            let inset = min(unit * 0.022, cardSize.width * 0.15, cardSize.height * 0.15)
            let fontSize = min(unit * 0.030, cardSize.width * 0.14, cardSize.height * 0.22)
            let height = fontSize * 1.87
            let padding = fontSize * 0.58
            let shade = StageColor(argb: 0x7300_0000).cgColor
            if let cover = metadata.cover {
                let black = Stage.night.bg.cgColor
                let line = StageText.line(cover, style: StageType.title(size: fontSize), color: black)
                let icon = fontSize
                let gap = fontSize * 0.23
                let width = StageText.metrics(line).width + padding * 2 + icon + gap
                let rect = CGRect(x: cardSize.width - inset - width, y: inset, width: width, height: height)
                fillCapsule(rect, color: yellow, context: context)
                let book = CGRect(x: rect.minX + padding, y: rect.midY - icon / 2, width: icon, height: icon)
                context.setStrokeColor(black)
                context.setLineWidth(icon * 0.11)
                context.stroke(book.insetBy(dx: icon * 0.08, dy: icon * 0.13))
                context.move(to: CGPoint(x: book.midX, y: book.minY + icon * 0.13))
                context.addLine(to: CGPoint(x: book.midX, y: book.maxY - icon * 0.13))
                context.strokePath()
                let metrics = StageText.metrics(line)
                StageText.draw(line, baseline: CGPoint(x: book.maxX + gap, y: rect.midY - metrics.height / 2 + metrics.ascent),
                               context: context)
            }
            if metadata.star {
                let diameter = fontSize * 1.8
                let center = CGPoint(x: inset + diameter / 2, y: inset + diameter / 2)
                context.setFillColor(shade)
                context.fillEllipse(in: CGRect(x: inset, y: inset, width: diameter, height: diameter))
                let path = CGMutablePath()
                let radius = diameter * 0.31
                for i in 0..<10 {
                    let angle = Double(i) * .pi / 5 - .pi / 2
                    let r = i.isMultiple(of: 2) ? radius : radius * 0.44
                    let point = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.setFillColor(yellow)
                context.addPath(path)
                context.fillPath()
            }
            if let duration = metadata.duration {
                let line = StageText.line(duration, style: StageType.body(size: fontSize), color: white)
                let icon = fontSize * 0.63
                let gap = fontSize * 0.26
                let width = StageText.metrics(line).width + padding * 2 + icon + gap
                let rect = CGRect(x: inset, y: cardSize.height - height - inset, width: width, height: height)
                fillCapsule(rect, color: shade, context: context)
                let x = rect.minX + padding
                context.setFillColor(white)
                context.move(to: CGPoint(x: x, y: rect.midY - icon * 0.58))
                context.addLine(to: CGPoint(x: x + icon, y: rect.midY))
                context.addLine(to: CGPoint(x: x, y: rect.midY + icon * 0.58))
                context.closePath()
                context.fillPath()
                let metrics = StageText.metrics(line)
                StageText.draw(line, baseline: CGPoint(x: x + icon + gap, y: rect.midY - metrics.height / 2 + metrics.ascent),
                               context: context)
            }
        }
        return (badges, label)
    }

    private nonisolated static func fillCapsule(_ rect: CGRect, color: CGColor, context: CGContext) {
        context.setFillColor(color)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
        context.fillPath()
    }
}
#endif
