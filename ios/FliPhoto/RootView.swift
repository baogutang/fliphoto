import FPStage
import FPPages
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        ZStack {
            Stage.paper.bg.color.ignoresSafeArea()
            if let screen = model.options.screen {
                DebugRouter(screen: screen)
            } else if !model.media.library.access.canRead {
                PermissionScreen(access: model.media.library.access,
                                 onRequest: { Task { await model.requestAccess() } },
                                 onOpenSettings: model.openSystemSettings)
            } else if model.media.library.reloadCount == 0 || model.refreshingAccess {
                PaperBackdrop().ignoresSafeArea()
                ProgressView().accessibilityLabel(Text("正在读取相册"))
            } else {
                RouteHost(model: model, pendingDeepLink: model.pendingDeepLink).ignoresSafeArea()
            }
            SceneAdopter { scene in model.adopt(scene) }
                .frame(width: 0, height: 0)
        }
        .overlay(alignment: .top) {
            if model.restoredPendingCount > 0 {
                let notice = String(localized: "上次取消删除的 \(model.restoredPendingCount) 张已放回")
                Text(verbatim: notice)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: .capsule)
                    .padding(8)
                    .allowsHitTesting(false)
                    .onAppear { AccessibilityNotification.Announcement(notice).post() }
            }
        }
        .preferredColorScheme(nightStage ? .dark : .light)
        .task { await model.start() }
        .onOpenURL { url in model.handleOpenURL(url) }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await model.handleForeground() } }
        }
        .alert("无法移到最近删除", isPresented: $model.deleteFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("待删照片仍在队列中，你可以重试或撤销。")
        }
    }

    private var nightStage: Bool {
        if let screen = model.options.screen, ["wheel", "detail", "compare"].contains(screen) { return true }
        return model.media.library.access.canRead && model.nightStage
    }
}
