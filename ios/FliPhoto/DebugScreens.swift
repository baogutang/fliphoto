import FPBook
import FPCore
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
        if ["home", "book", "wheel", "detail", "picker", "settings", "timeline"].contains(screen),
           model.media.library.reloadCount == 0 {
            ProgressView()
                .tint(screen == "wheel" || screen == "detail" ? .white : Stage.paper.ink.color)
                .accessibilityLabel(Text("正在读取相册"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    (screen == "wheel" || screen == "detail" ? Stage.night.bg.color : Stage.paper.bg.color)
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
        case "picker", "settings", "timeline", "permission", "empty":
            PagesLab(page: screen, options: o, store: s, media: m, sensory: x)
        case "stage": StageDebugScreen()
        case "sound": SoundDebugScreen(sensory: x)
        default:
            Text(verbatim: "unknown -screen \(screen)").foregroundStyle(.red)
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
