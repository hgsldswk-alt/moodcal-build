import Foundation

enum MoodWidgetRoute: Equatable {
    case basic, home(Int?), lockScreen

    init?(url: URL) {
        guard url.scheme == "moodcal", url.host == "widget", url.query == nil, url.fragment == nil else { return nil }
        switch url.path {
        case "/today": self = .basic
        case "/home": self = .home(nil)
        case "/lock": self = .lockScreen
        default:
            let parts = url.path.split(separator: "/")
            guard parts.count == 2, parts[0] == "home", let level = Int(parts[1]), (1...5).contains(level) else { return nil }
            self = .home(level)
        }
    }

    var url: URL {
        let path: String
        switch self {
        case .basic: path = "today"
        case .home(let level): path = level.map { "home/\($0)" } ?? "home"
        case .lockScreen: path = "lock"
        }
        return URL(string: "moodcal://widget/" + path)!
    }
}
