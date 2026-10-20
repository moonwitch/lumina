import Foundation

struct Emoji {
    let character: String
    let name: String
}

enum EmojiCatalog {
    /// Built from Unicode scalar properties, plus country flags from region codes.
    static let all: [Emoji] = {
        var result: [Emoji] = []
        let ranges: [ClosedRange<UInt32>] = [
            0x1F600...0x1F64F, 0x1F900...0x1F9FF, 0x1FA70...0x1FAFF, 0x1F300...0x1F5FF,
            0x1F680...0x1F6FF, 0x2600...0x27BF, 0x2300...0x23FF, 0x2B00...0x2BFF, 0x1F000...0x1F2FF,
        ]
        for range in ranges {
            for value in range {
                guard let scalar = Unicode.Scalar(value), scalar.properties.isEmoji,
                      let name = scalar.properties.name else { continue }
                let character = scalar.properties.isEmojiPresentation ? String(scalar) : String(scalar) + "\u{FE0F}"
                result.append(Emoji(character: character, name: name.lowercased()))
            }
        }
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            let code = region.identifier.uppercased()
            let flag = code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }.map(String.init).joined()
            let country = Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
            result.append(Emoji(character: flag, name: "flag \(country.lowercased()) \(code.lowercased())"))
        }
        return result
    }()
}

@MainActor
private func emojiItem(_ emoji: Emoji) -> ResultItem {
    ResultItem(
        id: "emoji:" + emoji.character, title: emoji.name.capitalized, icon: .emoji(emoji.character),
        accessory: "Emoji",
        actions: [.paste(emoji.character), .copy(emoji.character)]
    )
}

@MainActor
final class EmojiMode: LauncherMode {
    let title = "Emoji"
    let placeholder = "Search emoji…"
    let symbol = "face.smiling"

    private lazy var items: [ResultItem] = EmojiCatalog.all.map(emojiItem)

    func items(for query: String) async -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.isEmpty else {
            return items.compactMap { $0.matching(q) }
                .map { var item = $0; item.score += Frecency.shared.boost(item.id); return item }
                .stableSorted { $0.score > $1.score }
        }
        let recentIDs = Set(Frecency.shared.topIDs(limit: 200).filter { $0.hasPrefix("emoji:") }.prefix(16))
        let recent = items.filter { recentIDs.contains($0.id) }.map { var item = $0; item.section = "Frequently Used"; return item }
        return recent + items.map { var item = $0; item.section = "All Emoji"; return item }
    }
}

/// Type `:heart` in the root search to get emoji inline.
@MainActor
final class EmojiProvider: ResultProvider {
    private lazy var items: [ResultItem] = EmojiCatalog.all.map(emojiItem)

    func search(_ query: String) async -> [ResultItem] {
        guard Feature.inlineEmoji.isOn, query.hasPrefix(":"), query.count > 2 else { return [] }
        let q = String(query.dropFirst())
        return Array(items.compactMap { $0.matching(q, weight: 0.8) }.stableSorted { $0.score > $1.score }.prefix(8))
    }
}
