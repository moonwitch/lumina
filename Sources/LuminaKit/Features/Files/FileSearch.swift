import Foundation

/// Spotlight file search through `mdfind`, limited to the home folder.
enum FileSearch {
    static func find(_ query: String, limit: Int) async -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", NSHomeDirectory(), "-name", query]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { try process.run() } catch {
                        continuation.resume(returning: [])
                        return
                    }
                    let handle = pipe.fileHandleForReading
                    var buffer = Data()
                    var paths: [String] = []
                    reading: while paths.count < limit {
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        while let newline = buffer.firstIndex(of: 0x0A) {
                            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                            buffer.removeSubrange(buffer.startIndex...newline)
                            if isRelevant(line) { paths.append(line) }
                            if paths.count >= limit { break reading }
                        }
                    }
                    if process.isRunning { process.terminate() }
                    continuation.resume(returning: paths)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private static func isRelevant(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        let relative = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        if relative.hasPrefix("/Library/") { return false }
        if relative.contains("/.") || relative.contains("/node_modules/") { return false }
        if relative.contains(".app/") || relative.contains("/Contents/") { return false }
        return true
    }

    @MainActor
    static func item(for path: String, query: String) -> ResultItem {
        let name = (path as NSString).lastPathComponent
        let fuzzy = FuzzyMatcher.score(query, in: name) ?? 0.2
        let depthPenalty = Double(path.split(separator: "/").count) * 0.005
        let url = URL(fileURLWithPath: path)
        return ResultItem(
            id: "file:" + path, title: name, subtitle: ((path as NSString).deletingLastPathComponent).abbreviatingHome,
            icon: .file(path), accessory: "File", score: max(0.05, fuzzy * 0.55 - depthPenalty),
            actions: [.open(url), .revealInFinder(path), .quickLook(path), .copy(path, title: "Copy Path")]
        )
    }
}

@MainActor
final class FileSearchProvider: ResultProvider {
    let isSlow = true

    func search(_ query: String) async -> [ResultItem] {
        guard Feature.fileSearch.isOn, query.count >= 3, !Calculator.looksLikeExpression(query) else { return [] }
        let paths = await FileSearch.find(query, limit: 40)
        guard !Task.isCancelled else { return [] }
        return Array(paths.map { FileSearch.item(for: $0, query: query) }.stableSorted { $0.score > $1.score }.prefix(6))
    }
}

@MainActor
final class FileSearchMode: LauncherMode {
    let title = "Search Files"
    let placeholder = "Search files in your home folder…"
    let symbol = "doc.text.magnifyingglass"

    func items(for query: String) async -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return [] }
        let paths = await FileSearch.find(q, limit: 80)
        return paths.map { FileSearch.item(for: $0, query: q) }.stableSorted { $0.score > $1.score }
    }
}
