import AppKit

/// Quicklinks (`gh swiftui`), direct URLs, and web search fallbacks.
@MainActor
final class WebProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        let settings = Settings.shared.data
        var results: [ResultItem] = []

        let parts = query.split(separator: " ", maxSplits: 1)
        let keyword = parts.first.map { $0.lowercased() } ?? ""
        let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""

        for link in settings.quicklinks where Feature.quicklinks.isOn {
            if link.keyword.lowercased() == keyword, link.needsQuery, !rest.isEmpty {
                results.append(searchItem(link, query: rest, score: 5))
            } else if var item = quicklinkItem(link).matching(query, weight: 0.85) {
                if link.keyword.lowercased() == query.lowercased() { item.score = 3 }
                results.append(item)
            }
        }

        if let url = Self.directURL(query) {
            results.append(ResultItem(
                id: "url", title: "Open \(query)", subtitle: url.host ?? url.absoluteString,
                icon: .symbol("safari", .blue), accessory: "URL", score: 4, recordsUsage: false,
                actions: [.open(url, title: "Open URL"), .copy(url.absoluteString, title: "Copy URL")]
            ))
        }

        results.append(searchItem(settings.defaultSearchEngine, query: query, score: -1))
        guard Feature.fileSearch.isOn else { return results }
        results.append(ResultItem(
            id: "fallback:files", title: "Search Files for “\(query)”", icon: .symbol("doc.text.magnifyingglass", .gray),
            accessory: "Fallback", score: -2, recordsUsage: false,
            actions: [ItemAction(title: "Search Files", symbol: "magnifyingglass") { launcher in
                let mode = FileSearchMode()
                launcher.push(mode)
                launcher.query = query
            }]
        ))
        return results
    }

    func suggestionCandidates() -> [ResultItem] {
        Feature.quicklinks.isOn ? Settings.shared.data.quicklinks.map(quicklinkItem) : []
    }

    private func searchItem(_ link: Quicklink, query: String, score: Double) -> ResultItem {
        let url = link.url(for: query)
        return ResultItem(
            id: "search:" + link.id.uuidString, title: "Search \(link.name) for “\(query)”",
            icon: .symbol("magnifyingglass", .blue), accessory: score < 0 ? "Fallback" : "Quicklink",
            score: score, recordsUsage: false,
            actions: url.map { [.open($0, title: "Open in Browser"), .copy($0.absoluteString, title: "Copy URL")] } ?? []
        )
    }

    private func quicklinkItem(_ link: Quicklink) -> ResultItem {
        let action: ItemAction
        if link.needsQuery {
            action = .push("Search \(link.name)", symbol: "magnifyingglass") {
                ArgumentMode(title: link.name, placeholder: "Search \(link.name)…", symbol: "link", actionTitle: "Search \(link.name) for") { query, launcher in
                    launcher.hide()
                    if let url = link.url(for: query) { NSWorkspace.shared.open(url) }
                }
            }
        } else {
            action = .open(URL(string: link.url) ?? URL(string: "about:blank")!)
        }
        return ResultItem(
            id: "quicklink:" + link.id.uuidString, title: link.name,
            subtitle: link.needsQuery ? "Type “\(link.keyword) …” to search" : link.url,
            icon: .symbol("link", .blue), accessory: "Quicklink", keywords: [link.keyword], actions: [action]
        )
    }

    /// Recognises `https://…`, `example.com`, `localhost:3000/path`.
    static func directURL(_ query: String) -> URL? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.contains(" "), q.count > 3 else { return nil }
        if q.contains("://") { return URL(string: q) }
        let isDomain = q.firstMatch(#"^(localhost|[\w-]+(\.[\w-]+)*\.[a-z]{2,})(:\d+)?(/\S*)?$"#) != nil
        return isDomain ? URL(string: "https://" + q) : nil
    }
}
