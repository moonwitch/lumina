import Foundation

/// Evaluates arithmetic like `2^10 / (3 + 1)`, `sqrt(2) * pi` or `20% of 150`.
enum Calculator {
    static func evaluate(_ input: String) -> Double? {
        guard var parser = try? Parser(input), let value = try? parser.parse(), value.isFinite else { return nil }
        return value
    }

    /// True when the input is more than a bare number or word, so typing "42" or "safari" shows no result.
    static func looksLikeExpression(_ input: String) -> Bool {
        let s = input.lowercased()
        guard s.contains(where: \.isNumber) || s.contains("pi") || s.contains("π") else { return false }
        if s.contains(where: { "+-*/^%()×÷!".contains($0) }) { return true }
        return Parser.functions.keys.contains { s.hasPrefix($0) }
    }

    private static let groupedFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 10
        return f
    }()

    private static let plainFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 10
        f.usesGroupingSeparator = false
        return f
    }()

    static func format(_ value: Double, grouping: Bool = true) -> String {
        let magnitude = abs(value)
        if magnitude >= 1e15 || (magnitude < 1e-9 && magnitude > 0) {
            return String(format: "%.10g", value)
        }
        let formatter = grouping ? groupedFormatter : plainFormatter
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

private struct Parser {
    enum Token: Equatable {
        case number(Double)
        case ident(String)
        case op(Character)
        case lparen, rparen, comma
    }

    struct ParseError: Error {}

    static let functions: [String: ([Double]) -> Double?] = [
        "sqrt": { $0.count == 1 ? sqrt($0[0]) : nil },
        "cbrt": { $0.count == 1 ? cbrt($0[0]) : nil },
        "abs": { $0.count == 1 ? abs($0[0]) : nil },
        "sin": { $0.count == 1 ? sin($0[0]) : nil },
        "cos": { $0.count == 1 ? cos($0[0]) : nil },
        "tan": { $0.count == 1 ? tan($0[0]) : nil },
        "asin": { $0.count == 1 ? asin($0[0]) : nil },
        "acos": { $0.count == 1 ? acos($0[0]) : nil },
        "atan": { $0.count == 1 ? atan($0[0]) : nil },
        "log": { $0.count == 1 ? log10($0[0]) : nil },
        "ln": { $0.count == 1 ? log($0[0]) : nil },
        "log2": { $0.count == 1 ? log2($0[0]) : nil },
        "exp": { $0.count == 1 ? exp($0[0]) : nil },
        "round": { $0.count == 1 ? $0[0].rounded() : nil },
        "floor": { $0.count == 1 ? floor($0[0]) : nil },
        "ceil": { $0.count == 1 ? ceil($0[0]) : nil },
        "min": { $0.isEmpty ? nil : $0.min() },
        "max": { $0.isEmpty ? nil : $0.max() },
        "pow": { $0.count == 2 ? pow($0[0], $0[1]) : nil },
    ]

    static let constants: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E, "tau": 2 * .pi]

    private var tokens: [Token]
    private var pos = 0

    init(_ input: String) throws {
        tokens = try Self.tokenize(input)
    }

    mutating func parse() throws -> Double {
        guard !tokens.isEmpty else { throw ParseError() }
        let value = try expression()
        guard pos == tokens.count else { throw ParseError() }
        return value
    }

    private static func tokenize(_ input: String) throws -> [Token] {
        let chars = Array(input.lowercased())
        let commaIsDecimal = Locale.current.decimalSeparator == ","
        var tokens: [Token] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
            } else if c.isNumber || c == "." {
                var literal = ""
                while i < chars.count {
                    let d = chars[i]
                    if d.isNumber || d == "." {
                        literal.append(d)
                    } else if d == "_" {
                        // digit separator
                    } else if d == ",", commaIsDecimal, i + 1 < chars.count, chars[i + 1].isNumber {
                        literal.append(".")
                    } else if d == "e", i + 1 < chars.count,
                              chars[i + 1].isNumber || ("+-".contains(chars[i + 1]) && i + 2 < chars.count && chars[i + 2].isNumber) {
                        literal.append("e")
                        if !chars[i + 1].isNumber { i += 1; literal.append(chars[i]) }
                    } else {
                        break
                    }
                    i += 1
                }
                guard let value = Double(literal) else { throw ParseError() }
                tokens.append(.number(value))
            } else if c.isLetter || c == "π" {
                var name = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "π" {
                    name.append(chars[i])
                    i += 1
                }
                tokens.append(.ident(name))
            } else {
                switch c {
                case "+", "-", "/", "^", "%", "!": tokens.append(.op(c))
                case "*":
                    if i + 1 < chars.count, chars[i + 1] == "*" {
                        tokens.append(.op("^"))
                        i += 1
                    } else {
                        tokens.append(.op("*"))
                    }
                case "×": tokens.append(.op("*"))
                case "÷": tokens.append(.op("/"))
                case "(": tokens.append(.lparen)
                case ")": tokens.append(.rparen)
                case ",": tokens.append(.comma)
                default: throw ParseError()
                }
                i += 1
            }
        }
        return tokens
    }

    private func peek(_ offset: Int = 0) -> Token? {
        pos + offset < tokens.count ? tokens[pos + offset] : nil
    }

    private mutating func expression() throws -> Double {
        var value = try term()
        while let token = peek() {
            if token == .op("+") {
                pos += 1
                value += try term()
            } else if token == .op("-") {
                pos += 1
                value -= try term()
            } else {
                break
            }
        }
        return value
    }

    private mutating func term() throws -> Double {
        var value = try unary()
        while let token = peek() {
            switch token {
            case .op("*"):
                pos += 1
                value *= try unary()
            case .op("/"):
                pos += 1
                value /= try unary()
            case .op("%"):
                pos += 1
                value = value.truncatingRemainder(dividingBy: try unary())
            case .ident("of"):
                pos += 1
                value *= try unary()
            case .number, .lparen, .ident:
                // Implicit multiplication: 2pi, 3(4+1)
                value *= try unary()
            default:
                return value
            }
        }
        return value
    }

    private mutating func unary() throws -> Double {
        if peek() == .op("-") {
            pos += 1
            return -(try unary())
        }
        if peek() == .op("+") {
            pos += 1
            return try unary()
        }
        return try power()
    }

    private mutating func power() throws -> Double {
        let base = try postfix()
        if peek() == .op("^") {
            pos += 1
            return pow(base, try unary())
        }
        return base
    }

    private mutating func postfix() throws -> Double {
        var value = try primary()
        while true {
            if peek() == .op("!") {
                pos += 1
                guard value >= 0, value == value.rounded(), value <= 170 else { throw ParseError() }
                value = tgamma(value + 1)
            } else if peek() == .op("%"), !startsOperand(peek(1)) {
                // A trailing % is a percentage; between operands it is modulo.
                pos += 1
                value /= 100
            } else {
                return value
            }
        }
    }

    private func startsOperand(_ token: Token?) -> Bool {
        switch token {
        case .number, .lparen: return true
        case let .ident(name): return name != "of"
        default: return false
        }
    }

    private mutating func primary() throws -> Double {
        guard let token = peek() else { throw ParseError() }
        pos += 1
        switch token {
        case let .number(value):
            return value
        case .lparen:
            let value = try expression()
            if peek() == .rparen { pos += 1 } else if peek() != nil { throw ParseError() }
            return value
        case let .ident(name):
            if let function = Self.functions[name] {
                var args: [Double] = []
                if peek() == .lparen {
                    pos += 1
                    if peek() != .rparen {
                        args.append(try expression())
                        while peek() == .comma {
                            pos += 1
                            args.append(try expression())
                        }
                    }
                    if peek() == .rparen { pos += 1 }
                } else {
                    args = [try unary()]
                }
                guard let result = function(args) else { throw ParseError() }
                return result
            }
            if let constant = Self.constants[name] { return constant }
            throw ParseError()
        default:
            throw ParseError()
        }
    }
}
