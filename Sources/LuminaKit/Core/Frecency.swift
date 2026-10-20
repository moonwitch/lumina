import Foundation

/// Tracks how often and how recently items are used, to rank them higher.
@MainActor
final class Frecency {
    static let shared = Frecency()

    private struct Entry: Codable {
        var count: Int
        var last: Date
    }

    private var entries: [String: Entry]
    private let file = "frecency.json"

    private init() {
        entries = Storage.load([String: Entry].self, from: file) ?? [:]
    }

    func record(_ id: String) {
        var entry = entries[id] ?? Entry(count: 0, last: Date())
        entry.count += 1
        entry.last = Date()
        entries[id] = entry
        Storage.save(entries, to: file)
    }

    /// Extra score, up to 0.35, added on top of the match score.
    func boost(_ id: String) -> Double {
        guard let entry = entries[id] else { return 0 }
        return min(0.35, log2(Double(entry.count) + 1) * 0.08 * recencyFactor(entry.last))
    }

    func topIDs(limit: Int) -> [String] {
        entries
            .map { ($0.key, Double($0.value.count) * recencyFactor($0.value.last)) }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    private func recencyFactor(_ date: Date) -> Double {
        let hours = -date.timeIntervalSinceNow / 3600
        switch hours {
        case ..<4: return 1.0
        case ..<24: return 0.8
        case ..<(24 * 7): return 0.6
        case ..<(24 * 30): return 0.4
        default: return 0.2
        }
    }
}
