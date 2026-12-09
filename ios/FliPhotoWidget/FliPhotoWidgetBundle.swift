import FPStage
import SwiftUI
import WidgetKit

@main
struct FliPhotoWidgetBundle: WidgetBundle {
    init() {
        StageType.registerFonts()
    }

    var body: some Widget {
        CalendarBookWidget()
        AlbumBookWidget()
        MemoriesWidget()
        BookshelfWidget()
    }
}

struct CalendarBookWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBookKind.calendar.id, provider: BookWidgetTimelineProvider(kind: .calendar)) {
            BookWidgetRoot(entry: $0, kind: .calendar)
        }
        .configurationDisplayName(Text("月历翻页书"))
        .description(Text("在桌面翻月历，看每天的照片"))
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct AlbumBookWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBookKind.album.id, provider: BookWidgetTimelineProvider(kind: .album)) {
            BookWidgetRoot(entry: $0, kind: .album)
        }
        .configurationDisplayName(Text("那年今日 · 相册书"))
        .description(Text("翻开相册书，重看往年的照片"))
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct MemoriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBookKind.memories.id, provider: BookWidgetTimelineProvider(kind: .memories)) {
            BookWidgetRoot(entry: $0, kind: .memories)
        }
        .configurationDisplayName(Text("那年今日"))
        .description(Text("在桌面看往年今天的照片"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct BookshelfWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBookKind.shelf.id, provider: BookWidgetTimelineProvider(kind: .shelf)) {
            BookWidgetRoot(entry: $0, kind: .shelf)
        }
        .configurationDisplayName(Text("书架"))
        .description(Text("从桌面打开自制相册书、收藏和年份相册"))
        .supportedFamilies([.systemMedium, .systemSmall, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct BookWidgetRoot: View {
    let entry: BookWidgetEntry
    let kind: WidgetBookKind

    /// Every view fills the widget edge to edge and sets its own container background (paper or the photo's
    /// night), which the system drops in tinted mode while the photos keep their colours.
    var body: some View {
        switch entry.scene {
        case .calendar(let scene):
            CalendarBookWidgetView(scene: scene, entry: entry)
        case .memories(let scene):
            MemoryWidgetView(scene: scene, entry: entry, kind: kind)
        case .shelf(let scene):
            BookshelfWidgetView(scene: scene, entry: entry)
        case .blank(let needsPermission):
            WidgetBlankPage(needsPermission: needsPermission, today: entry.today)
        }
    }
}
