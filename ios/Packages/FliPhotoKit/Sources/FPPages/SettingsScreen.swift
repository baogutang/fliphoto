#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI

public struct SettingsScreen: View {
    let store: AtelierStore
    let library: MediaLibrary
    let thumbnails: ThumbnailLoader
    let appVersion: String
    let onBack: () -> Void
    let onManageLimitedAccess: (() -> Void)?
    let onOpenCleanupStats: (() -> Void)?
    let onOpenRecentlyDeleted: (() -> Void)?

    @State private var creatingBook = false

    public init(store: AtelierStore, library: MediaLibrary, thumbnails: ThumbnailLoader, appVersion: String,
                onBack: @escaping () -> Void, onManageLimitedAccess: (() -> Void)? = nil,
                onOpenCleanupStats: (() -> Void)? = nil, onOpenRecentlyDeleted: (() -> Void)? = nil) {
        self.store = store
        self.library = library
        self.thumbnails = thumbnails
        self.appVersion = appVersion
        self.onBack = onBack
        self.onManageLimitedAccess = onManageLimitedAccess
        self.onOpenCleanupStats = onOpenCleanupStats
        self.onOpenRecentlyDeleted = onOpenRecentlyDeleted
    }

    public var body: some View {
        PaperPage { layout in
            ZStack {
                settings(layout)
                    .accessibilityHidden(creatingBook)
                    .allowsHitTesting(!creatingBook)
                if creatingBook {
                    NewBookPage(photos: library.items, thumbnails: thumbnails, layout: layout, onClose: closeEditor) { title, ids, spine in
                        store.addCustomBook(title: title, photoIDs: ids, spineColor: spine)
                        closeEditor()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { PaperBackdrop() }
                    .transition(.opacity)
                }
            }
        }
        .accessibilityAction(.escape) {
            if creatingBook { closeEditor() } else { onBack() }
        }
    }

    private func settings(_ layout: StageLayout) -> some View {
        let videos = library.items.lazy.filter(\.isVideo).count
        let photos = library.items.count - videos
        let photoCount = String(localized: "\(photos) 张照片", bundle: .module)
        let videoCount = String(localized: "\(videos) 个视频", bundle: .module)
        let gutter = layout.pagesGutter
        let columnWidth = min(layout.width, 640)
        return VStack(alignment: .leading, spacing: 0) {
            PageBackButton(action: onBack)
                .accessibilityIdentifier("settings.back")
                .padding(.horizontal, gutter)
                .frame(width: columnWidth, alignment: .leading)
                .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: gutter * 2) {
                    Text("设置", bundle: .module)
                        .stageScaledText(StageType.title(size: 36), color: Stage.paper.ink, maximumScale: 2)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("settings.title")

                    section(Text("手感", bundle: .module)) {
                        toggle(Text("声音", bundle: .module), hint: Text("翻页、开合书本的声音", bundle: .module),
                               identifier: "settings.sound",
                               isOn: Binding(get: { store.soundEnabled }, set: { store.setSoundEnabled($0) }))
                        toggle(Text("触感", bundle: .module), hint: Text("转动、翻页时的轻微震动", bundle: .module),
                               identifier: "settings.haptics",
                               isOn: Binding(get: { store.hapticsEnabled }, set: { store.setHapticsEnabled($0) }))
                    }

                    section(Text("原图", bundle: .module)) {
                        toggle(Text("放大时下载 iCloud 原图", bundle: .module),
                               hint: Text("下载由系统照片服务完成。关闭后，放大时仅使用本机已有的版本。", bundle: .module),
                               identifier: "settings.icloud",
                               isOn: Binding(get: { store.iCloudOriginalsEnabled }, set: { store.setICloudOriginalsEnabled($0) }))
                    }

                    if onOpenCleanupStats != nil || onOpenRecentlyDeleted != nil {
                        section(Text("清理", bundle: .module)) {
                            if let onOpenCleanupStats {
                                StagePill(Text("清理记录", bundle: .module), systemImage: "chart.bar.xaxis",
                                          action: onOpenCleanupStats)
                                    .accessibilityIdentifier("settings.cleanupstats")
                            }
                            if let onOpenRecentlyDeleted {
                                StagePill(Text("最近删除", bundle: .module), systemImage: "trash",
                                          action: onOpenRecentlyDeleted)
                                    .accessibilityIdentifier("settings.recentlydeleted")
                            }
                        }
                    }

                    section(Text("相册", bundle: .module)) {
                        Text("\(photoCount) · \(videoCount)", bundle: .module)
                            .stageScaledText(StageType.body(size: 16), color: Stage.paper.ink, maximumScale: 2)
                        if library.access == .limited, let onManageLimitedAccess {
                            StagePill(Text("选择可访问的照片", bundle: .module), action: onManageLimitedAccess)
                        }
                        note(Text("桌面小组件：长按主屏幕 → 添加小组件 → FliPhoto", bundle: .module))
                    }

                    section(Text("我的翻页书", bundle: .module)) {
                        if store.customBooks.isEmpty {
                            note(Text("还没有自己的书。", bundle: .module))
                        } else {
                            ForEach(store.customBooks) { book in
                                CustomBookRow(book: book) { store.deleteCustomBook(id: book.id) }
                            }
                            note(Text("删除一本书只删除这本书的设置，照片都还在。", bundle: .module))
                        }
                        StagePill(Text("新建", bundle: .module), systemImage: "plus") {
                            withAnimation(.easeInOut(duration: Stage.Motion.transitionMin)) { creatingBook = true }
                        }
                        .accessibilityIdentifier("settings.newbook")
                        .disabled(library.items.isEmpty)
                        .opacity(library.items.isEmpty ? 0.5 : 1)
                    }

                    section(Text("关于", bundle: .module)) {
                        if !appVersion.isEmpty {
                            Text("版本 \(appVersion)", bundle: .module)
                                .stageScaledText(StageType.body(size: 16), color: Stage.paper.ink, maximumScale: 2)
                        }
                        note(Text("开源协议 GPL-3.0", bundle: .module))
                        note(Text("所有处理都在这台设备上完成。FliPhoto 自己不联网。", bundle: .module))
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.top, gutter * 0.5)
                .padding(.bottom, gutter * 2)
                .frame(width: columnWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, gutter * 0.5)
    }

    private func section<Content: View>(_ title: Text, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title
                .stageScaledText(StageType.title(size: 22), color: Stage.paper.ink, maximumScale: 2)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: Text) -> some View {
        text.stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
    }

    private func toggle(_ title: Text, hint: Text, identifier: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                title.stageScaledText(StageType.title(size: 17), color: Stage.paper.ink, maximumScale: 2)
                note(hint)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Stage.spineDeep(.meadow).color)
        .frame(minHeight: stageMinimumHitTarget)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityHint(hint)
    }

    private func closeEditor() {
        withAnimation(.easeInOut(duration: Stage.Motion.transitionMin)) { creatingBook = false }
    }
}

private struct CustomBookRow: View {
    let book: CustomBookRecord
    let onDelete: () -> Void

    @State private var confirmation = BookDeletionConfirmation()

    var body: some View {
        let armed = confirmation.deadline != nil
        HStack(spacing: 10) {
            Circle()
                .fill(Stage.spine(book.spineColor).color)
                .frame(width: 13, height: 13)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: book.title)
                    .stageScaledText(StageType.title(size: 17), color: Stage.paper.ink, maximumScale: 2)
                Text("\(book.photoIDs.count) 项", bundle: .module)
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            StagePill(armed ? Text("确认删除", bundle: .module) : Text("删除", bundle: .module),
                      ink: Stage.spineDeep(.vermilion)) {
                if confirmation.tap(at: .now) { onDelete() }
            }
            .accessibilityLabel(armed ? Text("确认删除「\(book.title)」", bundle: .module)
                                : Text("删除「\(book.title)」", bundle: .module))
            .accessibilityHint(armed ? Text("再次轻点以删除这本书。", bundle: .module)
                                : Text("请在 4 秒内再次轻点以确认。", bundle: .module))
        }
        .task(id: confirmation.deadline) {
            guard let deadline = confirmation.deadline else { return }
            try? await ContinuousClock().sleep(until: deadline)
            if !Task.isCancelled { confirmation.expire(at: .now) }
        }
    }
}

private struct NewBookPage: View {
    let photos: [Photo]
    let thumbnails: ThumbnailLoader
    let layout: StageLayout
    let onClose: () -> Void
    let onSave: (String, [String], BookSpineColor) -> Void

    @State private var title = ""
    @State private var spine = BookSpineColor.iris
    @State private var selected: Set<String> = []
    @FocusState private var editingTitle: Bool

    var body: some View {
        let gutter = layout.pagesGutter
        let width = min(layout.width, 640)
        VStack(alignment: .leading, spacing: gutter) {
            HStack {
                StageIconButton(systemImage: "xmark", label: Text("关闭", bundle: .module), action: onClose)
                Spacer()
                StagePill(Text("保存", bundle: .module)) {
                    let ids = photos.compactMap { selected.contains($0.id) ? $0.id : nil }
                    guard !ids.isEmpty else { return }
                    editingTitle = false
                    onSave(title, ids, spine)
                }
                .disabled(selected.isEmpty)
                .opacity(selected.isEmpty ? 0.5 : 1)
            }
            .padding(.horizontal, gutter)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: gutter) {
                    Text("新建翻页书", bundle: .module)
                        .stageScaledText(StageType.title(size: 30), color: Stage.paper.ink, maximumScale: 2)
                        .accessibilityAddTraits(.isHeader)

                    TextField(text: $title) { Text("给这本书起个名字", bundle: .module) }
                        .focused($editingTitle)
                        .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink, maximumScale: 2)
                        .submitLabel(.done)
                        .accessibilityLabel(Text("书名", bundle: .module))
                        .onSubmit { editingTitle = false }
                        .onChange(of: title) { _, name in
                            if name.count > 12 { title = String(name.prefix(12)) }
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { Rectangle().fill(Stage.pageGridLine.color).frame(height: 1) }

                    SpineColorPicker(color: spine, width: width - 2 * gutter) { spine = $0 }

                    Group {
                        if selected.isEmpty {
                            Text("选照片", bundle: .module)
                        } else {
                            Text("选照片 · 已选 \(selected.count) 项", bundle: .module)
                        }
                    }
                    .stageScaledText(StageType.title(size: 16), color: Stage.paper.inkSoft, maximumScale: 2)
                    .accessibilityAddTraits(.isHeader)

                    PhotoPickGrid(photos: photos, selectedIDs: selected, thumbnails: thumbnails) { photo in
                        if selected.remove(photo.id) == nil { selected.insert(photo.id) }
                    }
                }
                .padding(.horizontal, gutter)
                .frame(width: width, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, gutter * 0.5)
        .onChange(of: photos) { _, current in selected.formIntersection(current.map(\.id)) }
    }
}
#endif
