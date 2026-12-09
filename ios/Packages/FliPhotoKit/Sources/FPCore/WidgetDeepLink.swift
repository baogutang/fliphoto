import Foundation

/// URLs shared by the app and widget extension. Book pages are one-based, with zero for the cover.
public enum WidgetDeepLink {
    public static let scheme = "fliphoto"

    public enum Destination: Hashable, Sendable {
        case home
        case day(date: MemoryCalendarDate, assetID: String?)
        case month(WidgetMonth)
        case book(id: String, page: Int?)
    }

    public static func url(for destination: Destination) -> URL {
        let home = URL(string: "\(scheme)://")!
        var components = URLComponents()
        components.scheme = scheme
        switch destination {
        case .home:
            return home
        case .day(let date, let assetID):
            components.host = "day"
            var query = [URLQueryItem(name: "date", value: date.isoString)]
            if let assetID, !assetID.isEmpty { query.append(URLQueryItem(name: "asset", value: assetID)) }
            components.queryItems = query
        case .month(let month):
            components.host = "month"
            components.queryItems = [
                URLQueryItem(name: "year", value: String(month.year)),
                URLQueryItem(name: "month", value: String(month.month))
            ]
        case .book(let id, let page):
            components.host = "book"
            var query = [URLQueryItem(name: "id", value: id)]
            if let page { query.append(URLQueryItem(name: "page", value: String(page))) }
            components.queryItems = query
        }
        return components.url ?? home
    }

    public static func parse(_ url: URL) -> Destination? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty || components.path == "/" else { return nil }

        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }

        switch components.host?.lowercased() ?? "" {
        case "", "home":
            return .home
        case "day":
            guard let raw = value("date"), let date = MemoryCalendarDate(isoString: raw) else { return nil }
            let asset = value("asset")
            return .day(date: date, assetID: asset?.isEmpty == false ? asset : nil)
        case "month":
            guard let year = value("year").flatMap(Int.init), let number = value("month").flatMap(Int.init),
                  let month = WidgetMonth(year: year, month: number) else { return nil }
            return .month(month)
        case "book":
            guard let id = value("id"), !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if items.contains(where: { $0.name == "page" }) {
                guard let page = value("page").flatMap(Int.init), page >= 0 else { return nil }
                return .book(id: id, page: page)
            }
            return .book(id: id, page: nil)
        default:
            return nil
        }
    }
}
