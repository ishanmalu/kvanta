import PencilKit

/// Draw a shape and hold the pencil still at the end → it snaps to a clean
/// line, triangle, rectangle, circle or ellipse (like GoodNotes/Notes).
enum ShapeSnap {
    static let holdSeconds: TimeInterval = 0.45

    /// Auto shapes (pen bar toggle): snap without holding, for strokes this big or bigger.
    static let autoMinSize: CGFloat = 70

    /// Returns a clean replacement stroke + its name if the user held at the end
    /// (or `auto` is on) and the shape is recognisable.
    static func snap(_ stroke: PKStroke, auto: Bool = false) -> (PKStroke, String)? {
        let path = stroke.path
        guard path.count > 8 else { return nil }
        let raw = path.map { (p: $0.location.applying(stroke.transform), t: $0.timeOffset, src: $0) }
        guard let last = raw.last else { return nil }

        // Was the end held still?
        var holdStart = raw.count - 1
        while holdStart > 0, dist(raw[holdStart - 1].p, last.p) < 7 { holdStart -= 1 }
        let held = last.t - raw[holdStart].t >= holdSeconds
        guard held || auto else { return nil }

        let pts = raw[0...max(holdStart, 1)].map(\.p)
        guard pts.count > 4 else { return nil }
        let box = bounds(pts)
        let diag = hypot(box.width, box.height)
        guard diag > (held ? 24 : autoMinSize) else { return nil }
        let len = zip(pts, pts.dropFirst()).reduce(0) { $0 + dist($1.0, $1.1) }
        let closed = dist(pts.first!, pts.last!) < max(28, len * 0.12)

        var shape: [CGPoint]
        var name: String
        if !closed {
            // straight line? (auto mode is stricter so handwriting isn't touched)
            let a = pts.first!
            var b = pts.last!
            let dev = pts.map { lineDistance($0, a, b) }.max() ?? 0
            guard dev < max(held ? 10 : 6, dist(a, b) * (held ? 0.12 : 0.06)) else { return nil }
            // lock to horizontal / vertical / 45° when close
            let ang = atan2(b.y - a.y, b.x - a.x), len = dist(a, b)
            let step = CGFloat.pi / 4, snapped = (ang / step).rounded() * step
            if abs(ang - snapped) < 0.09 { b = CGPoint(x: a.x + cos(snapped) * len, y: a.y + sin(snapped) * len) }
            shape = interpolate([a, b], step: 6)
            name = "Line"
        } else {
            let simple = rdp(pts + [pts.first!], eps: diag * 0.07)
            let corners = simple.count - 1
            if corners == 3 {
                shape = interpolate(Array(simple), step: 6)
                name = "Triangle"
            } else if corners == 4 {
                // near axis-aligned → perfect rectangle, else keep the quad
                let edges = (0..<4).map { (simple[$0], simple[$0 + 1]) }
                let axis = edges.allSatisfy { e in let dx = abs(e.1.x - e.0.x), dy = abs(e.1.y - e.0.y); return min(dx, dy) < max(dx, dy) * 0.2 }
                var r = box
                let square = abs(r.width - r.height) < max(r.width, r.height) * 0.14
                if axis && square { let side = (r.width + r.height) / 2; r = CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side) }
                let q = axis ? [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)] : Array(simple)
                shape = interpolate(q, step: 6)
                name = axis && square ? "Square" : axis ? "Rectangle" : "Quadrilateral"
            } else {
                // ellipse / circle from the bounding box
                let c = CGPoint(x: box.midX, y: box.midY)
                var rx = box.width / 2, ry = box.height / 2
                // auto mode: only round-ish loops, not every closed scribble
                if !held {
                    let rr = pts.map { hypot(($0.x - c.x) / max(rx, 1), ($0.y - c.y) / max(ry, 1)) }
                    let mean = rr.reduce(0, +) / CGFloat(rr.count)
                    guard rr.allSatisfy({ abs($0 - mean) < 0.22 }) else { return nil }
                }
                let circle = abs(rx - ry) < max(rx, ry) * 0.15
                if circle { let r = (rx + ry) / 2; rx = r; ry = r }
                name = circle ? "Circle" : "Ellipse"
                shape = (0...72).map { i in
                    let a = Double(i) / 72 * 2 * .pi
                    return CGPoint(x: c.x + rx * CGFloat(cos(a)), y: c.y + ry * CGFloat(sin(a)))
                }
            }
        }

        let s = raw[raw.count / 2].src
        let newPoints = shape.enumerated().map { i, p in
            PKStrokePoint(location: p, timeOffset: Double(i) * 0.005, size: s.size, opacity: s.opacity, force: s.force, azimuth: s.azimuth, altitude: s.altitude)
        }
        let newPath = PKStrokePath(controlPoints: newPoints, creationDate: path.creationDate)
        return (PKStroke(ink: stroke.ink, path: newPath, transform: .identity, mask: nil), name)
    }

    private static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private static func bounds(_ p: [CGPoint]) -> CGRect {
        let xs = p.map(\.x), ys = p.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private static func lineDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let l = dist(a, b)
        guard l > 0 else { return dist(p, a) }
        return abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / l
    }

    /// Ramer–Douglas–Peucker polyline simplification.
    static func rdp(_ p: [CGPoint], eps: CGFloat) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var maxD: CGFloat = 0, idx = 0
        for i in 1..<(p.count - 1) {
            let d = lineDistance(p[i], p.first!, p.last!)
            if d > maxD { maxD = d; idx = i }
        }
        if maxD > eps {
            let l = rdp(Array(p[0...idx]), eps: eps), r = rdp(Array(p[idx...]), eps: eps)
            return l.dropLast() + r
        }
        return [p.first!, p.last!]
    }

    private static func interpolate(_ v: [CGPoint], step: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        for (a, b) in zip(v, v.dropFirst()) {
            let n = max(1, Int(dist(a, b) / step))
            for i in 0..<n { let t = CGFloat(i) / CGFloat(n); out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
        }
        if let l = v.last { out.append(l) }
        return out
    }
}

/// Scribble to erase: a quick back-and-forth scratch over ink deletes that ink.
enum ScratchOut {
    /// A scratch zig-zags: many sharp reversals and a path far longer than its box.
    static func isScratch(_ s: PKStroke) -> Bool {
        let pts = s.path.map(\.location)
        guard pts.count >= 12 else { return false }
        let b = s.path.reduce(CGRect.null) { $0.union(CGRect(origin: $1.location, size: .zero)) }
        let diag = hypot(b.width, b.height)
        guard diag > 18 else { return false }
        var length: CGFloat = 0
        for i in 1..<pts.count { length += hypot(pts[i].x - pts[i-1].x, pts[i].y - pts[i-1].y) }
        guard length > diag * 3.2 else { return false }
        // count direction reversals along the main axis of the scratch
        let horizontal = b.width >= b.height
        var reversals = 0, lastSign = 0
        var anchor = pts[0]
        for p in pts.dropFirst() {
            let d = horizontal ? p.x - anchor.x : p.y - anchor.y
            guard abs(d) > max(4, diag * 0.06) else { continue }
            let sign = d > 0 ? 1 : -1
            if lastSign != 0 && sign != lastSign { reversals += 1 }
            lastSign = sign; anchor = p
        }
        return reversals >= 4
    }

    /// Indices of strokes the scratch covers (most of their area under the scratch box).
    static func victims(_ strokes: [PKStroke], scratch: PKStroke) -> [Int] {
        let box = scratch.renderBounds.insetBy(dx: -4, dy: -4)
        return strokes.indices.filter { i in
            let r = strokes[i].renderBounds
            let hit = r.intersection(box)
            guard !hit.isNull, r.width * r.height > 0 else { return false }
            return hit.width * hit.height / (r.width * r.height) > 0.45
        }
    }
}
