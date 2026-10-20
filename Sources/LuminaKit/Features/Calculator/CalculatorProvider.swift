import Foundation

@MainActor
final class CalculatorProvider: ResultProvider {
    func search(_ query: String) async -> [ResultItem] {
        guard Feature.calculator.isOn else { return [] }
        if let conversion = UnitConverter.convert(query) {
            let display = "\(Calculator.format(conversion.value)) \(conversion.unitName)"
            return [resultItem(display: display, copyValue: Calculator.format(conversion.value, grouping: false), query: query)]
        }
        if let base = baseConversion(query) {
            return [resultItem(display: base, copyValue: base, query: query)]
        }
        guard Calculator.looksLikeExpression(query), let value = Calculator.evaluate(query) else { return [] }
        return [resultItem(display: Calculator.format(value), copyValue: Calculator.format(value, grouping: false), query: query)]
    }

    private func resultItem(display: String, copyValue: String, query: String) -> ResultItem {
        ResultItem(
            id: "calc", title: display, subtitle: "= " + query.trimmingCharacters(in: .whitespaces),
            icon: .symbol("equal", .orange), accessory: "Calculator", score: 10, recordsUsage: false,
            actions: [.copy(copyValue, title: "Copy Answer"), .paste(copyValue, title: "Paste Answer")]
        )
    }

    /// `0xff`, `0b1010`, `255 to hex`, `42 in binary`.
    private func baseConversion(_ query: String) -> String? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        for (prefix, radix) in [("0x", 16), ("0b", 2), ("0o", 8)] where q.hasPrefix(prefix) {
            return Int(q.dropFirst(2), radix: radix).map(String.init)
        }
        guard let groups = q.firstMatch(#"^(\d+)\s+(?:to|in|as)\s+(hex|hexadecimal|bin|binary|oct|octal)$"#),
              let number = groups[1].flatMap({ Int($0) }), let target = groups[2] else { return nil }
        switch target.prefix(3) {
        case "hex": return "0x" + String(number, radix: 16).uppercased()
        case "bin": return "0b" + String(number, radix: 2)
        default: return "0o" + String(number, radix: 8)
        }
    }
}

/// `100 usd to eur`, `€50 in gbp`, `20 chf` (to your local currency), using ECB rates from frankfurter.app.
@MainActor
final class CurrencyProvider: ResultProvider {
    let isSlow = true

    private static let supported: Set<String> = [
        "AUD", "BGN", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD", "HUF", "IDR", "ILS", "INR", "ISK",
        "JPY", "KRW", "MXN", "MYR", "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
    ]
    private static let symbols: [String: String] = ["$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₹": "INR", "₩": "KRW"]
    private var cache: [String: (date: Date, rates: [String: Double])] = [:]

    func search(_ query: String) async -> [ResultItem] {
        guard Feature.currency.isOn, let request = parse(query),
              let rates = await rates(base: request.from), let rate = rates[request.to] else { return [] }
        let converted = request.amount * rate
        let display = "\(Calculator.format((converted * 100).rounded() / 100)) \(request.to)"
        let plain = Calculator.format((converted * 100).rounded() / 100, grouping: false)
        return [ResultItem(
            id: "currency", title: display,
            subtitle: "= \(Calculator.format(request.amount)) \(request.from) · 1 \(request.from) = \(Calculator.format(rate)) \(request.to)",
            icon: .symbol("dollarsign.arrow.circlepath", .green), accessory: "Currency", score: 9, recordsUsage: false,
            actions: [.copy(plain, title: "Copy Amount"), .paste(plain, title: "Paste Amount")]
        )]
    }

    private func parse(_ query: String) -> (amount: Double, from: String, to: String)? {
        let pattern = #"^\s*([$€£¥₹₩])?\s*(\d+(?:[.,]\d+)?)\s*([a-z]{3})?(?:\s+(?:to|in|as|=)\s+([a-z]{3}))?\s*$"#
        guard let groups = query.firstMatch(pattern), let number = groups[2],
              let amount = Double(number.replacingOccurrences(of: ",", with: ".")) else { return nil }
        guard let from = groups[3]?.uppercased() ?? groups[1].flatMap({ Self.symbols[$0] }),
              Self.supported.contains(from) else { return nil }
        let local = Locale.current.currency?.identifier ?? "USD"
        let to = groups[4]?.uppercased() ?? (from == local ? (local == "USD" ? "EUR" : "USD") : local)
        guard Self.supported.contains(to), to != from else { return nil }
        return (amount, from, to)
    }

    private func rates(base: String) async -> [String: Double]? {
        if let cached = cache[base], Date().timeIntervalSince(cached.date) < 3600 { return cached.rates }
        struct Response: Decodable { let rates: [String: Double] }
        for host in ["https://api.frankfurter.app/latest?from=", "https://api.frankfurter.dev/v1/latest?base="] {
            guard let url = URL(string: host + base),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let response = try? JSONDecoder().decode(Response.self, from: data) else { continue }
            cache[base] = (Date(), response.rates)
            return response.rates
        }
        return nil
    }
}
