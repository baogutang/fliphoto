#if canImport(UIKit)
import FPCore
import FPMedia
import FPPhysics
import FPSensory
import FPStage
import SwiftUI
import UIKit
import os

/// Lets the app's edge gesture use the wheel's own back action, including its detail overlay.
@MainActor
public final class PhotoWheelNavigation {
    fileprivate var back: (() -> Void)?

    public init() {}
    public func goBack() { back?() }
}

public struct PhotoWheelScreen: View {
    let request: PhotoWheelRequest
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let similar: any SimilarIndexing
    let onBack: () -> Void
    let onCommitDeletes: () -> Void
    let navigation: PhotoWheelNavigation?

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.photoWheelDiagnostics) private var diagnostics
    @State private var controls = PhotoWheelControls()
    @State private var order: PhotoWheelOrder = .newestFirst
    @State private var pendingExpanded = false
    @State private var measuredPending: Set<String>?
    @State private var similarityResult: [String: SimilarGroup] = [:]

    public init(request: PhotoWheelRequest, store: AtelierStore, media: MediaServices, sensory: Sensory,
                similar: any SimilarIndexing, onBack: @escaping () -> Void, onCommitDeletes: @escaping () -> Void,
                navigation: PhotoWheelNavigation? = nil) {
        self.request = request
        self.store = store
        self.media = media
        self.sensory = sensory
        self.similar = similar
        self.onBack = onBack
        self.onCommitDeletes = onCommitDeletes
        self.navigation = navigation
    }

    public var body: some View {
        if diagnostics.frames { PhotoWheelDiagnostics.log.debug("PhotoWheelScreen.body") }
        // Observe the library revision because routes own a snapshot of their scope.
        let revision = media.library.revision
        let queue = media.deleteQueue
        return StageLayoutReader { layout in
            ZStack {
                Stage.night.bg.color
                PhotoWheelRepresentable(
                    controls: controls, store: store, media: media, sensory: sensory,
                    request: request, revision: revision, pending: queue.pendingIDs, covers: store.dayCovers,
                    groups: similarityResult, order: order, layout: layout, orientation: orientation,
                    reduceMotion: reduceMotion, diagnostics: diagnostics
                )
                if !controls.detailVisible {
                    chrome(StageLayout(size: layout.size, safeArea: controls.safeInsets ?? layout.safeArea))
                }
            }
        }
        .stageAtmosphere(Stage.night)
        .preferredColorScheme(.dark)
        .task(id: request.items) {
            similarityResult = [:]
            guard diagnostics.similarity else { return }
            // Let the first visible cards request thumbnails ahead of the similarity scan.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let groups = await similar.groups(for: request.items) { _ in }
            guard !Task.isCancelled else { return }
            var byID: [String: SimilarGroup] = [:]
            for group in groups {
                for id in group.ids { byID[id] = group }
            }
            similarityResult = byID
            if diagnostics.frames, let index = similar as? VisionSimilarIndex {
                let stats = index.lastStats
                PhotoWheelDiagnostics.log.info("similar photos=\(stats.photos) computed=\(stats.computed) cached=\(stats.fromCache) groups=\(stats.groups) seconds=\(stats.seconds)")
            }
        }
        .onAppear { [navigation, controls, media, onBack, onCommitDeletes] in
            navigation?.back = { [weak controls] in
                guard let controls, controls.engine?.handleDetailBack() != true else { return }
                Self.leave(controls, queue: media.deleteQueue, onBack: onBack, onCommitDeletes: onCommitDeletes)
            }
        }
        .onDisappear { navigation?.back = nil }
        .onChange(of: queue.count) { old, count in
            if count == 0 { pendingExpanded = false }
            if count > old, !reduceMotion { controls.pulse() }
        }
        .task(id: queue.pendingIDs) {
            let ids = queue.pendingIDs
            guard !ids.isEmpty else { measuredPending = nil; return }
            if queue.isSizing { _ = await media.sizes.resolveAll(Array(ids)) }
            if !Task.isCancelled, queue.pendingIDs == ids { measuredPending = ids }
        }
        .task(id: controls.shouldAutoLeave && queue.isEmpty) {
            guard controls.shouldAutoLeave, queue.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, controls.shouldAutoLeave, queue.isEmpty else { return }
            leave()
        }
    }

    private func leave() {
        Self.leave(controls, queue: media.deleteQueue, onBack: onBack, onCommitDeletes: onCommitDeletes)
    }

    private static func leave(_ controls: PhotoWheelControls, queue: DeleteQueue,
                              onBack: () -> Void, onCommitDeletes: () -> Void) {
        guard !controls.didLeave else { return }
        controls.didLeave = true
        controls.engine?.prepareToLeave()
        if !queue.isEmpty { onCommitDeletes() }
        onBack()
    }

    private func chrome(_ layout: StageLayout) -> some View {
        let safe = layout.safeRect
        let padding = max(8, layout.u(0.035))
        let width = max(0, safe.width - 2 * padding)
        let chromeSize: CGFloat = switch layout.sizeClass {
        case .phone: 40
        case .medium: 44
        case .large: 48
        }
        return VStack(spacing: 0) {
            HStack {
                if orientation.isLandscape || request.scopeTitle.isEmpty {
                    StageIconButton(systemImage: "chevron.backward", label: Text("返回", bundle: .module),
                                    size: chromeSize, iconRotation: .radians(orientation.contentRotation), action: leave)
                } else {
                    StagePill(Text(verbatim: request.scopeTitle), systemImage: "chevron.backward", action: leave)
                        .accessibilityHint(Text("返回", bundle: .module))
                }
                Spacer()
                StageIconButton(systemImage: "arrow.up.arrow.down", label: Text("排序", bundle: .module),
                                size: chromeSize, iconRotation: .radians(orientation.contentRotation)) { order = order.toggled }
                    .accessibilityValue(order == .newestFirst ? Text("最新优先", bundle: .module) : Text("最早优先", bundle: .module))
            }

            Spacer()
            if controls.empty {
                Text("没有可浏览的照片", bundle: .module)
                    .foregroundStyle(Stage.night.inkSoft)
                    .multilineTextAlignment(.center)
                    .rotationEffect(.radians(orientation.contentRotation))
                    .allowsHitTesting(false)
            }
            Spacer()

            if !media.deleteQueue.isEmpty {
                if orientation.isLandscape {
                    RotatedPendingControls {
                        pendingControls.rotationEffect(.radians(orientation.contentRotation))
                    }
                } else {
                    pendingControls.frame(maxWidth: width)
                }
            }
        }
        .frame(width: width, height: safe.height)
        .position(x: safe.midX, y: safe.midY)
        .disabled(controls.detailVisible)
        .accessibilityAction(.escape, leave)
    }

    private var pendingControls: some View {
        VStack(spacing: 4) {
            if pendingExpanded {
                StagePill(Text("撤销上一项", bundle: .module), systemImage: "arrow.uturn.backward") {
                    controls.engine?.undo()
                }
                .disabled(media.deleter.isCommitting)
                StagePill(Text("移到最近删除", bundle: .module), systemImage: "trash",
                          fill: Stage.delete) {
                    controls.engine?.finishPendingFlight()
                    pendingExpanded = false
                    onCommitDeletes()
                }
                    .accessibilityHint(Text("30 天内可在系统相册恢复", bundle: .module))
                    .disabled(media.deleter.isCommitting)
            }
            StagePill(pendingTitle, systemImage: pendingExpanded ? "chevron.down" : "trash") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: Motion.transitionMin)) { pendingExpanded.toggle() }
            }
            .scaleEffect(reduceMotion ? 1 : controls.pillScale)
            .animation(reduceMotion ? nil : Stage.Motion.pressAnimation, value: controls.pillScale)
        }
    }

    private var pendingTitle: Text {
        let queue = media.deleteQueue
        if queue.isSizing {
            if measuredPending != queue.pendingIDs {
                return Text("待删 \(queue.count) 项 · 计算中", bundle: .module)
            }
            if queue.pendingBytes == 0 { return Text("待删 \(queue.count) 项 · 大小未知", bundle: .module) }
            return Text("待删 \(queue.count) 项 · 至少 \(StageFormat.bytes(queue.pendingBytes))", bundle: .module)
        }
        return Text("待删 \(queue.count) 项 · \(StageFormat.bytes(queue.pendingBytes))", bundle: .module)
    }
}

@MainActor @Observable
final class PhotoWheelControls {
    @ObservationIgnored weak var engine: PhotoWheelController?
    @ObservationIgnored var didLeave = false
    var safeInsets: StageInsets?
    var detailVisible = false
    var empty = false
    var shouldAutoLeave = false
    var pillScale: CGFloat = 1
    @ObservationIgnored private var pulseTask: Task<Void, Never>?

    func pulse() {
        pulseTask?.cancel()
        pillScale = 1.08
        pulseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            if !Task.isCancelled { self?.pillScale = 1 }
        }
    }
}

/// Report the rotated dimensions to the parent so expanded controls stay inside the safe area.
private struct RotatedPendingControls: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(.init(width: proposal.height, height: proposal.width))
        return CGSize(width: size.height, height: size.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.center, anchor: .center, proposal: .init(width: bounds.height, height: bounds.width))
    }
}

struct PhotoWheelDiagnostics: Sendable {
    var frames = false
    var similarity = true
    static let log = Logger(subsystem: "app.fliphoto", category: "photo-wheel")
}

private struct PhotoWheelDiagnosticsKey: EnvironmentKey {
    static let defaultValue = PhotoWheelDiagnostics()
}

extension EnvironmentValues {
    var photoWheelDiagnostics: PhotoWheelDiagnostics {
        get { self[PhotoWheelDiagnosticsKey.self] }
        set { self[PhotoWheelDiagnosticsKey.self] = newValue }
    }
}

private struct PhotoWheelRepresentable: UIViewControllerRepresentable {
    let controls: PhotoWheelControls
    let store: AtelierStore
    let media: MediaServices
    let sensory: Sensory
    let request: PhotoWheelRequest
    let revision: Int
    let pending: Set<String>
    let covers: [String: String]
    let groups: [String: SimilarGroup]
    let order: PhotoWheelOrder
    let layout: StageLayout
    let orientation: StageOrientation
    let reduceMotion: Bool
    let diagnostics: PhotoWheelDiagnostics

    func makeUIViewController(context: Context) -> PhotoWheelController {
        let engine = PhotoWheelController(store: store, media: media, sensory: sensory, controls: controls)
        controls.engine = engine
        return engine
    }

    func updateUIViewController(_ engine: PhotoWheelController, context: Context) {
        engine.update(request: request, revision: revision, pending: pending, order: order)
        engine.setDecorations(covers: covers, groups: groups)
        engine.place(layout: layout, orientation: orientation, reduceMotion: reduceMotion)
        engine.diagnostics = diagnostics
    }

    static func dismantleUIViewController(_ controller: PhotoWheelController, coordinator: ()) {
        controller.tearDown()
    }
}
#endif
