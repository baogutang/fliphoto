#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI

/// Frame of the cleanup work pages (Android `CleanupPaperPage`): back, title and the page's fixed
/// top area in the reading column, the grid below across the page (it centres itself), and the
/// review bar floating at the bottom.
struct CleanupWorkPage<Header: View, Content: View, Footer: View>: View {
    let title: Text
    let backIdentifier: String
    let onBack: () -> Void
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: (StageLayout) -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        PaperPage(upright: true) { layout in
            let gutter = layout.pagesGutter
            let column = layout.cleanupColumnWidth
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    PageBackButton(action: onBack)
                        .accessibilityIdentifier(backIdentifier)
                    title
                        .stageScaledText(StageType.title(size: 32), color: Stage.paper.ink, maximumScale: 1.6)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(backIdentifier.replacingOccurrences(of: ".back", with: ".title"))
                    header()
                }
                .padding(.horizontal, gutter)
                .frame(width: column, alignment: .leading)
                .frame(maxWidth: .infinity)
                content(layout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            // Pinned to the top even when there is no content (an empty review page).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, gutter * 0.5)
            .overlay(alignment: .bottom) {
                footer()
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
                    .frame(maxWidth: min(column, 560))
            }
        }
        .accessibilityAction(.escape, onBack)
    }
}

extension StageLayout {
    /// An iPad (or any width that is not a phone's): the cleanup pages widen their column, enlarge
    /// their thumbnails and keep their main buttons short.
    var cleanupRegular: Bool { sizeClass != .phone }

    /// The cleanup pages' column: the pages' reading width on a phone; on an iPad about 900–1000 pt,
    /// at least 40 pt from each side.
    var cleanupColumnWidth: CGFloat {
        guard cleanupRegular else { return pagesContentWidth }
        let margin: CGFloat = 40
        let room: CGFloat = width - 2 * margin
        let wide: CGFloat = max(room, pagesContentWidth)
        return min(wide, 980)
    }

    /// How wide the thumbnails of a cleanup grid are kept ([CleanupRules.cellTarget(dense:regular:)]).
    func cleanupCellTarget(dense: Bool) -> CGFloat { CleanupRules.cellTarget(dense: dense, regular: cleanupRegular) }

    /// The width a cleanup grid lays its thumbnails out in.
    var cleanupGridWidth: CGFloat { max(1, cleanupColumnWidth - 2 * pagesGutter) }
}

/// A page's main button (按建议勾选, 选中 30 天前的截图, 移到最近删除): the column's width on a phone, at
/// most 420 pt elsewhere, lined up with the title.
struct CleanupMainButton: ViewModifier {
    var alignment: Alignment = .leading
    @Environment(\.stageLayout) private var layout

    func body(content: Content) -> some View {
        let limit: CGFloat = layout.cleanupRegular ? 420 : .infinity
        return content
            .frame(maxWidth: limit)
            .frame(maxWidth: .infinity, alignment: alignment)
    }
}

extension View {
    func cleanupMainButton(alignment: Alignment = .leading) -> some View {
        modifier(CleanupMainButton(alignment: alignment))
    }
}

/// Running text under a page title (Android `PageHint`).
struct CleanupHint: View {
    let text: Text

    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 1.8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum CleanupText {
    static func empty(_ category: CleanupCategory) -> Text {
        switch category {
        case .all: Text("相册里还没有照片或视频", bundle: .module)
        case .similar: Text("没有找到相似照片", bundle: .module)
        case .screenshots: Text("没有找到截图", bundle: .module)
        case .longVideos: Text("没有 60 秒及以上的视频", bundle: .module)
        case .largeFiles: Text("没有 20 MB 及以上的文件", bundle: .module)
        case .bursts: Text("没有找到连拍照片", bundle: .module)
        }
    }

    static func source(_ source: CleanupSource) -> String {
        switch source {
        case .similar: String(localized: "相似照片", bundle: .module)
        case .bursts: String(localized: "连拍", bundle: .module)
        case .screenshots: String(localized: "截图", bundle: .module)
        case .longVideos: String(localized: "长视频", bundle: .module)
        case .largeFiles: String(localized: "大文件", bundle: .module)
        case .oneByOne: String(localized: "逐张", bundle: .module)
        }
    }

    static func itemCount(_ count: Int) -> String { String(localized: "\(count) 项", bundle: .module) }

    /// "date · size · state" for VoiceOver.
    static func label(_ photo: Photo, size: Int64?, extra: String?, state: String?) -> String {
        var parts = [photo.date.formatted(date: .abbreviated, time: .omitted)]
        if let extra { parts.append(extra) }
        else if let size { parts.append(StageFormat.bytes(size, decimal: true)) }
        if let state { parts.append(state) }
        return parts.joined(separator: " · ")
    }

    static var pendingState: String { String(localized: "待删", bundle: .module) }
}

// MARK: - A: similar photos and bursts by group

/// Page A: similar photos or bursts, one block per group with all its photos on screen (Android
/// `CleanupGroupsPage`). Every group shows what the keep rule suggests (corner badges) but nothing is
/// picked on entry: the top button picks the suggestion of the whole page, and undoing it takes back
/// only what it picked; a tap on a photo picks or unpicks just that one, and that choice is the
/// user's from then on. A group with nothing left to keep turns its header red.
public struct CleanupGroupsScreen: View {
    let category: CleanupCategory
    let scope: CleanupScope
    let scopePhotos: [Photo]
    let bookTitle: String?
    let catalog: CleanupCatalog
    let store: AtelierStore
    let media: MediaServices
    let active: Bool
    let onBack: () -> Void
    let onReview: () -> Void
    let onCompare: (SuggestedGroup) -> Void
    let onPreview: (Photo) -> Void

    /// [scope]: the whole library, or a month, a year or a book ([scopePhotos] its photos, [bookTitle]
    /// its book's name) whose groups are cut down to it.
    public init(category: CleanupCategory, scope: CleanupScope = .all, scopePhotos: [Photo] = [],
                bookTitle: String? = nil, catalog: CleanupCatalog, store: AtelierStore, media: MediaServices,
                active: Bool, onBack: @escaping () -> Void, onReview: @escaping () -> Void,
                onCompare: @escaping (SuggestedGroup) -> Void, onPreview: @escaping (Photo) -> Void) {
        self.category = category
        self.scope = scope
        self.scopePhotos = scopePhotos
        self.bookTitle = bookTitle
        self.catalog = catalog
        self.store = store
        self.media = media
        self.active = active
        self.onBack = onBack
        self.onReview = onReview
        self.onCompare = onCompare
        self.onPreview = onPreview
    }

    private var source: CleanupSource { CleanupSource(category) }

    public var body: some View {
        let queue = media.deleteQueue
        let pending = queue.pendingIDs
        let data = catalog.grouped(category, in: scope, photos: scopePhotos)
        CleanupWorkPage(title: Text(verbatim: CleanupScopeText.kindTitle(category, scope: scope, bookTitle: bookTitle)),
                        backIdentifier: "groups.back", onBack: onBack) {
            if let data, !data.groups.isEmpty {
                CleanupHint(Text("已为每组挑出建议保留的一张，点照片可以改。", bundle: .module))
                topButton(data, pending: pending)
                    .padding(.top, 4)
            } else if data == nil {
                CleanupHint(Text("正在查找", bundle: .module))
            } else {
                CleanupHint(CleanupText.empty(category))
            }
        } content: { layout in
            if let data, !data.groups.isEmpty {
                grid(data, pending: pending, layout: layout)
            }
        } footer: {
            CleanupReviewBar(count: queue.count, bytes: queue.pendingBytes, active: active,
                             tipSeen: store.markTipSeen, onTipShown: { store.markMarkTipSeen() }, onReview: onReview)
        }
        .task(id: media.library.revision) { catalog.prepare() }
        .task(id: data?.groups.count) {
            guard let data else { return }
            media.sizes.prefetch(data.groups.flatMap { $0.photos.map(\.id) })
        }
    }

    /// Favourites right now among the page's photos (the suggestion may lag a fresh favourite).
    private func favorites(_ data: GroupedCleanup) -> Set<String> {
        let library = media.library
        var ids: Set<String> = []
        for group in data.groups {
            for photo in group.photos where (library.photo(id: photo.id) ?? photo).isFavorite { ids.insert(photo.id) }
        }
        return ids
    }

    @ViewBuilder
    private func topButton(_ data: GroupedCleanup, pending: Set<String>) -> some View {
        let batch = catalog.batch(for: category, in: scope)
        let picksNow = CleanupRules.suggestedPicks(data, pending: pending, favorites: favorites(data),
                                                   covers: catalog.coverIDs)
        let bytes = CleanupRules.basketTotals(picksNow.map { media.sizes.size(of: $0.id) }).bytes
        if batch.undoable(pending: pending) {
            StageWidePill(Text("撤销按建议勾选", bundle: .module), fill: Stage.paper.chromeFill, ink: Stage.paper.ink) {
                let queue = media.deleteQueue
                queue.unmarkAll(batch.undo(pending: queue.pendingIDs))
                catalog.setBatch(SuggestionBatch(), for: category, in: scope)
            }
            .stageChromeShadow(Stage.paper)
            .cleanupMainButton()
            .accessibilityIdentifier("groups.adopt")
        } else if picksNow.isEmpty {
            StageWidePill(Text("建议删的都已勾选", bundle: .module), fill: Stage.paper.chromeFill, ink: Stage.paper.ink) {}
                .opacity(0.45)
                .disabled(true)
                .cleanupMainButton()
                .accessibilityIdentifier("groups.adopt")
        } else {
            StageWidePill(Text("按建议勾选（\(picksNow.count) 张 · 约 \(StageFormat.bytes(bytes, decimal: true))）", bundle: .module),
                          fill: Stage.keep, ink: StageColor.white) {
                adopt(data)
            }
            .cleanupMainButton()
            .accessibilityIdentifier("groups.adopt")
        }
    }

    /// Read again at the tap: nothing that is a favourite or a cover right now is picked.
    private func adopt(_ data: GroupedCleanup) {
        let queue = media.deleteQueue
        let fresh = CleanupRules.suggestedPicks(data, pending: queue.pendingIDs, favorites: favorites(data),
                                                covers: catalog.coverIDs)
        let result = catalog.batch(for: category, in: scope).adopt(fresh.map(\.id), pending: queue.pendingIDs)
        let picked = Set(result.picks)
        queue.markAll(fresh.filter { picked.contains($0.id) }, source: source)
        catalog.setBatch(result.batch, for: category, in: scope)
    }

    private func grid(_ data: GroupedCleanup, pending: Set<String>, layout: StageLayout) -> some View {
        let suggested = data.suggested
        let open = suggested.contains { !pending.contains($0.id) }
        let undoable = catalog.batch(for: category, in: scope).undoable(pending: pending)
        // The suggestion counts as taken while the button's picks stand, or once all of it is picked.
        let adopted = undoable || (!suggested.isEmpty && !open)
        var keep: [String: KeepReason] = [:]
        for group in data.groups { keep.merge(group.suggestion.keep) { first, _ in first } }
        let sections = data.groups.enumerated().map { index, group in
            PickGridSection(id: group.id, header: header(group, index: index, pending: pending), photos: group.photos)
        }
        let config = PickGridConfig(target: layout.cleanupCellTarget(dense: false), minimumColumns: 3,
                                    allowsDragPick: false, topInset: 4, bottomInset: 120, sectionSpacing: 14,
                                    contentWidth: layout.cleanupGridWidth, identifier: "groups.grid")
        let sizes = media.sizes
        return CleanupPickGrid(
            sections: sections, pending: pending, thumbnails: media.thumbnails, config: config,
            look: { photo, picked in
                let badge: PickBadge?
                if picked {
                    badge = .pending
                } else if let reason = keep[photo.id] {
                    badge = .keep(reason)
                } else if adopted {
                    badge = nil
                } else {
                    badge = .suggested
                }
                return PickLook(badge: badge, label: CleanupText.label(photo, size: sizes.size(of: photo.id), extra: nil,
                                                                       state: badge?.text))
            },
            onTap: { toggle($0) },
            onPreview: { onPreview($0) }
        )
    }

    private func toggle(_ photo: Photo) {
        catalog.touched(photo.id)
        let queue = media.deleteQueue
        if queue.contains(photo.id) { queue.unmark(photo.id) } else { queue.mark(photo, source: source) }
    }

    private func header(_ group: SuggestedGroup, index: Int, pending: Set<String>) -> AnyView {
        let total = group.photos.count
        let deleted = group.photos.filter { pending.contains($0.id) }.count
        let kept = total - deleted
        let head = category == .bursts
            ? String(localized: "\(total) 张连拍", bundle: .module)
            : String(localized: "\(total) 张相似", bundle: .module)
        let split = String(localized: "留 \(kept) 删 \(deleted)", bundle: .module)
        let noneKept = kept == 0
        return AnyView(
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(head) · \(split)")
                        .stageScaledText(StageType.title(size: 17), color: noneKept ? Stage.delete : Stage.paper.ink,
                                         maximumScale: 1.6)
                    if noneKept {
                        Text("这组一张都不留", bundle: .module)
                            .stageScaledText(StageType.body(size: 13), color: Stage.delete, maximumScale: 1.6)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                StagePill(Text("放大对比", bundle: .module), height: 36) { onCompare(group) }
                    .accessibilityIdentifier("groups.compare.\(index)")
            }
            .padding(.top, index == 0 ? 0 : 8)
            .padding(.bottom, 4)
            .padding(.horizontal, 2)
            .stageAtmosphere(Stage.paper)
            .environment(\.colorScheme, .light)
        )
    }
}

// MARK: - B: screenshots, long videos, large files

/// Page B: screenshots (by month), long videos and large files (largest first) as a grid where
/// nothing is picked on entry (Android `CleanupGridPage`). A tap picks or unpicks; touch and hold
/// shows the photo; hold, then drag (or click and drag with a trackpad), picks or unpicks
/// everything between. Screenshots also offer "older than 30 days" and a whole month at a time;
/// neither picks favourites.
public struct CleanupGridScreen: View {
    let category: CleanupCategory
    let scope: CleanupScope
    let scopePhotos: [Photo]?
    let bookTitle: String?
    let store: AtelierStore
    let media: MediaServices
    let active: Bool
    let onBack: () -> Void
    let onReview: () -> Void
    let onPreview: (Photo) -> Void

    @State private var sections: [GridSection]?
    @State private var old: [Photo] = []

    /// [scope]: the whole library ([scopePhotos] nil), or a month, a year or a book with its photos.
    /// Within one month the screenshots' quick pick takes the whole month instead of the 30-day rule.
    public init(category: CleanupCategory, scope: CleanupScope = .all, scopePhotos: [Photo]? = nil,
                bookTitle: String? = nil, store: AtelierStore, media: MediaServices, active: Bool,
                onBack: @escaping () -> Void, onReview: @escaping () -> Void, onPreview: @escaping (Photo) -> Void) {
        self.category = category
        self.scope = scope
        self.scopePhotos = scopePhotos
        self.bookTitle = bookTitle
        self.store = store
        self.media = media
        self.active = active
        self.onBack = onBack
        self.onReview = onReview
        self.onPreview = onPreview
    }

    private var source: CleanupSource { CleanupSource(category) }
    private var screenshots: Bool { category == .screenshots }

    public var body: some View {
        let queue = media.deleteQueue
        let pending = queue.pendingIDs
        CleanupWorkPage(title: Text(verbatim: CleanupScopeText.kindTitle(category, scope: scope, bookTitle: bookTitle)),
                        backIdentifier: "grid.back", onBack: onBack) {
            if let sections, !sections.isEmpty {
                let tip = String(localized: "点一下勾选，按住看大图，按住后拖动可以连续勾选。", bundle: .module)
                if screenshots {
                    CleanupHint(Text(verbatim: tip))
                    oldButton(pending: pending).padding(.top, 4)
                } else {
                    CleanupHint(Text("从大到小排列。\(tip)", bundle: .module))
                }
            } else if sections == nil {
                CleanupHint(Text("正在查找", bundle: .module))
            } else {
                CleanupHint(CleanupText.empty(category))
            }
        } content: { layout in
            if let sections, !sections.isEmpty {
                grid(sections, pending: pending, layout: layout)
            }
        } footer: {
            CleanupReviewBar(count: queue.count, bytes: queue.pendingBytes, active: active,
                             tipSeen: store.markTipSeen, onTipShown: { store.markMarkTipSeen() }, onReview: onReview)
        }
        .task(id: LoadKey(revision: media.library.revision, scope: scope, count: scopePhotos?.count)) { await load() }
    }

    private struct LoadKey: Hashable {
        let revision: Int
        let scope: CleanupScope
        let count: Int?
    }

    private func load() async {
        let items = scopePhotos ?? media.library.items
        let category = category
        let scope = scope
        let candidates: [Photo] = switch category {
        case .screenshots, .longVideos: items.filter { category.matches($0) }
        default: items
        }
        let sizes: [String: Int64] = category == .screenshots ? [:] : await media.sizes.resolveKnown(candidates.map(\.id))
        guard !Task.isCancelled else { return }
        let made = await Task.detached(priority: .userInitiated) {
            let matched = candidates.filter { category.matches($0, byteSize: sizes[$0.id]) }
            let sections = CleanupRules.gridSections(category, items: matched, sizes: sizes)
            let old = category == .screenshots ? CleanupRules.screenshotQuickPicks(matched, scope: scope, now: Date()) : []
            return (sections, old)
        }.value
        guard !Task.isCancelled else { return }
        sections = made.0
        old = made.1
    }

    /// The screenshots' quick pick: older than 30 days, or within one month the whole month.
    @ViewBuilder
    private func oldButton(pending: Set<String>) -> some View {
        let allPicked = !old.isEmpty && old.allSatisfy { pending.contains($0.id) }
        let month = scope.isMonth
        if old.isEmpty {
            StageWidePill(month ? Text("本月的截图都已收藏", bundle: .module) : Text("没有 30 天前的截图", bundle: .module),
                          fill: Stage.paper.chromeFill, ink: Stage.paper.ink) {}
                .opacity(0.45)
                .disabled(true)
                .cleanupMainButton()
                .accessibilityIdentifier("grid.old")
        } else if allPicked {
            StageWidePill(month ? Text("取消选中本月截图", bundle: .module) : Text("取消选中 30 天前的截图", bundle: .module),
                          fill: Stage.paper.chromeFill, ink: Stage.paper.ink) {
                media.deleteQueue.unmarkAll(Set(old.map(\.id)))
            }
            .stageChromeShadow(Stage.paper)
            .cleanupMainButton()
            .accessibilityIdentifier("grid.old")
        } else {
            StageWidePill(month ? Text("选中本月截图（跳过收藏）", bundle: .module)
                                : Text("选中 30 天前的截图（\(old.count) 张）", bundle: .module),
                          fill: Stage.keep, ink: StageColor.white) {
                let library = media.library
                media.deleteQueue.markAll(old.filter { !(library.photo(id: $0.id) ?? $0).isFavorite }, source: source)
            }
            .cleanupMainButton()
            .accessibilityIdentifier("grid.old")
        }
    }

    private func isFavorite(_ photo: Photo) -> Bool { (media.library.photo(id: photo.id) ?? photo).isFavorite }

    private func grid(_ sections: [GridSection], pending: Set<String>, layout: StageLayout) -> some View {
        let config = PickGridConfig(
            target: layout.cleanupCellTarget(dense: screenshots),
            minimumColumns: screenshots && !layout.cleanupRegular ? 4 : 3, allowsDragPick: true, topInset: 8,
            bottomInset: 120, sectionSpacing: 6, contentWidth: layout.cleanupGridWidth, identifier: "grid.grid")
        let gridSections = sections.enumerated().map { index, section in
            PickGridSection(id: section.month?.key ?? "all-\(index)",
                            header: section.month.map { monthHeader($0, photos: section.photos, pending: pending) },
                            photos: section.photos)
        }
        let sizes = media.sizes
        let screenshots = screenshots
        let library = media.library
        return CleanupPickGrid(
            sections: gridSections, pending: pending, thumbnails: media.thumbnails, config: config,
            look: { photo, picked in
                let current = library.photo(id: photo.id) ?? photo
                let caption = screenshots ? nil : Self.caption(photo, size: sizes.size(of: photo.id))
                return PickLook(caption: caption, favorite: current.isFavorite,
                                label: CleanupText.label(photo, size: sizes.size(of: photo.id), extra: caption,
                                                         state: picked ? CleanupText.pendingState : nil))
            },
            onTap: { toggle($0) },
            onPreview: { onPreview($0) },
            onDragPick: { pick, unpick in
                let queue = media.deleteQueue
                if !pick.isEmpty { queue.markAll(pick, source: source) }
                if !unpick.isEmpty { queue.unmarkAll(Set(unpick.map(\.id))) }
            },
            skipsDragPick: { isFavorite($0) }
        )
    }

    /// "1:23 · 45 MB" for videos, the size for other files.
    static func caption(_ photo: Photo, size: Int64?) -> String? {
        var parts: [String] = []
        if photo.isVideo, photo.duration.isFinite, photo.duration < Double(Int.max) {
            parts.append(StageFormat.duration(photo.duration))
        }
        if let size { parts.append(StageFormat.bytes(size, decimal: true)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func toggle(_ photo: Photo) {
        let queue = media.deleteQueue
        if queue.contains(photo.id) { queue.unmark(photo.id) } else { queue.mark(photo, source: source) }
    }

    private func monthHeader(_ month: CleaningMonth, photos: [Photo], pending: Set<String>) -> AnyView {
        let pickable = photos.filter { !isFavorite($0) }
        let monthPicked = !pickable.isEmpty && pickable.allSatisfy { pending.contains($0.id) }
        var components = DateComponents()
        components.year = month.year
        components.month = month.month
        components.day = 1
        let date = Calendar(identifier: .gregorian).date(from: components) ?? Date()
        let title = date.formatted(.dateTime.year().month(.wide))
        return AnyView(
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .stageScaledText(StageType.title(size: 18), color: Stage.paper.ink, maximumScale: 1.6)
                    Text(verbatim: CleanupText.itemCount(photos.count))
                        .stageScaledText(StageType.body(size: 13), color: Stage.paper.inkSoft, maximumScale: 1.6)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !pickable.isEmpty {
                    Group {
                        if monthPicked {
                            StagePill(Text("取消本月", bundle: .module), height: 36) {
                                media.deleteQueue.unmarkAll(Set(photos.map(\.id)))
                            }
                        } else {
                            StagePill(Text("全选本月", bundle: .module), height: 36) {
                                media.deleteQueue.markAll(pickable, source: source)
                            }
                        }
                    }
                    .accessibilityIdentifier("grid.month.\(month.key)")
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 2)
            .padding(.horizontal, 2)
            .stageAtmosphere(Stage.paper)
            .environment(\.colorScheme, .light)
        )
    }
}

// MARK: - C: the review page

/// Page C, the only place that sends anything to the system (Android `CleanupBasketPage`): every
/// pending item, by where it was picked. A tap takes a photo out (it stays on the page, dimmed out
/// of the picks, until the page is left, so a second tap puts it back). The main button moves the
/// picks to Recently Deleted in batches; "clear all" asks first.
public struct CleanupBasketScreen: View {
    let store: AtelierStore
    let media: MediaServices
    let onBack: () -> Void
    let onCommit: () -> Void
    let onPreview: (Photo, CleanupSource) -> Void
    let onTouched: (String) -> Void

    @State private var listed: [Photo] = []
    @State private var sourceByID: [String: CleanupSource] = [:]
    @State private var asking = false

    /// [onTouched]: a photo was taken out or put back by hand ("select suggested" leaves it be).
    public init(store: AtelierStore, media: MediaServices, onBack: @escaping () -> Void,
                onCommit: @escaping () -> Void, onPreview: @escaping (Photo, CleanupSource) -> Void,
                onTouched: @escaping (String) -> Void = { _ in }) {
        self.store = store
        self.media = media
        self.onBack = onBack
        self.onCommit = onCommit
        self.onPreview = onPreview
        self.onTouched = onTouched
    }

    public var body: some View {
        let queue = media.deleteQueue
        let deleter = media.deleter
        let pending = queue.pendingIDs
        let library = media.library
        // Moved to Recently Deleted, or gone from the library: off the page.
        let shown = listed.filter { photo in
            !queue.settledIDs.contains(photo.id) && (library.reloadCount == 0 || library.photo(id: photo.id) != nil)
        }
        ZStack {
            CleanupWorkPage(title: Text("复核待删", bundle: .module), backIdentifier: "review.back", onBack: onBack) {
                Text("确认后会移到系统相册的最近删除，30 天内可以恢复。FliPhoto 没有永久删除。", bundle: .module)
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.ink, maximumScale: 1.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Stage.paper.chromeFill.color, in: .rect(cornerRadius: 16))
                    .accessibilityIdentifier("review.explain")
                if shown.isEmpty {
                    VStack(spacing: 6) {
                        reportText(deleter.report)
                        emptyText
                    }
                    .padding(.top, 22)
                    .frame(maxWidth: .infinity)
                } else {
                    CleanupHint(Text("点一张可以移出待删，再点一下放回。", bundle: .module))
                        .padding(.top, 4)
                }
            } content: { layout in
                if !shown.isEmpty {
                    grid(shown, pending: pending, layout: layout, running: deleter.running)
                }
            } footer: {
                if !shown.isEmpty { actions(count: queue.count, bytes: queue.pendingBytes) }
            }
            if asking {
                CleanupQuestion(
                    title: Text("清空全部 \(queue.count) 项待删？", bundle: .module),
                    message: Text("照片不会被删除，只是不再勾选。", bundle: .module),
                    primary: Text("清空", bundle: .module),
                    secondary: Text("取消", bundle: .module),
                    primaryFill: Stage.delete,
                    identifier: "review.clearQuestion",
                    onPrimary: {
                        media.deleteQueue.clear()
                        asking = false
                    },
                    onSecondary: { asking = false },
                    onDismiss: { asking = false }
                )
            }
        }
        .onChange(of: queue.pending, initial: true) { _, now in absorb(now) }
        .task(id: listed.count) { media.sizes.prefetch(listed.map(\.id)) }
    }

    /// Everything pending on entry plus anything picked since; a photo taken out and put back
    /// keeps the section it was picked in.
    private func absorb(_ pending: [Photo]) {
        let queue = media.deleteQueue
        var known = Set(listed.map(\.id))
        var added: [Photo] = []
        for photo in pending where !known.contains(photo.id) {
            known.insert(photo.id)
            added.append(photo)
        }
        if !added.isEmpty { listed.append(contentsOf: added) }
        for photo in pending where sourceByID[photo.id] == nil {
            sourceByID[photo.id] = queue.source(of: photo.id)
        }
    }

    private func source(of photo: Photo) -> CleanupSource { sourceByID[photo.id] ?? .oneByOne }

    @ViewBuilder private var emptyText: some View {
        Text("没有待删的照片", bundle: .module)
            .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink, maximumScale: 1.6)
            .accessibilityIdentifier("review.empty")
        Text("在各个清理页面点照片就能勾选。", bundle: .module)
            .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 1.6)
            .multilineTextAlignment(.center)
    }

    /// What the last commit did: moved and freed, what is still pending, what had gone.
    @ViewBuilder private func reportText(_ report: CommitReport?) -> some View {
        if let report {
            let lines = Self.reportLines(report)
            if !lines.isEmpty {
                Text(verbatim: lines.joined(separator: "\n"))
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.ink, maximumScale: 1.6)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.report")
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    static func reportLines(_ report: CommitReport) -> [String] {
        var lines: [String] = []
        if report.dropped > 0 {
            lines.append(String(localized: "\(report.dropped) 项已不在相册里，已从待删里拿掉", bundle: .module))
        }
        if report.moved > 0 {
            let bytes = StageFormat.bytes(report.movedBytes, decimal: true)
            lines.append(String(localized: "已把 \(report.moved) 项移到最近删除，腾出约 \(bytes)。30 天内可以在系统相册里恢复。", bundle: .module))
        }
        if report.left > 0 {
            lines.append(String(localized: "还有 \(report.left) 项没有移走，仍在待删里。", bundle: .module))
        }
        if report.failed {
            lines.append(String(localized: "无法完成移到最近删除，已保留待删标记。", bundle: .module))
        }
        return lines
    }

    private func grid(_ shown: [Photo], pending: Set<String>, layout: StageLayout, running: Bool) -> some View {
        let config = PickGridConfig(target: layout.cleanupCellTarget(dense: true),
                                    minimumColumns: layout.cleanupRegular ? 3 : 4, allowsDragPick: false,
                                    topInset: 4, bottomInset: 210, sectionSpacing: 6,
                                    contentWidth: layout.cleanupGridWidth, identifier: "review.grid")
        let grouped = CleanupRules.basketSections(shown) { source(of: $0) }
        let sections = grouped.map { section in
            let inSection = section.items.filter { pending.contains($0.id) }.count
            let header = AnyView(
                Text(verbatim: "\(CleanupText.source(section.source)) · \(CleanupText.itemCount(inSection))")
                    .stageScaledText(StageType.title(size: 17), color: Stage.paper.ink, maximumScale: 1.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                    .padding(.horizontal, 2)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("review.section.\(section.source.rawValue)")
                    .stageAtmosphere(Stage.paper)
                    .environment(\.colorScheme, .light)
            )
            return PickGridSection(id: section.source.rawValue, header: header, photos: section.items)
        }
        let sizes = media.sizes
        let takenOut = String(localized: "已移出", bundle: .module)
        return CleanupPickGrid(
            sections: sections, pending: pending, thumbnails: media.thumbnails, config: config,
            look: { photo, picked in
                PickLook(caption: picked ? nil : takenOut, dimsPicked: false, faded: !picked,
                         label: CleanupText.label(photo, size: sizes.size(of: photo.id), extra: nil,
                                                  state: picked ? CleanupText.pendingState : takenOut))
            },
            onTap: { photo in
                guard !running else { return }
                onTouched(photo.id)
                let queue = media.deleteQueue
                if queue.contains(photo.id) { queue.unmark(photo.id) } else { queue.mark(photo, source: source(of: photo)) }
            },
            onPreview: { onPreview($0, source(of: $0)) }
        )
    }

    @ViewBuilder
    private func actions(count: Int, bytes: Int64) -> some View {
        let deleter = media.deleter
        let running = deleter.running
        VStack(spacing: 8) {
            if running {
                Group {
                    if deleter.batchTotal > 1 {
                        Text("正在移到最近删除：第 \(max(deleter.batchIndex, 1)) / \(deleter.batchTotal) 批", bundle: .module)
                    } else {
                        Text("等待系统确认", bundle: .module)
                    }
                }
                .stageScaledText(StageType.body(size: 14), color: Stage.paper.ink, maximumScale: 1.6)
                .accessibilityIdentifier("review.running")
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                reportText(deleter.report)
            }
            if count == 0 {
                // Everything here was moved or taken out: nothing left to confirm.
                emptyText
            } else {
                StageWidePill(Text("移到最近删除（\(count) 项 · 约 \(StageFormat.bytes(bytes, decimal: true))）", bundle: .module),
                              systemImage: "trash", fill: Stage.delete, ink: StageColor.white, height: 52) {
                    if !running { onCommit() }
                }
                .opacity(running ? 0.45 : 1)
                .cleanupMainButton(alignment: .center)
                .accessibilityIdentifier("review.move")
                .accessibilityHint(Text("30 天内可在系统相册恢复", bundle: .module))
                Button {
                    if !running { asking = true }
                } label: {
                    Text("清空待删", bundle: .module)
                        .stageScaledText(StageType.title(size: 15), color: Stage.paper.ink, maximumScale: 1.6)
                        .padding(.horizontal, 16)
                        .frame(minHeight: stageMinimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StagePressStyle())
                .opacity(running ? 0.45 : 1)
                .accessibilityIdentifier("review.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Stage.paper.bg.color.opacity(0.94), in: .rect(cornerRadius: 22))
    }
}

// MARK: - Leaving cleanup with picks

/// "还有 N 项待删" when leaving the cleanup pages with picks (Android `LeaveCleanupQuestion`):
/// review them, or discard the picks and leave. A tap beside it, Escape or the VoiceOver escape
/// gesture stays.
public struct CleanupLeaveQuestion: View {
    let count: Int
    let onReview: () -> Void
    let onDiscard: () -> Void
    let onStay: () -> Void

    @Environment(\.stageOrientation) private var orientation

    public init(count: Int, onReview: @escaping () -> Void, onDiscard: @escaping () -> Void,
                onStay: @escaping () -> Void) {
        self.count = count
        self.onReview = onReview
        self.onDiscard = onDiscard
        self.onStay = onStay
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(size: proxy.size).rotated(for: orientation)
            StageUpright(orientation) {
                CleanupQuestion(
                    title: Text("还有 \(count) 项待删", bundle: .module),
                    message: Text("这些照片还没有删除。放弃勾选只是清空待删，不会删除照片。", bundle: .module),
                    primary: Text("去复核", bundle: .module),
                    secondary: Text("放弃勾选", bundle: .module),
                    identifier: "leave",
                    onPrimary: onReview, onSecondary: onDiscard, onDismiss: onStay
                )
                .frame(width: layout.width, height: layout.height)
            }
        }
    }
}
#endif
