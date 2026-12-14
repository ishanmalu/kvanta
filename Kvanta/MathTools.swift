import SwiftUI
import PencilKit
import Vision

// MARK: reading selected ink as text

enum InkOCR {
    /// Reads the strokes inside `rect` (page coordinates) as text lines, top to bottom.
    static func lines(_ drawing: PKDrawing, in rect: CGRect) async -> [String] {
        let r = rect.insetBy(dx: -12, dy: -12)
        var img = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { img = drawing.image(from: r, scale: 2) }
        let flat = UIGraphicsImageRenderer(size: img.size).image { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(origin: .zero, size: img.size)); img.draw(at: .zero)
        }
        guard let cg = flat.cgImage else { return [] }
        return await Task.detached(priority: .userInitiated) { () -> [String] in
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            req.customWords = ["sin", "cos", "tan", "sqrt", "log", "ln", "x", "y"]
            try? VNImageRequestHandler(cgImage: cg).perform([req])
            let obs = (req.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            return obs.compactMap { $0.topCandidates(1).first?.string }
        }.value
    }
}

// MARK: written maths ↔ calculator maths

enum MathText {
    /// Handwriting as read → something MathParser understands ("2x² + 3 = 7" → "2x^2+3=7").
    static func machine(_ s: String) -> String {
        var e = ""
        for ch in s {
            switch ch {
            case "×", "·", "•", "*": e.append("*")
            case "÷", ":": e.append("/")
            case "−", "–", "—": e.append("-")
            case "²": e.append("^2")
            case "³": e.append("^3")
            case "√": e.append("sqrt")
            case "π": e.append("pi")
            case ",": e.append(".")
            case " ": continue
            default: e.append(ch)
            }
        }
        // "X" read for a written x
        return e.replacingOccurrences(of: "X", with: "x")
    }

    /// Calculator maths → nice typed maths ("x^2*3" → "x² × 3").
    static func pretty(_ s: String) -> String {
        var t = s
        for (a, b) in [("^2", "²"), ("^3", "³"), ("sqrt", "√"), ("pi", "π"), ("*", " × "), ("/", " ÷ "), ("-", " − "), ("+", " + "), ("=", " = ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// "y = x^2 - 3" / "f(x) = …" → "x^2-3" if it's a graphable function of x.
    static func function(_ line: String) -> String? {
        var t = machine(line)
        for p in ["y=", "f(x)=", "Y=", "g(x)="] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        guard !t.contains("="), MathParser.usesX(t), MathParser.parse(t) != nil else { return nil }
        return t
    }
}

// MARK: step checker

struct StepResult: Identifiable {
    let id = UUID()
    let line: String
    enum Verdict { case start, ok, wrong(String), unreadable }
    let verdict: Verdict
}

enum StepChecker {
    /// Checks each line follows from the one before it. Equations must keep the same solutions;
    /// expressions must keep the same value for every x.
    static func check(_ lines: [String]) -> [StepResult] {
        var out: [StepResult] = []
        var prev: Step? = nil
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            guard let s = Step(machine: MathText.machine(line)) else {
                out.append(StepResult(line: line, verdict: .unreadable)); continue
            }
            if let p = prev {
                out.append(StepResult(line: line, verdict: p.same(as: s) ? .ok : .wrong(s.explain(after: p))))
            } else {
                // a first line with no x that's false: say so
                if s.isEquation && !s.usesX, let f = s.f(0), abs(f) > 1e-6 {
                    out.append(StepResult(line: line, verdict: .wrong("This isn't true")))
                } else { out.append(StepResult(line: line, verdict: .start)) }
            }
            prev = s
        }
        return out
    }

    struct Step {
        let lhs: Expr, rhs: Expr?
        let usesX: Bool
        var isEquation: Bool { rhs != nil }
        init?(machine m: String) {
            let sides = m.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            guard sides.count <= 2, let l = MathParser.parse(sides[0]) else { return nil }
            lhs = l
            if sides.count == 2 { guard let r = MathParser.parse(sides[1]) else { return nil }; rhs = r } else { rhs = nil }
            usesX = sides.contains { MathParser.usesX($0) }   // ("=" isn't a token, so check each side)
        }
        func f(_ x: Double) -> Double? {
            let v = lhs.eval(x) - (rhs?.eval(x) ?? 0)
            return v.isFinite ? v : nil
        }
        static let samples: [Double] = [-3.7, -1.3, 0.6, 1.9, 2.8, 5.3]
        static func close(_ a: Double, _ b: Double) -> Bool {
            !(a.isFinite && b.isFinite) || abs(a - b) <= 1e-6 * max(1, abs(a))
        }
        /// Solutions in −100…100 (sign changes + touching zeros).
        func roots() -> [Double] {
            var r: [Double] = []
            let n = 4000, a = -100.0, b = 100.0, h = (b - a) / Double(n)
            var x0 = a, y0 = f(a)
            for i in 1...n {
                let x1 = a + Double(i) * h, y1 = f(x1)
                if let p = y0, let q = y1 {
                    if abs(q) < 1e-9 { r.append(x1) }
                    else if p * q < 0 {
                        var lo = x0, hi = x1, flo = p
                        for _ in 0..<60 { let m = (lo + hi) / 2; guard let fm = f(m) else { break }; if flo * fm <= 0 { hi = m } else { lo = m; flo = fm } }
                        r.append((lo + hi) / 2)
                    }
                }
                x0 = x1; y0 = y1
            }
            return r.reduce(into: [Double]()) { acc, v in if !acc.contains(where: { abs($0 - v) < 1e-4 }) { acc.append(v) } }
        }
        func same(as next: Step) -> Bool {
            switch (isEquation, next.isEquation) {
            case (false, false):
                return Self.samples.allSatisfy { Self.close(lhs.eval($0), next.lhs.eval($0)) }
            case (true, true):
                if !usesX && !next.usesX {
                    let a = f(0).map { abs($0) < 1e-6 } ?? false, b = next.f(0).map { abs($0) < 1e-6 } ?? false
                    return a == b
                }
                let a = roots(), b = next.roots()
                return a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-3 }
            case (true, false), (false, true):
                // "= 3x + 3" style working under an expression: compare the right-hand sides
                let e1 = rhs ?? lhs, e2 = next.rhs ?? next.lhs
                return Self.samples.allSatisfy { Self.close(e1.eval($0), e2.eval($0)) }
            }
        }
        func explain(after p: Step) -> String {
            if isEquation && p.isEquation {
                func show(_ r: [Double]) -> String { r.isEmpty ? "no solution" : r.map { "x = " + NumberFormat.pretty($0) }.joined(separator: ", ") }
                if usesX || p.usesX { return "The line before gives \(show(p.roots())), this one gives \(show(roots()))" }
                return "This isn't true"
            }
            let a = p.rhs ?? p.lhs, b = rhs ?? lhs
            if let x = Self.samples.first(where: { !Self.close(a.eval($0), b.eval($0)) }) {
                let at = usesX || p.usesX ? "at x = \(NumberFormat.pretty(x)) " : ""
                return "Not equal: \(at)it's \(NumberFormat.pretty(a.eval(x))) before, \(NumberFormat.pretty(b.eval(x))) here"
            }
            return "Doesn't follow from the line before"
        }
    }
}

// MARK: variables written on the page ("g = 9.81")

enum PageVars {
    private static let re = try? NSRegularExpression(pattern: #"^\s*([A-Za-zα-ωΑ-Ω])\s*=\s*(-?\d+(?:[.,]\d+)?)\s*$"#)

    /// Single-letter (or Greek) names set to a number on their own line.
    static func find(_ lines: [String]) -> [String: Double] {
        var v: [String: Double] = [:]
        guard let re else { return v }
        for l in lines {
            let ns = l as NSString
            if let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                let name = ns.substring(with: m.range(at: 1)), num = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ",", with: ".")
                if let d = Double(num), !["x", "X", "o", "O"].contains(name) { v[name] = d }
            }
        }
        return v
    }

    /// Puts the values into a sum ("2 × g =" → "2 × (9.81) ="). Leaves x alone.
    static func substitute(_ s: String, _ vars: [String: Double]) -> String {
        guard !vars.isEmpty else { return s }
        var out = ""
        let chars = Array(s)
        for (i, ch) in chars.enumerated() {
            let before = i > 0 ? chars[i - 1] : " ", after = i + 1 < chars.count ? chars[i + 1] : " "
            if let v = vars[String(ch)], !before.isLetter, !after.isLetter {
                out += (before.isNumber || before == ")" ? "×" : "") + "(" + NumberFormat.pretty(v) + ")"
            } else { out.append(ch) }
        }
        return out
    }
}

// MARK: sums with units ("3 m/s × 4 s =" → 12 m)

struct Quantity {
    var value: Double
    var dims: [Int]   // m, kg, s, A, K
    static let none = [0, 0, 0, 0, 0]
}

enum UnitCalc {
    struct Mismatch: Error {}
    static let units: [String: (Double, [Int])] = [
        "m": (1, [1, 0, 0, 0, 0]), "cm": (0.01, [1, 0, 0, 0, 0]), "mm": (0.001, [1, 0, 0, 0, 0]), "km": (1000, [1, 0, 0, 0, 0]),
        "g": (0.001, [0, 1, 0, 0, 0]), "kg": (1, [0, 1, 0, 0, 0]),
        "s": (1, [0, 0, 1, 0, 0]), "ms": (0.001, [0, 0, 1, 0, 0]), "min": (60, [0, 0, 1, 0, 0]), "h": (3600, [0, 0, 1, 0, 0]),
        "N": (1, [1, 1, -2, 0, 0]), "kN": (1000, [1, 1, -2, 0, 0]),
        "J": (1, [2, 1, -2, 0, 0]), "kJ": (1000, [2, 1, -2, 0, 0]),
        "W": (1, [2, 1, -3, 0, 0]), "kW": (1000, [2, 1, -3, 0, 0]),
        "Pa": (1, [-1, 1, -2, 0, 0]), "Hz": (1, [0, 0, -1, 0, 0]),
        "A": (1, [0, 0, 0, 1, 0]), "V": (1, [2, 1, -3, -1, 0]), "C": (1, [0, 0, 1, 1, 0]), "Ω": (1, [2, 1, -3, -2, 0]), "K": (1, [0, 0, 0, 0, 1]),
    ]
    static let named: [(String, [Int])] = [("N", [1, 1, -2, 0, 0]), ("J", [2, 1, -2, 0, 0]), ("W", [2, 1, -3, 0, 0]), ("Pa", [-1, 1, -2, 0, 0]),
                                           ("V", [2, 1, -3, -1, 0]), ("Ω", [2, 1, -3, -2, 0]), ("Hz", [0, 0, -1, 0, 0])]

    enum Tok { case num(Double), unit(String), op(Character), lp, rp }

    static func tokens(_ s: String) -> [Tok]? {
        var t: [Tok] = []
        let c = Array(s.replacingOccurrences(of: "²", with: "^2").replacingOccurrences(of: "³", with: "^3"))
        var i = 0
        while i < c.count {
            let ch = c[i]
            if ch == " " { i += 1; continue }
            if ch.isNumber || ch == "." || ch == "," {
                var n = ""
                while i < c.count, c[i].isNumber || c[i] == "." || c[i] == "," { n.append(c[i] == "," ? "." : c[i]); i += 1 }
                guard let d = Double(n) else { return nil }
                t.append(.num(d)); continue
            }
            if ch.isLetter && ch != "x" || ch == "Ω" {
                var n = ""
                while i < c.count, (c[i].isLetter && c[i] != "x") || c[i] == "Ω" { n.append(c[i]); i += 1 }
                guard units[n] != nil else { return nil }
                t.append(.unit(n)); continue
            }
            switch ch {
            case "+": t.append(.op("+"))
            case "-", "−", "–": t.append(.op("-"))
            case "*", "×", "·", "x": t.append(.op("*"))
            case "/", "÷", ":": t.append(.op("/"))
            case "^": t.append(.op("^"))
            case "(": t.append(.lp)
            case ")": t.append(.rp)
            default: return nil
            }
            i += 1
        }
        return t
    }

    /// nil = not a sum with units. Throws Mismatch for e.g. "3 m + 2 s".
    static func evaluate(_ s: String) throws -> String? {
        guard let t = tokens(s), t.contains(where: { if case .unit = $0 { return true }; return false }) else { return nil }
        var p = P(t: t)
        guard let q = try p.expr(), p.i == t.count, q.value.isFinite else { return nil }
        // show it in a unit you used if that fits, else a named SI unit, else base units
        let used = t.compactMap { tok -> String? in if case .unit(let u) = tok { return u }; return nil }
        if let u = used.first(where: { units[$0]?.1 == q.dims }), let f = units[u]?.0 { return NumberFormat.pretty(q.value / f) + " " + u }
        if q.dims == Quantity.none { return NumberFormat.pretty(q.value) }
        if let n = named.first(where: { $0.1 == q.dims }) { return NumberFormat.pretty(q.value) + " " + n.0 }
        let sup: [Int: String] = [-3: "⁻³", -2: "⁻²", -1: "⁻¹", 2: "²", 3: "³", 4: "⁴"]
        let parts = zip(["m", "kg", "s", "A", "K"], q.dims).filter { $0.1 != 0 }.map { $0.0 + ($0.1 == 1 ? "" : (sup[$0.1] ?? "^\($0.1)")) }
        return NumberFormat.pretty(q.value) + " " + parts.joined(separator: "·")
    }

    struct P {
        let t: [Tok]; var i = 0
        mutating func expr() throws -> Quantity? {
            guard var a = try term() else { return nil }
            while i < t.count, case .op(let o) = t[i], o == "+" || o == "-" {
                i += 1
                guard let b = try term() else { return nil }
                guard a.dims == b.dims else { throw Mismatch() }
                a.value += o == "+" ? b.value : -b.value
            }
            return a
        }
        mutating func term() throws -> Quantity? {
            guard var a = try factor() else { return nil }
            while i < t.count {
                var div = false
                switch t[i] {
                case .op(let o) where o == "*" || o == "/": div = o == "/"; i += 1
                case .num, .unit, .lp: break          // "3 m" = 3 × m
                default: return a
                }
                guard let b = try factor() else { return nil }
                a = Quantity(value: div ? a.value / b.value : a.value * b.value, dims: zip(a.dims, b.dims).map { div ? $0 - $1 : $0 + $1 })
            }
            return a
        }
        mutating func factor() throws -> Quantity? {
            guard var a = try primary() else { return nil }
            if i + 1 < t.count, case .op("^") = t[i], case .num(let n) = t[i + 1], n == n.rounded(), abs(n) < 10 {
                i += 2
                a = Quantity(value: pow(a.value, n), dims: a.dims.map { $0 * Int(n) })
            }
            return a
        }
        mutating func primary() throws -> Quantity? {
            guard i < t.count else { return nil }
            switch t[i] {
            case .num(let d): i += 1; return Quantity(value: d, dims: Quantity.none)
            case .unit(let u): i += 1; guard let x = UnitCalc.units[u] else { return nil }; return Quantity(value: x.0, dims: x.1)
            case .lp:
                i += 1
                let e = try expr()
                guard i < t.count, case .rp = t[i] else { return nil }
                i += 1; return e
            case .op("-"):
                i += 1
                guard var e = try primary() else { return nil }
                e.value = -e.value; return e
            default: return nil
            }
        }
    }
}

// MARK: sheets opened from the selection box

/// "To text": what the selection says, typed, ready to copy or put on the page.
struct InkTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let lines: [String]
    let onPlace: (String) -> Void
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if lines.isEmpty { Text("Couldn't read anything there.").foregroundStyle(.secondary) }
                    else { TextEditor(text: $text).font(.system(size: 20, design: .serif)).frame(minHeight: 120) }
                } footer: { Text("Fix anything it misread, then copy it or put it on the page as typed text.") }
                if !lines.isEmpty {
                    Section {
                        Button { UIPasteboard.general.string = text; Haptic.success(); dismiss() } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { onPlace(text); dismiss() } label: { Label("Replace the ink with this text", systemImage: "textformat") }
                    }
                }
            }
            .navigationTitle("Handwriting to text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { text = lines.map(Self.tidy).joined(separator: "\n") }
        }
    }

    /// Maths lines get typeset symbols; ordinary words stay as they are.
    static func tidy(_ l: String) -> String {
        let m = MathText.machine(l)
        let isMaths = m.contains(where: { "+-*/^=".contains($0) }) && MathParser.parse(m.split(separator: "=").first.map(String.init) ?? m) != nil
        return isMaths ? MathText.pretty(m) : l
    }
}

/// "Check steps": a ✓ or ✗ per line, with why the first wrong one is wrong.
struct StepSheet: View {
    @Environment(\.dismiss) private var dismiss
    let results: [StepResult]
    private var firstWrong: Int? { results.firstIndex { if case .wrong = $0.verdict { return true }; return false } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if results.isEmpty { Text("Couldn't read any lines there. Write one step per line.").foregroundStyle(.secondary) }
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, r in
                        HStack(alignment: .top, spacing: 12) {
                            icon(r.verdict).font(.title3)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(MathText.pretty(MathText.machine(r.line))).font(.system(size: 19, design: .serif))
                                if case .wrong(let why) = r.verdict { Text(why).font(.subheadline).foregroundStyle(.red) }
                                if case .unreadable = r.verdict { Text("Couldn't read this line as maths").font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                        .listRowBackground(i == firstWrong ? Color.red.opacity(0.08) : nil)
                    }
                } footer: {
                    if let w = firstWrong { Text("Line \(w + 1) is the first step that doesn't follow.") }
                    else if !results.isEmpty { Text("Every step follows from the one before.") }
                }
            }
            .navigationTitle("Check my steps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func icon(_ v: StepResult.Verdict) -> some View {
        switch v {
        case .start: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .wrong: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .unreadable: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        }
    }
}


#if DEBUG
/// Launch with -mathtest: checks the maths tools and writes Documents/mathtest.txt.
enum MathSelfTest {
    static func run() {
        var out: [String] = []
        func t(_ name: String, _ ok: Bool, _ got: Any) { out.append((ok ? "PASS " : "FAIL ") + name + "  → \(got)") }
        func u(_ s: String) -> String { (try? UnitCalc.evaluate(s)).flatMap { $0 } ?? "nil" }
        t("3 m/s × 4 s", u("3 m/s × 4 s") == "12 m", u("3 m/s × 4 s"))
        t("5 km + 300 m", u("5 km + 300 m") == "5.3 km", u("5 km + 300 m"))
        t("2 kg × 9.81 m/s²", u("2 kg × 9.81 m/s²") == "19.62 N", u("2 kg × 9.81 m/s²"))
        t("10 N × 3 m", u("10 N × 3 m") == "30 J", u("10 N × 3 m"))
        var mismatch = false; do { _ = try UnitCalc.evaluate("3 m + 2 s") } catch { mismatch = true }
        t("3 m + 2 s mismatch", mismatch, mismatch)
        let solved = InkMath.solve("3 m/s × 4 s =")
        t("solve with units", solved?.answer == "12 m", solved?.answer ?? "nil")
        InkMath.vars = PageVars.find(["g = 9.81", "m=2", "48 + 27 ="])
        t("vars found", InkMath.vars == ["g": 9.81, "m": 2], InkMath.vars)
        let v = InkMath.solve("m × g =")
        t("m × g = with vars", v?.answer == "19.62", v?.answer ?? "nil")
        let v2 = InkMath.solve("2g =")
        t("2g = with vars", v2?.answer == "19.62", v2?.answer ?? "nil")
        InkMath.vars = [:]
        let plain = InkMath.solve("48 + 27 =")
        t("plain sum still works", plain?.answer == "75", plain?.answer ?? "nil")
        func verdicts(_ l: [String]) -> String {
            StepChecker.check(l).map { r in switch r.verdict { case .start: "S"; case .ok: "✓"; case .wrong: "✗"; case .unreadable: "?" } }.joined()
        }
        t("good steps", verdicts(["2x + 3 = 7", "2x = 4", "x = 2"]) == "S✓✓", verdicts(["2x + 3 = 7", "2x = 4", "x = 2"]))
        t("bad step found", verdicts(["2x + 3 = 7", "2x = 10", "x = 5"]) == "S✗✓", verdicts(["2x + 3 = 7", "2x = 10", "x = 5"]))
        t("expand ok", verdicts(["(x+1)^2", "x^2 + 2x + 1"]) == "S✓", verdicts(["(x+1)^2", "x^2 + 2x + 1"]))
        t("expand wrong", verdicts(["(x+1)²", "x² + 1"]) == "S✗", verdicts(["(x+1)²", "x² + 1"]))
        t("quadratic", verdicts(["x² - 5x + 6 = 0", "(x-2)(x-3) = 0", "x = 2"]) == "S✓✗", verdicts(["x² - 5x + 6 = 0", "(x-2)(x-3) = 0", "x = 2"]))
        t("graph y = x² − 3", MathText.function("y = x² − 3") == "x^2-3", MathText.function("y = x² − 3") ?? "nil")
        t("not a graph", MathText.function("2 + 3 = 5") == nil, MathText.function("2 + 3 = 5") ?? "nil")
        t("pretty", MathText.pretty("x^2*3=12") == "x² × 3 = 12", MathText.pretty("x^2*3=12"))
        let pass = out.filter { $0.hasPrefix("PASS") }.count
        out.insert("\(pass)/\(out.count) passed", at: 0)
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("mathtest.txt")
        try? out.joined(separator: "\n").write(to: u, atomically: true, encoding: .utf8)
    }
}
#endif
