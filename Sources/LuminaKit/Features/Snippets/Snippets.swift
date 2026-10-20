import Foundation

@MainActor
private func snippetItem(_ snippet: Snippet) -> ResultItem {
    let preview = snippet.text.replacingOccurrences(of: "\n", with: " ")
    return ResultItem(
        id: "snippet:" + snippet.id.uuidString, title: snippet.name, subtitle: String(preview.prefix(60)),
        icon: .symbol("text.quote", .purple), accessory: snippet.keyword.isEmpty ? "Snippet" : "Snippet · \(snippet.keyword)",
        keywords: snippet.keyword.isEmpty ? [] : [snippet.keyword],
        detail: ItemDetail(text: snippet.text, metadata: [("Keyword", snippet.keyword)]),
        actions: [
            ItemAction(title: "Paste Snippet", symbol: "doc.on.clipboard") { $0.paste(snippet.expanded) },
            ItemAction(title: "Copy Snippet", symbol: "doc.on.doc") { $0.copy(snippet.expanded) },
            ItemAction(title: "Edit Snippets…", symbol: "pencil") { launcher in
                launcher.hide()
                SettingsWindowController.shared.show(tab: .snippets)
            },
        ]
    )
}

@MainActor
final class SnippetsProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        guard Feature.snippets.isOn else { return [] }
        return Settings.shared.data.snippets.compactMap { snippet in
            var item = snippetItem(snippet).matching(query, weight: 0.8)
            if snippet.keyword.lowercased() == query.lowercased() { item?.score = 2 }
            return item
        }
    }

    func suggestionCandidates() -> [ResultItem] {
        Feature.snippets.isOn ? Settings.shared.data.snippets.map(snippetItem) : []
    }
}

@MainActor
final class SnippetsMode: LauncherMode {
    let title = "Snippets"
    let placeholder = "Search snippets…"
    let symbol = "text.quote"
    let showsDetail = true

    func items(for query: String) async -> [ResultItem] {
        let items = Settings.shared.data.snippets.map(snippetItem)
        guard !items.isEmpty else {
            return [ResultItem(id: "snippet:add", title: "Create a Snippet…", icon: .symbol("plus", .purple), recordsUsage: false,
                               actions: [ItemAction(title: "Open Settings", symbol: "gearshape") { launcher in
                                   launcher.hide()
                                   SettingsWindowController.shared.show(tab: .snippets)
                               }])]
        }
        return filterItems(items, query)
    }
}
