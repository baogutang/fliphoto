import FPBook
import FPCore
import FPMedia
import FPPages
import FPPhotoWheel
import FPSensory
import FPStage
import FPWheel
import SwiftUI

/// `-screen <name>`: one screen in isolation (Android `LabActivity`). The labs belong to the parts;
/// `stage` and `sound` are the foundation's own checks.
struct DebugRouter: View {
    let screen: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if ["home", "book", "wheel", "detail", "picker", "settings", "timeline", "cleanup", "stats", "compare", "trash", "burst"].contains(screen),
           model.media.library.reloadCount == 0 {
            ProgressView()
                .tint(screen == "wheel" || screen == "detail" || screen == "compare" ? .white : Stage.paper.ink.color)
                .accessibilityLabel(Text("正在读取相册"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    (screen == "wheel" || screen == "detail" || screen == "compare" ? Stage.night.bg.color : Stage.paper.bg.color)
                        .ignoresSafeArea()
                }
        } else {
            lab
        }
    }

    @ViewBuilder private var lab: some View {
        let o = model.options, s = model.store, m = model.media, x = model.sensory
        switch screen {
        case "home": HomeWheelLab(options: o, store: s, media: m, sensory: x)
        case "book": BookLab(options: o, store: s, media: m, sensory: x)
        case "wheel": PhotoWheelLab(options: o, store: s, media: m, sensory: x)
        case "detail": PhotoDetailLab(options: o, store: s, media: m, sensory: x)
        case "cleanup": RouteHost(model: model, initialRoute: .cleanup).ignoresSafeArea()
        case "stats": RouteHost(model: model, initialRoute: .cleanupStats).ignoresSafeArea()
        case "trash": RouteHost(model: model, initialRoute: .recentlyDeleted).ignoresSafeArea()
        case "settings": RouteHost(model: model, initialRoute: .settings).ignoresSafeArea()
        case "timeline": RouteHost(model: model, initialRoute: .timeline).ignoresSafeArea()
        case "burst": burstHost
        case "compare": ComparisonDebugScreen(model: model)
        case "picker", "permission", "empty":
            PagesLab(page: screen, options: o, store: s, media: m, sensory: x)
        case "stage": StageDebugScreen()
        case "sound": SoundDebugScreen(sensory: x)
        default:
            Text(verbatim: "unknown -screen \(screen)").foregroundStyle(.red)
        }
    }
}

/// The book opens on the requested month once; afterwards it follows the grid like in the app.
@MainActor private var burstStartPrepared = false

@MainActor private func burstStartPage(_ state: BookState, page: Int) {
    guard !burstStartPrepared else { return }
    burstStartPrepared = true
    state.snapTo(page)
}

extension DebugRouter {
    /// `-screen burst [-book id] [-month 1...12]`: the app's book screen opened on a month, so
    /// the burst into the grid (`-burstdemo`, `-burstslow`) can be filmed from a fixed start.
    @ViewBuilder fileprivate var burstHost: some View {
        let books = model.books
        let book = model.options.string("book").flatMap { id in books.first { $0.id == id } }
            ?? books.filter(\.isYearBook).max { $0.photos.count < $1.photos.count }
        if let book {
            let page = model.options.int("month").flatMap { month in book.months.firstIndex { $0.month == month } }
                .map { $0 + 1 } ?? 1
            let _ = burstStartPage(model.bookState(for: book.id), page: page)
            RouteHost(model: model, initialRoute: .book(book.id)).ignoresSafeArea()
        } else {
            Text(verbatim: "no book for -screen burst").foregroundStyle(.red)
        }
    }
}

/// Opens a generated pair directly, then returns to its wheel when the comparison closes.
private struct ComparisonDebugScreen: View {
    let model: AppModel
    @State private var pair: [Photo] = []
    @State private var group: SimilarGroup?
    @State private var showingComparison = true

    var body: some View {
        Group {
            if pair.count == 2, let group {
                if showingComparison {
                    PhotoCompareScreen(first: pair[0], second: pair[1], group: group, media: model.media,
                                       onBack: { showingComparison = false }) { kept in
                        // Same rule as the wheel: keeping one side queues the other, and only the other.
                        guard let other = pair.first(where: { $0.id != kept.id }) else { return }
                        model.media.deleteQueue.unmark(kept.id)
                        if !model.media.deleteQueue.contains(other.id) { model.media.deleteQueue.mark(other) }
                    }
                } else {
                    let request = PhotoWheelRequest(items: pair, startPhotoID: nil,
                                                    scopeTitle: String(localized: "对比相似照片"))
                    PhotoWheelScreen(request: request,
                                     store: model.store, media: model.media, sensory: model.sensory, similar: model.similar,
                                     onBack: { showingComparison = model.media.deleteQueue.isEmpty },
                                     onCommitDeletes: { model.commitDeletes(in: .photoWheel(request, nil)) })
                }
            } else {
                Text("没有可对比的照片")
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Stage.night.bg.color.ignoresSafeArea())
            }
        }
        .task {
            guard pair.isEmpty else { return }
            let groups = await model.similar.groups(for: model.media.library.items) { _ in }
            let wanted = model.options["start"]
            guard !Task.isCancelled,
                  let chosen = groups.first(where: { wanted.map($0.ids.contains) == true }) ?? groups.first else { return }
            let ids = chosen.ids.sorted { a, b in
                let rankA: Int = a == wanted ? 0 : (a == chosen.bestID ? 1 : 2)
                let rankB: Int = b == wanted ? 0 : (b == chosen.bestID ? 1 : 2)
                return rankA < rankB
            }
            pair = ids.prefix(2).compactMap { model.media.library.photo(id: $0) }
            group = chosen
        }
    }
}

/// `-screen stage`: tokens, type, controls and the backdrop, for screenshots against Android.
struct StageDebugScreen: View {
    @Environment(\.stageOrientation) private var orientation

    var body: some View {
        StageLayoutReader { layout in
            ZStack {
                PaperBackdrop().ignoresSafeArea()
                StageUpright(orientation) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(verbatim: "2026").stageText(StageType.numeral(size: layout.u(0.17)))
                            Text(verbatim: "我的 2026").stageText(StageType.title(size: layout.u(0.05)))
                            Text(verbatim: "照片只在这台设备上处理，不会上传。").stageText(StageType.body(size: 15), color: Stage.paper.inkSoft)
                            HStack(spacing: 6) {
                                ForEach(1...12, id: \.self) { m in
                                    RoundedRectangle(cornerRadius: 4).fill(Stage.monthColor(m).color).frame(height: 28)
                                        .overlay(Text(verbatim: "\(m)").font(.caption2).foregroundStyle(.white))
                                }
                            }
                            HStack(spacing: 6) {
                                ForEach(BookSpineColor.allCases, id: \.self) { c in
                                    Circle().fill(Stage.spine(c).color).frame(width: 26, height: 26)
                                }
                            }
                            HStack(spacing: 12) {
                                StageIconButton(systemImage: "chevron.left", label: Text(verbatim: "返回")) {}
                                StageIconButton(systemImage: "gearshape", label: Text(verbatim: "设置")) {}
                                StagePill(Text(verbatim: "清理八月"), systemImage: "sparkles") {}
                            }
                            Text(verbatim: "unit \(Int(layout.unit)) · \(String(describing: layout.sizeClass)) · \(orientation.rawValue)")
                                .font(.caption.monospaced())
                                .foregroundStyle(Stage.paper.inkSoft.color)
                        }
                        .padding(layout.u(0.06))
                    }
                }
            }
        }
        .stageAtmosphere(Stage.paper)
    }
}

/// `-screen sound`: every sound and haptic on a button (device check of FPSensory).
struct SoundDebugScreen: View {
    let sensory: Sensory

    var body: some View {
        List {
            Section {
                Button(action: { sensory.sound.playPageLift(flight: 0.15) }) { Text(verbatim: "起页（快）") }
                Button(action: { sensory.sound.playPageLift(flight: 0.32) }) { Text(verbatim: "起页") }
                Button(action: { sensory.sound.playPageLand(strength: 0.68); sensory.haptics.pageLand(strength: 0.68) }) { Text(verbatim: "落页 0.68") }
                Button(action: { sensory.sound.playPageLand(strength: 0.3); sensory.haptics.pageLand(strength: 0.3) }) { Text(verbatim: "落页 0.3") }
                Button(action: { sensory.sound.playBookOpen() }) { Text(verbatim: "开书") }
                Button(action: { sensory.sound.playBookClose(); sensory.haptics.bookThud() }) { Text(verbatim: "合书") }
                Button(action: { sensory.sound.playDelete(); sensory.haptics.bookThud(heavy: true) }) { Text(verbatim: "删除") }
            } header: { Text(verbatim: "声音") }
            Section {
                Button(action: { sensory.haptics.wheelDetent() }) { Text(verbatim: "转轮过格") }
                Button(action: { sensory.haptics.tapClick() }) { Text(verbatim: "点击") }
                Button(action: { sensory.haptics.bookThud(heavy: true) }) { Text(verbatim: "重击") }
            } header: { Text(verbatim: "触感") }
        }
        .onAppear { sensory.haptics.prepare() }
    }
}
