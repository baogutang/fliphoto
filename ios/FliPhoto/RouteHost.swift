import FPBook
import FPCore
import FPPages
import FPPhysics
import FPPhotoWheel
import FPSensory
import FPStage
import SwiftUI
import os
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
    let timelineNavigation: TimelineNavigation?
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
        switch route {
        case .bookGrid: timelineNavigation = TimelineNavigation()
        case .timeline: timelineNavigation = TimelineNavigation(collapsesIntoBook: false)
        default: timelineNavigation = nil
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
    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame) ?? false }
    private let reverseButton = UIHostingController(rootView: AnyView(EmptyView()))
    private var stats = MotionStats()
    private var demoStarted = false
    private static let log = Logger(subsystem: "app.fliphoto", category: "burst")
    /// Debug: `-burstslow 4` plays the burst and its reduced-motion fade four times slower.
    private var burstTimeScale: Double { 1 / max(model.options.double("burstslow") ?? 1, 0.01) }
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
        if !demoStarted, let scenario = model.options.string("burstdemo") {
            demoStarted = true
            Task { [weak self] in await self?.runBurstDemo(scenario) }
        }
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
        // The burst keeps it over the grid's collapse button.
        guard reverseButton.isViewLoaded, motion?.style != .burst else { return }
        let size = stageMinimumHitTarget
        let inset = max(12, StageLayout(size: view.bounds.size).u(0.04))
        reverseButton.view.frame = CGRect(x: view.safeAreaInsets.left + inset, y: view.safeAreaInsets.top + 8,
                                          width: size, height: size)
    }

    private func layout(_ entry: RouteEntry) {
        entry.surface.bounds = view.bounds
        entry.surface.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        entry.bookBackdrop?.frame = entry.surface.bounds
        // Bounds and center, not frame: the burst scales the screen while it may lay out.
        let middle = CGPoint(x: entry.surface.bounds.midX, y: entry.surface.bounds.midY)
        entry.screen?.view.bounds = CGRect(origin: .zero, size: entry.surface.bounds.size)
        entry.screen?.view.center = middle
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
        if case .bookGrid(let id, _) = route {
            // The book under the grid follows it, so the collapse lands on the month in view.
            over.timelineNavigation?.onSettledMonth = { [weak self] year, month in
                self?.syncBook(id, year: year, month: month)
            }
        }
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
        let burst: Bool
        if case .bookGrid = over.route, under.route.bookID != nil { burst = true } else { burst = false }
        if burst { style = reduceMotion ? .softFade : .burst }
        else if reduceMotion { style = .fade }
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
            StageIconButton(systemImage: burst ? "book" : "chevron.backward", label: burst ? Text("收回成书") : Text("返回"),
                            iconRotation: burst ? .zero : orientation.contentAngle) { [weak self] in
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
        stats = MotionStats()
        apply(transition)
        if style == .book {
            prepareFlight(transition, position: position)
        } else if style == .burst {
            if opening { startBurst(transition) } else { startCollapse(transition) }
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
        transition.under.screen?.view.layer.opacity = 1
        motion = fallback
        apply(fallback)
        driver.start()
    }

    private func finishCancelledBook(_ transition: RouteMotion) {
        transition.reverse()
        finish(transition)
    }

    private func step(_ frame: DisplayFrame) -> Bool {
        guard let motion else { return false }
        let began = CACurrentMediaTime()
        let measured = motion.style == .burst || motion.style == .softFade
        defer { if measured { stats.record(frame, callback: CACurrentMediaTime() - began) } }
        motion.advance(by: frame.delta * (measured ? burstTimeScale : 1))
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
        case .softFade:
            over.opacity = Float(p)
            let scale = 0.98 + 0.02 * p
            over.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            // The collapse button fades with the grid over the book's own back button.
            reverseButton.view.alpha = p
        case .burst:
            applyBurst(transition)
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
        if let burst = transition.burst {
            burst.tearDown()
            if let id = transition.under.route.bookID { model.bookState(for: id).liftPhotos(days: []) }
            logStats(burst: burst, transition: transition)
        }
        if transition.style == .burst || transition.style == .softFade { reverseButton.view.alpha = 1 }
        if let id = transition.over.route.bookID {
            model.home.presentDeparture(bookID: nil)
            model.bookState(for: id).presentFlight()
            transition.over.bookBackdrop?.layer.opacity = 1
        }
        for entry in [transition.under, transition.over] {
            entry.surface.layer.opacity = 1
            entry.surface.layer.setAffineTransform(.identity)
            entry.screen?.view.layer.opacity = 1
            entry.screen?.view.layer.setAffineTransform(.identity)
            entry.screen?.view.layer.shouldRasterize = false
            entry.surface.isHidden = entry !== visible
            entry.surface.isUserInteractionEnabled = entry === visible
            entry.surface.accessibilityElementsHidden = entry !== visible
        }
        reverseButton.view.isHidden = true
        CATransaction.commit()
        motion = nil
        if transition.style == .burst { placeBackButton() }
        model.topRoute = ObjectIdentifier(visible)
        claimKeyboard()
        if case .home = visible.route { model.home.refreshWindowInsets() }
        model.nightStage = visible.route.isNight
        if !transition.opening {
            stack.removeLast()
            // Release the outgoing SwiftUI tree after the final transition frame.
            Task { [weak self] in self?.remove(transition.over) }
        } else if transition.style == .burst || transition.style == .softFade {
            // The grid took over; nothing to open.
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
        if let delta = Self.zoomStep(for: key) {
            // ⌘+ / ⌘−: the timeline grid one level bigger or smaller.
            return zoomGrid(by: delta)
        }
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

    /// ⌘+ / ⌘− (and ⌘=) step the grid one level bigger or smaller. Key commands, because the
    /// system keeps some ⌘ combinations (⌘− among them) from ever arriving as presses.
    override var keyCommands: [UIKeyCommand]? {
        guard zoomableGrid != nil else { return super.keyCommands }
        let bigger = String(localized: "放大")
        let smaller = String(localized: "缩小")
        let commands: [UIKeyCommand] = [
            UIKeyCommand(title: bigger, action: #selector(increaseSize(_:)), input: "+", modifierFlags: .command),
            // ⌘= is ⌘+ without Shift; untitled, so the shortcut list shows 放大 once.
            UIKeyCommand(input: "=", modifierFlags: .command, action: #selector(increaseSize(_:))),
            UIKeyCommand(title: smaller, action: #selector(decreaseSize(_:)), input: "-", modifierFlags: .command),
        ]
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    override func increaseSize(_ sender: Any?) { _ = zoomGrid(by: -1) }

    override func decreaseSize(_ sender: Any?) { _ = zoomGrid(by: 1) }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(increaseSize(_:)) || action == #selector(decreaseSize(_:)) {
            return zoomableGrid != nil
        }
        return super.canPerformAction(action, withSender: sender)
    }

    private var zoomableGrid: TimelineNavigation? {
        guard isPad, motion == nil, !KeyboardFocus.isEditingText else { return nil }
        return stack.last?.timelineNavigation
    }

    private func zoomGrid(by delta: Int) -> Bool {
        zoomableGrid?.zoom(by: delta) ?? false
    }

    /// ⌘+ (also ⌘= and the keypad's +) is -1, a bigger picture; ⌘− is +1 (for presses that
    /// reach the controller without going through the size actions).
    private static func zoomStep(for key: UIKey) -> Int? {
        let flags = key.modifierFlags
        guard flags.contains(.command), flags.intersection([.control, .alternate]).isEmpty else { return nil }
        switch key.keyCode {
        case .keyboardEqualSign, .keypadPlus: return -1
        case .keyboardHyphen, .keypadHyphen: return 1
        default: break
        }
        switch key.charactersIgnoringModifiers {
        case "+", "=": return -1
        case "-", "\u{2212}": return 1
        default: return nil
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

// MARK: Burst into the grid

extension RouteHostController {
    private func startBurst(_ transition: RouteMotion) {
        guard let id = transition.under.route.bookID else { return fallBackToFade(transition) }
        let state = model.bookState(for: id)
        // Lay the grid out now, so its landing cells are known in the first frame.
        transition.over.screen?.view.layoutIfNeeded()
        guard let snapshot = state.burstSnapshot() else { return fallBackToFade(transition) }
        let flight = BurstFlight(burst: snapshot, navigation: transition.over.timelineNavigation, space: view)
        transition.burst = flight
        flattenShell(transition)
        view.layer.insertSublayer(flight.container, below: reverseButton.view.layer)
        state.liftPhotos(days: flight.liftedDays)
        flight.advance(by: 0)
        model.sensory.sound.playPageLift(flight: 0.30, gain: 0.8)
        model.sensory.haptics.pageLand(strength: 0.5)
        apply(transition)
        driver.start()
    }

    private func startCollapse(_ transition: RouteMotion) {
        guard let id = transition.under.route.bookID, let book = model.books.first(where: { $0.id == id }) else {
            return fallBackToFade(transition)
        }
        let state = model.bookState(for: id)
        let navigation = transition.over.timelineNavigation
        navigation?.stopScrolling()
        if let top = navigation?.topMonth, let page = GridFocus(year: top.year, month: top.month).page(in: book),
           page != state.currentPage {
            state.snapTo(page)
        }
        transition.preparing = true
        flattenShell(transition)
        apply(transition)
        // The month in view is normally rasterized already (the book follows the scrolling);
        // otherwise give it a moment to draw its photos.
        flightFallback = Task { [weak self, weak transition] in
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(300)
            while !state.showsPhotos, clock.now < deadline {
                do { try await clock.sleep(for: .milliseconds(8)) } catch { return }
            }
            guard let self, let transition, self.motion === transition, !Task.isCancelled else { return }
            transition.preparing = false
            guard let snapshot = state.burstSnapshot() else { return self.fallBackToFade(transition) }
            let items = navigation?.visibleItems(in: self.view) ?? []
            let flight = BurstFlight(collapse: snapshot, items: items, navigation: navigation, space: self.view)
            guard !flight.proxies.isEmpty else {
                // The book's month is not on screen: nothing to fly back, so a plain fade.
                return self.fallBackToFade(transition)
            }
            transition.burst = flight
            self.view.layer.insertSublayer(flight.container, below: self.reverseButton.view.layer)
            state.liftPhotos(days: flight.liftedDays)
            self.model.sensory.sound.playPageLift(flight: 0.30, gain: 0.7)
            self.apply(transition)
            self.driver.start()
        }
    }

    /// The book is layered in 3D: faded as is, the pages stacked behind the open spread would
    /// show through it. Flattened, it fades as one picture.
    private func flattenShell(_ transition: RouteMotion) {
        guard let layer = transition.under.screen?.view.layer else { return }
        layer.rasterizationScale = view.traitCollection.displayScale
        layer.shouldRasterize = true
    }

    fileprivate func applyBurst(_ transition: RouteMotion) {
        let shell = transition.under.screen?.view.layer
        let grid = transition.over.surface.layer
        guard let burst = transition.burst else {
            // Collapse waiting for the book: the grid stays as it is.
            if transition.preparing {
                shell?.opacity = 0
                grid.opacity = 1
            }
            return
        }
        let t = burst.time
        let shellOpacity = burst.shellOpacity.value(at: t)
        shell?.opacity = Float(shellOpacity)
        let scale = burst.shellScaleTween.value(at: t)
        let dx = burst.spreadCenter.x - view.bounds.midX
        let dy = burst.spreadCenter.y - view.bounds.midY
        shell?.setAffineTransform(CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
            .translatedBy(x: -dx, y: -dy))
        // Never quite 0 while the copies fly: the grid is composited (and its thumbnails on the
        // GPU) from the first frame, not in the middle of the flight when it starts to show.
        grid.opacity = Float(max(burst.gridOpacity.value(at: t), transition.opening ? 0.004 : 0))
        if transition.opening { transition.over.timelineNavigation?.reveal(at: burst.revealTime) }
        burst.applyProxies()
        if transition.opening, !reverseButton.view.isHidden {
            // Stands in for the grid's collapse button, in its place, while the grid fades in.
            reverseButton.view.alpha = CGFloat(1 - shellOpacity)
            if let frame = transition.over.timelineNavigation?.collapseButtonFrame, let window = view.window {
                let target = view.convert(frame, from: window)
                reverseButton.view.center = CGPoint(x: target.midX, y: target.midY)
            }
        }
    }

    private func syncBook(_ id: String, year: Int, month: Int) {
        guard let book = model.books.first(where: { $0.id == id }),
              let page = GridFocus(year: year, month: month).page(in: book) else { return }
        let state = model.bookState(for: id)
        if state.currentPage != page { state.snapTo(page) }
    }

    fileprivate func logStats(burst: BurstFlight, transition: RouteMotion) {
        let s = stats
        let kind = transition.startedOpening ? (transition.opening ? "burst" : "burst-reversed") : "collapse"
        let slow = 1 / burstTimeScale
        Self.log.info("\(kind, privacy: .public) proxies=\(burst.proxies.count) overlap=\(burst.landingOverlap, format: .fixed(precision: 3)) [\(burst.landingOverlapDetail, privacy: .public)] frames=\(s.frames) dropped=\(s.dropped) expectedMs=\(s.expected * 1000, format: .fixed(precision: 2)) maxIntervalMs=\(s.maxInterval * 1000, format: .fixed(precision: 2)) maxCallbackMs=\(s.maxCallback * 1000, format: .fixed(precision: 2)) seconds=\(burst.time, format: .fixed(precision: 3)) slow=\(slow, format: .fixed(precision: 1))")
    }

    // MARK: Debug demo (`-screen burst -burstdemo full|slow|interrupt|zoom|zoomslow|zoomsteps|zoomburst [-burstslow 4]`)

    private func runBurstDemo(_ scenario: String) async {
        let slow = max(model.options.double("burstslow") ?? 1, 1)
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        let speed = 2.6 * view.bounds.height
        await wait(model.options.double("burstwait") ?? 1.6)
        switch scenario {
        case "slow":
            debugExpand()
            await wait(0.42 * slow + 1.4)
            requestBackForDebug()
            await wait(0.42 * slow + 1.2)
            debugExpand()
            await wait(0.18 * slow)
            requestBackForDebug()
            await wait(0.5 * slow + 1.0)
        case "interrupt":
            debugExpand()
            await wait(0.18 * slow)
            requestBackForDebug()
            await wait(0.42 * slow + 1.0)
        case "zoom":
            // Burst, pinch to the smallest cells, open up to the biggest, back to the default,
            // fold into the book.
            debugExpand()
            await wait(1.6)
            let steps: [(GridZoomLevel, Double)] = [(.l5, 0.55), (.l0, 0.9), (.standard, 0.6)]
            for (level, duration) in steps {
                stack.last?.timelineNavigation?.debugPinch(to: level, duration: duration)
                await wait(duration + 1.4)
            }
            requestBackForDebug()
            await wait(1.6)
        case "zoomslow":
            // One pinch across two levels (default to the smallest), `-zoomslow` (4) times slower.
            let zoomSlow = max(model.options.double("zoomslow") ?? 4, 1)
            debugExpand()
            await wait(1.6)
            stack.last?.timelineNavigation?.debugPinch(to: .l5, duration: 0.5, slow: zoomSlow)
            await wait(0.8 * zoomSlow + 1.5)
        case "zoomsteps":
            // Each level in turn, held still (stills of every level).
            debugExpand()
            await wait(1.6)
            let hold = model.options.double("zoomhold") ?? 1.2
            for level in [GridZoomLevel.l0, .l1, .l2, .l3, .l4, .l5] {
                stack.last?.timelineNavigation?.debugPinch(to: level, overshoot: 1, duration: 0.3)
                await wait(0.6 + hold)
            }
            stack.last?.timelineNavigation?.debugPinch(to: .standard, overshoot: 1, duration: 0.3)
            await wait(1.0)
        case "zoomburst":
            // Burst and collapse from the smallest level.
            debugExpand()
            await wait(1.6)
            stack.last?.timelineNavigation?.debugPinch(to: .l5, duration: 0.5)
            await wait(1.6)
            requestBackForDebug()
            await wait(1.6)
            debugExpand()
            await wait(1.6)
            requestBackForDebug()
            await wait(1.4)
        default:
            debugExpand()
            await wait(1.4)
            for velocity in [speed, speed, -0.55 * speed] {
                stack.last?.timelineNavigation?.debugFling(velocity: velocity)
                await wait(1.3)
            }
            await wait(1.0)
            requestBackForDebug()
            await wait(1.6)
            debugExpand()
            await wait(0.18 * slow)
            requestBackForDebug()
            await wait(1.4)
        }
    }

    private func debugExpand() {
        guard motion == nil, let top = stack.last, case .book(let id) = top.route,
              let book = model.books.first(where: { $0.id == id }) else { return }
        push(.bookGrid(id, focus: GridFocus.of(book, page: model.bookState(for: id).currentPage)), from: top, position: nil)
    }

    /// The same path as the collapse button, Escape and the edge swipe.
    private func requestBackForDebug() {
        _ = accessibilityPerformEscape()
    }
}

/// Display-link pacing during a transition: frames whose target time slipped past the next
/// vsync are counted as dropped.
struct MotionStats {
    private(set) var frames = 0
    private(set) var dropped = 0
    private(set) var expected = 0.0
    private(set) var maxInterval = 0.0
    private(set) var maxCallback = 0.0
    private var lastTarget: Double?

    mutating func record(_ frame: DisplayFrame, callback: Double) {
        let duration = frame.targetTimestamp - frame.timestamp
        if duration > 0 { expected = duration }
        if let lastTarget, duration > 0 {
            let interval = frame.targetTimestamp - lastTarget
            maxInterval = max(maxInterval, interval)
            if interval > duration * 1.5 { dropped += max(1, Int((interval / duration).rounded()) - 1) }
        }
        lastTarget = frame.targetTimestamp
        frames += 1
        maxCallback = max(maxCallback, callback)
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
