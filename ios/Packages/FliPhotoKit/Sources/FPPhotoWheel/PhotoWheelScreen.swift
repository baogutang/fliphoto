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
    let onReview: () -> Void
    let onDecided: (Photo) -> Void
    let onUndone: (Photo) -> Void
    let onDeleteNow: (Photo) -> Void
    let navigation: PhotoWheelNavigation?

    @Environment(\.stageOrientation) private var orientation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.photoWheelDiagnostics) private var diagnostics
    @State private var controls = PhotoWheelControls()
    @State private var order: PhotoWheelOrder = .newestFirst
    @State private var sortExpanded = false
    @State private var orderedSizes: [String: Int64] = [:]
    @State private var similarityResult: [String: SimilarGroup] = [:]

    /// Cleaning (``PhotoWheelRequest/mode``), marks made here only pick: [onReview] opens the review
    /// page, where they are moved to Recently Deleted together; leaving never deletes anything.
    /// [onDecided] / [onUndone] hear of each 留着 / 待删 made here and of each taken back (the cleanup
    /// progress). Viewing, nothing is picked here: the detail's delete hands that one photo to
    /// [onDeleteNow] (the system confirmation).
    public init(request: PhotoWheelRequest, store: AtelierStore, media: MediaServices, sensory: Sensory,
                similar: any SimilarIndexing, onBack: @escaping () -> Void, onReview: @escaping () -> Void,
                onDecided: @escaping (Photo) -> Void = { _ in }, onUndone: @escaping (Photo) -> Void = { _ in },
                onDeleteNow: @escaping (Photo) -> Void = { _ in },
                navigation: PhotoWheelNavigation? = nil) {
        self.request = request
        self.store = store
        self.media = media
        self.sensory = sensory
        self.similar = similar
        self.onBack = onBack
        self.onReview = onReview
        self.onDecided = onDecided
        self.onUndone = onUndone
        self.onDeleteNow = onDeleteNow
        self.navigation = navigation
    }

    private var mode: WheelMode { request.mode }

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
                    reduceMotion: reduceMotion, diagnostics: diagnostics, mode: mode,
                    onDecided: onDecided, onUndone: onUndone, onDeleteNow: onDeleteNow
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
            // Similar groups serve the comparison and the recommended order: cleaning only.
            guard diagnostics.similarity, mode.decides else { return }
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
        .onAppear { [navigation, controls, onBack] in
            navigation?.back = { [weak controls] in
                guard let controls else { return }
                if sortExpanded { sortExpanded = false; return }
                if controls.comparison != nil {
                    if !controls.comparisonNavigation.goBack() { controls.engine?.closeComparison() }
                    return
                }
                guard controls.engine?.handleDetailBack() != true else { return }
                Self.leave(controls, onBack: onBack)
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
    }

    private func leave() {
        Self.leave(controls, onBack: onBack)
    }

    /// Leaving only goes back; with picks left the app asks first (nothing is deleted here).
    private static func leave(_ controls: PhotoWheelControls, onBack: () -> Void) {
        controls.engine?.prepareToLeave()
        onBack()
    }

    private func review() {
        controls.engine?.prepareToLeave()
        onReview()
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
                Group {
                    if controls.cleared { Text("这里已经清理完了", bundle: .module) }
                    else { Text("没有可浏览的照片", bundle: .module) }
                }
                .stageScaledText(StageType.title(size: 17), color: Stage.night.inkSoft, maximumScale: 1.6)
                .multilineTextAlignment(.center)
                .rotationEffect(.radians(orientation.contentRotation))
                .allowsHitTesting(false)
                .accessibilityIdentifier("wheel.empty")
            }
            Spacer()

            if orientation.isLandscape {
                RotatedPendingControls {
                    bottomControls(maxWidth: safe.height).rotationEffect(.radians(orientation.contentRotation))
                }
            } else {
                bottomControls(maxWidth: width)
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
                ForEach(mode.orders, id: \.self) { choice in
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

    /// The first-time tip, 留着 / 待删 (the swipes as buttons) and the review bar; viewing, only the
    /// review bar while anything is picked.
    private func bottomControls(maxWidth: CGFloat) -> some View {
        let queue = media.deleteQueue
        let undoable = controls.ownMarks.contains { queue.contains($0) }
        return VStack(spacing: 10) {
            if !controls.empty, mode.decides {
                HStack(spacing: 14) {
                    StagePill(Text("留着", bundle: .module), systemImage: "checkmark", height: 48, minWidth: 128) {
                        controls.engine?.keepSelected()
                    }
                    .accessibilityIdentifier("wheel.keep")
                    StagePill(Text("待删", bundle: .module).foregroundStyle(StageColor.white.color), systemImage: "trash",
                              fill: Stage.delete, ink: .white,
                              height: 48, minWidth: 128) {
                        controls.engine?.deleteSelected()
                    }
                    .accessibilityIdentifier("wheel.mark")
                }
                .overlay(alignment: .top) {
                    // The first-time tip: seen once shown, gone after four seconds or at the next touch.
                    CleanupPassingTip(show: !controls.detailVisible && controls.comparison == nil && !store.wheelTipSeen,
                                      onShown: { store.markWheelTipSeen() },
                                      text: Text("左滑留着，右滑待删，也可以点下面的按钮。", bundle: .module),
                                      announcement: wheelString("左滑留着，右滑待删，也可以点下面的按钮。"),
                                      ink: Stage.night.ink, fill: Stage.night.chromeFill, identifier: "wheel.tip")
                }
            }
            // Viewing shows neither cleanup tip.
            CleanupReviewBar(count: queue.count, bytes: queue.pendingBytes, active: !controls.detailVisible,
                             tipSeen: store.markTipSeen || !mode.decides, onTipShown: { store.markMarkTipSeen() },
                             onReview: { review() }) {
                if undoable {
                    StageIconButton(systemImage: "arrow.uturn.backward", label: Text("撤销上一项", bundle: .module),
                                    size: 48) {
                        controls.engine?.undo()
                    }
                    .accessibilityIdentifier("wheel.undo")
                }
            }
        }
        .frame(maxWidth: maxWidth)
    }
}

@MainActor @Observable
final class PhotoWheelControls {
    @ObservationIgnored weak var engine: PhotoWheelController?
    let comparisonNavigation = PhotoDetailNavigation()
    var safeInsets: StageInsets?
    var detailVisible = false
    var comparison: WheelComparison?
    var empty = false
    /// Everything here has been marked: the wheel says so and waits (nothing is sent anywhere).
    var cleared = false
    /// Marks made on this wheel, oldest first: "撤销上一项" takes back only these.
    var ownMarks: [String] = []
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
    let mode: WheelMode
    let onDecided: (Photo) -> Void
    let onUndone: (Photo) -> Void
    let onDeleteNow: (Photo) -> Void

    func makeUIViewController(context: Context) -> PhotoWheelController {
        let engine = PhotoWheelController(store: store, media: media, sensory: sensory, controls: controls)
        controls.engine = engine
        return engine
    }

    func updateUIViewController(_ engine: PhotoWheelController, context: Context) {
        engine.decides = mode.decides
        engine.onDecided = onDecided
        engine.onUndone = onUndone
        engine.onDeleteNow = onDeleteNow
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
