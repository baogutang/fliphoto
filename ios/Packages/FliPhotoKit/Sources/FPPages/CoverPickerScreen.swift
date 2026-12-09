#if canImport(UIKit)
import FPCore
import FPMedia
import FPSensory
import FPStage
import FPWheel
import SwiftUI

public struct CoverPickerScreen: View {
    let book: BookCollection
    let bookIndexHint: Int
    let store: AtelierStore
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let onDone: () -> Void

    public init(book: BookCollection, bookIndexHint: Int, store: AtelierStore, thumbnails: ThumbnailLoader,
                sensory: Sensory, onDone: @escaping () -> Void) {
        self.book = book
        self.bookIndexHint = bookIndexHint
        self.store = store
        self.thumbnails = thumbnails
        self.sensory = sensory
        self.onDone = onDone
    }

    public var body: some View {
        CoverPickerEditor(book: book, initial: store.coverConfig(for: book.id, indexHint: bookIndexHint),
                          thumbnails: thumbnails, sensory: sensory, onBack: onDone) { config in
            store.saveCoverConfig(config, for: book.id)
            onDone()
        }
        .id(book.id)
    }
}

private struct CoverPickerEditor: View {
    let book: BookCollection
    let initial: BookCoverConfig
    let thumbnails: ThumbnailLoader
    let sensory: Sensory
    let onBack: () -> Void
    let onSave: (BookCoverConfig) -> Void

    @State private var draft: CoverDraft?
    @State private var choosingPhoto = false

    var body: some View {
        PaperPage(upright: true) { layout in
            ZStack {
                if let draft {
                    mainPage(draft, layout: layout)
                        .accessibilityHidden(choosingPhoto)
                        .allowsHitTesting(!choosingPhoto)
                    if choosingPhoto {
                        customPage(draft, layout: layout)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background { PaperBackdrop() }
                            .transition(.opacity)
                    }
                }
            }
        }
        .onChange(of: book, initial: true) { _, book in
            if draft == nil {
                draft = CoverDraft(book: book, config: initial)
            } else {
                draft?.updateBook(book)
            }
        }
        .onAppear { sensory.haptics.prepare() }
        .accessibilityAction(.escape) {
            if choosingPhoto { showPhotos(false) } else { onBack() }
        }
    }

    private func mainPage(_ draft: CoverDraft, layout: StageLayout) -> some View {
        let width = max(1, layout.pagesContentWidth - 2 * layout.pagesGutter)
        let refreshEnabled = draft.canRefresh(in: book.photos)
        return VStack(spacing: layout.pagesGutter * 0.5) {
            HStack(spacing: 8) {
                PageBackButton(action: onBack)
                    .accessibilityIdentifier("picker.back")
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        StagePill(Text("换一批", bundle: .module), systemImage: "arrow.clockwise", action: refresh)
                            .accessibilityIdentifier("picker.refresh")
                            .disabled(!refreshEnabled)
                            .opacity(refreshEnabled ? 1 : 0.5)
                        StagePill(Text("确认", bundle: .module), action: save)
                            .accessibilityIdentifier("picker.confirm")
                    }
                    .fixedSize()
                    HStack(spacing: 8) {
                        StageIconButton(systemImage: "arrow.clockwise", label: Text("换一批", bundle: .module), action: refresh)
                            .accessibilityIdentifier("picker.refresh")
                            .disabled(!refreshEnabled)
                            .opacity(refreshEnabled ? 1 : 0.5)
                        StageIconButton(systemImage: "checkmark", label: Text("确认", bundle: .module), action: save)
                            .accessibilityIdentifier("picker.confirm")
                    }
                }
            }
            Text("选择封面", bundle: .module)
                .stageScaledText(StageType.title(size: 19), color: Stage.paper.inkSoft)
                .accessibilityAddTraits(.isHeader)

            GeometryReader { proxy in
                let gap = layout.pagesGutter * 0.75
                let swatchRows: CGFloat = width >= stageMinimumHitTarget * 8 ? 1 : 2
                let count = draft.candidates.count + 2
                let rows = CGFloat((count + 1) / 2)
                let availableHeight = proxy.size.height - swatchRows * stageMinimumHitTarget - gap * (rows + 1)
                let fitted = availableHeight / rows * CoverRenderer.faceAspect
                let cell = max(1, min((width - gap) / 2, max(fitted, stageMinimumHitTarget * 1.8)))
                ScrollView {
                    VStack(spacing: gap) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: gap), count: 2), spacing: gap) {
                            ForEach([draft.pinned] + draft.candidates) { photo in
                                cover(photo, draft: draft, size: cell)
                            }
                            customTile(size: cell)
                        }
                        SpineColorPicker(color: draft.spine, width: width) { color in
                            guard color != self.draft?.spine else { return }
                            self.draft?.spine = color
                            sensory.haptics.tapClick()
                        }
                    }
                    .padding(.vertical, gap)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.center, for: .alignment)
            }
        }
        .padding(.top, layout.pagesGutter * 0.5)
        .frame(width: width)
    }

    private func cover(_ photo: Photo, draft: CoverDraft, size: CGFloat) -> some View {
        let title = book.coverTitle(draft.original)
        let isSelected = photo.id == draft.selected.id
        let content = CoverContent(title: title, titleIsNumeral: Int(title) != nil, spine: draft.spine,
                                   photo: photo, thickness: book.pageThicknessScore)
        let label = photo.pageAccessibilityLabel
        return Button {
            self.draft?.select(photo, from: book.photos)
            sensory.haptics.tapClick()
        } label: {
            CoverFaceView(content, thumbnails: thumbnails)
                .frame(width: size, height: size / CoverRenderer.faceAspect)
                .background(Stage.spine(draft.spine).color, in: .rect(cornerRadius: size * 0.06))
                .overlay(alignment: .bottomTrailing) {
                    if isSelected { PageSelectionMark(size: min(30, size * 0.24)).padding(size * 0.08) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("封面：\(title)，\(label)", bundle: .module))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func customTile(size: CGFloat) -> some View {
        Button {
            sensory.haptics.tapClick()
            showPhotos(true)
        } label: {
            VStack(spacing: size * 0.1) {
                Image(systemName: "plus")
                    .font(.system(size: size * 0.25, weight: .medium))
                    .accessibilityHidden(true)
                Text("自定义", bundle: .module)
                    .stageScaledText(StageType.title(size: 13))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(Stage.night.ink.color)
            .frame(width: size, height: size / CoverRenderer.faceAspect)
            .background(Stage.keep.color, in: .rect(cornerRadius: size * 0.06))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func customPage(_ draft: CoverDraft, layout: StageLayout) -> some View {
        VStack(alignment: .leading, spacing: layout.pagesGutter) {
            HStack {
                PageBackButton { showPhotos(false) }
                Text("选一张作封面", bundle: .module)
                    .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                PhotoPickGrid(photos: book.photos, selectedIDs: [draft.selected.id], thumbnails: thumbnails) { photo in
                    self.draft?.select(photo, custom: true, from: book.photos)
                    sensory.haptics.tapClick()
                    showPhotos(false)
                }
            }
        }
        .padding(layout.pagesGutter)
        .frame(width: layout.pagesContentWidth)
    }

    private func refresh() {
        draft?.refresh(from: book.photos)
        sensory.haptics.tapClick()
    }

    private func save() {
        guard let draft else { return }
        sensory.haptics.tapClick()
        onSave(draft.configuration(defaultCover: book.defaultCover))
    }

    private func showPhotos(_ visible: Bool) {
        withAnimation(.easeInOut(duration: Stage.Motion.transitionMin)) { choosingPhoto = visible }
    }
}
#endif
