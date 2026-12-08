import FPStage
import SwiftUI
import UIKit

@main
struct FliPhotoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .stageOrientation(model.orientation)
                .preferredColorScheme(.light)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Phones: portrait only (screens turn their own content). iPads and unfolded foldables: all.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppModel.shared.orientation.supportedInterfaceOrientations
    }
}

/// Reports the hosting window scene to the model (orientation policy, presenting system sheets),
/// again whenever the window changes size (fold / unfold, split view).
struct SceneAdopter: UIViewRepresentable {
    let onScene: @MainActor (UIWindowScene) -> Void

    func makeUIView(context: Context) -> SceneAdopterView {
        let view = SceneAdopterView()
        view.onScene = onScene
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SceneAdopterView, context: Context) { view.onScene = onScene }

    final class SceneAdopterView: UIView {
        var onScene: (@MainActor (UIWindowScene) -> Void)?
        private var lastSize: CGSize = .zero

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if window?.bounds.size != lastSize { report() }
        }

        private func report() {
            guard let window, let scene = window.windowScene else { return }
            lastSize = window.bounds.size
            onScene?(scene)
        }
    }
}
