import Foundation

/// A source of results for the root search.
@MainActor
protocol ResultProvider: AnyObject {
    /// Slow providers (network, Spotlight) are debounced and merged in after the fast results.
    var isSlow: Bool { get }
    func search(_ query: String) async -> [ResultItem]
    /// Items that can appear under Suggestions when the query is empty.
    func suggestionCandidates() -> [ResultItem]
}

extension ResultProvider {
    var isSlow: Bool { false }
    func suggestionCandidates() -> [ResultItem] { [] }
}

@MainActor
final class RootMode: LauncherMode {
    let title = "Lumina"
    let placeholder = "Search apps, commands, files… or calculate"
    let symbol = "sparkle"

    private lazy var providers: [ResultProvider] = [
        TerminalProvider(),
        CalculatorProvider(),
        AppsProvider(),
        SystemSettingsProvider(),
        CommandsProvider(),
        ScriptsProvider(),
        SnippetsProvider(),
        WebProvider(),
        EmojiProvider(),
        CurrencyProvider(),
        FileSearchProvider(),
        IssueKeyProvider(),
    ]

    private let defaultSuggestionIDs = [
        "cmd:clipboard-history", "cmd:my-schedule", "cmd:start-focus", "cmd:github-review-requests",
        "cmd:scratchpad", "cmd:emoji-picker", "cmd:terminal", "cmd:lumina-settings",
    ]

    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            let base = suggestions()
            update(base)
            let upcoming = await CalendarService.shared.upcomingSuggestions()
            guard !Task.isCancelled else { return }
            update(upcoming + base)
            return
        }

        var results: [ResultItem] = []
        for provider in providers where !provider.isSlow {
            results += await provider.search(q)
        }
        guard !Task.isCancelled else { return }
        update(rank(results))

        let slow = providers.filter(\.isSlow)
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        await withTaskGroup(of: [ResultItem].self) { group in
            for provider in slow {
                group.addTask { await provider.search(q) }
            }
            for await found in group {
                guard !Task.isCancelled else { return }
                guard !found.isEmpty else { continue }
                results += found
                update(rank(results))
            }
        }
    }

    private func rank(_ items: [ResultItem]) -> [ResultItem] {
        let frecency = Frecency.shared
        return items
            .map { item in
                var item = item
                // Fallbacks (negative scores) stay at the bottom regardless of usage.
                if item.score >= 0 { item.score += frecency.boost(item.id) }
                return item
            }
            .stableSorted { $0.score > $1.score }
            .prefix(60)
            .map { $0 }
    }

    private func suggestions() -> [ResultItem] {
        var candidates: [String: ResultItem] = [:]
        for provider in providers {
            for item in provider.suggestionCandidates() where candidates[item.id] == nil {
                candidates[item.id] = item
            }
        }
        var ids = Frecency.shared.topIDs(limit: 40).filter { candidates[$0] != nil }.prefix(8).map { $0 }
        for id in defaultSuggestionIDs where ids.count < 8 && !ids.contains(id) && candidates[id] != nil {
            ids.append(id)
        }
        return ids.compactMap { id in
            var item = candidates[id]
            item?.section = "Suggestions"
            return item
        }
    }
}
