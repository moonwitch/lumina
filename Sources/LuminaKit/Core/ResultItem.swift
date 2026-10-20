import AppKit
import SwiftUI

enum ItemIcon {
    /// SF Symbol on a colored rounded square.
    case symbol(String, Color = .gray)
    /// Finder icon for a file or app at the path.
    case file(String)
    /// Image file shown as a thumbnail.
    case thumbnail(String)
    case emoji(String)
    case image(NSImage)
}

/// Content shown in the right-hand pane of modes with `showsDetail`.
struct ItemDetail {
    var text: String?
    var imagePath: String?
    var metadata: [(String, String)] = []
}

struct ItemAction {
    var title: String
    var symbol: String = "arrow.right"
    var perform: @MainActor (Launcher) -> Void
}

struct ResultItem {
    /// Stable identifier, used for frecency ranking.
    var id: String
    var title: String
    var subtitle: String? = nil
    var icon: ItemIcon
    var accessory: String? = nil
    var keywords: [String] = []
    var section: String? = nil
    var detail: ItemDetail? = nil
    var score: Double = 0
    var recordsUsage = true
    /// The first action runs on Return, the second on ⌘Return, all are listed under ⌘K.
    var actions: [ItemAction]

    /// Returns a copy scored against the query, or nil when it doesn't match.
    func matching(_ query: String, weight: Double = 1) -> ResultItem? {
        let titleScore = FuzzyMatcher.score(query, in: title)
        let keywordScore = FuzzyMatcher.bestScore(query, in: keywords).map { $0 * 0.9 }
        guard let best = [titleScore, keywordScore].compactMap({ $0 }).max() else { return nil }
        var copy = self
        copy.score = best * weight
        return copy
    }
}

extension ItemAction {
    static func open(_ url: URL, title: String = "Open") -> ItemAction {
        ItemAction(title: title, symbol: "arrow.up.forward.app") { launcher in
            launcher.hide()
            NSWorkspace.shared.open(url)
        }
    }

    static func revealInFinder(_ path: String) -> ItemAction {
        ItemAction(title: "Show in Finder", symbol: "folder") { launcher in
            launcher.hide()
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    static func quickLook(_ path: String) -> ItemAction {
        ItemAction(title: "Quick Look", symbol: "eye") { launcher in
            launcher.hide()
            Shell.launch("/usr/bin/qlmanage", ["-p", path])
        }
    }

    static func copy(_ text: String, title: String = "Copy to Clipboard") -> ItemAction {
        ItemAction(title: title, symbol: "doc.on.doc") { $0.copy(text) }
    }

    static func paste(_ text: String, title: String = "Paste to Active App") -> ItemAction {
        ItemAction(title: title, symbol: "doc.on.clipboard") { $0.paste(text) }
    }

    static func push(_ title: String = "Open", symbol: String = "arrow.right", _ make: @escaping @MainActor () -> LauncherMode) -> ItemAction {
        ItemAction(title: title, symbol: symbol) { $0.push(make()) }
    }
}

extension Array {
    /// Sort that keeps the original order of equal elements.
    func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated()
            .sorted { a, b in
                if areInIncreasingOrder(a.element, b.element) { return true }
                if areInIncreasingOrder(b.element, a.element) { return false }
                return a.offset < b.offset
            }
            .map(\.element)
    }
}
