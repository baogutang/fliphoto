#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI

/// Settings (Android `SettingsScreen`, REPORT-E), one long list with big group titles:
///  - 手感: 声音, 触感 (store; the app model applies them to `Sensory`).
///  - 原图: 放大时下载 iCloud 原图 (`store.iCloudOriginalsEnabled`, default on). Off: the detail
///    zooms the best local copy only.
///  - 已腾出的空间 (`store.totalBytesCleaned`), with 「删除的照片会先进系统的最近删除，30 天内可以恢复」.
///  - 相册: 「1,234 张照片 · 56 个视频」; with limited access, 「选择可访问的照片」 → `onManageLimitedAccess`.
///  - 我的翻页书: list, delete (tap twice within 4 s), 新建 (name, spine colour, photos).
///  - 关于: version, license GPL-3.0, 「所有处理都在这台设备上完成。FliPhoto 自己不联网。」.
///
/// **Placeholder body**: part E replaces it; the signature is final.
public struct SettingsScreen: View {
    let store: AtelierStore
    let library: MediaLibrary
    let thumbnails: ThumbnailLoader
    let appVersion: String
    let onBack: () -> Void
    let onManageLimitedAccess: (() -> Void)?

    public init(store: AtelierStore, library: MediaLibrary, thumbnails: ThumbnailLoader, appVersion: String,
                onBack: @escaping () -> Void, onManageLimitedAccess: (() -> Void)? = nil) {
        self.store = store
        self.library = library
        self.thumbnails = thumbnails
        self.appVersion = appVersion
        self.onBack = onBack
        self.onManageLimitedAccess = onManageLimitedAccess
    }

    public var body: some View {
        let videos = library.items.lazy.filter(\.isVideo).count
        VStack(alignment: .leading, spacing: 0) {
            StageIconButton(systemImage: "chevron.left", label: Text("返回", bundle: .module), action: onBack)
                .padding(.horizontal, 8)
            List {
                Section {
                    Toggle(isOn: Binding(get: { store.soundEnabled }, set: { store.setSoundEnabled($0) })) { Text("声音", bundle: .module) }
                    Toggle(isOn: Binding(get: { store.hapticsEnabled }, set: { store.setHapticsEnabled($0) })) { Text("触感", bundle: .module) }
                } header: { Text("手感", bundle: .module) }
                Section {
                    Toggle(isOn: Binding(get: { store.iCloudOriginalsEnabled }, set: { store.setICloudOriginalsEnabled($0) })) {
                        Text("放大时下载 iCloud 原图", bundle: .module)
                    }
                } header: { Text("原图", bundle: .module) }
                Section {
                    Text(verbatim: StageFormat.bytes(store.totalBytesCleaned))
                    Text("删除的照片会先进系统的最近删除，30 天内可以恢复", bundle: .module)
                } header: { Text("已腾出的空间", bundle: .module) }
                Section {
                    Text("\(library.items.count - videos) 张照片 · \(videos) 个视频", bundle: .module)
                    if library.access == .limited, let onManageLimitedAccess {
                        Button(action: onManageLimitedAccess) { Text("选择可访问的照片", bundle: .module) }
                    }
                } header: { Text("相册", bundle: .module) }
                Section {
                    Text(verbatim: "FliPhoto \(appVersion)")
                    Text("开源协议 GPL-3.0", bundle: .module)
                    Text("所有处理都在这台设备上完成。FliPhoto 自己不联网。", bundle: .module)
                } header: { Text("关于", bundle: .module) }
            }
            .scrollContentBackground(.hidden)
        }
        .background(Stage.paper.bg.color.ignoresSafeArea())
        .stageAtmosphere(Stage.paper)
    }
}
#endif
