import Foundation
import Testing
@testable import LuminaKit

@Suite struct ScratchpadAndPearcleanerTests {
    @Test @MainActor func scratchpadPreservesExistingTextAndFlushesChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try "Existing note".write(to: url, atomically: true, encoding: .utf8)
        let store = ScratchpadStore(url: url)
        #expect(store.text == "Existing note")
        store.text = "Updated note\nSecond line"
        store.save()
        #expect(try String(contentsOf: url, encoding: .utf8) == "Updated note\nSecond line")
    }

    @Test @MainActor func pearcleanerLinkPreservesTheExactAppPath() throws {
        let path = "/Applications/A & B #1 + café.app"
        let url = try #require(Pearcleaner.uninstallURL(appPath: path))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "pear")
        #expect(components.host == "uninstallApp")
        #expect(components.queryItems == [URLQueryItem(name: "path", value: path)])
    }
}
