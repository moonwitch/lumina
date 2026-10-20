import Foundation

enum Storage {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return makeDirectory(base.appendingPathComponent("Lumina", isDirectory: true))
    }()

    static var scriptsDirectory: URL { makeDirectory(directory.appendingPathComponent("Scripts", isDirectory: true)) }
    static var clipboardImagesDirectory: URL { makeDirectory(directory.appendingPathComponent("ClipboardImages", isDirectory: true)) }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    private static func makeDirectory(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension String {
    /// Replaces the home directory prefix with `~`.
    var abbreviatingHome: String {
        let home = NSHomeDirectory()
        return hasPrefix(home) ? "~" + dropFirst(home.count) : self
    }

    func firstMatch(_ pattern: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map { i in
            Range(match.range(at: i), in: self).map { String(self[$0]) }
        }
    }
}
