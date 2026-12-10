#if canImport(UIKit)
import FPPhysics
import FPStage
import UIKit

/// The same half is reused on a stack and on a turning leaf. Contents and bounds are set at
/// preparation time; the display link only poses and shades the already installed layers.
@MainActor
final class BookRenderer {
    private final class Face {
        let layer = CALayer()
        let dim = CALayer()
        let highlight = CAGradientLayer()
        let castShadow = CAGradientLayer()
        var paintedOn = 0
        var visible = false

        init(right: Bool) {
            layer.anchorPoint = CGPoint(x: right ? 0 : 1, y: 0.5)
            layer.isDoubleSided = false
            layer.masksToBounds = true
            layer.maskedCorners = right ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            layer.opacity = 0
            dim.backgroundColor = UIColor.black.cgColor
            dim.opacity = 0
            let spine = CGPoint(x: right ? 0 : 1, y: 0.5)
            let edge = CGPoint(x: right ? 1 : 0, y: 0.5)
            highlight.startPoint = spine
            highlight.endPoint = edge
            highlight.colors = [UIColor.white.cgColor, UIColor.clear.cgColor]
            highlight.opacity = 0
            castShadow.anchorPoint = CGPoint(x: right ? 0 : 1, y: 0.5)
            castShadow.startPoint = spine
            castShadow.endPoint = edge
            castShadow.colors = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor]
            castShadow.locations = [0, 0.35, 1]
            castShadow.opacity = 0
            layer.addSublayer(dim)
            layer.addSublayer(castShadow)
            layer.addSublayer(highlight)
        }

        func size(_ g: BookGeometry, right: Bool) {
            layer.bounds = CGRect(x: 0, y: 0, width: g.h, height: g.pageHeight)
            layer.cornerRadius = g.cornerRadius
            dim.frame = layer.bounds
            highlight.frame = CGRect(x: right ? 0 : g.h * 0.89, y: 0, width: g.h * 0.11, height: g.pageHeight)
            castShadow.bounds = layer.bounds
        }

        func hide(unless stamp: Int) {
            if visible, paintedOn != stamp {
                visible = false
                layer.opacity = 0
            }
        }
    }

    private struct Pair {
        let left = Face(right: false)
        let right = Face(right: true)
    }

    /// Remap the stack hand-off so a fast second landing doesn't jump the peek's position.
    private struct StackProgress {
        var key: Int?
        var base = -1.0

        mutating func update(key next: Int?, progress: Double, landed: Bool) -> Double {
            if key != next {
                base = landed && progress > 0.50 ? progress : -1
                key = next
            }
            if base < 0 { return progress }
            if progress <= base { return progress * 0.50 / base }
            return 0.50 + (progress - base) / max(0.0001, 1 - base) * 0.50
        }
    }

    let root = CALayer()
    private let ground = CALayer()
    private let boards = Pair()
    private var pages: [Int: Pair] = [:]
    private var holes: [CALayer] = []
    private var geometry = BookGeometry(unit: 1, center: .zero)
    private var cover = Stage.pageFront.cgColor
    private var stamp = 0
    private var leftStack = StackProgress()
    private var rightStack = StackProgress()

    init() {
        root.addSublayer(ground)
        ground.zPosition = -1
        ground.opacity = 0.33
        root.addSublayer(boards.left.layer)
        root.addSublayer(boards.right.layer)
    }

    func configure(_ geometry: BookGeometry, cover: StageColor, board: StageColor) {
        self.geometry = geometry
        self.cover = cover.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boards.left.size(geometry, right: false)
        boards.right.size(geometry, right: true)
        let boardColor = board.cgColor
        boards.left.layer.backgroundColor = boardColor
        boards.right.layer.backgroundColor = boardColor
        for (page, pair) in pages { configure(pair, page: page) }
        let u = geometry.unit
        root.bounds = CGRect(x: -u, y: -u, width: 2 * u, height: 2 * u)
        let pad = StageShadow.padding(blur: u * 0.055)
        ground.bounds = CGRect(x: 0, y: 0, width: u * 0.68 + 2 * pad, height: u * 0.56 + 2 * pad)
        ground.position = CGPoint(x: u * 0.105, y: u * 0.15)
        CATransaction.commit()
    }

    func installShadow(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ground.contents = image
        CATransaction.commit()
    }

    @discardableResult
    func retainPages(_ indices: Set<Int>) -> Set<Int> {
        var created: Set<Int> = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for page in Array(pages.keys) where !indices.contains(page) {
            if let pair = pages.removeValue(forKey: page) {
                pair.left.layer.removeFromSuperlayer()
                pair.right.layer.removeFromSuperlayer()
            }
        }
        for page in indices where pages[page] == nil {
            let pair = Pair()
            configure(pair, page: page)
            root.addSublayer(pair.left.layer)
            root.addSublayer(pair.right.layer)
            pages[page] = pair
            created.insert(page)
        }
        CATransaction.commit()
        return created
    }

    private func configure(_ pair: Pair, page: Int) {
        pair.left.size(geometry, right: false)
        pair.right.size(geometry, right: true)
        let base = page == 0 ? cover : Stage.pageFront.cgColor
        pair.left.layer.backgroundColor = base
        pair.right.layer.backgroundColor = base
    }

    func install(_ spread: BookSpread?, page: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let pair = pages[page] {
            if let spread, geometry.h > 0 {
                let halfWidth = CGFloat(geometry.h)
                let leftScale = CGFloat(spread.left.width) / halfWidth
                let rightScale = CGFloat(spread.right.width) / halfWidth
                if leftScale > 0 { pair.left.layer.contentsScale = leftScale }
                if rightScale > 0 { pair.right.layer.contentsScale = rightScale }
            }
            pair.left.layer.contents = spread?.left
            pair.right.layer.contents = spread?.right
        }
        CATransaction.commit()
    }

    /// Empty slots over [rects] (flat spread coordinates) of [page]: the photos that left the page
    /// for the grid. They ride on the page faces, so they keep the page's perspective. An empty
    /// list removes them.
    func setHoles(_ rects: [CGRect], page: Int, color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for hole in holes { hole.removeFromSuperlayer() }
        holes.removeAll()
        if let pair = pages[page] {
            let h = CGFloat(geometry.h)
            for rect in rects {
                if rect.minX < h {
                    let part = CGRect(x: rect.minX, y: rect.minY, width: min(rect.maxX, h) - rect.minX, height: rect.height)
                    holes.append(addHole(part, to: pair.left.layer, color: color))
                }
                if rect.maxX > h {
                    let start = max(rect.minX, h)
                    let part = CGRect(x: start - h, y: rect.minY, width: rect.maxX - start, height: rect.height)
                    holes.append(addHole(part, to: pair.right.layer, color: color))
                }
            }
        }
        CATransaction.commit()
    }

    private func addHole(_ frame: CGRect, to face: CALayer, color: CGColor) -> CALayer {
        let hole = CALayer()
        hole.frame = frame
        hole.backgroundColor = color
        // Under the face's dim, shadow and highlight layers.
        face.insertSublayer(hole, at: 0)
        return hole
    }

    func render(_ turn: BookTurn, pose: BookPose, reduced: Bool, fadeFrom: Int?, fadeProgress: Double) {
        stamp &+= 1
        root.position = pose.center
        root.setAffineTransform(pose.transform)
        if reduced {
            drawReduced(page: turn.page, last: turn.lastPage, from: fadeFrom, progress: fadeProgress, deep: pose.fraction)
        } else {
            drawBook(turn, deep: pose.fraction)
        }
        for pair in pages.values {
            pair.left.hide(unless: stamp)
            pair.right.hide(unless: stamp)
        }
        boards.left.hide(unless: stamp)
        boards.right.hide(unless: stamp)
    }

    private func drawReduced(page: Int, last: Int, from: Int?, progress: Double, deep: Double) {
        let fold = geometry.fold
        if page > 0 {
            paint(pages[page - 1]?.left, alpha: -fold, slot: -1, deep: deep, depth: 1, opacity: from == nil ? 1 : progress)
        }
        if page < last {
            paint(pages[page + 1]?.right, alpha: fold, slot: 1, deep: deep, depth: 1, opacity: from == nil ? 1 : progress)
        }
        if let from, from != page {
            paint(pages[from]?.left, alpha: -fold, depth: 7, opacity: 1 - progress)
            paint(pages[from]?.right, alpha: fold, depth: 7, opacity: 1 - progress)
        }
        paint(pages[page]?.left, alpha: -fold, depth: 8, opacity: from == nil ? 1 : progress)
        paint(pages[page]?.right, alpha: fold, depth: 8, opacity: from == nil ? 1 : progress)
    }

    private func drawBook(_ turn: BookTurn, deep: Double) {
        let range = turn.activeRange
        let left = range?.lowerBound ?? turn.page
        let right = range.map { $0.upperBound + 1 } ?? turn.page
        let leftProgress = range.map { turn.positions[$0.lowerBound] } ?? 0
        let rightProgress = range.map { 1 - turn.positions[$0.upperBound] } ?? 0
        let tuckLeft = leftStack.update(key: range?.lowerBound, progress: leftProgress,
                                       landed: leftStack.key.map { turn.positions[safe: $0] == 1 } ?? false)
        let tuckRight = rightStack.update(key: range?.upperBound, progress: rightProgress,
                                         landed: rightStack.key.map { turn.positions[safe: $0] == 0 } ?? false)
        let foldLeft = -geometry.fold + turn.leftPress.press
        let foldRight = geometry.fold - turn.rightPress.press
        let leftBoard = turn.boundary?.side == 1 && left == 0
        let rightBoard = turn.boundary?.side == 0 && right == turn.lastPage

        let leftSlot = drawStack(page: left, right: false, progress: tuckLeft, deep: deep, alpha: foldLeft,
                                 dim: turn.leftPress.dim, board: leftBoard)
        let rightSlot = drawStack(page: right, right: true, progress: tuckRight, deep: deep, alpha: foldRight,
                                  dim: turn.rightPress.dim, board: rightBoard)
        if let range {
            var leftShadow = 0.0, rightShadow = 0.0
            for index in range where turn.leaves[index].mode != .rest {
                let angle = geometry.angle(ofPosition: turn.positions[index])
                if angle < .pi / 2 { rightShadow = max(rightShadow, angle - geometry.fold) }
                else { leftShadow = max(leftShadow, .pi - geometry.fold - angle) }
                drawLeaf(index, angle: angle, origin: turn.leaves[index].origin)
            }
            cast(leftBoard ? boards.left : pages[left]?.left, right: false, tiltAngle: leftShadow,
                 alpha: foldLeft, slot: leftSlot, deep: deep, board: leftBoard)
            cast(rightBoard ? boards.right : pages[right]?.right, right: true, tiltAngle: rightShadow,
                 alpha: foldRight, slot: rightSlot, deep: deep, board: rightBoard)
        }
        if let boundary = turn.boundary {
            let right = boundary.side == 0
            let angle = geometry.fold + boundary.angle
            let face = right ? pages[turn.lastPage]?.right : pages[0]?.left
            let dim = BookMotion.landDim * min(boundary.angle / 0.17, 1)
            paint(face, alpha: right ? angle : -angle, depth: 12, dim: dim)
            cast(right ? boards.right : boards.left, right: right, tiltAngle: boundary.angle,
                 alpha: right ? foldRight : foldLeft, slot: 0, deep: deep, board: true)
        }
    }

    private func drawStack(page: Int, right: Bool, progress: Double, deep: Double, alpha: Double,
                           dim: Double, board: Bool) -> Double {
        let direction = right ? 1 : -1
        let sign = Double(direction)
        let tuck = smooth((progress - 0.50) / (0.78 - 0.50))
        let out = smooth((progress - 0.78) / (1 - 0.78))
        let topSlot = sign * out
        if deep > 0.01 {
            for distance in (2...4).reversed() {
                let pair = pages[page + distance * direction]
                let slot = sign * (Double(distance) + out)
                paint(right ? pair?.right : pair?.left, alpha: alpha, slot: slot, deep: deep,
                      depth: Double(5 - distance), dim: 0.012 + 0.042 * deep, opacity: deep)
            }
        }
        let peek = pages[page + direction]
        let peekSlot = sign * (1 - tuck + out * deep)
        paint(right ? peek?.right : peek?.left, alpha: alpha, slot: peekSlot, deep: deep,
              depth: 4, dim: 0.012 * abs(peekSlot))
        let top = pages[page]
        let face = board ? (right ? boards.right : boards.left) : (right ? top?.right : top?.left)
        paint(face, alpha: alpha, slot: topSlot, deep: deep, depth: 5, dim: dim + 0.012 * abs(topSlot))
        return topSlot
    }

    private func drawLeaf(_ index: Int, angle: Double, origin: Int) {
        let front = angle < .pi / 2
        let tilt = sin(max(0, front ? angle - geometry.fold : .pi - geometry.fold - angle))
        let away = origin == 0 ? angle - geometry.fold : .pi - geometry.fold - angle
        let air = min(max(away / 0.17, 0), 1)
        let dim = BookMotion.landDim * air + 0.11 * pow(tilt, 0.6) + (front ? 0 : 0.02 * tilt)
        let order = Double(index) * (front ? -0.00001 : 0.00001)
        let depth = 10 + (.pi / 2 - abs(angle - .pi / 2)) + order
        paint(pages[index]?.right, alpha: angle, depth: depth, dim: dim, light: 0.30 * tilt)
        paint(pages[index + 1]?.left, alpha: angle - .pi, depth: depth, dim: dim, light: 0.30 * tilt)
        // Explicit facing also hides the edge-on sliver on both sides of the seam.
        if !front { pages[index]?.right.layer.opacity = 0 }
        if front { pages[index + 1]?.left.layer.opacity = 0 }
    }

    private func paint(_ face: Face?, alpha: Double, slot: Double = 0, deep: Double = 0, depth: Double,
                       dim: Double = 0, light: Double = 0, opacity: Double = 1) {
        guard let face else { return }
        face.layer.transform = geometry.halfTransform(alpha: alpha, slot: slot, deep: deep)
        face.layer.position = CGPoint(x: geometry.slotDx(slot, deep: deep), y: 0)
        face.layer.zPosition = depth
        face.layer.opacity = Float(opacity)
        face.dim.opacity = Float(dim)
        face.highlight.opacity = Float(light)
        face.castShadow.opacity = 0
        face.paintedOn = stamp
        face.visible = true
    }

    private func cast(_ face: Face?, right: Bool, tiltAngle: Double, alpha: Double, slot: Double,
                      deep: Double, board: Bool) {
        guard let face, tiltAngle > 0.01 else { return }
        let g = geometry
        let direction = right ? 1.0 : -1.0
        let tilt = sin(tiltAngle)
        let tip = direction * g.leafX(u: g.h, angle: g.fold + tiltAngle)
        let x = (tip - g.slotDx(slot, deep: deep)) / g.slotScale(slot, deep: deep)
        let u = g.unprojU(x: x, alpha: alpha)
        let start = min(max(u * direction, 0), g.h - g.cornerRadius)
        face.castShadow.position = CGPoint(x: right ? start : g.h - start, y: g.pageHeight / 2)
        face.castShadow.setAffineTransform(CGAffineTransform(scaleX: 0.45 * tilt, y: 1))
        face.castShadow.opacity = Float((board ? 0.30 : 0.22) * pow(tilt, 0.8))
    }

    private func smooth(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

private extension Array where Element == Double {
    subscript(safe index: Int) -> Double? { indices.contains(index) ? self[index] : nil }
}
#endif
