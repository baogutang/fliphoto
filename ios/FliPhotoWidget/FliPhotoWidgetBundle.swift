import FPCore
import FPStage
import SwiftUI
import WidgetKit

@main
struct FliPhotoWidgetBundle: WidgetBundle {
    init() {
        _ = StageType.registerFonts()
    }

    var body: some Widget {
        MemoriesWidget()
    }
}

struct MemoriesWidget: Widget {
    let kind = WidgetMemoryConfig.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MemoriesTimelineProvider()) { entry in
            MemoriesWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("那年今日"))
        .description(Text("在桌面看往年今天的照片"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}
