#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import FPWheel
import SwiftUI

/// Asks for the photo library (Android `PermissionScreen`). The hero is a real `ClosedBookView` of
/// `CoverContent.blank(year:)` (no illustration).
///  - `.notDetermined`: 「把相册变成一本本能翻的书」/「照片只在这台设备上处理，不会上传。」/ 允许访问相册
///    → `onRequest` (the system prompt).
///  - `.denied`: 「需要相册权限才能生成翻页书。可以在系统设置里打开。」/ 去设置 → `onOpenSettings`
///    (`UIApplication.openSettingsURLString`).
///  - `.restricted`: same text without a button (the user cannot change it).
/// `.full` and `.limited` never show this page.
public struct PermissionScreen: View {
    let access: LibraryAccess
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    public init(access: LibraryAccess, onRequest: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        self.access = access
        self.onRequest = onRequest
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        StageLayoutReader { layout in
            VStack(spacing: layout.u(0.06)) {
                Spacer()
                ClosedBookView(.blank(year: PhotoCalendar.current.year(Date())), thumbnails: nil)
                    .frame(width: layout.u(0.41) * 1.3)
                Text("把相册变成一本本能翻的书", bundle: .module)
                    .stageText(StageType.title(size: layout.u(0.06)))
                Group {
                    if access == .notDetermined {
                        Text("照片只在这台设备上处理，不会上传。", bundle: .module)
                    } else {
                        Text("需要相册权限才能生成翻页书。可以在系统设置里打开。", bundle: .module)
                    }
                }
                .stageText(StageType.body(size: layout.u(0.04)), color: Stage.paper.inkSoft)
                .multilineTextAlignment(.center)
                if access == .notDetermined {
                    StagePill(Text("允许访问相册", bundle: .module), action: onRequest)
                } else if access == .denied {
                    StagePill(Text("去设置", bundle: .module), action: onOpenSettings)
                }
                Spacer()
            }
            .padding(.horizontal, layout.u(0.08))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaperBackdrop().ignoresSafeArea())
        }
        .stageAtmosphere(Stage.paper)
    }
}

/// The library is readable but empty (Android `EmptyLibraryScreen`): 「相册里还没有照片。」. With
/// limited access the user may simply have picked nothing: then a 选择更多照片 pill calls
/// [onChooseMore] (the app presents `PhotoKitSource.presentLimitedLibraryPicker`).
public struct EmptyLibraryScreen: View {
    let access: LibraryAccess
    let onChooseMore: (() -> Void)?

    public init(access: LibraryAccess, onChooseMore: (() -> Void)? = nil) {
        self.access = access
        self.onChooseMore = onChooseMore
    }

    public var body: some View {
        StageLayoutReader { layout in
            VStack(spacing: layout.u(0.06)) {
                ClosedBookView(.blank(year: PhotoCalendar.current.year(Date())), thumbnails: nil)
                    .frame(width: layout.u(0.41) * 1.3)
                Text("相册里还没有照片。", bundle: .module)
                    .stageText(StageType.title(size: layout.u(0.05)), color: Stage.paper.inkSoft)
                if access == .limited, let onChooseMore {
                    StagePill(Text("选择更多照片", bundle: .module), action: onChooseMore)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaperBackdrop().ignoresSafeArea())
        }
        .stageAtmosphere(Stage.paper)
    }
}
#endif
