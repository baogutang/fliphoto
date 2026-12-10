#if canImport(UIKit)
import FPCore
import FPMedia
import FPStage
import SwiftUI

/// The kinds of cleanup in one scope (Android `CleanupPage`). Each row shows its count; similar
/// photos and bursts also say how many groups there are and how much the suggestion would free.
/// Nothing is picked here.
///
/// The whole library ([scope] ``CleanupScope/all``): the six kinds, "全部" (the one-by-one wheel)
/// first. A month, a year or a book: under the title where it is and how far the one-by-one look
/// has got, its five kinds, then "逐张翻看本月" for the rest; kinds with nothing in the scope stay in
/// place, greyed out. On an iPad the rows are cards, two a row.
public struct CleanupCategoryScreen: View {
    let media: MediaServices
    let catalog: CleanupCatalog
    let store: AtelierStore
    let scope: CleanupScope
    let scopePhotos: [Photo]?
    let bookTitle: String?
    let progress: CleanupProgress?
    let active: Bool
    let onBack: () -> Void
    let onSelect: (CleanupCategory, [Photo]) -> Void
    let onOneByOne: (Bool) -> Void
    let onReview: () -> Void

    @State private var measured: [String: Int64]?

    /// [scopePhotos]: the photos of [scope] (nil for the whole library), [bookTitle] its book's
    /// name. [onOneByOne] (from the start) opens the scope's one-by-one wheel.
    public init(media: MediaServices, catalog: CleanupCatalog, store: AtelierStore, scope: CleanupScope = .all,
                scopePhotos: [Photo]? = nil, bookTitle: String? = nil, progress: CleanupProgress? = nil,
                active: Bool, onBack: @escaping () -> Void, onSelect: @escaping (CleanupCategory, [Photo]) -> Void,
                onOneByOne: @escaping (Bool) -> Void = { _ in }, onReview: @escaping () -> Void) {
        self.media = media
        self.catalog = catalog
        self.store = store
        self.scope = scope
        self.scopePhotos = scopePhotos
        self.bookTitle = bookTitle
        self.progress = progress
        self.active = active
        self.onBack = onBack
        self.onSelect = onSelect
        self.onOneByOne = onOneByOne
        self.onReview = onReview
    }

    nonisolated public static func title(for category: CleanupCategory) -> String {
        switch category {
        case .all: String(localized: "全部", bundle: .module)
        case .similar: String(localized: "相似照片", bundle: .module)
        case .screenshots: String(localized: "截图", bundle: .module)
        case .longVideos: String(localized: "长视频（≥ 60 秒）", bundle: .module)
        case .largeFiles: String(localized: "大文件（≥ 20 MB）", bundle: .module)
        case .bursts: String(localized: "连拍", bundle: .module)
        }
    }

    /// The kinds a scoped page lists, in the order it lists them.
    private static let scopedCategories: [CleanupCategory] = [.similar, .bursts, .screenshots, .longVideos, .largeFiles]

    private var items: [Photo] { scopePhotos ?? media.library.items }

    public var body: some View {
        let items = items
        let queue = media.deleteQueue
        let categories = scope.isAll ? CleanupCategory.allCases : Self.scopedCategories
        ZStack(alignment: .bottom) {
            CleanupPaperPage(title: Text(verbatim: CleanupScopeText.title(scope, bookTitle: bookTitle)),
                             backIdentifier: "cleanup.back", wide: true, onBack: onBack) { width in
                if !scope.isAll { header(items) }
                // Only the wide iPad column is this wide (a phone's is at most 640).
                let regular = width > 660
                let rows = rowViews(categories, items: items)
                if regular {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top),
                                        GridItem(.flexible(), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 14) {
                        ForEach(rows) { row in
                            card(row)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            row.view
                            if row.id != rows.last?.id { Divider().accessibilityHidden(true) }
                        }
                    }
                }
                Color.clear.frame(height: queue.isEmpty ? 0 : 72).accessibilityHidden(true)
            }
            CleanupReviewBar(count: queue.count, bytes: queue.pendingBytes, active: active,
                             tipSeen: store.markTipSeen, onTipShown: { store.markMarkTipSeen() }, onReview: onReview)
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
                .frame(maxWidth: 560)
        }
        .task(id: SizeKey(revision: media.library.revision, scope: scope, count: items.count)) {
            measured = nil
            let sizes = await media.sizes.resolveKnown(items.map(\.id))
            if !Task.isCancelled { measured = sizes }
        }
        .task(id: media.library.revision) { catalog.prepare() }
    }

    private struct SizeKey: Hashable {
        let revision: Int
        let scope: CleanupScope
        let count: Int
    }

    /// One row of the list (a card on an iPad).
    private struct Row: Identifiable {
        let id: String
        let enabled: Bool
        let view: AnyView
    }

    private func rowViews(_ categories: [CleanupCategory], items: [Photo]) -> [Row] {
        var rows: [Row] = categories.map { category in
            let grouped = category == .similar || category == .bursts
                ? catalog.grouped(category, in: scope, photos: items) : nil
            let matches: [Photo] = switch category {
            case .similar, .bursts: grouped?.groups.flatMap(\.photos) ?? []
            default: items.filter { category.matches($0, byteSize: measured?[$0.id]) }
            }
            let counting = !items.isEmpty && (((category == .similar || category == .bursts) && grouped == nil)
                || (category == .largeFiles && measured == nil))
            let enabled = !counting && !matches.isEmpty
            return Row(id: category.rawValue, enabled: enabled,
                       view: AnyView(row(category, items: matches, grouped: grouped, counting: counting)))
        }
        if !scope.isAll { rows.append(Row(id: "oneByOne", enabled: true, view: AnyView(oneByOneRow(items)))) }
        return rows
    }

    private func card(_ row: Row) -> some View {
        row.view
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(Stage.paper.chromeFill.color.opacity(row.enabled ? 1 : 0.55), in: .rect(cornerRadius: 20))
    }

    // MARK: Scoped header and the one-by-one row

    /// "2026 年 1 月 · 共 312 项", "已看 180 / 312 · 已移到最近删除 64 项", the hint.
    @ViewBuilder private func header(_ items: [Photo]) -> some View {
        let state = progress.map { CleanupRules.scopeProgress(items, seen: $0.ledger.seen(scope.progressKey),
                                                              pending: media.deleteQueue.pendingIDs) }
        let loaded = media.library.reloadCount > 0 || media.isDemo
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: CleanupScopeText.subtitle(scope, bookTitle: bookTitle, total: loaded ? items.count : nil))
                .stageScaledText(StageType.body(size: 15), color: Stage.paper.ink, maximumScale: 2)
                .accessibilityIdentifier("cleanup.subtitle")
            if let state, state.total > 0 {
                Text(verbatim: progressLine(state))
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                    .accessibilityIdentifier("cleanup.progress")
            }
            Text("先按类批量清，剩下的再一张张看。", bundle: .module)
                .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                .padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "已看 180 / 312", and "· 已移到最近删除 64 项" for a month or a year (books cannot tell).
    private func progressLine(_ state: ScopeProgress) -> String {
        let seen = String(localized: "已看 \(state.seen) / \(state.total)", bundle: .module)
        guard let trashed = CleanupRules.trashedIn(scope, history: store.cleaningHistory), trashed > 0 else { return seen }
        return seen + " · " + String(localized: "已移到最近删除 \(trashed) 项", bundle: .module)
    }

    /// "逐张翻看本月 · 未看 N 项 · 按日期", then "从头再看一遍" once anything was looked at.
    private func oneByOneRow(_ items: [Photo]) -> some View {
        let state = progress.map { CleanupRules.scopeProgress(items, seen: $0.ledger.seen(scope.progressKey),
                                                              pending: media.deleteQueue.pendingIDs) }
        return VStack(alignment: .leading, spacing: 6) {
            Button { onOneByOne(false) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: CleanupScopeText.oneByOne(scope))
                            .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink, maximumScale: 2)
                        Group {
                            if let state, state.open > 0 {
                                Text("未看 \(state.open) 项 · 按日期", bundle: .module)
                            } else {
                                Text("都看过了 · 按日期", bundle: .module)
                            }
                        }
                        .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                        .foregroundStyle(Stage.paper.inkSoft)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 12)
                .frame(minHeight: stageMinimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(StagePressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cleanup.onebyone")
            if let state, state.seen > 0 {
                StagePill(Text("从头再看一遍", bundle: .module), height: 40) { onOneByOne(true) }
                    .accessibilityIdentifier("cleanup.restart")
                    .padding(.bottom, 8)
            }
        }
    }

    /// "共 N 组 · 建议清 M 张（约 X）" (the second half only when something is suggested).
    private func groupSummary(_ grouped: GroupedCleanup) -> Text {
        let groups = String(localized: "共 \(grouped.groups.count) 组", bundle: .module)
        let count = grouped.suggested.count
        guard count > 0 else { return Text(verbatim: groups) }
        let bytes = CleanupRules.basketTotals(grouped.suggested.map { measured?[$0.id] ?? media.sizes.size(of: $0.id) }).bytes
        let size = StageFormat.bytes(bytes, decimal: true)
        let suggest = String(localized: "建议清 \(count) 张（约 \(size)）", bundle: .module)
        return Text(verbatim: groups + " · " + suggest)
    }

    private func row(_ category: CleanupCategory, items: [Photo], grouped: GroupedCleanup?, counting: Bool) -> some View {
        let enabled = !counting && !items.isEmpty
        let lookup = measured
        let known = items.compactMap { lookup?[$0.id] }
        let total = StageFormat.bytes(known.reduce(0, +), decimal: true)
        return Button { onSelect(category, items) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: Self.title(for: category))
                        .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink, maximumScale: 2)
                    Group {
                        if counting {
                            Text("正在统计数量", bundle: .module)
                        } else if items.isEmpty {
                            if category == .largeFiles, let lookup, lookup.count < self.items.count {
                                Text("没有已知的大文件，部分大小未知。", bundle: .module)
                            } else {
                                Text("0 项 · 没有符合条件的项目", bundle: .module)
                            }
                        } else if let grouped {
                            groupSummary(grouped)
                        } else {
                            Text("\(items.count) 项", bundle: .module)
                        }
                    }
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                }
                Spacer(minLength: 0)
                if enabled, grouped != nil {
                    Text("\(items.count) 项", bundle: .module)
                        .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                        .foregroundStyle(Stage.paper.inkSoft)
                        .accessibilityHidden(true)
                } else if enabled {
                    Group {
                        if lookup == nil {
                            Text("正在统计大小", bundle: .module)
                        } else if known.isEmpty {
                            Text("大小未知", bundle: .module)
                        } else if known.count < items.count {
                            Text("至少可腾出 \(total)", bundle: .module)
                        } else {
                            Text("可腾出 \(total)", bundle: .module)
                        }
                    }
                    .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                    .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                        .foregroundStyle(Stage.paper.inkSoft)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 12)
            .frame(minHeight: stageMinimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(StagePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cleanup.row.\(category.rawValue.lowercased())")
        .opacity(enabled ? 1 : 0.58)
        .disabled(!enabled)
    }
}

public struct CleanupStatsScreen: View {
    let store: AtelierStore
    let photos: [Photo]
    let onBack: () -> Void
    let onStart: () -> Void
    let onMonth: (CleaningMonth, [Photo]) -> Void

    public init(store: AtelierStore, photos: [Photo], onBack: @escaping () -> Void,
                onStart: @escaping () -> Void, onMonth: @escaping (CleaningMonth, [Photo]) -> Void) {
        self.store = store
        self.photos = photos
        self.onBack = onBack
        self.onStart = onStart
        self.onMonth = onMonth
    }

    public var body: some View {
        let calendar = PhotoCalendar.current
        let byMonth = Dictionary(grouping: photos) { CleaningMonth($0.date, calendar: calendar) }
        let history = store.cleaningHistory
        let hasLegacyTotal = history.isEmpty && store.totalBytesCleaned > 0
        let recorded = history.keys.compactMap(CleaningMonth.init(key:))
        let years = Set(byMonth.keys.map(\.year) + recorded.map(\.year)).sorted(by: >)
        CleanupPaperPage(title: Text("清理记录", bundle: .module), backIdentifier: "stats.back", onBack: onBack) { availableWidth in
            VStack(alignment: .leading, spacing: 6) {
                Text("累计已腾出", bundle: .module)
                    .stageScaledText(StageType.body(size: 16), color: Stage.paper.inkSoft)
                Text(verbatim: StageFormat.bytes(store.totalBytesCleaned, decimal: true))
                    .stageScaledText(StageType.numeral(size: 48), color: Stage.paper.ink, maximumScale: 2)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .accessibilityIdentifier("stats.bytes")
                if hasLegacyTotal {
                    Text("更早的清理没有留下逐月记录。", bundle: .module)
                        .stageScaledText(StageType.body(size: 15), color: Stage.paper.inkSoft, maximumScale: 2)
                } else {
                    Text("已清理 \(store.totalItemsCleaned) 项", bundle: .module)
                        .stageScaledText(StageType.title(size: 20), color: Stage.paper.ink, maximumScale: 2)
                        .accessibilityIdentifier("stats.count")
                }
            }
            if history.isEmpty && !hasLegacyTotal {
                VStack(alignment: .leading, spacing: 8) {
                    StagePill(Text("开始清理相册", bundle: .module), action: onStart)
                        .accessibilityIdentifier("stats.start")
                    Text("确认移到最近删除后，这里会显示清理进度。", bundle: .module)
                        .stageScaledText(StageType.body(size: 15), color: Stage.paper.inkSoft, maximumScale: 2)
                }
            }
            if !years.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("按月清理", bundle: .module)
                        .stageScaledText(StageType.title(size: 22), color: Stage.paper.ink, maximumScale: 2)
                        .accessibilityAddTraits(.isHeader)
                    Text("颜色越深，该月已清理的比例越高。", bundle: .module)
                        .stageScaledText(StageType.body(size: 14), color: Stage.paper.inkSoft, maximumScale: 2)
                    heatmap(years: years, byMonth: byMonth, history: history, availableWidth: availableWidth)
                }
            }
        }
    }

    private func heatmap(years: [Int], byMonth: [CleaningMonth: [Photo]],
                         history: [String: CleaningMonthRecord], availableWidth: CGFloat) -> some View {
        let yearWidth: CGFloat = min(56, max(44, (availableWidth * 0.14).rounded(.down)))
        let gap: CGFloat = availableWidth >= 480 ? 6 : 3
        let cellSide = max(14, ((availableWidth - yearWidth - 12 * gap) / 12).rounded(.down))
        let boxSide = min(cellSide, 34)
        let rowHeight = max(boxSide + 10, 38)
        let cornerRadius = max(3, min(6, boxSide * 0.2))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: gap) {
                Color.clear.frame(width: yearWidth, height: 24)
                ForEach(1...12, id: \.self) { month in
                    Text(verbatim: String(month))
                        .stageScaledText(StageType.numeral(size: min(13, max(10, cellSide * 0.52))),
                                         color: Stage.paper.inkSoft, maximumScale: 1.2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: cellSide, height: 24)
                }
            }
            .accessibilityHidden(true)
            ForEach(years, id: \.self) { year in
                HStack(spacing: gap) {
                    Text(verbatim: String(year))
                        .stageScaledText(StageType.numeral(size: min(18, max(14, yearWidth * 0.34))),
                                         color: Stage.paper.ink, maximumScale: 1.2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: yearWidth, height: rowHeight, alignment: .leading)
                        .accessibilityHidden(true)
                    ForEach(1...12, id: \.self) { number in
                        let month = CleaningMonth(year: year, month: number)
                        cell(month, items: byMonth[month, default: []], record: history[month.key] ?? .init(),
                             cellWidth: cellSide, boxSide: boxSide, rowHeight: rowHeight, cornerRadius: cornerRadius)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func cell(_ month: CleaningMonth, items: [Photo], record: CleaningMonthRecord,
                                   cellWidth: CGFloat, boxSide: CGFloat, rowHeight: CGFloat,
                                   cornerRadius: CGFloat) -> some View {
        if let level = record.heatLevel(remaining: items.count) {
            let total = record.baseline(remaining: items.count)
            let name = CalendarText.monthName(month.month)
            Button { onMonth(month, items) } label: {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Stage.paper.ink.color.opacity([0.09, 0.26, 0.46, 0.70, 0.95][level]))
                    .frame(width: boxSide, height: boxSide)
                    .frame(width: cellWidth, height: rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StagePressStyle())
            .accessibilityIdentifier("stats.month.\(month.key)")
            .accessibilityLabel(Text("\(String(month.year)) · \(name)", bundle: .module))
            .accessibilityValue(Text("已清理 \(record.count) 项，共 \(total) 项", bundle: .module))
            .accessibilityHint(Text("打开该月开始清理", bundle: .module))
        } else {
            Color.clear.frame(width: cellWidth, height: rowHeight)
                .accessibilityHidden(true)
        }
    }
}

public struct RecentlyDeletedScreen: View {
    let onBack: () -> Void

    public init(onBack: @escaping () -> Void) { self.onBack = onBack }

    public var body: some View {
        CleanupPaperPage(title: Text("最近删除", bundle: .module), backIdentifier: "trash.back", onBack: onBack) {
            VStack(alignment: .leading, spacing: 12) {
                Text("确认后，照片和视频会移到系统相册的「最近删除」。", bundle: .module)
                Text("30 天内，可在系统相册的「最近删除」中恢复。", bundle: .module)
                Text("FliPhoto 没有永久删除功能。", bundle: .module)
            }
            .stageScaledText(StageType.body(size: 18), color: Stage.paper.ink, maximumScale: 2)
        }
    }
}

/// [wide]: on an iPad the cleanup pages' wide column ([StageLayout.cleanupColumnWidth]) instead of
/// the reading column.
private struct CleanupPaperPage<Content: View>: View {
    let title: Text
    let backIdentifier: String
    var wide = false
    let onBack: () -> Void
    @ViewBuilder var content: (CGFloat) -> Content

    init(title: Text, backIdentifier: String, wide: Bool = false, onBack: @escaping () -> Void,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.backIdentifier = backIdentifier
        self.wide = wide
        self.onBack = onBack
        self.content = { _ in content() }
    }

    init(title: Text, backIdentifier: String, wide: Bool = false, onBack: @escaping () -> Void,
         @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.title = title
        self.backIdentifier = backIdentifier
        self.wide = wide
        self.onBack = onBack
        self.content = content
    }

    var body: some View {
        PaperPage(upright: true) { layout in
            let gutter = layout.pagesGutter
            let columnWidth = wide && layout.cleanupRegular ? layout.cleanupColumnWidth : min(layout.width, 640)
            let innerWidth = max(1, columnWidth - 2 * gutter)
            VStack(alignment: .leading, spacing: 0) {
                PageBackButton(action: onBack)
                    .accessibilityIdentifier(backIdentifier)
                    .padding(.horizontal, gutter)
                    .frame(width: columnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                ScrollView {
                    VStack(alignment: .leading, spacing: gutter) {
                        title.stageScaledText(StageType.title(size: 36), color: Stage.paper.ink, maximumScale: 2)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier(backIdentifier.replacingOccurrences(of: ".back", with: ".title"))
                        content(innerWidth)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
        .accessibilityAction(.escape, onBack)
    }
}
#endif
