import Foundation

/// Debug launch arguments: `-screen book -page 8 -orient left -repeat 6 -demo 1`.
///
/// Every `-key value` pair is kept (later pairs win), so each part's lab can read its own keys
/// without touching this type. A bare `-flag` followed by another `-key` (or nothing) reads as "1".
/// Arguments Xcode / the system add (`-NSDocumentRevisionsDebugMode YES`, `-AppleLanguages (...)`)
/// are ignored, as is everything that does not start with a single dash.
///
/// Well-known keys:
///   -screen <name>   home | book | wheel | detail | picker | settings | timeline | permission | empty
///                    | stage | sound   (default: the normal app)
///   -demo 1          demo album: generated placeholder photos, PhotoKit is never touched
///   -demo-count N    size of the demo album (default 240)
///   -repeat N        repeat the library N times in memory (unique ids), for stress tests
///   -orient left|right|portrait   force the stage orientation (phone)
///   -page N          book page (0 = cover)
///   -book <id>       book id, e.g. year:2024
///   -month N         month 1...12
///   -start <id>      photo id to select first
public struct LaunchOptions: Sendable, Equatable {
    public private(set) var values: [String: String]

    public init(values: [String: String] = [:]) { self.values = values }

    /// Parses `ProcessInfo.processInfo.arguments` (the first element, the executable, is skipped).
    public init(arguments: [String]) {
        var out: [String: String] = [:]
        var i = 1
        while i < arguments.count {
            let a = arguments[i]
            guard Self.isKey(a) else { i += 1; continue }
            let key = String(a.dropFirst())
            if i + 1 < arguments.count, !Self.isKey(arguments[i + 1]) {
                out[key] = arguments[i + 1]
                i += 2
            } else {
                out[key] = "1"
                i += 1
            }
        }
        for k in out.keys where Self.systemKeys.contains(where: { k.hasPrefix($0) }) { out[k] = nil }
        values = out
    }

    public static var current: LaunchOptions { LaunchOptions(arguments: ProcessInfo.processInfo.arguments) }

    public subscript(key: String) -> String? { values[key] }

    public func string(_ key: String) -> String? { values[key] }

    public func int(_ key: String) -> Int? { values[key].flatMap { Int($0) } }

    public func double(_ key: String) -> Double? { values[key].flatMap { Double($0) } }

    /// "1", "true", "yes", "on" → true; "0", "false", "no", "off" → false; absent → nil.
    public func bool(_ key: String) -> Bool? {
        guard let v = values[key]?.lowercased() else { return nil }
        if ["1", "true", "yes", "on"].contains(v) { return true }
        if ["0", "false", "no", "off"].contains(v) { return false }
        return nil
    }

    public var screen: String? { values["screen"] }
    public var isDemo: Bool { bool("demo") ?? false }
    public var demoCount: Int { max(1, int("demo-count") ?? 240) }
    public var repeatCount: Int { max(1, int("repeat") ?? 1) }
    /// "left" | "right" | "portrait" | nil
    public var orient: String? { values["orient"] }

    private static func isKey(_ s: String) -> Bool {
        s.count > 1 && s.hasPrefix("-") && !s.hasPrefix("--") && Double(s) == nil
    }

    private static let systemKeys = ["NS", "Apple", "com.apple.", "_UI", "UI"]
}
