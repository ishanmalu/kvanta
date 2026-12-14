import SwiftUI
import PencilKit
import Vision

/// A handwritten word the spell checker thinks is wrong. `rect` is in page points.
struct SpellIssue: Identifiable, Equatable {
    let id = UUID()
    let word: String
    let rect: CGRect
    let guesses: [String]
}

/// Reads the ink a moment after you stop writing (on-device Vision), checks each
/// word against the system dictionary and marks mistakes with a red squiggle.
/// Tap the squiggle to swap the ink for the corrected word. Off with `spell.on`.
/// A handwritten sum ending in "=" and its answer. `rect` is the written line in page points.
struct MathHint: Identifiable, Equatable {
    let id = UUID()
    let expr: String
    let answer: String
    let remainder: String?     // "3 r 2" for whole-number division
    let rect: CGRect
    var bracket = false        // written as long division: 12 ) 145
    var steps: [String] = []
    var written: String? = nil // what you wrote after "=", if anything
    var glyphs: [InkRecognizer.Glyph] = []   // the strokes it read (stroke reader only), for "fix the reading"
    var correct: Bool? { written.map { w in
        guard let a = Double(answer), let v = Double(w) else { return false }
        let dec = w.split(separator: ".").dropFirst().first?.count ?? 0
        return abs(a - v) <= 0.5 * pow(10, -Double(dec)) + 1e-9 || (remainder.map { $0.replacingOccurrences(of: " ", with: "") == w.replacingOccurrences(of: " ", with: "") } ?? false)
    } }
}

enum InkMath {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "math.on") as? Bool ?? true }

    /// "12 + 35 =", "144 ÷ 12=", "7x8 =", "(3+4)·2 =" → answer. Needs the trailing "=" (that's the shortcut),
    /// and nothing already written after it.
    /// Turns typed fixes into recogniser labels: "*"/"x" → "×", "-" → "−", ":" → "÷".
    static func canonical(_ s: String) -> String {
        String(s.compactMap { ch -> Character? in
            switch ch {
            case " ": return nil
            case "*", "x", "X": return "×"
            case "-", "–": return "−"
            case ":": return "÷"
            default: return ch
            }
        })
    }

    /// Sums found by the stroke reader.
    static func hints(_ rows: [InkRecognizer.Row]) -> [MathHint] {
        var out: [MathHint] = []
        let digit: (Character) -> Bool = { $0.isNumber }
        let mathy: (Character) -> Bool = { "0123456789+−×÷/().".contains($0) }
        for row in rows where row.glyphs.count >= 3 {
            let g = row.glyphs
            func rect(_ s: ArraySlice<InkRecognizer.Glyph>) -> CGRect { s.dropFirst().reduce(s.first!.rect) { $0.union($1.rect) } }
            // long division: digits ) digits
            if let k = g.firstIndex(where: { $0.label == ")" }), k > 0, k < g.count - 1,
               g[..<k].allSatisfy({ digit($0.label) }), g[(k + 1)...].allSatisfy({ digit($0.label) }),
               g.allSatisfy({ $0.score < InkRecognizer.good }),
               let (a, b) = longDivision(InkRecognizer.text(g)) {
                let v = (Double(a) / Double(b) * 1e4).rounded() / 1e4
                out.append(MathHint(expr: "\(a) ÷ \(b)", answer: NumberFormat.pretty(v), remainder: "\(a / b) r \(a % b)",
                                    rect: rect(g[...]), bracket: true, steps: steps(a, b), glyphs: g))
                continue
            }
            // "… =" with optionally your answer after it
            guard let e = g.lastIndex(where: { $0.label == "=" }), e >= 2 else { continue }
            let after = g[(e + 1)...]
            guard after.allSatisfy({ digit($0.label) || $0.label == "." || $0.label == "−" }) else { continue }
            // walk left from "=" while characters are maths and close together
            var s = e
            while s > 0 {
                let prev = g[s - 1], cur = g[s]
                guard mathy(prev.label), prev.score < InkRecognizer.good * 1.5,
                      cur.rect.minX - prev.rect.maxX < row.rect.height * 1.2 else { break }
                s -= 1
            }
            guard e - s >= 2 else { continue }
            let text = InkRecognizer.text(Array(g[s...e])) + InkRecognizer.text(Array(after))
            if let r = solve(text) {
                out.append(MathHint(expr: r.expr, answer: r.answer, remainder: r.remainder, rect: rect(g[s...]),
                                    written: r.written, glyphs: Array(g[s...e])))
            }
        }
        return out
    }

    /// Long division written with the bracket: "12 ) 145", "12|145", "12⟌145".
    static func longDivision(_ line: String) -> (a: Int, b: Int)? {
        let t = line.filter { !$0.isWhitespace && !"_‾¯".contains($0) }
        guard let i = t.firstIndex(where: { ")]|}⟌>〕".contains($0) }) else { return nil }
        let l = t[..<i], r = t[t.index(after: i)...].replacingOccurrences(of: "O", with: "0").replacingOccurrences(of: "o", with: "0")
        guard !l.isEmpty, !r.isEmpty, l.allSatisfy({ $0.isASCII && $0.isNumber }), r.allSatisfy({ $0.isASCII && $0.isNumber }),
              let b = Int(l), let a = Int(r), b > 0, a.description.count <= 9 else { return nil }
        return (a, b)
    }

    /// School long-division steps for a ÷ b.
    static func steps(_ a: Int, _ b: Int) -> [String] {
        var out: [String] = [], cur = 0, q = ""
        for d in String(a) {
            cur = cur * 10 + Int(String(d))!
            let k = cur / b
            if k > 0 || !out.isEmpty {
                out.append("\(cur) ÷ \(b) = \(k)   →   \(cur) − \(k * b) = \(cur - k * b)")
            }
            q += "\(k)"
            cur -= k * b
        }
        out.append("Answer: \(a / b)" + (a % b == 0 ? "" : " remainder \(a % b)"))
        return out
    }

    /// Values written on the page ("g = 9.81"), used by later sums.
    nonisolated(unsafe) static var vars: [String: Double] = [:]

    static func solve(_ line: String) -> (expr: String, answer: String, remainder: String?, written: String?)? {
        var t = PageVars.substitute(line.trimmingCharacters(in: .whitespaces), vars)
        // "48 + 27 = 75" → check what you wrote
        var written: String? = nil
        if let eq = t.lastIndex(of: "="), t.index(after: eq) < t.endIndex {
            let rhs = t[t.index(after: eq)...].filter { !$0.isWhitespace }
                .replacingOccurrences(of: "O", with: "0").replacingOccurrences(of: "o", with: "0").replacingOccurrences(of: ",", with: ".")
            let isNum = !rhs.isEmpty && (Double(rhs) != nil || rhs.range(of: #"^\d+r\d+$"#, options: .regularExpression) != nil)
            if isNum { written = rhs.replacingOccurrences(of: "r", with: " r "); t = String(t[...eq]) }
        }
        for q in ["=?", "= ?", "=_"] where t.hasSuffix(q) { t = String(t.dropLast(q.count)) + "=" }
        // a short "=" often reads as "-" or "_": a trailing operator can't be anything else
        if (t.hasSuffix("-") || t.hasSuffix("_") || t.hasSuffix("—")) && t.dropLast().contains(where: { "+-−×x*÷/:".contains($0) }) {
            t = String(t.dropLast()) + "="
        }
        guard t.hasSuffix("=") else { return nil }
        t.removeLast()
        if let eq = t.lastIndex(of: "=") { t = String(t[t.index(after: eq)...]) }   // "a = 3+4 =" → "3+4"
        // sums with units: "3 m/s × 4 s =" → 12 m
        if t.contains(where: { $0.isLetter && !"xXoO".contains($0) }) {
            do {
                if let u = try UnitCalc.evaluate(t) { return (t.trimmingCharacters(in: .whitespaces), u, nil, nil) }
            } catch { return (t.trimmingCharacters(in: .whitespaces), "units don't match", nil, nil) }
            return nil
        }
        var e = ""
        for ch in t {
            switch ch {
            case "×", "x", "X", "*", "·", "•": e.append("*")
            case "÷", ":", "/": e.append("/")
            case "−", "–", "—", "-": e.append("-")
            case "+", "(", ")", "^", ".": e.append(ch)
            case ",": e.append(".")
            case "O", "o": e.append("0")          // common handwriting misread
            case " ": continue
            default:
                guard ch.isNumber, ch.isASCII else { return nil }
                e.append(ch)
            }
        }
        guard e.contains(where: \.isNumber), e.dropFirst().contains(where: { "+-*/^".contains($0) }),
              let v = MathParser.evaluate(e), v.isFinite else { return nil }
        var rem: String? = nil
        let parts = e.split(separator: "/")
        if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), b != 0, a % b != 0 {
            rem = "\(a / b) r \(a % b)"
        }
        let shown = e.replacingOccurrences(of: "*", with: "×").replacingOccurrences(of: "/", with: "÷")
        return (shown, NumberFormat.pretty((v * 1e4).rounded() / 1e4), rem, written)
    }
}

@MainActor
final class SpellCheck: ObservableObject {
    @Published var issues: [UUID: [SpellIssue]] = [:]
    @Published var answers: [UUID: [MathHint]] = [:]
    private var pending: [UUID: DispatchWorkItem] = [:]
    private var ignored = Set<String>()
    private var generation: [UUID: Int] = [:]
    /// Sums you chose to answer yourself: no bubble for these.
    private var mine = Set<String>()
    func writeMyself(_ h: MathHint, page: UUID) { mine.insert(h.expr); remove(h, page: page) }

    /// You corrected what it read: teach it each character, then re-solve.
    func correct(_ h: MathHint, to text: String, page: UUID) {
        let chars = Array(InkMath.canonical(text))
        let exprGlyphs = h.glyphs
        if !exprGlyphs.isEmpty, chars.count == exprGlyphs.count {
            for (c, g) in zip(chars, exprGlyphs) where c != g.label { InkRecognizer.learn(c, g.strokes) }
        }
        let fixed: MathHint?
        if h.bracket, let (a, b) = InkMath.longDivision(text) {
            let v = (Double(a) / Double(b) * 1e4).rounded() / 1e4
            fixed = MathHint(expr: "\(a) ÷ \(b)", answer: NumberFormat.pretty(v), remainder: "\(a / b) r \(a % b)", rect: h.rect, bracket: true, steps: InkMath.steps(a, b))
        } else {
            let t = text.trimmingCharacters(in: .whitespaces)
            fixed = InkMath.solve(t.hasSuffix("=") || h.written != nil ? t : t + "=").map {
                MathHint(expr: $0.expr, answer: $0.answer, remainder: $0.remainder, rect: h.rect, written: $0.written)
            }
        }
        guard let i = answers[page]?.firstIndex(where: { $0.id == h.id }) else { return }
        if let fixed { answers[page]?[i] = fixed } else { answers[page]?.remove(at: i) }
    }

    static var enabled: Bool { UserDefaults.standard.object(forKey: "spell.on") as? Bool ?? true }

    /// Languages to accept a word in: English plus the device's languages.
    private lazy var languages: [String] = {
        let avail = UITextChecker.availableLanguages
        var out: [String] = []
        for pref in ["en_US"] + Locale.preferredLanguages.prefix(2).map({ $0.replacingOccurrences(of: "-", with: "_") }) {
            let base = String(pref.prefix(2))
            if let hit = avail.first(where: { $0 == pref }) ?? avail.first(where: { $0.hasPrefix(base) }), !out.contains(hit) { out.append(hit) }
        }
        return out.isEmpty ? ["en_US"] : out
    }()

    func clear() { pending.values.forEach { $0.cancel() }; pending = [:]; issues = [:] }
    func clearMath() { answers = [:] }
    func remove(_ hint: MathHint, page: UUID) { answers[page]?.removeAll { $0.id == hint.id } }

    func schedule(_ d: PKDrawing, page: UUID, size: CGSize) {
        pending[page]?.cancel()
        if !Self.enabled { issues[page] = nil }
        if !InkMath.enabled { answers[page] = nil }
        guard Self.enabled || InkMath.enabled else { return }
        let w = DispatchWorkItem { [weak self] in self?.run(d, page: page, size: size) }
        pending[page] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (ProcessInfo.processInfo.isLowPowerModeEnabled ? 2.5 : 1.1), execute: w)
    }

    func ignore(_ issue: SpellIssue, page: UUID, learn: Bool) {
        if learn { UITextChecker.learnWord(issue.word) } else { ignored.insert(issue.word.lowercased()) }
        issues[page]?.removeAll { $0.word.lowercased() == issue.word.lowercased() }
    }

    func remove(_ issue: SpellIssue, page: UUID) { issues[page]?.removeAll { $0.id == issue.id } }

    // What's already been read on each page, so a new stroke only re-reads its own strip.
    private var seen: [UUID: Set<String>] = [:]
    private var wordsCache: [UUID: [(String, CGRect)]] = [:]
    private var linesCache: [UUID: [([String], CGRect)]] = [:]
    private var rowsCache: [UUID: [InkRecognizer.Row]] = [:]
    /// Page text for handwriting search (so search doesn't need its own OCR pass).
    var onText: ((UUID, String) -> Void)?

    private func run(_ d: PKDrawing, page: UUID, size: CGSize) {
        guard !d.strokes.isEmpty else {
            issues[page] = []; answers[page] = []; seen[page] = []; wordsCache[page] = []; linesCache[page] = []; rowsCache[page] = []
            onText?(page, ""); return
        }
        // 1. Which part of the page changed since the last read?
        let bounds = d.strokes.map(\.renderBounds)
        let now = Set(bounds.map { "\($0)" })
        var band = CGRect(origin: .zero, size: size)
        if let old = seen[page], old.isSubset(of: now) {
            // only added strokes: re-read just their strip (erasing/undo → whole page, below)
            let added = bounds.filter { !old.contains("\($0)") }
            guard let first = added.first else { return }          // nothing new
            let dr = added.reduce(first) { $0.union($1) }
            band = CGRect(x: 0, y: dr.minY - 60, width: size.width, height: dr.height + 120).intersection(band)
            if band.height > size.height * 0.6 { band = CGRect(origin: .zero, size: size) }
        }
        let full = band.height >= size.height - 1
        seen[page] = now
        let n = (generation[page] ?? 0) + 1
        generation[page] = n

        HangWatch.shared.doing = "reading page strip"
        defer { HangWatch.shared.doing = "idle" }
        // 2. Draw just that strip, black ink on white (what Vision reads best).
        let scale: CGFloat = 1.5
        let f = UIGraphicsImageRendererFormat(); f.scale = scale; f.opaque = true
        let img = UIGraphicsImageRenderer(size: band.size, format: f).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: band.size))
            // Dark mode would render black ink as white on this white page → nothing to read.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                d.image(from: band, scale: scale).draw(at: .zero)
            }
        }
        guard let cg = img.cgImage else { return }
        let reach = band.insetBy(dx: 0, dy: -40)
        let strokes: InkRecognizer.Strokes = InkMath.enabled ? d.strokes.filter { $0.renderBounds.intersects(reach) }.map { s in
            s.path.interpolatedPoints(by: .distance(3)).map { $0.location.applying(s.transform) }
        } : []
        #if DEBUG
        let t0 = Date()
        #endif
        Task.detached(priority: .utility) {
            let (words, lines, glyphs) = Self.read(cg, rect: band)
            let inkRows = InkRecognizer.rows(strokes)
            #if DEBUG
            let line = "read band h=\(Int(band.height)) of \(Int(size.height)) strokes=\(strokes.count) took \(Int(Date().timeIntervalSince(t0) * 1000)) ms\n"
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("perf.txt")
            if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() } else { try? line.write(to: u, atomically: true, encoding: .utf8) }
            #endif
            await MainActor.run { [weak self] in
                guard let self, self.generation[page] == n else { return }
                // 3. Swap in the new strip, keep everything else from before.
                let keepW = full ? [] : (self.wordsCache[page] ?? []).filter { !$0.1.intersects(band) }
                let keepL = full ? [] : (self.linesCache[page] ?? []).filter { !$0.1.intersects(band) }
                let keepR = full ? [] : (self.rowsCache[page] ?? []).filter { !$0.rect.intersects(reach) }
                let W = keepW + words, L = keepL + lines, R = keepR + inkRows
                self.wordsCache[page] = W; self.linesCache[page] = L; self.rowsCache[page] = R
                self.apply(W, L, page: page, ink: R)
                for g in glyphs { GlyphBook.shared.learn(g.0, line: g.1, drawing: d) }
                let text = L.sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }.compactMap(\.0.first).joined(separator: " ")
                self.onText?(page, text)
            }
        }
    }

    #if DEBUG
    /// Simulator test: run the reader on handwriting-like text (no Pencil in the sim).
    func debugRun(page: UUID, size: CGSize) {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1.5; f.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            let font = UIFont(name: "Noteworthy-Light", size: 30) ?? .systemFont(ofSize: 30)
            ("Teh quick brwon fox jumps over" as NSString).draw(at: CGPoint(x: 70, y: size.height * 0.74), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            ("48 + 27 =" as NSString).draw(at: CGPoint(x: 70, y: size.height * 0.80), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            ("6 x 7 = 42" as NSString).draw(at: CGPoint(x: 70, y: size.height * 0.86), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            ("9 + 5 = 13" as NSString).draw(at: CGPoint(x: 70, y: size.height * 0.91), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            ("12 ) 145" as NSString).draw(at: CGPoint(x: 400, y: size.height * 0.86), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            ("145 ÷ 12 =" as NSString).draw(at: CGPoint(x: 360, y: size.height * 0.80), withAttributes: [.font: font, .foregroundColor: UIColor.black])
        }
        guard let cg = img.cgImage else { return }
        Task.detached {
            let (words, lines, _) = Self.read(cg, rect: CGRect(origin: .zero, size: size))
            await MainActor.run { self.apply(words, lines, page: page) }
        }
    }
    #endif

    private func apply(_ words: [(String, CGRect)], _ lines: [([String], CGRect)], page: UUID, ink: [InkRecognizer.Row] = []) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            if Self.enabled { issues[page] = words.compactMap { check($0.0, rect: $0.1) } }
            if InkMath.enabled {
                InkMath.vars = PageVars.find(lines.flatMap(\.0))
                let fromVision = lines.compactMap { l -> MathHint? in
                    for c in l.0 {
                        if let (a, b) = InkMath.longDivision(c) {
                            let v = (Double(a) / Double(b) * 1e4).rounded() / 1e4
                            return MathHint(expr: "\(a) ÷ \(b)", answer: NumberFormat.pretty(v), remainder: "\(a / b) r \(a % b)",
                                            rect: l.1, bracket: true, steps: InkMath.steps(a, b))
                        }
                        if let r = InkMath.solve(c) {
                            if r.written == nil && mine.contains(r.expr) { return nil }
                            return MathHint(expr: r.expr, answer: r.answer, remainder: r.remainder, rect: l.1, written: r.written)
                        }
                    }
                    return nil
                }
                // Stroke reader first (handles messy digits); Apple's reader fills gaps.
                // If both read the same sum differently, trust the strokes only when every character matched well.
                let fromInk = InkMath.hints(ink).filter { $0.written != nil || !mine.contains($0.expr) }
                let merged = fromInk.filter { h in
                    guard let v = fromVision.first(where: { $0.rect.intersects(h.rect) }), v.expr != h.expr else { return true }
                    return h.glyphs.allSatisfy { $0.score < InkRecognizer.good * 0.6 }
                } + fromVision
                let new = merged.reduce(into: [MathHint]()) { acc, h in
                    if !acc.contains(where: { $0.rect.intersects(h.rect) }) { acc.append(h) }
                }
                if new.count > (answers[page]?.count ?? 0) { Haptic.tap() }
                answers[page] = new
            }
        }
    }

    private func check(_ word: String, rect: CGRect) -> SpellIssue? {
        guard !ignored.contains(word.lowercased()), !UITextChecker.hasLearnedWord(word) else { return nil }
        let checker = UITextChecker()
        let range = NSRange(location: 0, length: (word as NSString).length)
        var guesses: [String]? = nil
        for lang in languages {
            let bad = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: lang)
            if bad.location == NSNotFound { return nil }     // fine in at least one language
            if guesses == nil, let g = checker.guesses(forWordRange: range, in: word, language: lang), !g.isEmpty { guesses = g }
        }
        guard let g = guesses else { return nil }            // no idea what was meant: don't nag
        return SpellIssue(word: word, rect: rect, guesses: Array(g.prefix(4)))
    }

    /// Words (letters only, 3+ long) and where they sit on the page.
    nonisolated private static func read(_ cg: CGImage, rect R: CGRect) -> ([(String, CGRect)], [([String], CGRect)], [([(Character, CGRect)], CGRect)]) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false        // we want what was written, not what Vision guesses
        req.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        var out: [(String, CGRect)] = [], lines: [([String], CGRect)] = []
        var glyphs: [([(Character, CGRect)], CGRect)] = []
        // Vision boxes are 0…1 in the image (y up); the image is the band R of the page
        func page(_ b: CGRect) -> CGRect { CGRect(x: R.minX + b.minX * R.width, y: R.minY + (1 - b.maxY) * R.height, width: b.width * R.width, height: b.height * R.height) }
        for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let b = obs.boundingBox
            lines.append((obs.topCandidates(5).map(\.string), page(b)))
            guard cand.confidence >= 0.5 else { continue }
            let s = cand.string
            // Learn letters/digits from tokens Vision is sure about.
            if cand.confidence >= 0.8 {
                s.enumerateSubstrings(in: s.startIndex..., options: .byWords) { w, r, _, _ in
                    guard let w, w.allSatisfy({ $0.isLetter || $0.isNumber }),
                          let wb = try? cand.boundingBox(for: r)?.boundingBox else { return }
                    var chars: [(Character, CGRect)] = []
                    var i = r.lowerBound
                    while i < r.upperBound {
                        let n = s.index(after: i)
                        if let cb = try? cand.boundingBox(for: i..<n)?.boundingBox { chars.append((s[i], page(cb))) }
                        i = n
                    }
                    if chars.count == w.count { glyphs.append((chars, page(wb))) }
                }
            }
            s.enumerateSubstrings(in: s.startIndex..., options: .byWords) { w, r, _, _ in
                guard let w, w.count >= 3, w.allSatisfy(\.isLetter),
                      let box = try? cand.boundingBox(for: r)?.boundingBox else { return }
                let rect = page(box)
                out.append((w, rect))
            }
        }
        // Vision often splits "48 + 27" and "=" (or "12" ")" "145") into pieces: also try whole rows.
        var rows: [([String], CGRect)] = []
        var used = Set<Int>()
        let sorted = lines.indices.sorted { lines[$0].1.minX < lines[$1].1.minX }
        for i in sorted where !used.contains(i) {
            var group = [i]; used.insert(i)
            for j in sorted where !used.contains(j) {
                let a = lines[i].1, c = lines[j].1
                if abs(a.midY - c.midY) < max(a.height, c.height) * 0.6 { group.append(j); used.insert(j) }
            }
            guard group.count > 1 else { continue }
            let text = group.map { lines[$0].0.first ?? "" }.joined(separator: " ")
            let rect = group.map { lines[$0].1 }.reduce(lines[group[0]].1) { $0.union($1) }
            rows.append(([text], rect))
        }
        let all = lines + rows      // single pieces win; rows only fill gaps
        // last read, so a misread can be pulled off the iPad and checked
        if let doc = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let log = all.map { "\($0.0.joined(separator: " | "))  @\(Int($0.1.minX)),\(Int($0.1.minY))" }.joined(separator: "\n")
            try? log.write(to: doc.appendingPathComponent("ink-read.txt"), atomically: true, encoding: .utf8)
        }
        return (out, all, glyphs)
    }
}

/// Red wavy underline, like the system spell checker.
struct Squiggle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let step: CGFloat = 4
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        var x = r.minX, up = true
        while x < r.maxX {
            x = min(x + step, r.maxX)
            p.addLine(to: CGPoint(x: x, y: up ? r.minY : r.maxY))
            up.toggle()
        }
        return p
    }
}
