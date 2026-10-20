import AppKit
import SwiftUI

/// A screen in the launcher: the root search, or a pushed list such as clipboard history.
@MainActor
protocol LauncherMode: AnyObject {
    var title: String { get }
    var placeholder: String { get }
    var symbol: String { get }
    /// Shows a preview pane for the selected item.
    var showsDetail: Bool { get }

    func items(for query: String) async -> [ResultItem]
    /// Delivers results, possibly several times as slower sources finish.
    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async
    /// A custom view that replaces the search field and result list.
    func makeView(launcher: Launcher) -> AnyView?
    /// Mode-specific shortcuts; return true when handled.
    func handleKey(_ event: NSEvent, launcher: Launcher) -> Bool
}

extension LauncherMode {
    var placeholder: String { "Search…" }
    var symbol: String { "magnifyingglass" }
    var showsDetail: Bool { false }

    func items(for query: String) async -> [ResultItem] { [] }

    func search(_ query: String, update: @escaping @MainActor ([ResultItem]) -> Void) async {
        let results = await items(for: query)
        guard !Task.isCancelled else { return }
        update(results)
    }

    func makeView(launcher: Launcher) -> AnyView? { nil }

    func handleKey(_ event: NSEvent, launcher: Launcher) -> Bool { false }
}

/// Fuzzy-filters items, keeping their original order when the query is empty.
func filterItems(_ items: [ResultItem], _ query: String) -> [ResultItem] {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return items }
    return items.compactMap { $0.matching(q) }.stableSorted { $0.score > $1.score }
}

/// A mode that takes free text and runs something with it on Return.
@MainActor
final class ArgumentMode: LauncherMode {
    let title: String
    let placeholder: String
    let symbol: String
    private let actionTitle: String
    private let run: @MainActor (String, Launcher) -> Void

    init(title: String, placeholder: String, symbol: String = "text.cursor", actionTitle: String = "Run", run: @escaping @MainActor (String, Launcher) -> Void) {
        self.title = title
        self.placeholder = placeholder
        self.symbol = symbol
        self.actionTitle = actionTitle
        self.run = run
    }

    func items(for query: String) async -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let run = self.run
        return [ResultItem(
            id: "argument", title: "\(actionTitle) “\(q)”", subtitle: title, icon: .symbol(symbol, .blue),
            recordsUsage: false,
            actions: [ItemAction(title: actionTitle, symbol: "return") { run(q, $0) }]
        )]
    }
}

/// Shows a block of read-only text, e.g. script output.
@MainActor
final class TextOutputMode: LauncherMode {
    let title: String
    let symbol = "text.alignleft"
    private let text: String

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    func makeView(launcher: Launcher) -> AnyView? {
        AnyView(
            ScrollView {
                Text(text.isEmpty ? "(no output)" : text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        )
    }
}
