#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPSensory
import FPStage
import os
import UIKit

@MainActor
final class BookEngineView: UIView, BookEngine {
    struct Callbacks {
        var openDay: (MonthSpread, Int, CGRect) -> Void
        var placed: (CGRect) -> Void
        var interacted: () -> Void
        var settled: (Int) -> Void
        var playing: (Bool) -> Void
    }

    struct Configuration: Equatable {
        let content: BookContent
        let layout: BookLayout
        let orientation: StageOrientation
        let displayScale: CGFloat
        let textScale: CGFloat
        let reduced: Bool
        let locale: Locale
        let today: DateComponents
        let title: String
        let frames: Bool
    }

    enum TouchDisposition { case waiting, dragging, rejected }

    private struct Touch {
        let screen: CGPoint
        let pose: BookPose
        let point: CGPoint
        let tapAllowed: Bool
        var leaf: Int?
        var side: Int?
        var started = false
        var anchorX = 0.0
        var anchorValue = 0.0
        var radius = 0.0
    }

    private let state: BookState
    private let sensory: Sensory
    let thumbnails: ThumbnailLoader
    let cache: SpreadCache
    private let renderer = BookRenderer()
    private let flightLayer = CALayer()
    private let title = UILabel()
    private var config: Configuration?
    private var callbacks: Callbacks?
    private var turn = BookTurn(count: 1, page: 0)
    private var rotation = SpringValue(0, spring: .rotation)
    private var time = 0.0
    private var rotationFadeStart: Double?
    private var rotationFadeFrom = 0.0
    private var fadeFrom: Int?
    private var fadeStart = 0.0
    private var settledPage: Int
    private var heading = 1
    private var touch: Touch?
    private var autoplay: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var pendingTarget: Int?
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var reportTask: Task<Void, Never>?
    private var restTask: Task<Void, Never>?
    private var shadowTask: Task<Void, Never>?
    private var lastPlacement: CGRect?
    private var frameCount = 0
    private var frameMax = 0.0
    private var callbackMax = 0.0
    private var lastFrameTime: Double?
    private var maxAirborne = 0
    private var published = false
    private var announcePage = false
    private var visiblePages: Set<Int> = []
    private var scrollDrag = ScrollDrag(axis: .horizontal)
    private var scrollDragging = false
    private var wheelStepper = ScrollStepper()
    private var lastWheelTranslation = CGPoint.zero
    private static let log = Logger(subsystem: "app.fliphoto", category: "book")

    private lazy var driver = DisplayLinkDriver { [weak self] frame in self?.step(frame) ?? false }

    init(state: BookState, thumbnails: ThumbnailLoader, sensory: Sensory) {
        self.state = state
        self.sensory = sensory
        self.thumbnails = thumbnails
        self.cache = SpreadCache(thumbnails: thumbnails)
        settledPage = state.currentPage
        super.init(frame: .zero)

        flightLayer.anchorPoint = .zero
        flightLayer.addSublayer(renderer.root)
        layer.addSublayer(flightLayer)
        title.textColor = Stage.paper.ink.uiColor
        title.textAlignment = .center
        title.lineBreakMode = .byTruncatingTail
        title.isAccessibilityElement = false
        title.isUserInteractionEnabled = false
        addSubview(title)
        addGestureRecognizer(BookGesture(book: self))
        // Trackpad and mouse wheel (iPad): scroll events never reach the touch-driven BookGesture.
        addGestureRecognizer(UIPanGestureRecognizer.scrollOnly(.continuous, target: self, action: #selector(scrolled(_:))))
        addGestureRecognizer(UIPanGestureRecognizer.scrollOnly(.discrete, target: self, action: #selector(wheeled(_:))))

        cache.canUpload = { [weak self] in
            guard let self else { return false }
            return self.touch == nil && !self.driver.isRunning && !self.turn.isBusy
        }
        cache.onInstall = { [weak self] page, spread in
            guard let self else { return }
            self.renderer.install(spread, page: page)
            #if DEBUG
            if let spread {
                let leftBlank = Self.isUniformBitmap(spread.left)
                let rightBlank = Self.isUniformBitmap(spread.right)
                Self.log.info("spread install page=\(page) left=\(spread.left.width)x\(spread.left.height) right=\(spread.right.width)x\(spread.right.height) blank=\(leftBlank && rightBlank)")
            }
            #endif
            if spread != nil, page == self.turn.page, !self.turn.isBusy, self.window != nil {
                self.refreshAccessibility()
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(_ next: Configuration, callbacks: Callbacks) {
        self.callbacks = callbacks
        let previous = config
        guard previous != next else {
            if window != nil { state.engine = self }
            return
        }
        guard next.layout.geometry.unit > 0 else { return }
        config = next
        let newAngle = next.orientation.contentRotation
        state.engine = self
        if previous?.layout != next.layout, touch != nil { endTouch(velocity: .zero, cancelled: true) }

        if previous?.content.book.id != next.content.book.id
            || previous?.content.book.months.map(\.monthKey) != next.content.book.months.map(\.monthKey) {
            let previousMonth = previous?.content.month(at: turn.page)?.monthKey
            let updatedPage = previousMonth.flatMap { key in next.content.book.months.firstIndex { $0.monthKey == key } }
                .map { $0 + 1 }
            stopWork()
            turn = BookTurn(count: next.content.book.months.count + 1, page: updatedPage ?? state.currentPage)
            settledPage = turn.page
            published = false
        }

        if previous == nil || window == nil {
            rotation.snap(to: newAngle)
        } else if newAngle != rotation.target || previous?.reduced != next.reduced {
            if touch != nil { endTouch(velocity: .zero, cancelled: true) }
            if next.reduced {
                rotationFadeFrom = displayedAngle
                rotationFadeStart = rotationFadeFrom == newAngle ? nil : time
                rotation.snap(to: newAngle)
            } else {
                rotation.snap(to: displayedAngle)
                rotationFadeStart = nil
                rotation.retarget(to: newAngle, at: time)
            }
        }

        let g = next.layout.geometry
        let inputChanged = previous?.content != next.content || previous?.layout.geometry.unit != g.unit
            || previous?.displayScale != next.displayScale || previous?.textScale != next.textScale
            || previous?.locale != next.locale || previous?.today != next.today
            || previous?.layout.landscapeScale != next.layout.landscapeScale
        if inputChanged {
            renderer.configure(g, cover: Stage.spine(next.content.config.spineColor),
                               board: Stage.spineDeep(next.content.config.spineColor))
            let maxScale = UIDevice.current.userInterfaceIdiom == .phone && !next.layout.stage.isLandscapeWindow
                ? next.layout.landscapeScale : 1
            let raster = SpreadRaster(grid: CalendarGrid(geometry: g), scale: next.displayScale * maxScale,
                                      textScale: next.textScale, monthNames: (1...12).map { CalendarText.monthName($0) },
                                      indexMonthNames: (1...12).map(CalendarText.shortMonthName),
                                      weekdays: CalendarText.weekdayNamesMondayFirst, today: next.today)
            cache.configure(content: next.content, raster: raster)
            scheduleShadow(unit: g.unit)
        }
        configureTitle(next)
        updateWindow()
        render()
        scheduleReport()
        startFrames()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            detach()
        } else {
            if state.engine == nil, let config, config.layout.geometry.unit > 0 {
                turn.snap(to: state.currentPage)
                settledPage = turn.page
                state.engine = self
            }
            scheduleReport()
            updateWindow()
            render()
            startFrames()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scheduleReport()
    }

    func detach() {
        stopWork()
        cache.reset()
        reportTask?.cancel()
        reportTask = nil
        shadowTask?.cancel()
        shadowTask = nil
        lastPlacement = nil
        if state.engine === self {
            state.engine = nil
            state.isFlipping = false
        }
        published = false
    }

    func prepareForNavigation() {
        stopWork()
        if let config { rotation.snap(to: config.orientation.contentRotation) }
        rotationFadeStart = nil
        synchronizedPage()
        render()
        scheduleRest()
    }

    func playClosingSound() { sensory.sound.playBookClose() }

    func playOpeningSoundIfOnMonth() {
        if turn.page > 0 { sensory.sound.playBookOpen() }
    }

    func presentFlight(transform: CGAffineTransform, offset: CGVector) {
        let center = renderer.root.position
        flightLayer.position = CGPoint(x: center.x + offset.dx, y: center.y + offset.dy)
        flightLayer.bounds.origin = center
        flightLayer.setAffineTransform(transform)
    }

    func flip(to page: Int) async {
        guard !Task.isCancelled else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                request(page)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.waiters.removeValue(forKey: id)?.resume() }
        }
    }

    func snap(to page: Int) {
        stopWork()
        turn.snap(to: page)
        synchronizedPage()
        updateWindow()
        render()
        finishRest()
    }

    func toggleAutoplay() {
        guard turn.lastPage > 0 else { return }
        if autoplay != nil {
            stopAutoplay()
        } else {
            callbacks?.playing(true)
            autoplay = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(2200))
                    while !Task.isCancelled {
                        let clock = ContinuousClock()
                        let deadline = clock.now + .milliseconds(2200)
                        guard await self?.playNext() == true else { break }
                        try await clock.sleep(until: deadline)
                    }
                } catch { return }
                self?.stopAutoplay()
            }
        }
    }

    func stopAutoplay() {
        guard let autoplay else { return }
        autoplay.cancel()
        self.autoplay = nil
        callbacks?.playing(false)
    }

    private func playNext() async -> Bool {
        guard turn.lastPage > 0 else { return false }
        await flip(to: turn.page < turn.lastPage ? turn.page + 1 : 0)
        return !Task.isCancelled
    }

    private func request(_ proposed: Int) {
        let page = min(max(proposed, 0), turn.lastPage)
        if page == pendingTarget { return }
        if page == turn.page, preparation == nil {
            if !turn.isBusy { finishRest() }
            return
        }
        preparation?.cancel()
        preparation = nil
        pendingTarget = nil
        if touch != nil { endTouch(velocity: .zero, cancelled: true) }
        if abs(page - turn.page) > 1, !turn.isBusy, window != nil {
            pendingTarget = page
            updateWindow()
            let prepare = [turn.page + (page > turn.page ? 1 : -1), page]
            preparation = Task { [weak self] in
                let clock = ContinuousClock()
                let deadline = clock.now + .milliseconds(450)
                while !Task.isCancelled, clock.now < deadline {
                    if self?.rasterReady(prepare) != false { break }
                    do { try await clock.sleep(for: .milliseconds(16)) } catch { return }
                }
                guard let self, !Task.isCancelled else { return }
                self.pendingTarget = nil
                self.preparation = nil
                self.startTurn(to: page)
            }
        } else {
            startTurn(to: page)
        }
    }

    private func rasterReady(_ pages: [Int]) -> Bool { pages.allSatisfy { cache.ready($0) } }

    private func startTurn(to page: Int) {
        let before = turn.page
        turn.turn(to: page)
        didCommit(from: before)
    }

    private func didCommit(from old: Int) {
        if old != turn.page {
            heading = turn.page > old ? 1 : -1
            if config?.reduced == true {
                fadeFrom = old
                fadeStart = time
            }
        }
        synchronizedPage()
        updateWindow()
        render()
        startFrames()
    }

    private func synchronizedPage() {
        if state.currentPage != turn.page { state.currentPage = turn.page }
        if state.isFlipping != turn.isTurning { state.isFlipping = turn.isTurning }
    }

    private func stopWork() {
        clearLift()
        driver.stop()
        stopAutoplay()
        preparation?.cancel()
        preparation = nil
        pendingTarget = nil
        restTask?.cancel()
        restTask = nil
        touch = nil
        fadeFrom = nil
        announcePage = false
        turn.snap(to: turn.page)
        resumeWaiters()
    }

    private func resumeWaiters() {
        for waiter in waiters.values { waiter.resume() }
        waiters.removeAll()
    }

    private func startFrames() {
        if turn.needsFrames || !rotation.isSettled(at: time) || rotationFadeStart != nil || fadeFrom != nil {
            if window != nil { driver.start() }
        } else {
            scheduleRest()
        }
    }

    private var displayedAngle: Double {
        if let start = rotationFadeStart, time - start < Motion.transitionMin / 2 { return rotationFadeFrom }
        return rotation.value(at: time)
    }

    private func step(_ frame: DisplayFrame) -> Bool {
        let diagnostics = config?.frames == true
        let start = diagnostics ? CACurrentMediaTime() : 0
        time += frame.delta
        let rotationWasMoving = !rotation.isSettled(at: time - frame.delta) || rotationFadeStart != nil
        turn.step(frame.delta, closeLead: SoundEngine.bookCloseLead) { play($0) }
        if fadeFrom != nil, time - fadeStart >= BookMotion.programmaticSingle { fadeFrom = nil }
        if let start = rotationFadeStart, time - start >= Motion.transitionMin { rotationFadeStart = nil }
        render()
        let rotating = !rotation.isSettled(at: time) || rotationFadeStart != nil
        if rotationWasMoving, !rotating { scheduleReport() }
        let active = turn.needsFrames || rotating || fadeFrom != nil
        if diagnostics {
            if let lastFrameTime { frameMax = max(frameMax, frame.targetTimestamp - lastFrameTime) }
            lastFrameTime = frame.targetTimestamp
            frameCount += 1
            callbackMax = max(callbackMax, CACurrentMediaTime() - start)
            let count = turn.activeRange?.reduce(0) {
                $0 + ((0 < turn.positions[$1] && turn.positions[$1] < 1) ? 1 : 0)
            } ?? 0
            maxAirborne = max(count, maxAirborne)
        }
        if !active, touch == nil { scheduleRest() }
        return active
    }

    private func play(_ event: BookTurn.Event) {
        switch event {
        case let .lift(leaf, side, duration, riffle):
            if leaf == 0, side == 1 { sensory.sound.playBookOpen() }
            if leaf != 0 { sensory.sound.playPageLift(flight: duration, gain: riffle ? 0.55 : 1) }
            if config?.frames == true {
                Self.log.info("lift leaf=\(leaf) side=\(side) seconds=\(duration) riffle=\(riffle)")
            }
        case .coverClosing:
            sensory.sound.playBookClose()
            if config?.frames == true { Self.log.info("bookClose") }
        case let .land(strength, closedCover):
            if !closedCover { sensory.sound.playPageLand(strength: strength) }
            sensory.haptics.pageLand(strength: strength)
            if config?.frames == true { Self.log.info("land strength=\(strength) closedCover=\(closedCover)") }
        }
    }

    private func render() {
        guard let config, config.layout.geometry.unit > 0 else { return }
        let pose = config.layout.pose(angle: displayedAngle)
        let fade = min((time - fadeStart) / BookMotion.programmaticSingle, 1)
        let orientationOpacity = rotationFadeStart.map { min(abs(2 * (time - $0) / Motion.transitionMin - 1), 1) } ?? 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.root.opacity = Float(orientationOpacity)
        renderer.render(turn, pose: pose, reduced: config.reduced, fadeFrom: fadeFrom, fadeProgress: fade)
        title.layer.opacity = Float(orientationOpacity)
        title.layer.position = config.layout.titleCenter(at: pose)
        title.layer.setAffineTransform(CGAffineTransform(rotationAngle: pose.angle))
        CATransaction.commit()
    }

    private func configureTitle(_ config: Configuration) {
        let g = config.layout.geometry
        title.text = config.title
        title.font = StageType.uiFont(StageType.title(size: g.unit * 0.056 * config.textScale))
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.65
        title.bounds = CGRect(x: 0, y: 0, width: min(g.unit * 0.88, config.layout.stage.safeRect.width),
                              height: max(g.unit * 0.095, title.font.lineHeight))
        accessibilityLabel = config.title
    }

    private func scheduleShadow(unit: Double) {
        shadowTask?.cancel()
        shadowTask = Task { [weak self] in
            let job = Task.detached(priority: .utility) {
                StageShadow.image(size: CGSize(width: unit * 0.68, height: unit * 0.56),
                                  cornerRadius: unit * 0.06, blur: unit * 0.055)
            }
            let image = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { self?.renderer.installShadow(image) }
        }
    }

    private func scheduleReport() {
        guard reportTask == nil, window != nil else { return }
        reportTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.reportTask = nil
            guard let config = self.config, let window = self.window, config.layout.geometry.unit > 0,
                  self.bounds.width > 0, self.bounds.height > 0 else { return }
            if !self.published {
                self.published = true
                self.state.engine = self
                if self.state.pageCount != self.turn.lastPage + 1 { self.state.pageCount = self.turn.lastPage + 1 }
                self.synchronizedPage()
                self.callbacks?.settled(self.settledPage)
                self.refreshAccessibility()
            } else if self.state.pageCount != self.turn.lastPage + 1 {
                self.state.pageCount = self.turn.lastPage + 1
                self.synchronizedPage()
                self.callbacks?.settled(self.settledPage)
            }
            let rotating = !self.rotation.isSettled(at: self.time) || self.rotationFadeStart != nil
            if self.lastPlacement != nil, rotating { return }
            let rect = self.convert(config.layout.pose(angle: config.orientation.contentRotation).restingBounds, to: window)
            if self.lastPlacement != rect {
                self.lastPlacement = rect
                self.callbacks?.placed(rect)
                self.refreshAccessibility()
            }
        }
    }

    private func scheduleRest() {
        guard restTask == nil else { return }
        restTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.restTask = nil
            if !self.turn.isBusy, self.touch == nil { self.finishRest() }
        }
    }

    private func finishRest() {
        synchronizedPage()
        if settledPage != turn.page {
            settledPage = turn.page
            callbacks?.settled(settledPage)
        }
        if preparation == nil { resumeWaiters() }
        updateWindow()
        cache.flush()
        refreshAccessibility()
        if announcePage {
            UIAccessibility.post(notification: .pageScrolled, argument: accessibilityPageStatus)
            announcePage = false
        }
        if frameCount > 0 {
            Self.log.info("motion frames=\(self.frameCount) maxIntervalMs=\(self.frameMax * 1000) maxCallbackMs=\(self.callbackMax * 1000) maxAirborne=\(self.maxAirborne) rasterBytes=\(self.cache.bytes)")
            frameCount = 0
            frameMax = 0
            callbackMax = 0
            maxAirborne = 0
            lastFrameTime = nil
        }
    }

    private func updateWindow() {
        guard config != nil else { return }
        let page = turn.page
        var priorities = [page]
        if let pendingTarget {
            priorities += [page + (pendingTarget > page ? 1 : -1), pendingTarget, pendingTarget - 1, pendingTarget + 1]
        }
        if let fadeFrom { priorities.append(fadeFrom) }
        if let range = turn.activeRange {
            priorities += [range.lowerBound, range.lowerBound + 1, range.upperBound, range.upperBound + 1]
        }
        priorities += [page + heading, page - heading]
        priorities += (2...6).map { page + $0 * heading }
        priorities += (2...4).map { page - $0 * heading }

        var needed = Set(priorities.filter { (0...turn.lastPage).contains($0) })
        if let range = turn.activeRange { needed.formUnion(range.lowerBound...(range.upperBound + 1)) }
        if turn.isBusy || touch != nil || pendingTarget != nil { needed.formUnion(visiblePages) }
        if needed != visiblePages {
            let created = renderer.retainPages(needed)
            visiblePages = needed
            if !created.isEmpty { cache.reinstall(pages: created) }
        }
        cache.prioritize(priorities)
    }

    #if DEBUG
    private static func isUniformBitmap(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0,
              let data = image.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return true }
        let length = CFDataGetLength(data)
        let bpp = max(1, image.bitsPerPixel / 8)
        guard length >= bpp else { return true }
        let bpr = image.bytesPerRow
        let r0 = ptr[0], g0 = bpp > 1 ? ptr[1] : 0, b0 = bpp > 2 ? ptr[2] : 0
        let stepX = max(1, image.width / 16)
        let stepY = max(1, image.height / 16)
        var y = 0
        while y < image.height {
            var x = 0
            while x < image.width {
                let offset = y * bpr + x * bpp
                if offset + 2 < length {
                    if ptr[offset] != r0 || ptr[offset + 1] != g0 || ptr[offset + 2] != b0 {
                        return false
                    }
                }
                x += stepX
            }
            y += stepY
        }
        return true
    }
    #endif
}

extension BookEngineView {
    func beginTouch(at point: CGPoint, fromScroll: Bool = false) {
        if !fromScroll, scrollDrag.isActive {
            // A finger takes the book from the trackpad.
            scrollDrag.abandon()
            endTouch(velocity: .zero, cancelled: true)
        }
        guard let config, config.layout.geometry.unit > 0 else { return }
        callbacks?.interacted()
        let playing = autoplay != nil
        let moving = turn.isBusy || preparation != nil
        stopAutoplay()
        preparation?.cancel()
        preparation = nil
        pendingTarget = nil
        resumeWaiters()
        let pose = config.layout.pose(angle: displayedAngle)
        let bookPoint = pose.toBook(point)
        var gesture = Touch(screen: point, pose: pose, point: bookPoint, tapAllowed: !moving && !playing)
        if !config.reduced, let leaf = movingLeaf(at: bookPoint, pose: pose) {
            turn.grab(leaf)
            gesture.leaf = leaf
        } else if let boundary = turn.boundary, boundary.releaseTime != nil, !config.reduced {
            turn.grabBoundary(boundary.side)
            gesture.side = boundary.side
        }
        touch = gesture
        sensory.haptics.prepare()
        synchronizedPage()
        render()
    }

    func moveTouch(to point: CGPoint) -> TouchDisposition {
        guard var gesture = touch else { return .rejected }
        let pose = gesture.pose
        let g = pose.geometry
        let bookPoint = pose.toBook(point)
        let dx = bookPoint.x - gesture.point.x
        let dy = bookPoint.y - gesture.point.y
        let slop = min(10, g.unit * 0.025) / pose.scale

        if !gesture.started {
            // The hosting route can claim the leading hardware edge for back navigation.
            let fromEdge = window.map { convert(gesture.screen, to: $0).x < 16 } ?? false
            let screenDx = point.x - gesture.screen.x
            let screenDy = point.y - gesture.screen.y
            if fromEdge, screenDx > 10, screenDx > abs(screenDy) { return .rejected }
            if abs(dy) > slop * 1.5, abs(dy) > abs(dx) { return .rejected }
            guard abs(dx) > slop, abs(dx) > abs(dy) else { return .waiting }
            let side = dx < 0 ? 1 : 0
            if let leaf = gesture.leaf, turn.caughtFlying(leaf, toward: side) {
                let next = side == 1 ? turn.page : turn.page - 1
                if turn.leaves.indices.contains(next), next != leaf {
                    turn.resume(leaf)
                    gesture.leaf = nil
                }
            }
            if gesture.leaf == nil, gesture.side == nil {
                let index = side == 1 ? turn.page : turn.page - 1
                if turn.leaves.indices.contains(index) {
                    turn.grab(index)
                    gesture.leaf = index
                } else {
                    let sideOfBook = side == 1 ? 0 : 1
                    turn.grabBoundary(sideOfBook)
                    gesture.side = sideOfBook
                }
            }
            gesture.anchorX = gesture.point.x + (dx < 0 ? -slop : slop)
            if let leaf = gesture.leaf {
                let angle = g.angle(ofPosition: turn.positions[leaf])
                let alpha = angle < .pi / 2 ? angle : angle - .pi
                let u = abs(g.unprojU(x: gesture.point.x, alpha: alpha))
                gesture.radius = u.isFinite ? min(max(u, 0.55 * g.h), g.h) : 0.8 * g.h
                if !turn.leaves[leaf].wasFlying { gesture.radius = g.h }
                gesture.anchorValue = BookTurn.dragAnchor(g, radius: gesture.radius, position: turn.positions[leaf])
            } else {
                gesture.anchorValue = g.liftDistance(forAngle: turn.boundary?.angle ?? 0)
            }
            gesture.started = true
            synchronizedPage()
            updateWindow()
            startFrames()
        }

        let distance = bookPoint.x - gesture.anchorX
        if let leaf = gesture.leaf {
            turn.drag(leaf, to: BookTurn.dragPosition(g, anchor: gesture.anchorValue, radius: gesture.radius, distance: distance))
        } else if let side = gesture.side {
            turn.dragBoundary(to: g.liftAngle(forDistance: gesture.anchorValue + (side == 1 ? distance : -distance)))
        }
        touch = gesture
        render()
        return .dragging
    }

    func endTouch(velocity: CGPoint, cancelled: Bool) {
        guard let gesture = touch else { return }
        touch = nil
        if let leaf = gesture.leaf {
            let before = turn.page
            if (!gesture.started || cancelled), turn.leaves[leaf].wasFlying {
                turn.resume(leaf)
            } else {
                let pose = gesture.pose
                let g = pose.geometry
                let along: Double = Double(velocity.x) * cos(pose.angle) + Double(velocity.y) * sin(pose.angle)
                let vx: Double = along / pose.scale
                let slope: Double = g.leafXSlope(u: gesture.radius, angle: g.angle(ofPosition: turn.positions[leaf]))
                let vp: Double = abs(slope) > 0.001 ? vx / slope / g.sweep : 0
                let fling: Double = 0.30 * g.unit
                let side: Int?
                if cancelled {
                    side = turn.leaves[leaf].origin
                } else if vx < -fling {
                    side = 1
                } else if vx > fling {
                    side = 0
                } else {
                    side = nil
                }
                turn.release(leaf, velocity: cancelled ? 0 : vp, forcedSide: side)
            }
            didCommit(from: before)
        } else if gesture.side != nil {
            turn.releaseBoundary()
            startFrames()
        } else if gesture.tapAllowed, !cancelled, !gesture.started, !turn.isBusy {
            tap(at: gesture.point, pose: gesture.pose)
        }
        startFrames()
    }

    private func movingLeaf(at point: CGPoint, pose: BookPose) -> Int? {
        guard let range = turn.activeRange else { return nil }
        var best: Int?
        var closest = Double.infinity
        for index in range where turn.leaves[index].mode == .flying {
            let angle = pose.geometry.angle(ofPosition: turn.positions[index])
            let front = angle < .pi / 2
            let alpha = front ? angle : angle - .pi
            let distance = abs(angle - .pi / 2)
            if distance < closest, pose.flatPoint(at: point, alpha: alpha, right: front) != nil {
                closest = distance
                best = index
            }
        }
        return best
    }

    private func tap(at point: CGPoint, pose: BookPose) {
        guard let config else { return }
        let g = pose.geometry
        if let flat = pose.flatPoint(at: point) {
            if turn.page == 0, turn.lastPage > 0 {
                request(1)
            } else if let month = config.content.month(at: turn.page) {
                if let index = cache.index(for: turn.page)?.month(at: flat) {
                    if let target = page(for: index, year: month.year) { request(target) }
                } else if let day = CalendarGrid(geometry: g).day(at: flat, in: month) {
                    _ = open(day: day)
                }
            }
            return
        }
        let right = point.x > 0
        let direction = right ? 1 : -1
        let alpha = right ? g.fold : -g.fold
        for offset in 1...(pose.fraction > 0.01 ? 4 : 1) {
            let page = turn.page + direction * offset
            guard (0...turn.lastPage).contains(page) else { break }
            let slot = Double(direction * offset)
            let scale = g.slotScale(slot, deep: pose.fraction)
            let shifted = CGPoint(x: (point.x - g.slotDx(slot, deep: pose.fraction)) / scale, y: point.y / scale)
            if pose.flatPoint(at: shifted, alpha: alpha, right: right) != nil {
                request(page)
                break
            }
        }
    }

    private func page(for month: Int, year: Int) -> Int? {
        config?.content.book.months.firstIndex { $0.month == month && $0.year == year }.map { $0 + 1 }
    }

    @discardableResult
    private func open(day: Int) -> Bool {
        guard !turn.isBusy, let config, let window, let month = config.content.month(at: turn.page),
              !month.photos(on: day).isEmpty else { return false }
        stopAutoplay()
        let flat = CalendarGrid(geometry: config.layout.geometry).cell(day: day, in: month)
        let local = config.layout.pose(angle: displayedAngle).flatBounds(flat)
        callbacks?.openDay(month, day, convert(local, to: window))
        return true
    }
}

// MARK: Trackpad, mouse wheel and keyboard

extension BookEngineView {
    /// Two-finger trackpad swipe: replayed as a finger, so the leaf follows and the release obeys
    /// the same fling, landing and spring-back rules. Momentum sequences are ignored.
    @objc fileprivate func scrolled(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: self).stageVector
        let time = CACurrentMediaTime()
        let events: [ScrollDrag.Event]
        switch pan.state {
        case .began:
            let fingerDown = touch != nil
            events = scrollDrag.began(location: pan.location(in: self), translation: translation, time: time)
            if fingerDown {
                // A finger already holds the book; the trackpad waits for the next sequence.
                scrollDrag.abandon()
                return
            }
        case .changed:
            events = scrollDrag.changed(translation: translation)
        case .ended:
            events = scrollDrag.ended(translation: translation, velocity: pan.velocity(in: self).stageVector, time: time)
        case .cancelled, .failed:
            events = scrollDrag.cancelled(translation: translation, time: time)
        default:
            return
        }
        for event in events { replay(event) }
    }

    private func replay(_ event: ScrollDrag.Event) {
        switch event {
        case let .begin(point):
            scrollDragging = false
            beginTouch(at: point, fromScroll: true)
            if touch == nil { scrollDrag.abandon() }
        case let .move(point):
            guard touch != nil else {
                scrollDrag.abandon()
                return
            }
            switch moveTouch(to: point) {
            case .waiting: break
            case .dragging: scrollDragging = true
            case .rejected:
                endTouch(velocity: .zero, cancelled: true)
                scrollDrag.abandon()
            }
        case let .end(velocity, cancelled):
            guard touch != nil else { return }
            // A sequence that never became a page drag is not a tap.
            let released = scrollDragging && !cancelled
            endTouch(velocity: released ? CGPoint(x: velocity.dx, y: velocity.dy) : .zero, cancelled: !released)
            scrollDragging = false
        }
    }

    /// Mouse wheel: one notch turns one page (either axis; down / right is forward).
    @objc fileprivate func wheeled(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began, .changed:
            let translation = pan.translation(in: self)
            let delta = CGVector(dx: translation.x - lastWheelTranslation.x, dy: translation.y - lastWheelTranslation.y)
            lastWheelTranslation = translation
            let step = wheelStepper.step(delta: ScrollStepper.dominant(delta), at: CACurrentMediaTime())
            if step != 0 { self.step(by: step) }
        default:
            lastWheelTranslation = .zero
        }
    }

    /// One real page turn from the committed page; repeated steps riffle like quick flicks.
    func step(by delta: Int) {
        guard touch == nil, delta != 0, let config, config.layout.geometry.unit > 0, window != nil else { return }
        let offset: Int = delta > 0 ? 1 : -1
        let target: Int = turn.page + offset
        guard (0...turn.lastPage).contains(target) else { return }
        callbacks?.interacted()
        stopAutoplay()
        request(target)
    }

    /// Opens the cover (like tapping it). Month spreads have no single selected item.
    func activate() -> Bool {
        guard touch == nil, turn.page == 0, turn.lastPage > 0, !turn.isBusy else { return false }
        step(by: 1)
        return true
    }
}

extension BookEngineView {
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .left, .next: accessibleTurn(to: turn.page + 1)
        case .right, .previous: accessibleTurn(to: turn.page - 1)
        default: false
        }
    }

    private func accessibleTurn(to page: Int) -> Bool {
        guard !turn.isBusy, page != turn.page, (0...turn.lastPage).contains(page) else { return false }
        callbacks?.interacted()
        stopAutoplay()
        announcePage = true
        request(page)
        return true
    }

    private var accessibilityPageStatus: String {
        String(localized: "第 \(turn.page + 1) 页，共 \(turn.lastPage + 1) 页", bundle: .module)
    }

    private func refreshAccessibility() {
        guard let config, window != nil else { return }
        let page = turn.page
        let pose = config.layout.pose(angle: displayedAngle)
        let grid = CalendarGrid(geometry: config.layout.geometry)
        let month = config.content.month(at: page)
        let header: BookAccessibilityElement
        var elements: [BookAccessibilityElement] = []
        if let month {
            let heading = "\(month.title) \(month.year)"
            let rect = CGRect(x: grid.left, y: 0, width: grid.right - grid.left, height: grid.chipTop)
            header = element(heading, rect: pose.flatBounds(rect), traits: .header)
            header.accessibilityValue = String(format: "%d/%04d-%02d", page, month.year, month.month)
            if let index = cache.index(for: page) {
                for (monthIndex, rect) in index.labels.enumerated() {
                    let number = monthIndex + 1
                    if let target = self.page(for: number, year: month.year), target != page {
                        let name = CalendarText.monthName(number)
                        let label = String(localized: "翻到\(name)", bundle: .module)
                        let indexElement = element(label, rect: pose.flatBounds(rect), traits: .button) { [weak self] in
                            self?.accessibleTurn(to: target) ?? false
                        }
                        indexElement.accessibilityIdentifier = "book.month.\(number)"
                        elements.append(indexElement)
                    }
                }
            }
            for day in 1...max(1, month.daysInMonth) where day <= month.daysInMonth {
                let date = CalendarText.monthDay(month: month.month, day: day)
                let count = month.photos(on: day).count
                let label = switch count {
                case 0: date
                case 1: String(localized: "\(date)，1 张照片", bundle: .module)
                default: String(localized: "\(date)，\(count) 张照片", bundle: .module)
                }
                let today = config.today.year == month.year && config.today.month == month.month && config.today.day == day
                let cell = pose.flatBounds(grid.cell(day: day, in: month))
                let action: (() -> Bool)? = count > 0 ? { [weak self] in self?.open(day: day) ?? false } : nil
                let item = element(label, rect: cell, traits: count > 0 ? .button : .staticText, action: action)
                item.accessibilityIdentifier = count > 0 ? "book.day.photo.\(day)" : "book.day.\(day)"
                if today { item.accessibilityValue = String(localized: "今天", bundle: .module) }
                elements.append(item)
            }
        } else {
            let label = String(localized: "封面", bundle: .module)
            if turn.lastPage > 0 {
                header = element(label, rect: pose.restingBounds, traits: [.header, .button]) { [weak self] in
                    self?.accessibleTurn(to: 1) ?? false
                }
            } else {
                header = element(label, rect: pose.restingBounds, traits: .header)
            }
            header.accessibilityValue = "0/cover"
        }

        header.accessibilityIdentifier = "book.page"
        var actions: [UIAccessibilityCustomAction] = []
        if page > 0 {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "上一页", bundle: .module)) { [weak self] _ in
                self?.accessibleTurn(to: page - 1) ?? false
            })
        }
        if page < turn.lastPage {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "下一页", bundle: .module)) { [weak self] _ in
                self?.accessibleTurn(to: page + 1) ?? false
            })
        }
        header.accessibilityCustomActions = actions
        accessibilityElements = [header] + elements
    }

    private func element(_ label: String, rect: CGRect, traits: UIAccessibilityTraits,
                         action: (() -> Bool)? = nil) -> BookAccessibilityElement {
        let element = BookAccessibilityElement(accessibilityContainer: self)
        element.accessibilityLabel = label
        element.accessibilityFrameInContainerSpace = rect
        element.accessibilityTraits = traits
        element.action = action
        return element
    }
}

// MARK: Burst into the grid

extension BookEngineView {
    /// Where every photo of the open month sits on screen, for the burst into the grid.
    func burstSnapshot() -> BookBurstSnapshot? {
        guard let config, let window, config.layout.geometry.unit > 0, !turn.isBusy, touch == nil else { return nil }
        let g = config.layout.geometry
        let pose = config.layout.pose(angle: displayedAngle)
        let page = turn.page
        let spread = convert(pose.restingBounds, to: window)
        guard let month = config.content.month(at: page) else {
            return BookBurstSnapshot(page: page, month: nil, spreadBounds: spread, cells: [])
        }
        let grid = CalendarGrid(geometry: g)
        let raster = cache.photoSpread(for: page)
        let rasterScale: CGFloat = raster.map { CGFloat($0.left.width) / CGFloat(g.h) } ?? config.displayScale
        // Spelled out step by step: Swift 6.1 calls the one-line form ambiguous.
        let pixelsPerPoint: CGFloat = max(rasterScale, 1)
        let onePixel: CGFloat = 1 / pixelsPerPoint
        let thinnestLine: CGFloat = CGFloat(0.0021 * g.unit)
        let line: CGFloat = max(onePixel, thinnestLine)
        let sideways = abs(sin(pose.angle)) > 0.5
        var cells: [BookBurstCell] = []
        for cover in config.content.covers(for: month) {
            let flat = grid.cell(day: cover.day, in: month).insetBy(dx: line / 2, dy: line / 2)
            let rect = convert(pose.flatBounds(flat), to: window)
            let size = sideways ? CGSize(width: rect.height, height: rect.width) : rect.size
            let face = raster.flatMap { Self.crop($0, flat: flat, half: g.h, scale: rasterScale) }
            cells.append(BookBurstCell(photo: cover.photo, day: cover.day, count: cover.count,
                                       center: CGPoint(x: rect.midX, y: rect.midY), size: size, angle: pose.angle,
                                       image: thumbnails.bestFitCached(cover.photo.id), face: face))
        }
        return BookBurstSnapshot(page: page, month: month, spreadBounds: spread, cells: cells)
    }

    /// Whether the open spread already shows its photos.
    var showsPhotos: Bool {
        guard let config, config.content.month(at: turn.page) != nil else { return true }
        return cache.photoSpread(for: turn.page) != nil
    }

    /// Empty slots where the photos of [days] were, until ``clearLift()``.
    func lift(days: Set<Int>) {
        guard let config, let month = config.content.month(at: turn.page) else { return }
        let grid = CalendarGrid(geometry: config.layout.geometry)
        let rects = days.sorted().map { grid.cell(day: $0, in: month) }
        let color = Stage.pageFront.mixed(with: Stage.monthColor(month.month), 0.07).cgColor
        renderer.setHoles(rects, page: turn.page, color: color)
    }

    func clearLift() {
        renderer.setHoles([], page: turn.page, color: Stage.pageFront.cgColor)
    }

    /// The pixels of one cell as the page shows them (date, badge and all). Cells across the
    /// spine have no single half to crop from.
    private static func crop(_ spread: BookSpread, flat: CGRect, half: Double, scale: CGFloat) -> CGImage? {
        let h = CGFloat(half)
        let right = flat.minX >= h
        if right || flat.maxX <= h {
            let image = right ? spread.right : spread.left
            let x = (right ? flat.minX - h : flat.minX) * scale
            let pixels = CGRect(x: x, y: flat.minY * scale, width: flat.width * scale, height: flat.height * scale).integral
            return image.cropping(to: pixels)
        }
        // Across the spine (the Thursday column): the two halves, side by side in one small bitmap.
        let width = Int((flat.width * scale).rounded())
        let height = Int((flat.height * scale).rounded())
        let leftWidth = (h - flat.minX) * scale
        let top = flat.minY * scale
        let leftPart = CGRect(x: flat.minX * scale, y: top, width: leftWidth, height: CGFloat(height)).integral
        let rightPart = CGRect(x: 0, y: top, width: CGFloat(width) - leftWidth, height: CGFloat(height)).integral
        guard width > 0, height > 0, let left = spread.left.cropping(to: leftPart), let right = spread.right.cropping(to: rightPart),
              let space = spread.left.colorSpace,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(left, in: CGRect(x: 0, y: 0, width: CGFloat(left.width), height: CGFloat(height)))
        context.draw(right, in: CGRect(x: CGFloat(left.width), y: 0, width: CGFloat(right.width), height: CGFloat(height)))
        return context.makeImage()
    }
}

private final class BookAccessibilityElement: UIAccessibilityElement {
    var action: (() -> Bool)?

    override func accessibilityActivate() -> Bool { action?() ?? false }
}
#endif
