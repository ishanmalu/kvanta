import CoreGraphics
import Foundation

/// Reads handwritten maths straight from the pen strokes (not from a picture), so
/// messy digits still work. Each character is matched against templates with the
/// $P point-cloud recogniser: stroke order and direction don't matter, and it
/// learns your own way of writing from corrections and the "Teach" sheet.
enum InkRecognizer {
    typealias Strokes = [[CGPoint]]

    /// One recognised character and the strokes it was made of.
    struct Glyph: Equatable { let label: Character; let score: Double; let rect: CGRect; let strokes: Strokes }

    // MARK: templates

    private struct Template { let label: Character; let cloud: [CGPoint]; let mine: Bool }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _templates: [Template]?
    private static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ink-templates.json")

    /// Characters it can read.
    static let alphabet: [Character] = Array("0123456789+−×÷=()/")

    private static func userBook() -> [String: [[[Double]]]] {
        guard let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode([String: [[[Double]]]].self, from: d) else { return [:] }
        return b
    }

    private static var templates: [Template] {
        lock.lock(); defer { lock.unlock() }
        if let t = _templates { return t }
        var t: [Template] = builtIn.flatMap { label, variants in variants.map { Template(label: label, cloud: normalize($0), mine: false) } }
        for (k, list) in userBook() {
            guard let c = k.first else { continue }
            for s in list { t.append(Template(label: c, cloud: normalize(unflatten(s)), mine: true)) }
        }
        _templates = t
        return t
    }

    /// How many of your own examples it has for `c`.
    static func learnedCount(_ c: Character) -> Int { userBook()[String(c)]?.count ?? 0 }

    /// Save your way of writing `label` (strokes in any coordinates).
    static func learn(_ label: Character, _ strokes: Strokes) {
        guard alphabet.contains(label), !strokes.isEmpty else { return }
        var book = userBook()
        let b = bounds(strokes)
        let s = max(b.width, b.height, 1)
        // flat point list with [-1,-1] between strokes, in a unit box
        var flat: [[Double]] = []
        for st in strokes {
            if !flat.isEmpty { flat.append([-1, -1]) }
            flat += st.map { [Double(($0.x - b.minX) / s), Double(($0.y - b.minY) / s)] }
        }
        var list = book[String(label)] ?? []
        list.append(flat)
        if list.count > 10 { list.removeFirst() }
        book[String(label)] = list
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(book) { try? d.write(to: url, options: .atomic) }
        lock.lock(); _templates = nil; cache = [:]; lock.unlock()
    }

    /// Already-read characters (a full page is re-read after every stroke).
    nonisolated(unsafe) private static var cache: [Int: (Character, Double)] = [:]

    static func forgetAll() {
        try? FileManager.default.removeItem(at: url)
        lock.lock(); _templates = nil; cache = [:]; lock.unlock()
    }

    private static func unflatten(_ f: [[Double]]) -> Strokes {
        var out: Strokes = [[]]
        for p in f where p.count == 2 {
            if p[0] < 0 { out.append([]) } else { out[out.count - 1].append(CGPoint(x: p[0], y: p[1])) }
        }
        return out.filter { !$0.isEmpty }
    }

    // MARK: reading a page

    /// A row of handwriting split into characters. `bar` = long line over the top (long division).
    struct Row { let glyphs: [Glyph]; let rect: CGRect; let bar: Bool }

    /// Groups strokes into rows and characters and reads each character.
    static func rows(_ strokes: Strokes) -> [Row] {
        let items = strokes.compactMap { s -> ([CGPoint], CGRect)? in
            guard !s.isEmpty else { return nil }
            let b = bounds([s])
            return b.height > 400 || b.width > 900 ? nil : (s, b)       // skip drawings/diagrams
        }
        guard !items.isEmpty else { return [] }
        let typicalH = median(items.map(\.1.height).filter { $0 > 6 }) ?? 30

        // 1. rows: vertical overlap with the row's band
        var rows: [[([CGPoint], CGRect)]] = []
        var bands: [CGRect] = []
        for it in items.sorted(by: { $0.1.midY < $1.1.midY }) {
            let b = it.1
            if let k = bands.indices.first(where: { j in
                let band = bands[j]
                let ov = min(band.maxY, b.maxY) - max(band.minY, b.minY)
                return ov > 0.35 * min(max(b.height, 4), band.height) || (b.height < typicalH * 0.3 && b.midY > band.minY && b.midY < band.maxY)
            }) {
                rows[k].append(it); bands[k] = bands[k].union(b)
            } else { rows.append([it]); bands.append(b) }
        }

        var out: [Row] = []
        for (k, row) in rows.enumerated() {
            let rowH = median(row.map(\.1.height).filter { $0 > typicalH * 0.4 }) ?? typicalH
            var bar = false
            let body = row.filter { s in
                let isBar = s.1.width > rowH * 1.4 && s.1.height < s.1.width * 0.18 && s.1.midY < bands[k].minY + rowH * 0.35
                if isBar { bar = true }
                return !isBar
            }
            // 2. characters: strokes that overlap horizontally belong together
            var groups: [(Strokes, CGRect)] = []
            for s in body.sorted(by: { $0.1.minX < $1.1.minX }) {
                if let last = groups.last {
                    let g = last.1, b = s.1
                    let ov = min(g.maxX, b.maxX) - max(g.minX, b.minX)
                    let tiny = b.width < rowH * 0.25 && b.height < rowH * 0.25
                    if ov > 0.35 * min(max(b.width, 3), max(g.width, 3)) || (tiny && b.midX > g.minX - 2 && b.midX < g.maxX + 2) {
                        groups[groups.count - 1] = (last.0 + [s.0], g.union(b)); continue
                    }
                }
                groups.append(([s.0], s.1))
            }
            let glyphs = groups.map { g -> Glyph in
                let (label, score) = classify(g.0, rowHeight: rowH)
                return Glyph(label: label, score: score, rect: g.1, strokes: g.0)
            }
            if !glyphs.isEmpty { out.append(Row(glyphs: glyphs, rect: bands[k], bar: bar)) }
        }
        return out
    }

    static func text(_ g: [Glyph]) -> String { String(g.map(\.label)) }

    /// A match below this is trusted.
    static let good = 0.12

    static func classify(_ strokes: Strokes, rowHeight: CGFloat) -> (Character, Double) {
        let b = bounds(strokes)
        // size tells dots and dashes apart from 0 / 1, which look alike once scaled
        if max(b.width, b.height) < rowHeight * 0.22 { return (".", 0) }
        if strokes.count == 1, b.height < rowHeight * 0.25, b.width > rowHeight * 0.25 { return ("−", 0) }
        if strokes.count == 1, b.width < rowHeight * 0.2, b.height > rowHeight * 0.5 { return ("1", 0) }
        var hasher = Hasher()
        hasher.combine(Int(rowHeight))
        for st in strokes { hasher.combine(st.count); for p in st { hasher.combine(Int(p.x * 4)); hasher.combine(Int(p.y * 4)) } }
        let key = hasher.finalize()
        lock.lock(); let hit = cache[key]; lock.unlock()
        if let hit { return hit }
        let cloud = normalize(strokes)
        var best: (Character, Double) = ("?", .infinity)
        for t in templates {
            var d = match(cloud, t.cloud)
            if t.mine { d *= 0.85 }                 // your own examples win ties
            if d < best.1 { best = (t.label, d) }
        }
        let result = (best.0, best.1 / Double(n))      // per-point distance
        lock.lock(); if cache.count > 4000 { cache = [:] }; cache[key] = result; lock.unlock()
        return result
    }

    // MARK: $P point-cloud matching

    private static let n = 32

    static func normalize(_ strokes: Strokes) -> [CGPoint] {
        let pts = resample(strokes)
        let b = bounds([pts])
        let s = max(b.width, b.height, 0.0001)
        let scaled = pts.map { CGPoint(x: ($0.x - b.minX) / s, y: ($0.y - b.minY) / s) }
        let cx = scaled.map(\.x).reduce(0, +) / CGFloat(scaled.count), cy = scaled.map(\.y).reduce(0, +) / CGFloat(scaled.count)
        return scaled.map { CGPoint(x: $0.x - cx, y: $0.y - cy) }
    }

    private static func resample(_ strokes: Strokes) -> [CGPoint] {
        let segs = strokes.filter { !$0.isEmpty }
        let total = segs.reduce(0) { $0 + length($1) }
        let first = segs.first?.first ?? .zero
        if total < 0.0001 { return Array(repeating: first, count: n) }
        let step = total / CGFloat(n - 1)
        var out: [CGPoint] = [first]
        var acc: CGFloat = 0
        for s in segs {
            var prev = s[0]
            var i = 1
            while i < s.count {
                let cur = s[i]
                let d = hypot(cur.x - prev.x, cur.y - prev.y)
                if d > 0, acc + d >= step {
                    let t = (step - acc) / d
                    let q = CGPoint(x: prev.x + t * (cur.x - prev.x), y: prev.y + t * (cur.y - prev.y))
                    out.append(q); prev = q; acc = 0
                    if out.count == n { return out }
                } else { acc += d; prev = cur; i += 1 }
            }
        }
        while out.count < n { out.append(segs.last?.last ?? first) }
        return out
    }

    private static func match(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        let step = Int(Double(n).squareRoot())
        var best = Double.infinity
        for i in stride(from: 0, to: n, by: step) {
            best = min(best, cloudDistance(a, b, i, best), cloudDistance(b, a, i, best))
        }
        return best
    }

    private static func cloudDistance(_ a: [CGPoint], _ b: [CGPoint], _ start: Int, _ cutoff: Double) -> Double {
        var used = [Bool](repeating: false, count: n)
        var sum = 0.0
        var i = start
        repeat {
            var minD = Double.infinity, idx = 0
            for j in 0..<n where !used[j] {
                let d = Double(hypot(a[i].x - b[j].x, a[i].y - b[j].y))
                if d < minD { minD = d; idx = j }
            }
            used[idx] = true
            sum += (1 - Double((i - start + n) % n) / Double(n)) * minD
            if sum >= cutoff { return sum }
            i = (i + 1) % n
        } while i != start
        return sum
    }

    // MARK: helpers

    static func bounds(_ s: Strokes) -> CGRect {
        let all = s.flatMap { $0 }
        guard var minX = all.first?.x, var minY = all.first?.y else { return .zero }
        var maxX = minX, maxY = minY
        for p in all { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
    private static func length(_ s: [CGPoint]) -> CGFloat { zip(s, s.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    private static func median(_ v: [CGFloat]) -> CGFloat? { v.isEmpty ? nil : v.sorted()[v.count / 2] }

    // MARK: built-in shapes (unit box, y down), several variants per character

    private static func p(_ a: [(CGFloat, CGFloat)]) -> [CGPoint] { a.map { CGPoint(x: $0.0, y: $0.1) } }
    private static func arc(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ a0: Double, _ a1: Double) -> [CGPoint] {
        (0...16).map { i in let a = a0 + (a1 - a0) * Double(i) / 16; return CGPoint(x: cx + rx * CGFloat(cos(a)), y: cy + ry * CGFloat(sin(a))) }
    }

    private static let builtIn: [(Character, [Strokes])] = {
        var t: [(Character, [Strokes])] = []
        for c in "0123456789" { if let g = StrokeFont.glyph(c) { t.append((c, [g.strokes])) } }
        func add(_ c: Character, _ s: Strokes) {
            if let i = t.firstIndex(where: { $0.0 == c }) { t[i].1.append(s) } else { t.append((c, [s])) }
        }
        add("0", [arc(0.3, 0.5, 0.25, 0.5, -.pi / 2, 1.5 * .pi + 0.4)])
        add("0", [arc(0.35, 0.5, 0.33, 0.5, .pi / 2, 2.5 * .pi)])
        add("1", [p([(0.3, 0), (0.3, 1)]), p([(0.1, 1), (0.5, 1)])])
        add("1", [p([(0.05, 0.25), (0.3, 0), (0.3, 1)]), p([(0.05, 1), (0.55, 1)])])
        add("2", [p([(0.05, 0.2), (0.25, 0), (0.5, 0.1), (0.5, 0.35), (0.05, 1), (0.2, 0.92), (0.6, 1)])])
        add("2", [p([(0.05, 0.25), (0.3, 0), (0.55, 0.2), (0.4, 0.55), (0.0, 1), (0.6, 1)])])
        add("3", [p([(0.05, 0), (0.55, 0), (0.25, 0.4), (0.5, 0.55), (0.55, 0.8), (0.3, 1), (0.05, 0.9)])])
        add("3", [arc(0.28, 0.25, 0.25, 0.25, -.pi * 0.9, .pi * 0.5), arc(0.28, 0.73, 0.28, 0.27, -.pi * 0.5, .pi * 0.9)])
        add("4", [p([(0.4, 0), (0.05, 0.65), (0.6, 0.65)]), p([(0.45, 0.3), (0.45, 1)])])
        add("4", [p([(0.1, 0), (0.05, 0.55), (0.6, 0.55)]), p([(0.45, 0), (0.45, 1)])])
        add("5", [p([(0.1, 0.02), (0.08, 0.45), (0.3, 0.38), (0.5, 0.5), (0.56, 0.72), (0.47, 0.93), (0.25, 1), (0.04, 0.9)]), p([(0.1, 0), (0.55, 0)])])
        add("6", [arc(0.3, 0.7, 0.25, 0.3, 0, 2 * .pi), p([(0.05, 0.7), (0.2, 0.25), (0.45, 0)])])
        add("7", [p([(0.02, 0), (0.58, 0), (0.22, 1)]), p([(0.15, 0.5), (0.5, 0.5)])])
        add("7", [p([(0.05, 0.1), (0.1, 0), (0.58, 0), (0.3, 1)])])
        add("8", [arc(0.3, 0.25, 0.22, 0.25, 0, 2 * .pi), arc(0.3, 0.73, 0.27, 0.27, 0, 2 * .pi)])
        add("9", [arc(0.28, 0.27, 0.25, 0.27, 0, 2 * .pi), p([(0.53, 0.27), (0.5, 1)])])
        add("9", [arc(0.28, 0.27, 0.25, 0.27, 0, 2 * .pi), p([(0.53, 0.27), (0.45, 0.8), (0.25, 1)])])
        add("+", [p([(0, 0.5), (1, 0.5)]), p([(0.5, 0), (0.5, 1)])])
        add("×", [p([(0, 0), (1, 1)]), p([(1, 0), (0, 1)])])
        add("÷", [p([(0, 0.5), (1, 0.5)]), p([(0.48, 0.1), (0.52, 0.12)]), p([(0.48, 0.88), (0.52, 0.9)])])
        add("=", [p([(0, 0.25), (1, 0.25)]), p([(0, 0.75), (1, 0.75)])])
        add("=", [p([(0, 0.3), (1, 0.32)]), p([(0.05, 0.7), (0.95, 0.68)])])
        add("(", [arc(0.6, 0.5, 0.5, 0.5, .pi * 0.62, .pi * 1.38)])
        add(")", [arc(0.0, 0.5, 0.5, 0.5, -.pi * 0.38, .pi * 0.38)])
        add(")", [p([(0, 0), (0.2, 0.3), (0.2, 0.7), (0, 1)])])
        add("/", [p([(0.6, 0), (0, 1)])])
        return t
    }()
}

#if DEBUG
extension InkRecognizer {
    /// Simulator check: distort the stroke font badly and see how much still reads right.
    static func selfTest() -> String {
        var log = "", ok = 0, total = 0
        var conf: [String: Int] = [:]
        var rng = SystemRandomNumberGenerator()
        func messy(_ s: Strokes, _ h: CGFloat) -> Strokes {
            let shear = CGFloat.random(in: -0.35...0.35, using: &rng), sx = CGFloat.random(in: 0.65...1.35, using: &rng)
            let rot = CGFloat.random(in: -0.2...0.2, using: &rng)
            return s.map { st in
                let dense = StrokeFont.smooth(st)
                return dense.map { p in
                    var x = (p.x + shear * (p.y - 0.5)) * sx, y = p.y
                    let rx = x * cos(rot) - y * sin(rot), ry = x * sin(rot) + y * cos(rot); x = rx; y = ry
                    return CGPoint(x: x * h + CGFloat.random(in: -1.5...1.5, using: &rng), y: y * h + CGFloat.random(in: -1.5...1.5, using: &rng))
                }
            }
        }
        for _ in 0..<20 {
            for c in "0123456789" {
                guard let g = StrokeFont.glyph(c) else { continue }
                let (l, _) = classify(messy(g.strokes, 40), rowHeight: 40)
                total += 1; if l == c { ok += 1 } else { conf["\(c)→\(l)", default: 0] += 1 }
            }
        }
        log += "digits (badly distorted stroke font): \(ok)/\(total)\n"
        log += "confusions: \(conf.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", "))\n"
        // a whole row: 48 + 27 =
        var strokes: Strokes = []
        var x: CGFloat = 100
        for c in "48+27=" {
            let g = c == "+" ? [[CGPoint(x: 0, y: 0.5), CGPoint(x: 0.6, y: 0.5)], [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.3, y: 0.8)]]
                : c == "=" ? [[CGPoint(x: 0, y: 0.38), CGPoint(x: 0.6, y: 0.37)], [CGPoint(x: 0, y: 0.66), CGPoint(x: 0.6, y: 0.65)]]
                : StrokeFont.glyph(c)!.strokes
            strokes += messy(g, 40).map { $0.map { CGPoint(x: $0.x + x, y: $0.y + 300) } }
            x += 40
        }
        // long division 12 ) 145 with a bar
        x = 100
        for c in "12)145" {
            let g = c == ")" ? [[CGPoint(x: 0.05, y: -0.1), CGPoint(x: 0.25, y: 0.3), CGPoint(x: 0.25, y: 0.7), CGPoint(x: 0.05, y: 1.05)]] : StrokeFont.glyph(c)!.strokes
            strokes += messy(g, 40).map { $0.map { CGPoint(x: $0.x + x, y: $0.y + 500) } }
            x += 40
        }
        strokes.append([CGPoint(x: 205, y: 494), CGPoint(x: 340, y: 492)])
        for r in rows(strokes) {
            log += "row \(text(r.glyphs)) bar=\(r.bar) scores=\(r.glyphs.map { String(format: "%.2f", $0.score) }.joined(separator: " "))\n"
        }
        return log
    }
}
#endif
