import Foundation

enum FuzzyMatcher {
    /// Scores how well `query` matches `text`, from 0 to 1, or nil for no match.
    static func score(_ query: String, in text: String) -> Double? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !text.isEmpty else { return nil }
        let t = text.lowercased()

        if t == q { return 1.0 }
        if t.hasPrefix(q) { return 0.9 + 0.05 * Double(q.count) / Double(t.count) }

        let parts = words(of: text)
        if parts.contains(where: { $0.hasPrefix(q) }) { return 0.8 }
        let initials = String(parts.compactMap(\.first))
        if initials.count > 1, initials.hasPrefix(q) { return 0.75 }
        if t.contains(q) { return 0.6 }

        // Characters in order, penalised for each gap between them.
        var searchStart = t.startIndex
        var previous: String.Index?
        var gaps = 0
        for c in q {
            guard let found = t[searchStart...].firstIndex(of: c) else { return nil }
            if let previous, t.index(after: previous) != found { gaps += 1 }
            previous = found
            searchStart = t.index(after: found)
        }
        return max(0.1, 0.5 - Double(gaps) * 0.06)
    }

    static func bestScore(_ query: String, in candidates: [String]) -> Double? {
        candidates.compactMap { score(query, in: $0) }.max()
    }

    /// Lowercased words, splitting on separators and camelCase boundaries.
    static func words(of text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasLower = false
        for c in text {
            if !(c.isLetter || c.isNumber) {
                if !current.isEmpty { result.append(current) }
                current = ""
                previousWasLower = false
                continue
            }
            if c.isUppercase, previousWasLower, !current.isEmpty {
                result.append(current)
                current = ""
            }
            current.append(contentsOf: c.lowercased())
            previousWasLower = c.isLowercase || c.isNumber
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
