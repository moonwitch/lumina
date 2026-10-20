import Foundation
import Testing
@testable import LuminaKit

@Suite struct CalculatorTests {
    @Test func arithmetic() {
        #expect(Calculator.evaluate("2 + 3 * 4") == 14)
        #expect(Calculator.evaluate("(2 + 3) * 4") == 20)
        #expect(Calculator.evaluate("2^10") == 1024)
        #expect(Calculator.evaluate("2**3") == 8)
        #expect(Calculator.evaluate("-2^2") == -4)
        #expect(Calculator.evaluate("10 / 4") == 2.5)
        #expect(Calculator.evaluate("7 % 3") == 1)
    }

    @Test func functionsAndConstants() {
        #expect(Calculator.evaluate("sqrt(16)") == 4)
        #expect(Calculator.evaluate("max(1, 5, 3)") == 5)
        #expect(Calculator.evaluate("2pi") == 2 * .pi)
        #expect(Calculator.evaluate("5!") == 120)
        #expect(Calculator.evaluate("1e3 + 1") == 1001)
    }

    @Test func percentages() {
        #expect(Calculator.evaluate("20% of 150") == 30)
        #expect(Calculator.evaluate("50%") == 0.5)
    }

    @Test func rejectsInvalidInput() {
        #expect(Calculator.evaluate("safari") == nil)
        #expect(Calculator.evaluate("2 +") == nil)
        #expect(Calculator.evaluate("1 / 0") == nil)
        #expect(!Calculator.looksLikeExpression("42"))
        #expect(!Calculator.looksLikeExpression("visual studio"))
        #expect(Calculator.looksLikeExpression("4 * 2"))
        #expect(Calculator.looksLikeExpression("sqrt 2"))
    }
}

@Suite struct UnitConverterTests {
    @Test func length() throws {
        let result = try #require(UnitConverter.convert("10 km to mi"))
        #expect(abs(result.value - 6.2137) < 0.001)
        #expect(result.unitName == "mi")
    }

    @Test func temperature() throws {
        let result = try #require(UnitConverter.convert("212 f in c"))
        #expect(abs(result.value - 100) < 0.0001)
    }

    @Test func inchesAndPlurals() throws {
        #expect(abs(try #require(UnitConverter.convert("12 in to cm")).value - 30.48) < 0.0001)
        #expect(abs(try #require(UnitConverter.convert("2 hours to minutes")).value - 120) < 0.0001)
    }

    @Test func mismatchedDimensions() {
        #expect(UnitConverter.convert("10 kg to km") == nil)
        #expect(UnitConverter.convert("open safari in finder") == nil)
    }
}

@Suite struct FuzzyMatcherTests {
    @Test func ranking() throws {
        let exact = try #require(FuzzyMatcher.score("safari", in: "Safari"))
        let prefix = try #require(FuzzyMatcher.score("saf", in: "Safari"))
        let word = try #require(FuzzyMatcher.score("studio", in: "Visual Studio Code"))
        let initials = try #require(FuzzyMatcher.score("vsc", in: "Visual Studio Code"))
        let scattered = try #require(FuzzyMatcher.score("vscd", in: "Visual Studio Code"))
        #expect(exact > prefix)
        #expect(prefix > word)
        #expect(word > initials)
        #expect(initials > scattered)
    }

    @Test func camelCaseWords() {
        #expect(FuzzyMatcher.words(of: "TextEdit") == ["text", "edit"])
        #expect(FuzzyMatcher.score("edit", in: "TextEdit") == 0.8)
    }

    @Test func noMatch() {
        #expect(FuzzyMatcher.score("xyz", in: "Safari") == nil)
    }
}

@Suite struct QuicklinkTests {
    @Test func encodesQuery() {
        let link = Quicklink(name: "Google", keyword: "g", url: "https://www.google.com/search?q={query}")
        #expect(link.url(for: "a&b c")?.absoluteString == "https://www.google.com/search?q=a%26b%20c")
    }

    @Test @MainActor func detectsURLs() {
        #expect(WebProvider.directURL("github.com")?.absoluteString == "https://github.com")
        #expect(WebProvider.directURL("localhost:3000/api") != nil)
        #expect(WebProvider.directURL("hello world") == nil)
        #expect(WebProvider.directURL("safari") == nil)
    }
}
