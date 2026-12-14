import PencilKit
import UIKit

/// Writes text as ink. Uses letters it has learned from your own handwriting
/// (cut out of words Vision read confidently); digits and a few symbols fall back
/// to a hand-drawn stroke font so answers always come out as ink.
final class GlyphBook {
    static let shared = GlyphBook()

    /// One learned character: its strokes in units of the line height,
    /// x from the glyph's left edge, y from the top of the line.
    struct Sample: Codable { var strokes: [[[Double]]]; var width: Double }   // point = [x, y, size]

    private var book: [String: [Sample]] = [:]
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("glyphs.json")

    private init() {
        if let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode([String: [Sample]].self, from: d) { book = b }
    }

    var learned: Int { book.count }
    func has(_ c: Character) -> Bool { book[String(c)]?.isEmpty == false }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(book) { try? d.write(to: url, options: .atomic) }
    }

    /// Learn from a confidently-read word: `chars` are character boxes (page points), `line` the word's box.
    func learn(_ chars: [(Character, CGRect)], line: CGRect, drawing: PKDrawing) {
        guard line.height > 8 else { return }
        let strokes = drawing.strokes.filter { $0.renderBounds.intersects(line) }
        var taken = Set<Int>()
        var found: [(Character, [PKStroke])] = []
        for (ch, box) in chars where ch.isLetter || ch.isNumber {
            var mine: [PKStroke] = []
            for (i, s) in strokes.enumerated() {
                let b = s.renderBounds, inter = b.intersection(box.insetBy(dx: -2, dy: -4))
                guard !inter.isNull, inter.width * inter.height > 0.75 * b.width * b.height else {
                    // a stroke crossing into this box but living mostly elsewhere = joined writing: skip the word
                    if !inter.isNull, inter.width > 3, b.width > box.width * 1.6 { return }
                    continue
                }
                guard !taken.contains(i) else { return }
                taken.insert(i); mine.append(s)
            }
            guard !mine.isEmpty else { return }
            found.append((ch, mine))
        }
        for (ch, mine) in found {
            let bounds = mine.map(\.renderBounds).reduce(mine[0].renderBounds) { $0.union($1) }
            let h = line.height
            let sample = Sample(strokes: mine.map { s in
                s.path.map { p in
                    let q = p.location.applying(s.transform)
                    return [Double((q.x - bounds.minX) / h), Double((q.y - line.minY) / h), Double(p.size.width / h)]
                }
            }, width: Double(bounds.width / h))
            var list = book[String(ch)] ?? []
            list.append(sample)
            if list.count > 4 { list.removeFirst() }      // keep the latest few: writing drifts
            book[String(ch)] = list
        }
        if !found.isEmpty { save() }
    }

    /// Ink for `text`, starting at `origin` (top-left), `height` = line height.
    /// Nil if a character can't be drawn (no sample and no fallback).
    func strokes(_ text: String, origin: CGPoint, height h: CGFloat, ink: PKInk, width: CGFloat) -> [PKStroke]? {
        var x = origin.x
        var out: [PKStroke] = []
        for ch in text {
            if ch == " " { x += h * 0.32; continue }
            let pts: [[CGPoint]]
            var sizes: [[CGFloat]]? = nil
            let w: CGFloat
            if let s = book[String(ch)]?.randomElement() {
                pts = s.strokes.map { $0.map { CGPoint(x: x + CGFloat($0[0]) * h, y: origin.y + CGFloat($0[1]) * h) } }
                sizes = s.strokes.map { $0.map { max(1, CGFloat($0[2]) * h) } }
                w = CGFloat(s.width) * h
            } else if let f = StrokeFont.glyph(ch) {
                // stroke font box is ~0.78 line-heights tall, centred in the line
                let gh = h * 0.78, top = origin.y + h * 0.11
                pts = f.strokes.map { $0.map { CGPoint(x: x + $0.x * gh + jitter(h), y: top + $0.y * gh + jitter(h)) } }
                w = f.width * gh
            } else { return nil }
            for (i, line) in pts.enumerated() where !line.isEmpty {
                let path = sizes == nil ? StrokeFont.smooth(line) : line
                let ps = path.enumerated().map { j, p -> PKStrokePoint in
                    let sz = sizes.map { $0[i][min(j, $0[i].count - 1)] } ?? width
                    return PKStrokePoint(location: p, timeOffset: Double(j) * 0.008, size: CGSize(width: sz, height: sz),
                                         opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                out.append(PKStroke(ink: ink, path: PKStrokePath(controlPoints: ps, creationDate: Date())))
            }
            x += w + h * 0.12
        }
        return out
    }

    private func jitter(_ h: CGFloat) -> CGFloat { CGFloat.random(in: -0.012...0.012) * h }
}

/// Single-stroke digits and symbols in a unit box (y down), slightly irregular so they read as handwriting.
enum StrokeFont {
    struct Glyph { let strokes: [[CGPoint]]; let width: CGFloat }

    private static func p(_ a: [(CGFloat, CGFloat)]) -> [CGPoint] { a.map { CGPoint(x: $0.0, y: $0.1) } }

    static func glyph(_ c: Character) -> Glyph? {
        switch c {
        case "0": return Glyph(strokes: [(0...24).map { i in let a = Double(i) / 24 * 2 * .pi - .pi / 2; return CGPoint(x: 0.3 + 0.27 * cos(a), y: 0.5 + 0.5 * sin(a)) }], width: 0.6)
        case "1": return Glyph(strokes: [p([(0.08, 0.2), (0.3, 0), (0.3, 1)])], width: 0.4)
        case "2": return Glyph(strokes: [p([(0.04, 0.24), (0.14, 0.06), (0.3, 0), (0.46, 0.06), (0.54, 0.22), (0.48, 0.42), (0.04, 1), (0.6, 0.98)])], width: 0.62)
        case "3": return Glyph(strokes: [p([(0.04, 0.1), (0.24, 0), (0.44, 0.05), (0.52, 0.2), (0.44, 0.38), (0.22, 0.47), (0.44, 0.55), (0.55, 0.73), (0.47, 0.93), (0.25, 1), (0.03, 0.92)])], width: 0.6)
        case "4": return Glyph(strokes: [p([(0.42, 1), (0.42, 0), (0.02, 0.68), (0.6, 0.68)])], width: 0.62)
        case "5": return Glyph(strokes: [p([(0.54, 0), (0.12, 0.01), (0.08, 0.44), (0.3, 0.39), (0.5, 0.5), (0.56, 0.72), (0.47, 0.93), (0.25, 1), (0.04, 0.92)])], width: 0.6)
        case "6": return Glyph(strokes: [p([(0.5, 0.04), (0.3, 0), (0.12, 0.15), (0.05, 0.5), (0.08, 0.85), (0.28, 1), (0.5, 0.9), (0.55, 0.68), (0.42, 0.52), (0.24, 0.5), (0.07, 0.62)])], width: 0.6)
        case "7": return Glyph(strokes: [p([(0.02, 0.02), (0.58, 0), (0.22, 1)])], width: 0.6)
        case "8": return Glyph(strokes: [p([(0.3, 0.47), (0.1, 0.35), (0.08, 0.15), (0.3, 0), (0.5, 0.14), (0.48, 0.35), (0.3, 0.47), (0.07, 0.62), (0.05, 0.85), (0.3, 1), (0.55, 0.85), (0.53, 0.62), (0.3, 0.47)])], width: 0.6)
        case "9": return Glyph(strokes: [p([(0.52, 0.34), (0.4, 0.47), (0.2, 0.49), (0.05, 0.34), (0.08, 0.12), (0.28, 0), (0.5, 0.1), (0.55, 0.34), (0.5, 1)])], width: 0.6)
        case ".": return Glyph(strokes: [p([(0.08, 0.95), (0.11, 0.99)])], width: 0.2)
        case ",": return Glyph(strokes: [p([(0.1, 0.92), (0.06, 1.12)])], width: 0.2)
        case "-", "−": return Glyph(strokes: [p([(0.04, 0.55), (0.46, 0.54)])], width: 0.5)
        case "+": return Glyph(strokes: [p([(0.04, 0.55), (0.52, 0.54)]), p([(0.28, 0.3), (0.28, 0.8)])], width: 0.56)
        case "r": return Glyph(strokes: [p([(0.06, 0.45), (0.06, 1)]), p([(0.06, 0.66), (0.22, 0.48), (0.42, 0.45)])], width: 0.45)
        case "=": return Glyph(strokes: [p([(0.04, 0.42), (0.5, 0.41)]), p([(0.04, 0.66), (0.5, 0.65)])], width: 0.54)
        default: return nil
        }
    }

    /// Catmull-Rom through the points so corners look drawn, not plotted.
    static func smooth(_ p: [CGPoint]) -> [CGPoint] {
        if p.count == 2 { return (0...8).map { i in let t = CGFloat(i) / 8; return CGPoint(x: p[0].x + (p[1].x - p[0].x) * t, y: p[0].y + (p[1].y - p[0].y) * t) } }
        guard p.count > 2 else { return p }
        var out: [CGPoint] = []
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            for s in 0..<6 {
                let t = CGFloat(s) / 6, t2 = t * t, t3 = t2 * t
                func f(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                }
                out.append(CGPoint(x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        out.append(p.last!)
        return out
    }
}
