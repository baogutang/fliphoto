import AppIntents
import FPCore
import FPMedia
import Foundation
import WidgetKit

enum WidgetBookKind: Sendable {
    case calendar, album, memories, shelf

    var id: String {
        switch self {
        case .calendar: "FliPhotoCalendarBookWidget"
        case .album: "FliPhotoAlbumBookWidget"
        case .memories: WidgetMemoryConfig.widgetKind
        case .shelf: "FliPhotoBookshelfWidget"
        }
    }
}

enum WidgetPageChannel: String, Sendable {
    case calendar, album, memories, shelfSmall, shelfMedium, shelfLarge

    var widget: WidgetBookKind {
        switch self {
        case .calendar: .calendar
        case .album: .album
        case .memories: .memories
        case .shelfSmall, .shelfMedium, .shelfLarge: .shelf
        }
    }

    static func shelf(for family: WidgetFamily) -> Self {
        switch family {
        case .systemSmall: .shelfSmall
        case .systemLarge: .shelfLarge
        default: .shelfMedium
        }
    }

    var shelfCapacity: Int {
        switch self {
        case .shelfSmall: 1
        case .shelfLarge: 6
        default: 4
        }
    }
}

struct WidgetPageSelection: Codable, Sendable {
    let anchor: String
    let scope: String
    let backward: Bool

    private static func file(for channel: WidgetPageChannel) -> URL? {
        WidgetSnapshotStore.appGroupStore()?.rootDirectory
            .appendingPathComponent("state", isDirectory: true)
            .appendingPathComponent(channel.rawValue + ".json", isDirectory: false)
    }

    private static func key(for channel: WidgetPageChannel) -> String { "widget.book.page.\(channel.rawValue)" }

    static func read(_ channel: WidgetPageChannel) -> Self? {
        let data = if let file = file(for: channel) {
            try? Data(contentsOf: file)
        } else {
            UserDefaults.standard.data(forKey: key(for: channel))
        }
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    fileprivate func save(to channel: WidgetPageChannel) throws {
        let data = try JSONEncoder().encode(self)
        if let file = Self.file(for: channel) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } else {
            // The PhotoKit memory fallback also works on installations without an App Group.
            UserDefaults.standard.set(data, forKey: Self.key(for: channel))
        }
    }
}

struct WidgetPageIntent: AppIntent {
    static let title: LocalizedStringResource = "翻页"
    static let isDiscoverable = false

    @Parameter(title: "小组件") var channel: String
    @Parameter(title: "书页") var anchor: String
    @Parameter(title: "日期") var scope: String
    @Parameter(title: "往回翻") var backward: Bool

    init() {}

    init(_ channel: WidgetPageChannel, anchor: String, scope: String = "", backward: Bool = false) {
        self.channel = channel.rawValue
        self.anchor = anchor
        self.scope = scope
        self.backward = backward
    }

    func perform() async throws -> some IntentResult {
        if let channel = WidgetPageChannel(rawValue: channel) {
            let selection = WidgetPageSelection(anchor: anchor, scope: scope, backward: backward)
            try await Task.detached(priority: .utility) { try selection.save(to: channel) }.value
            // No explicit reload: after a widget interaction the system reloads every widget of this kind,
            // and a second reload only repeats the same archive.
        }
        return .result()
    }
}
