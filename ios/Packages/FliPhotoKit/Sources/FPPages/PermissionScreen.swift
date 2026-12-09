#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import FPWheel
import SwiftUI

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
        if !access.canRead {
            LibraryMessage(title: Text("把相册变成一本本能翻的书", bundle: .module)) {
                switch access {
                case .notDetermined:
                    note(Text("照片只在这台设备上处理，不会上传。", bundle: .module))
                    StagePill(Text("允许访问相册", bundle: .module), action: onRequest)
                        .accessibilityIdentifier("permission.action")
                case .denied:
                    note(Text("需要相册权限才能生成翻页书。可以在系统设置里打开。", bundle: .module))
                    StagePill(Text("去设置", bundle: .module), action: onOpenSettings)
                        .accessibilityIdentifier("permission.action")
                case .restricted:
                    note(Text("这台设备限制了相册访问。需要相册权限才能生成翻页书。", bundle: .module))
                case .full, .limited:
                    EmptyView()
                }
            }
        }
    }

    private func note(_ text: Text) -> some View {
        text.stageScaledText(StageType.body(size: 16), color: Stage.paper.inkSoft, maximumScale: 2)
    }
}

public struct EmptyLibraryScreen: View {
    let access: LibraryAccess
    let onChooseMore: (() -> Void)?

    public init(access: LibraryAccess, onChooseMore: (() -> Void)? = nil) {
        self.access = access
        self.onChooseMore = onChooseMore
    }

    public var body: some View {
        LibraryMessage(title: Text("相册里还没有照片。", bundle: .module)) {
            if access == .limited, let onChooseMore {
                StagePill(Text("选择更多照片", bundle: .module), action: onChooseMore)
            }
        }
    }
}

private struct LibraryMessage<Details: View>: View {
    let title: Text
    @ViewBuilder var details: () -> Details
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        PaperPage(upright: true) { layout in
            let sideBySide = layout.isLandscapeWindow && !typeSize.isAccessibilitySize
                && layout.pagesContentWidth >= 500
            let gap = max(22, layout.pagesGutter * 1.8)
            let contentLayout = sideBySide
                ? AnyLayout(HStackLayout(spacing: gap))
                : AnyLayout(VStackLayout(spacing: gap))
            let bookWidth = sideBySide ? min(layout.height * 0.43, layout.pagesContentWidth * 0.34) : layout.u(0.54)
            ScrollView {
                contentLayout {
                    ClosedBookView(.blank(year: PhotoCalendar.current.year(Date())), thumbnails: nil)
                        .frame(width: max(1, bookWidth))
                        .rotationEffect(.degrees(-5))
                        .accessibilityHidden(true)
                    VStack(alignment: sideBySide ? .leading : .center, spacing: layout.pagesGutter) {
                        title
                            .stageScaledText(StageType.title(size: 28), color: Stage.paper.ink, maximumScale: 2)
                            .accessibilityAddTraits(.isHeader)
                        details()
                    }
                    .multilineTextAlignment(sideBySide ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(gap)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .frame(width: min(layout.pagesContentWidth, 720))
        }
    }
}
#endif
