import Foundation

/// Small expression parser/evaluator used by the calculator and graph mode.
/// Supports + − × ÷ ^, parentheses, implicit multiplication (2x, 3sin x, (x+1)(x−1)),
/// functions sin cos tan asin acos atan sinh cosh tanh sqrt cbrt ln log abs exp floor ceil,
/// constants π/pi, e, and the variable x.
indirect enum Expr {
    case num(Double)
    case x
    case neg(Expr)
    case bin(Character, Expr, Expr)
    case fn(String, Expr)

    /// Radians per angle unit for trig: 1 (radians) or π/180 (degrees, calculator only).
    static var angle: Double = 1

    func eval(_ xv: Double = 0) -> Double {
        switch self {
        case .num(let v): return v
        case .x: return xv
        case .neg(let e): return -e.eval(xv)
        case .bin(let op, let a, let b):
            let l = a.eval(xv), r = b.eval(xv)
            switch op {
            case "+": return l + r
            case "-": return l - r
            case "*": return l * r
            case "/": return l / r
            case "^": return pow(l, r)
            default: return .nan
            }
        case .fn(let n, let a):
            let v = a.eval(xv)
            switch n {
            case "sin": return sin(v * Expr.angle)
            case "cos": return cos(v * Expr.angle)
            case "tan": return tan(v * Expr.angle)
            case "asin", "arcsin": return asin(v) / Expr.angle
            case "acos", "arccos": return acos(v) / Expr.angle
            case "atan", "arctan": return atan(v) / Expr.angle
            case "sinh": return sinh(v)
            case "cosh": return cosh(v)
            case "tanh": return tanh(v)
            case "sqrt", "√": return sqrt(v)
            case "cbrt", "∛": return cbrt(v)
            case "ln": return log(v)
            case "log": return log10(v)
            case "abs": return abs(v)
            case "exp": return exp(v)
            case "floor": return floor(v)
            case "ceil": return ceil(v)
            default: return .nan
            }
        }
    }
}

struct MathParser {
    static let functions: Set<String> = ["sin","cos","tan","asin","acos","atan","arcsin","arccos","arctan","sinh","cosh","tanh","sqrt","cbrt","ln","log","abs","exp","floor","ceil"]

    enum Tok: Equatable { case num(Double), id(String), op(Character), lp, rp }

    private var toks: [Tok] = []
    private var i = 0

    /// Parses "y = …", "f(x) = …" or a bare expression.
    static func parse(_ raw: String) -> Expr? {
        var s = raw
        if let eq = s.firstIndex(of: "=") {
            let lhs = s[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            if lhs == "y" || lhs.hasSuffix("(x)") || lhs.isEmpty { s = String(s[s.index(after: eq)...]) }
        }
        var p = MathParser()
        guard let t = tokenize(s) else { return nil }
        p.toks = t
        guard let e = p.expr(), p.i == p.toks.count else { return nil }
        return e
    }

    static func evaluate(_ s: String) -> Double? {
        guard let e = parse(s) else { return nil }
        let v = e.eval()
        return v.isFinite ? v : nil
    }

    static func usesX(_ s: String) -> Bool {
        guard let t = tokenize(s) else { return false }
        return t.contains(.id("x"))
    }

    private static func tokenize(_ s: String) -> [Tok]? {
        let map: [Character: String] = ["×": "*", "·": "*", "÷": "/", "−": "-", "–": "-", "π": " pi ", "²": "^2", "³": "^3", "√": " sqrt ", "∛": " cbrt "]
        var src = ""
        for c in s { src += map[c] ?? String(c) }
        var out: [Tok] = []
        let chars = Array(src)
        var k = 0
        while k < chars.count {
            let c = chars[k]
            if c.isWhitespace { k += 1; continue }
            if c.isNumber || c == "." {
                var j = k
                while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                guard let v = Double(String(chars[k..<j])) else { return nil }
                out.append(.num(v)); k = j; continue
            }
            if c.isLetter {
                var j = k
                while j < chars.count, chars[j].isLetter { j += 1 }
                var word = String(chars[k..<j]).lowercased()
                // split things like "xsin" or "2pix" into known pieces
                while !word.isEmpty {
                    if let f = functions.sorted(by: { $0.count > $1.count }).first(where: { word.hasPrefix($0) }) {
                        out.append(.id(f)); word.removeFirst(f.count)
                    } else if word.hasPrefix("pi") {
                        out.append(.id("pi")); word.removeFirst(2)
                    } else {
                        let ch = String(word.removeFirst())
                        guard ch == "x" || ch == "e" else { return nil }
                        out.append(.id(ch))
                    }
                }
                k = j; continue
            }
            switch c {
            case "+", "-", "*", "/", "^": out.append(.op(c))
            case "(", "[": out.append(.lp)
            case ")", "]": out.append(.rp)
            case "|":
                // |a| → abs(a): treat first | as "abs(" and next as ")"
                let opens = out.filter { if case .id("abs|") = $0 { return true }; return false }.count
                let closes = out.filter { $0 == .rp }.count
                _ = closes
                out.append(opens % 2 == 0 ? .id("abs|") : .rp)
            default: return nil
            }
            k += 1
        }
        // rewrite abs| markers
        var fixed: [Tok] = []
        var depth = 0
        for t in out {
            if t == .id("abs|") {
                if depth == 0 { fixed += [.id("abs"), .lp]; depth = 1 } else { fixed.append(.rp); depth = 0 }
            } else { fixed.append(t) }
        }
        return fixed
    }

    private var peek: Tok? { i < toks.count ? toks[i] : nil }

    private mutating func expr() -> Expr? {
        guard var l = term() else { return nil }
        while let t = peek, case .op(let o) = t, o == "+" || o == "-" {
            i += 1
            guard let r = term() else { return nil }
            l = .bin(o, l, r)
        }
        return l
    }

    private mutating func term() -> Expr? {
        guard var l = unary() else { return nil }
        while let t = peek {
            if case .op(let o) = t, o == "*" || o == "/" {
                i += 1
                guard let r = unary() else { return nil }
                l = .bin(o, l, r)
            } else if startsPrimary(t) {
                // implicit multiplication
                guard let r = power() else { return nil }
                l = .bin("*", l, r)
            } else { break }
        }
        return l
    }

    private func startsPrimary(_ t: Tok) -> Bool {
        switch t { case .num, .id, .lp: return true; default: return false }
    }

    private mutating func unary() -> Expr? {
        if let t = peek, case .op(let o) = t, o == "-" || o == "+" {
            i += 1
            guard let e = unary() else { return nil }
            return o == "-" ? .neg(e) : e
        }
        return power()
    }

    private mutating func power() -> Expr? {
        guard let b = primary() else { return nil }
        if let t = peek, case .op("^") = t {
            i += 1
            guard let e = unary() else { return nil }   // right-assoc, allows 2^-x
            return .bin("^", b, e)
        }
        return b
    }

    private mutating func primary() -> Expr? {
        guard let t = peek else { return nil }
        i += 1
        switch t {
        case .num(let v): return .num(v)
        case .lp:
            guard let e = expr(), peek == .rp else { return nil }
            i += 1
            return e
        case .id(let s):
            if s == "x" { return .x }
            if s == "pi" { return .num(.pi) }
            if s == "e" { return .num(M_E) }
            if Self.functions.contains(s) {
                // sin x, sin(x), sin^2 x
                var powr: Expr? = nil
                if let t = peek, case .op("^") = t { i += 1; powr = primary() }
                guard let arg = power() else { return nil }
                let f = Expr.fn(s, arg)
                if let p = powr { return .bin("^", f, p) }
                return f
            }
            return nil
        default: return nil
        }
    }
}

enum NumberFormat {
    /// Every digit, written so the calculator can keep using it: 1.5e-07 → 1.5×10^(-7).
    static func exact(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        let d = "\(v)"
        guard let e = d.firstIndex(where: { $0 == "e" || $0 == "E" }) else { return d }
        let exp = Int(d[d.index(after: e)...]) ?? 0
        return "\(d[..<e])×10^(\(exp))"
    }

    static func pretty(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e12 { return String(Int64(v)) }
        if abs(v) >= 1e7 || abs(v) < 1e-4 { return String(format: "%.5g", v) }
        var s = String(format: "%.8f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}
