#if canImport(UIKit)
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// UIPanGestureRecognizer begins after slop. Catching a leaf must happen on touch-down, before
/// deciding whether the finger will pan, stop the page, or tap a motionless spread.
@MainActor
final class BookGesture: UIGestureRecognizer {
    weak var book: BookEngineView?
    private var tracked: UITouch?
    private var lastPoint = CGPoint.zero
    private var lastTime: TimeInterval = 0
    private var velocity = CGPoint.zero

    init(book: BookEngineView) {
        self.book = book
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first, let book else { return }
        tracked = touch
        lastPoint = touch.location(in: book)
        lastTime = touch.timestamp
        velocity = .zero
        book.beginTouch(at: lastPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch), let book else { return }
        sample(touch, in: book)
        switch book.moveTouch(to: lastPoint) {
        case .waiting: break
        case .dragging: state = state == .possible ? .began : .changed
        case .rejected:
            book.endTouch(velocity: .zero, cancelled: true)
            state = state == .possible ? .failed : .cancelled
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch), let book else { return }
        sample(touch, in: book)
        book.endTouch(velocity: velocity, cancelled: false)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        book?.endTouch(velocity: .zero, cancelled: true)
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        book?.endTouch(velocity: .zero, cancelled: true)
        tracked = nil
        super.reset()
    }

    private func sample(_ touch: UITouch, in view: UIView) {
        let point = touch.location(in: view)
        let dt = touch.timestamp - lastTime
        if dt > 0, point != lastPoint {
            let dx = (point.x - lastPoint.x) / dt
            let dy = (point.y - lastPoint.y) / dt
            velocity = dt > 0.10 ? CGPoint(x: dx, y: dy)
                : CGPoint(x: dx * 0.65 + velocity.x * 0.35, y: dy * 0.65 + velocity.y * 0.35)
            lastPoint = point
            lastTime = touch.timestamp
        } else if dt > 0.075 {
            velocity = .zero
        }
    }
}
#endif
