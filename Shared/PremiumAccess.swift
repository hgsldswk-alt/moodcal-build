import Foundation

enum PremiumFeature: String, Hashable {
    case history, comparison, export, palette, paletteShare, basicCard, longCard, extraReminder, homeWidget, lockWidget
}

enum PremiumAccess: Equatable {
    case loading, included, sample, locked
}

struct PremiumSamples {
    private(set) var used: Set<String> = []

    init(used: [String] = []) { self.used = Set(used) }

    func access(to feature: PremiumFeature, ready: Bool, hasPro: Bool) -> PremiumAccess {
        if hasPro { return .included }
        if !ready { return .loading }
        return used.contains(feature.rawValue) ? .locked : .sample
    }

    mutating func consume(_ feature: PremiumFeature) { used.insert(feature.rawValue) }
}

enum FreePlan {
    static let entryLimit = 5
    static let historyLength = 30

    static func allowsAdding(_ count: Int, to existing: Int, hasPro: Bool) -> Bool {
        hasPro || count == 0 || count <= entryLimit - existing
    }

    static func earliestDay(through today: String) -> String {
        let utc = TimeZone(secondsFromGMT: 0)!
        guard let date = Days.date(today),
              let earliest = Days.calendar(utc).date(byAdding: .day, value: 1 - historyLength, to: date) else { return today }
        return Days.key(earliest, zone: utc)
    }
}
