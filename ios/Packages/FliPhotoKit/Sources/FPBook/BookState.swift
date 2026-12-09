import CoreGraphics
import FPCore
import Foundation
import Observation

/// Which spread an open book shows (Android `BookState`). Page 0 is the cover spread, pages
/// 1...N the months (`book.months` order). Keep one per book in the app model (outside the route)
/// so coming back from the photo wheel lands on the same month.
///
/// ``currentPage`` changes once per flip (at release, or when ``flipTo(_:)`` starts), never per
/// frame. Per-frame flip progress lives inside the engine.
@MainActor
@Observable
public final class BookState {
    public let bookID: String
    public internal(set) var currentPage: Int
    /// 1 + number of months; 0 until the screen has the book.
    public internal(set) var pageCount: Int = 0
    public internal(set) var isFlipping = false

    /// The engine view, attached while the book is on screen (part B).
    @ObservationIgnored weak var engine: (any BookEngine)?

    public init(bookID: String, initialPage: Int = 0) {
        self.bookID = bookID
        currentPage = max(0, initialPage)
    }

    /// Flips to [page] with real page turns (a riffle when several pages away). Returns when the
    /// book has come to rest. A touch during the flip hands control to the finger and returns early.
    public func flipTo(_ page: Int) async {
        let target = clamp(page)
        if let engine {
            await engine.flip(to: target)
        } else if target != currentPage {
            currentPage = target
        }
    }

    /// Jumps to [page] without animation.
    public func snapTo(_ page: Int) {
        let target = clamp(page)
        if let engine { engine.snap(to: target) } else { currentPage = target }
    }

    #if canImport(UIKit)
    /// Freeze the current spread for the route transition and stop automatic page turns.
    public func prepareForNavigation() {
        (engine as? BookEngineView)?.prepareForNavigation()
    }

    public func playClosingSound() {
        (engine as? BookEngineView)?.playClosingSound()
    }

    public func playOpeningSoundIfOnMonth() {
        (engine as? BookEngineView)?.playOpeningSoundIfOnMonth()
    }

    /// Pose the current spread independently of the page index. The shell owns the transaction.
    public func presentFlight(transform: CGAffineTransform = .identity, offset: CGVector = .zero) {
        (engine as? BookEngineView)?.presentFlight(transform: transform, offset: offset)
    }

    /// Hardware keyboard: one real page turn back (-1) or forward (+1); nothing past either end.
    public func turnPage(by delta: Int) {
        (engine as? BookEngineView)?.step(by: delta)
    }

    /// Space / Return on the cover opens it. False when there is nothing to open.
    public func activate() -> Bool {
        (engine as? BookEngineView)?.activate() ?? false
    }
    #endif

    func clamp(_ page: Int) -> Int {
        pageCount > 0 ? min(max(page, 0), pageCount - 1) : max(page, 0)
    }
}

/// What ``BookState`` needs from the engine view (part B implements it).
@MainActor
protocol BookEngine: AnyObject {
    func flip(to page: Int) async
    func snap(to page: Int)
}
