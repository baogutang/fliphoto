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
    fileprivate var onStep: ((Int) -> Void)?
    fileprivate var onActivate: (() -> Bool)?

    public init() {}
    public func goBack() { back?() }
    /// Hardware keyboard: one photo back (-1) or forward (+1) on the wheel.
    public func step(by delta: Int) { onStep?(delta) }
    /// Space / Return: open the selected photo. False when nothing opened.
    public func openSelected() -> Bool { onActivate?() ?? false }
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
    @State private var order: PhotoWheelOrder = .recommended
    @State private var sortExpanded = false
    @State private var orderedSizes: [String: Int64] = [:]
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
                    groups: similarityResult, order: order, sortSizes: orderedSizes, layout: layout, orientation: orientation,
                    reduceMotion: reduceMotion, diagnostics: diagnostics
                )
                .accessibilityHidden(controls.comparison != nil || sortExpanded)
                .allowsHitTesting(controls.comparison == nil && !sortExpanded)
                if sortExpanded {
                    Color.clear.contentShape(Rectangle()).onTapGesture { sortExpanded = false }
                        .accessibilityHidden(true)
                }
                if !controls.detailVisible, controls.comparison == nil {
                    chrome(StageLayout(size: layout.size, safeArea: controls.safeInsets ?? layout.safeArea))
                }
                if let pair = controls.comparison {
                    Stage.night.bg.color
                    let safe = StageLayout(size: layout.size, safeArea: controls.safeInsets ?? layout.safeArea).safeRect
                    PhotoCompareScreen(first: pair.first, second: pair.second, group: pair.group, media: media,
                                       navigation: controls.comparisonNavigation,
                                       onBack: { [weak controls = controls] in controls?.engine?.closeComparison() },
                                       onKeep: { controls.engine?.keepCompared($0) })
                        .frame(width: safe.width, height: safe.height)
                        .position(x: safe.midX, y: safe.midY)
                        .id(pair)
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
        .task(id: request.items) {
            let sizes = await media.sizes.resolveKnown(request.items.map(\.id))
            if !Task.isCancelled { orderedSizes = sizes }
        }
        .onAppear { [navigation, controls, media, onBack, onCommitDeletes] in
            navigation?.back = { [weak controls] in
                guard let controls else { return }
                if sortExpanded { sortExpanded = false; return }
                if controls.comparison != nil {
                    if !controls.comparisonNavigation.goBack() { controls.engine?.closeComparison() }
                    return
                }
                guard controls.engine?.handleDetailBack() != true else { return }
                Self.leave(controls, queue: media.deleteQueue, onBack: onBack, onCommitDeletes: onCommitDeletes)
            }
            navigation?.onStep = { [weak controls] delta in
                guard !sortExpanded, let controls, controls.comparison == nil else { return }
                controls.engine?.stepSelection(by: delta)
            }
            navigation?.onActivate = { [weak controls] in
                guard !sortExpanded, let controls, controls.comparison == nil else { return false }
                return controls.engine?.openSelected() ?? false
            }
        }
        .onDisappear {
            navigation?.back = nil
            navigation?.onStep = nil
            navigation?.onActivate = nil
        }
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
            guard controls.shouldAutoLeave, controls.comparison == nil, queue.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, controls.shouldAutoLeave, controls.comparison == nil, queue.isEmpty else { return }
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
                        .accessibilityIdentifier("wheel.back")
                } else {
                    StagePill(Text(verbatim: request.scopeTitle), systemImage: "chevron.backward", action: leave)
                        .accessibilityIdentifier("wheel.back")
                        .accessibilityHint(Text("返回", bundle: .module))
                }
                Spacer()
                StageIconButton(systemImage: "arrow.up.arrow.down", label: Text("排序", bundle: .module),
                                size: chromeSize, iconRotation: .radians(orientation.contentRotation)) {
                    sortExpanded.toggle()
                }
                .accessibilityIdentifier("wheel.sort")
                .accessibilityValue(sortLabel(order))
            }
            .overlay(alignment: .topTrailing) {
                if sortExpanded {
                    sortMenu(maxWidth: width)
                        .padding(.top, max(chromeSize, stageMinimumHitTarget) + 4)
                }
            }
            .zIndex(1)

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
        .accessibilityAction(.escape) {
            if sortExpanded { sortExpanded = false } else { leave() }
        }
    }

    private func sortLabel(_ choice: PhotoWheelOrder) -> Text {
        switch choice {
        case .recommended: Text("推荐", bundle: .module)
        case .newestFirst, .oldestFirst: Text("按日期", bundle: .module)
        case .largestFirst: Text("按大小", bundle: .module)
        }
    }

    private func sortMenu(maxWidth: CGFloat) -> some View {
        RotatedPendingControls(turn: orientation.isLandscape) {
            VStack(spacing: 0) {
                ForEach([PhotoWheelOrder.newestFirst, .largestFirst, .recommended], id: \.self) { choice in
                    Button {
                        order = choice
                        sortExpanded = false
                    } label: {
                        HStack(spacing: 12) {
                            sortLabel(choice)
                                .stageScaledText(StageType.title(size: 15), color: Stage.night.ink, maximumScale: 2)
                            Spacer(minLength: 4)
                            Image(systemName: "checkmark")
                                .opacity(order == choice ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: stageMinimumHitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StagePressStyle())
                    .accessibilityIdentifier("wheel.sort.\(choice.rawValue.lowercased())")
                    .accessibilityAddTraits(order == choice ? .isSelected : [])
                }
            }
            .frame(width: min(220, maxWidth))
            .background(Stage.night.chromeFill.color, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Stage.night.ink.color.opacity(0.20)) }
            .rotationEffect(.radians(orientation.contentRotation))
            .accessibilityElement(children: .contain)
        }
    }

    private var pendingControls: some View {
        VStack(spacing: 4) {
            if pendingExpanded {
                StagePill(Text("撤销上一项", bundle: .module), systemImage: "arrow.uturn.backward") {
                    controls.engine?.undo()
                }
                .accessibilityIdentifier("wheel.undo")
                .disabled(media.deleter.isCommitting)
                StagePill(Text("移到最近删除", bundle: .module), systemImage: "trash",
                          fill: Stage.delete) {
                    controls.engine?.finishPendingFlight()
                    pendingExpanded = false
                    onCommitDeletes()
                }
                    .accessibilityIdentifier("wheel.commit")
                    .accessibilityHint(Text("30 天内可在系统相册恢复", bundle: .module))
                    .disabled(media.deleter.isCommitting)
            }
            StagePill(pendingTitle, systemImage: pendingExpanded ? "chevron.down" : "trash", allowsWrapping: true) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: Motion.transitionMin)) { pendingExpanded.toggle() }
            }
            .accessibilityIdentifier("wheel.trash")
            .scaleEffect(reduceMotion ? 1 : controls.pillScale)
            .animation(reduceMotion ? nil : Stage.Motion.pressAnimation, value: controls.pillScale)
        }
    }

    private var pendingTitle: Text {
        let queue = media.deleteQueue
        let bytes = queue.pendingBytes
        if queue.isSizing {
            if bytes > 0 {
                return Text("待删 \(queue.count) 项 · 将腾出至少 \(StageFormat.bytes(bytes, decimal: true))", bundle: .module)
            }
            if measuredPending == queue.pendingIDs {
                return Text("待删 \(queue.count) 项 · 大小未知", bundle: .module)
            }
            return Text("待删 \(queue.count) 项 · 正在计算可腾出空间", bundle: .module)
        }
        return Text("待删 \(queue.count) 项 · 将腾出 \(StageFormat.bytes(bytes, decimal: true))", bundle: .module)
    }
}

@MainActor @Observable
final class PhotoWheelControls {
    @ObservationIgnored weak var engine: PhotoWheelController?
    @ObservationIgnored var didLeave = false
    let comparisonNavigation = PhotoDetailNavigation()
    var safeInsets: StageInsets?
    var detailVisible = false
    var comparison: WheelComparison?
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
    var turn = true
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        guard turn else { return content.sizeThatFits(proposal) }
        let size = content.sizeThatFits(.init(width: proposal.height, height: proposal.width))
        return CGSize(width: size.height, height: size.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = turn ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        subviews.first?.place(at: bounds.center, anchor: .center, proposal: .init(size))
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
    let sortSizes: [String: Int64]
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
        engine.place(layout: layout, orientation: orientation, reduceMotion: reduceMotion)
        engine.update(request: request, revision: revision, pending: pending, order: order, sortSizes: sortSizes,
                      sortGroups: order == .recommended ? groups : [:])
        engine.setDecorations(covers: covers, groups: groups)
        engine.diagnostics = diagnostics
    }

    static func dismantleUIViewController(_ controller: PhotoWheelController, coordinator: ()) {
        controller.tearDown()
    }
}
#endif
