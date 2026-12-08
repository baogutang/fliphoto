#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPSensory
import FPStage
import os
import SwiftUI

/// `-screen home [-books N] [-start index] [-book id] [-hide index] [-orient left|right]
/// [-frames 1]`. A tap marks the book's returned window pose; the lab stays on this screen.
public struct HomeWheelLab: View {
    let options: LaunchOptions
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    @State private var state: HomeWheelState
    @State private var trace = HomeWheelTrace()
    @State private var lastOpenedPose: WheelItemPose?
    @Environment(\.stageOrientation) private var orientation

    public init(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory) {
        self.options = options
        self.store = store
        self.media = media
        self.sensory = sensory
        _state = State(initialValue: HomeWheelState(selectedBookID: options["book"]))
    }

    public var body: some View {
        let shelf = BookShelf.build(photos: media.library.items, customBooks: store.customBooks)
        let books = Array(shelf.prefix(max(0, options.int("books") ?? shelf.count)))
        let start = options.int("start").flatMap { books.indices.contains($0) ? books[$0].id : nil }
        let hidden = options.int("hide").flatMap { books.indices.contains($0) ? books[$0].id : nil }
        var screen = HomeWheelScreen(
            books: books,
            store: store,
            thumbnails: media.thumbnails,
            sensory: sensory,
            state: state,
            hiddenBookID: hidden,
            onOpenBook: { book, pose in
                Self.log.info("onOpenBook \(book.id, privacy: .public) pose=\(String(describing: pose), privacy: .public)")
                lastOpenedPose = pose
            },
            onPickCover: { book in Self.log.info("onPickCover \(book.id, privacy: .public)") },
            onOpenTimeline: { Self.log.info("onOpenTimeline") },
            onOpenSettings: { Self.log.info("onOpenSettings") },
            onOpenCleanup: { Self.log.info("onOpenCleanup") }
        )
        if options.bool("frames") == true { screen.labTrace = trace }
        screen.labStartID = start ?? options["book"]

        return screen
            .stageOrientation(options.orient.flatMap(StageOrientation.init(launchValue:)) ?? orientation)
            .overlay {
                if let pose = lastOpenedPose {
                    GeometryReader { proxy in
                        let origin = proxy.frame(in: .global).origin
                        Rectangle()
                            .strokeBorder(Color.red, lineWidth: 2)
                            .frame(width: pose.size.width, height: pose.size.height)
                            .scaleEffect(pose.scale)
                            .rotationEffect(.radians(pose.rotation))
                            .position(x: pose.center.x - origin.x, y: pose.center.y - origin.y)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }

    static let log = Logger(subsystem: "app.fliphoto", category: "lab")
}

@MainActor
final class HomeWheelTrace {
    private var bodies = 0
    private var firstFrameBodies: Int?
    private var frames = 0
    private var detents = 0
    private var lastTimestamp: Double?
    private var maximumInterval: Double = 0

    func recordBody() { bodies += 1 }

    func recordMovement() {
        if firstFrameBodies == nil { firstFrameBodies = bodies }
    }

    func recordFrame(_ frame: DisplayFrame) {
        // DisplayLinkDriver reports delta == 0 whenever a link starts or restarts.
        recordMovement()
        if frame.delta == 0 { lastTimestamp = nil }
        if let lastTimestamp {
            maximumInterval = max(maximumInterval, frame.timestamp - lastTimestamp)
        }
        lastTimestamp = frame.timestamp
        frames += 1
    }

    func recordDetent(_ index: Int) {
        detents += 1
        HomeWheelLab.log.info("home detent index=\(index)")
    }

    func recordRest(_ index: Int) {
        let bodyUpdates = bodies - (firstFrameBodies ?? bodies)
        HomeWheelLab.log.info("home rest index=\(index) frames=\(self.frames) detents=\(self.detents) bodyUpdates=\(bodyUpdates) maxIntervalMs=\(self.maximumInterval * 1000)")
        firstFrameBodies = nil
        lastTimestamp = nil
        frames = 0
        detents = 0
        maximumInterval = 0
    }
}
#endif
