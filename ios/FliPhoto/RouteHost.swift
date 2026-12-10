import FPBook
import FPCore
import FPPages
import FPPhysics
import FPPhotoWheel
import FPSensory
import FPStage
import SwiftUI
import UIKit

struct RouteHost: UIViewControllerRepresentable {
    let model: AppModel
    var initialRoute: Route? = nil
    var pendingDeepLink: WidgetDeepLink.Destination? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageOrientation) private var orientation

    func makeUIViewController(context: Context) -> RouteHostController {
        RouteHostController(model: model, reduceMotion: reduceMotion, orientation: orientation, initialRoute: initialRoute)
    }

    func updateUIViewController(_ controller: RouteHostController, context: Context) {
        controller.update(reduceMotion: reduceMotion, orientation: orientation)
        if pendingDeepLink != nil {
            controller.consumePendingDeepLinkIfNeeded()
        }
    }
}

@MainActor
final class RouteEntry {
    let route: Route
    let surface = UIView()
    let bookBackdrop: PaperBackdropView?
    let wheelNavigation: PhotoWheelNavigation?
    let detailNavigation: PhotoDetailNavigation?
    var screen: UIHostingController<AppScreen>?
    var spread: CGRect?

    init(_ route: Route) {
        self.route = route
        if case .photoWheel = route { wheelNavigation = PhotoWheelNavigation() }
        else { wheelNavigation = nil }
        switch route {
        case .detail, .cleanupPhoto, .cleanupCompare: detailNavigation = PhotoDetailNavigation()
        default: detailNavigation = nil
        }
        if case .book = route {
            let backdrop = PaperBackdropView()
            bookBackdrop = backdrop
            surface.addSubview(backdrop)
        } else {
            bookBackdrop = nil
            surface.backgroundColor = route.isNight ? .black : Stage.paper.bg.uiColor
        }
        surface.overrideUserInterfaceStyle = route.isNight ? .dark : .light
    }
}

@MainActor
final class RouteHostController: UIViewController, UIGestureRecognizerDelegate {
    private let model: AppModel
    private let initialRoute: Route?
    private var reduceMotion: Bool
    private var orientation: StageOrientation
    private var stack: [RouteEntry] = []
    private var motion: RouteMotion?
    private var lastSize: CGSize = .zero
    private var flightFallback: Task<Void, Never>?
    private var autoOpen: Task<Void, Never>?
    private var openedBooks = Set<String>()
    private let edge = UIScreenEdgePanGestureRecognizer()
    /// The trackpad's leading edge: a two-finger swipe right with the pointer at the left edge.
    private let edgeScroll = UIPanGestureRecognizer.scrollOnly(.continuous, target: nil, action: nil)
    private var heldPresses = Set<ObjectIdentifier>()
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame.delta) ?? false }
    private let reverseButton = UIHostingController(rootView: AnyView(EmptyView()))
    /// "还有 N 项待删" over the page being left (see ``pop(from:force:)``).
    private var leaveQuestion: UIHostingController<AnyView>?

    init(model: AppModel, reduceMotion: Bool, orientation: StageOrientation, initialRoute: Route?) {
        self.model = model
        self.initialRoute = initialRoute
        self.reduceMotion = reduceMotion
        self.orientation = orientation
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Stage.paper.bg.uiColor
        view.clipsToBounds = true
        edge.edges = .left
        edge.delegate = self
        edge.addTarget(self, action: #selector(edgeSwiped))
        view.addGestureRecognizer(edge)
        edgeScroll.delegate = self
        edgeScroll.addTarget(self, action: #selector(edgeSwiped))
        view.addGestureRecognizer(edgeScroll)
        let home = RouteEntry(.home)
        stack = [home]
        insert(home)
        mount(home)
        model.topRoute = ObjectIdentifier(home)
        if let initialRoute {
            let entry = RouteEntry(initialRoute)
            model.topRoute = ObjectIdentifier(entry)
            stack.append(entry)
            home.surface.isHidden = true
            insert(entry)
            mount(entry)
        }

        addChild(reverseButton)
        reverseButton.safeAreaRegions = []
        reverseButton.view.backgroundColor = .clear
        reverseButton.view.isHidden = true
        view.addSubview(reverseButton.view)
        reverseButton.didMove(toParent: self)

        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(textEditingEnded), name: name, object: nil)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        claimKeyboard()
        consumePendingDeepLinkIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for entry in stack { layout(entry) }
        placeBackButton()
        leaveQuestion?.view.frame = view.bounds
        if lastSize != .zero, lastSize != view.bounds.size { settleForGeometryChange() }
        lastSize = view.bounds.size
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        placeBackButton()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard motion != nil || stack.count > 1 else { return false }
        requestBack()
        return true
    }

    func update(reduceMotion: Bool, orientation: StageOrientation) {
        let changed = self.orientation != orientation || self.reduceMotion != reduceMotion
        self.reduceMotion = reduceMotion
        self.orientation = orientation
        if changed { settleForGeometryChange() }
    }

    private func settleForGeometryChange() {
        guard let motion else { return }
        Task { [weak self, weak motion] in
            guard let self, let motion, self.motion === motion else { return }
            self.driver.stop()
            self.finish(motion)
        }
    }

    private func placeBackButton() {
        guard reverseButton.isViewLoaded else { return }
        let size = stageMinimumHitTarget
        let inset = max(12, StageLayout(size: view.bounds.size).u(0.04))
        reverseButton.view.frame = CGRect(x: view.safeAreaInsets.left + inset, y: view.safeAreaInsets.top + 8,
                                          width: size, height: size)
    }

    private func layout(_ entry: RouteEntry) {
        entry.surface.bounds = view.bounds
        entry.surface.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        entry.bookBackdrop?.frame = entry.surface.bounds
        entry.screen?.view.frame = entry.surface.bounds
    }

    private func insert(_ entry: RouteEntry) {
        view.addSubview(entry.surface)
        layout(entry)
    }

    private func mount(_ entry: RouteEntry) {
        guard entry.screen == nil else { return }
        let screen = UIHostingController(rootView: AppScreen(
            model: model, route: entry.route, wheelNavigation: entry.wheelNavigation, entry: entry, host: self
        ))
        entry.screen = screen
        screen.view.backgroundColor = .clear
        screen.view.frame = entry.surface.bounds
        addChild(screen)
        entry.surface.addSubview(screen.view)
        screen.didMove(toParent: self)
    }

    private func remove(_ entry: RouteEntry) {
        if let screen = entry.screen {
            screen.willMove(toParent: nil)
            screen.view.removeFromSuperview()
            screen.removeFromParent()
            entry.screen = nil
        }
        entry.surface.removeFromSuperview()
    }

    // MARK: Input and stack

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard motion?.opening == true || motion == nil && stack.count > 1 else { return false }
        if gestureRecognizer === edgeScroll {
            // Where the pointer was when the fingers started (the location follows the translation).
            let start = edgeScroll.location(in: view).x - edgeScroll.translation(in: view).x
            guard start < Self.edgeWidth else { return false }
        }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.x > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === edge || gestureRecognizer === edgeScroll
    }

    /// Matches the strip the book leaves to the back gesture (`BookEngineView.moveTouch`).
    private static let edgeWidth: CGFloat = 16

    @objc private func edgeSwiped(_ gesture: UIGestureRecognizer) {
        guard gesture.state == .began else { return }
        requestBack()
    }

    private func requestBack() {
        if leaveQuestion != nil {
            dismissLeaveQuestion()
            return
        }
        if let motion {
            guard motion.opening else { return }
            if !driver.isRunning, motion.style == .book {
                finishCancelledBook(motion)
            } else {
                motion.reverse()
                reverseButton.view.isHidden = true
            }
        } else if let top = stack.last {
            if let wheel = top.wheelNavigation { wheel.goBack() }
            else if top.detailNavigation?.goBack() != true { pop(from: top) }
        }
    }

    func push(_ route: Route, from entry: RouteEntry, position: WheelItemPose?) {
        guard motion == nil, stack.last === entry else { return }
        dismissLeaveQuestion()
        cancelAutoOpen()
        if let id = entry.route.bookID { model.bookState(for: id).prepareForNavigation() }
        if case .home = entry.route, position == nil { model.home.stopScrolling() }
        let over = RouteEntry(route)
        stack.append(over)
        begin(under: entry, over: over, opening: true, position: position)
    }

    /// Goes back one page. Leaving the cleanup pages (to a page that is not one of them) with picks
    /// still pending asks first, unless [force]: review them, or discard them and leave.
    func pop(from entry: RouteEntry, force: Bool = false) {
        guard motion == nil, stack.last === entry, stack.count > 1 else { return }
        let below = stack[stack.count - 2]
        if !force, entry.route.asksBeforeLeaving, !below.route.isCleanupWork, !model.media.deleteQueue.isEmpty {
            askBeforeLeaving(entry)
            return
        }
        dismissLeaveQuestion()
        cancelAutoOpen()
        if let id = entry.route.bookID { model.bookState(for: id).prepareForNavigation() }
        begin(under: stack[stack.count - 2], over: entry, opening: false, position: nil)
    }

    func screenDataDisappeared(_ entry: RouteEntry) {
        guard stack.last === entry else { return }
        if motion != nil { requestBack() }
        else { pop(from: entry, force: true) }
    }

    /// The review page, on top of wherever the user is (once); the last commit's report starts over.
    func openReview(from entry: RouteEntry) {
        dismissLeaveQuestion()
        guard !(stack.last?.route.isCleanupBasket ?? false) else { return }
        model.media.deleter.clearReport()
        push(.cleanupBasket, from: entry, position: nil)
    }

    // MARK: Leaving cleanup with picks

    private func askBeforeLeaving(_ entry: RouteEntry) {
        guard leaveQuestion == nil else { return }
        let question = CleanupLeaveQuestion(
            count: model.media.deleteQueue.count,
            onReview: { [weak self, weak entry] in
                guard let self, let entry else { return }
                self.openReview(from: entry)
            },
            onDiscard: { [weak self, weak entry] in
                guard let self, let entry else { return }
                self.dismissLeaveQuestion()
                self.model.media.deleteQueue.clear()
                self.pop(from: entry, force: true)
            },
            onStay: { [weak self] in self?.dismissLeaveQuestion() }
        )
        let host = UIHostingController(rootView: AnyView(question.stageOrientation(model.orientation)))
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.accessibilityViewIsModal = true
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        leaveQuestion = host
        entry.surface.accessibilityElementsHidden = true
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: host.view) }
    }

    private func dismissLeaveQuestion() {
        guard let host = leaveQuestion else { return }
        leaveQuestion = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        if motion == nil, let top = stack.last {
            top.surface.accessibilityElementsHidden = false
            if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        }
    }

    // MARK: Widget Deep Link Navigation

    func consumePendingDeepLinkIfNeeded() {
        guard isViewLoaded, let destination = model.consumePendingDeepLink() else { return }
        // Defer one turn so we never mutate @Observable state mid-SwiftUI update.
        Task { @MainActor [weak self] in
            self?.navigate(to: destination)
        }
    }

    private func navigate(to destination: WidgetDeepLink.Destination) {
        cancelAutoOpen()
        if let active = motion {
            driver.stop()
            finish(active)
        }
        guard let home = stack.first else { return }
        if stack.count > 1 {
            let outgoing = Array(stack.dropFirst())
            stack = [home]
            for entry in outgoing { remove(entry) }
        }
        home.surface.isHidden = false
        home.surface.isUserInteractionEnabled = true
        home.surface.accessibilityElementsHidden = false
        home.surface.layer.opacity = 1
        home.surface.layer.setAffineTransform(.identity)
        model.nightStage = false

        if let route = WidgetDeepLinkNavigation.route(for: destination, model: model, didSetPage: bookTouched) {
            push(route, from: home, position: nil)
        } else {
            reverseButton.view.isHidden = true
        }
    }

    // MARK: Transition setup and frame loop

    private func begin(under: RouteEntry, over: RouteEntry, opening: Bool, position: WheelItemPose?) {
        let style: RouteMotion.Style
        if reduceMotion { style = .fade }
        else if over.route.bookID != nil { style = .book }
        else if case .photoWheel(_, .some) = over.route { style = .curtain }
        else { style = .push }
        let transition = RouteMotion(under: under, over: over, style: style, opening: opening)
        motion = transition

        under.surface.isHidden = false
        for entry in [under, over] {
            entry.surface.isUserInteractionEnabled = false
            entry.surface.accessibilityElementsHidden = true
        }
        if opening {
            over.surface.layer.opacity = 0
            insert(over)
        }
        reverseButton.view.isHidden = !opening
        reverseButton.rootView = AnyView(
            StageIconButton(systemImage: "chevron.backward", label: Text("返回"), iconRotation: orientation.contentAngle) { [weak self] in
                self?.requestBack()
            }
            .stageAtmosphere(under.route.isNight ? Stage.night : Stage.paper)
        )
        view.bringSubviewToFront(reverseButton.view)

        if style == .curtain, case .photoWheel(_, let copy?) = over.route {
            let scale = max(1, view.traitCollection.displayScale)
            let textScale = min(1.5, UIFontMetrics(forTextStyle: .title2).scaledValue(for: 1, compatibleWith: traitCollection))
            let curtain = RouteCurtain(copy: copy, size: view.bounds.size, scale: scale, orientation: orientation,
                                       textScale: textScale)
            transition.curtain = curtain
            view.layer.insertSublayer(curtain.layer, below: over.surface.layer)
        } else {
            mount(over)
        }
        apply(transition)
        if style == .book {
            prepareFlight(transition, position: position)
        } else {
            driver.start()
        }
    }

    func spreadPlaced(_ rect: CGRect, for entry: RouteEntry) {
        entry.spread = rect
    }

    private func prepareFlight(_ transition: RouteMotion, position: WheelItemPose?) {
        guard let id = transition.over.route.bookID, let window = view.window,
              var pose = position ?? model.home.bookPose(bookID: id),
              let image = model.home.bookArtwork(bookID: id) else {
            fallBackToFade(transition)
            return
        }
        pose.center = view.convert(pose.center, from: window)
        // The book reports its window geometry after its first layout. While it prepares, the
        // original raster remains in its wheel slot, so there is no gap before takeoff.
        flightFallback = Task { [weak self, weak transition] in
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(180)
            while let self, let transition, self.motion === transition, !Task.isCancelled {
                if let bounds = transition.over.spread,
                   bounds.width > 0, bounds.height > 0, let window = self.view.window {
                    let flight = BookFlight(pose: pose, rect: self.view.convert(bounds, from: window),
                                            orientation: self.orientation, image: image)
                    transition.flight = flight
                    self.view.layer.insertSublayer(flight.proxy, below: self.reverseButton.view.layer)
                    self.apply(transition)
                    self.driver.start()
                    return
                }
                if clock.now >= deadline {
                    self.fallBackToFade(transition)
                    return
                }
                do { try await clock.sleep(for: .milliseconds(8)) } catch { return }
            }
        }
    }

    private func fallBackToFade(_ transition: RouteMotion) {
        let fallback = RouteMotion(under: transition.under, over: transition.over, style: .fade, opening: transition.opening)
        motion = fallback
        apply(fallback)
        driver.start()
    }

    private func finishCancelledBook(_ transition: RouteMotion) {
        transition.reverse()
        finish(transition)
    }

    private func step(_ delta: Double) -> Bool {
        guard let motion else { return false }
        motion.advance(by: delta)
        apply(motion)
        if motion.style == .curtain, motion.opening, motion.progress >= 0.26, !motion.mountingWheel {
            motion.mountingWheel = true
            Task { [weak self, weak motion] in
                guard let self, let motion, self.motion === motion, motion.opening else { return }
                self.mount(motion.over)
                self.model.nightStage = true
            }
        }
        if !motion.opening, !motion.startedOpening, !motion.playedClose,
           motion.nearingEnd(by: SoundEngine.bookCloseLead), let id = motion.over.route.bookID {
            motion.playedClose = true
            Task { [weak self] in self?.model.bookState(for: id).playClosingSound() }
        }
        if motion.isComplete {
            Task { [weak self, weak motion] in
                guard let self, let motion, self.motion === motion else { return }
                self.finish(motion)
            }
            return false
        }
        return true
    }

    private func apply(_ transition: RouteMotion) {
        let under = transition.under.surface.layer
        let over = transition.over.surface.layer
        let p = transition.progress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch transition.style {
        case .push:
            under.setAffineTransform(CGAffineTransform(translationX: -0.22 * p * view.bounds.width, y: 0))
            over.setAffineTransform(CGAffineTransform(translationX: (1 - p) * view.bounds.width, y: 0))
            over.opacity = 1
        case .fade:
            over.opacity = Float(p)
        case .curtain:
            over.opacity = transition.curtain?.apply(p, showsCopy: transition.startedOpening) ?? 0
        case .book:
            if let flight = transition.flight, let id = transition.over.route.bookID {
                let departure = smooth(p / 0.8)
                let distance = -0.55 * view.bounds.width * departure
                let rotation = orientation.contentRotation
                model.home.presentDeparture(bookID: id, offset: CGVector(dx: distance * cos(rotation), dy: distance * sin(rotation)),
                                            opacity: Float(1 - departure))
                flight.apply(p, state: model.bookState(for: id))
                transition.over.bookBackdrop?.layer.opacity = Float(smooth((p - 0.15) / 0.75))
                transition.over.screen?.view.layer.opacity = Float(flight.spreadOpacity(p))
                over.opacity = 1
            }
        }
        CATransaction.commit()
    }

    private func finish(_ transition: RouteMotion) {
        flightFallback?.cancel()
        flightFallback = nil
        if transition.opening { mount(transition.over) }
        let visible = transition.opening ? transition.over : transition.under
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        transition.flight?.proxy.removeFromSuperlayer()
        transition.curtain?.remove()
        if let id = transition.over.route.bookID {
            model.home.presentDeparture(bookID: nil)
            model.bookState(for: id).presentFlight()
            transition.over.bookBackdrop?.layer.opacity = 1
        }
        for entry in [transition.under, transition.over] {
            entry.surface.layer.opacity = 1
            entry.surface.layer.setAffineTransform(.identity)
            entry.screen?.view.layer.opacity = 1
            entry.surface.isHidden = entry !== visible
            entry.surface.isUserInteractionEnabled = entry === visible
            entry.surface.accessibilityElementsHidden = entry !== visible
        }
        reverseButton.view.isHidden = true
        CATransaction.commit()
        motion = nil
        model.topRoute = ObjectIdentifier(visible)
        claimKeyboard()
        if case .home = visible.route { model.home.refreshWindowInsets() }
        model.nightStage = visible.route.isNight
        if !transition.opening {
            stack.removeLast()
            // Release the outgoing SwiftUI tree after the final transition frame.
            Task { [weak self] in self?.remove(transition.over) }
        } else if let id = visible.route.bookID {
            model.sensory.haptics.bookThud()
            model.bookState(for: id).playOpeningSoundIfOnMonth()
            scheduleAutoOpen(id)
        }
        if !visible.route.isAvailable(in: model) {
            Task { [weak self] in self?.screenDataDisappeared(visible) }
        }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    // MARK: Hardware keyboard (iPad)

    override var canBecomeFirstResponder: Bool { isPad }

    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }

    /// Presses travel up from the first responder; with none, a key would reach nobody.
    /// Never taken from a text field that is being edited.
    private func claimKeyboard() {
        guard isPad, view.window != nil, !isFirstResponder, !KeyboardFocus.isEditingText else { return }
        becomeFirstResponder()
    }

    @objc private func textEditingEnded() {
        Task { @MainActor [weak self] in self?.claimKeyboard() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if let key = press.key, handle(key) {
                heldPresses.insert(ObjectIdentifier(press))
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { !heldPresses.contains(ObjectIdentifier($0)) }
        if !unhandled.isEmpty { super.pressesChanged(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesEnded(release(presses), with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesCancelled(release(presses), with: event)
    }

    private func release(_ presses: Set<UIPress>) -> Set<UIPress> {
        presses.filter { heldPresses.remove(ObjectIdentifier($0)) == nil }
    }

    /// Arrows step the wheel or turn a page, Space / Return open the selected item, Escape goes
    /// back one level (the same path as the back button).
    private func handle(_ key: UIKey) -> Bool {
        guard isPad else { return false }
        let flags = key.modifierFlags
        let others = !flags.intersection([.command, .control, .alternate]).isEmpty
        guard let command = StageKeyCommand.command(usage: key.keyCode.rawValue, shift: flags.contains(.shift),
                                                    otherModifiers: others),
              isFirstResponder || !KeyboardFocus.isEditingText else { return false }
        if command == .back {
            guard motion != nil || stack.count > 1 else { return false }
            requestBack()
            return true
        }
        guard motion == nil, let top = stack.last else { return false }
        switch top.route {
        case .home:
            if let step = command.step(along: [.horizontal, .vertical]) {
                model.home.step(by: step)
                return true
            }
            return command == .activate && model.home.openSelected()
        case .book(let id):
            let book = model.bookState(for: id)
            if let step = command.step(along: [.horizontal]) {
                book.turnPage(by: step)
                return true
            }
            return command == .activate && book.activate()
        case .photoWheel:
            guard let wheel = top.wheelNavigation else { return false }
            if let step = command.step(along: [.horizontal, .vertical]) {
                wheel.step(by: step)
                return true
            }
            return command == .activate && wheel.openSelected()
        default:
            return false
        }
    }

    // MARK: First open

    func bookTouched(_ id: String) {
        openedBooks.insert(id)
        cancelAutoOpen()
    }

    private func cancelAutoOpen() {
        autoOpen?.cancel()
        autoOpen = nil
    }

    private func scheduleAutoOpen(_ id: String) {
        guard !openedBooks.contains(id), let book = model.books.first(where: { $0.id == id }),
              !book.months.isEmpty else { return }
        let now = PhotoCalendar.current.ymd(Date())
        let month = book.year == now.year ? book.months.firstIndex { $0.month == now.month } : nil
        let page = (month ?? 0) + 1
        autoOpen = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, self.motion == nil, self.stack.last?.route.bookID == id else { return }
            self.openedBooks.insert(id)
            await self.model.bookState(for: id).flipTo(page)
        }
    }
}

/// The first responder, found the public way: an action sent to nil goes to it.
@MainActor
private enum KeyboardFocus {
    static weak var found: UIResponder?

    static var isEditingText: Bool {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.fliphotoReportFirstResponder(_:)), to: nil, from: nil, for: nil)
        defer { found = nil }
        return found is UITextInput
    }
}

private extension UIResponder {
    @objc func fliphotoReportFirstResponder(_ sender: Any?) {
        KeyboardFocus.found = self
    }
}
