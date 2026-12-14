import SwiftUI

/// Paper backgrounds, drawn in page coordinates (scaled by `fit`).
struct PaperView: View {
    let template: PaperTemplate
    let fit: CGFloat
    var date: Date? = nil

    var body: some View {
        Canvas { ctx, size in
            let u = 32 * fit                              // base unit = 32pt on a 768pt page
            let faint = Color.black.opacity(0.09), line = Color.black.opacity(0.13), strong = Color.black.opacity(0.35)
            func hline(_ y: CGFloat, _ x0: CGFloat = 0, _ x1: CGFloat? = nil, _ c: Color = line, _ w: CGFloat = 0.7) {
                ctx.stroke(Path { p in p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x1 ?? size.width, y: y)) }, with: .color(c), lineWidth: w)
            }
            func vline(_ x: CGFloat, _ y0: CGFloat = 0, _ y1: CGFloat? = nil, _ c: Color = line, _ w: CGFloat = 0.7) {
                ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: y0)); p.addLine(to: CGPoint(x: x, y: y1 ?? size.height)) }, with: .color(c), lineWidth: w)
            }
            func grid(_ r: CGRect, _ s: CGFloat, _ c: Color = faint) {
                var p = Path()
                var x = r.minX; while x <= r.maxX + 0.1 { p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY)); x += s }
                var y = r.minY; while y <= r.maxY + 0.1 { p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y)); y += s }
                ctx.stroke(p, with: .color(c), lineWidth: 0.6)
            }
            func label(_ t: String, _ at: CGPoint, size s: CGFloat = 11, weight: Font.Weight = .semibold, anchor: UnitPoint = .topLeading, color: Color = .black.opacity(0.45)) {
                ctx.draw(Text(t).font(.system(size: s * fit, weight: weight)).foregroundColor(color), at: at, anchor: anchor)
            }
            func lines(from y0: CGFloat, to y1: CGFloat, x0: CGFloat = 0, x1: CGFloat? = nil) {
                var y = y0; while y < y1 { hline(y, x0, x1); y += u }
            }
            let m = u * 1.5    // margin

            switch template {
            case .blank: break
            case .lined: lines(from: u * 3, to: size.height)
            case .grid: grid(CGRect(x: 0, y: 0, width: size.width, height: size.height), u)
            case .dotted:
                let r = max(1, 1.4 * fit)
                var y = u; while y < size.height { var x = u; while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.black.opacity(0.25))); x += u }; y += u }
            case .engineering:
                grid(CGRect(x: 0, y: 0, width: size.width, height: size.height), u / 2, .black.opacity(0.05))
                grid(CGRect(x: 0, y: 0, width: size.width, height: size.height), u * 2.5, .black.opacity(0.16))
            case .isometric:
                let h = u * 0.866
                let r = max(1, 1.3 * fit)
                var row = 0; var y = u
                while y < size.height {
                    var x = (row % 2 == 0 ? u : u / 2)
                    while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.black.opacity(0.28))); x += u }
                    y += h; row += 1
                }
            case .cornell:
                lines(from: u * 3, to: size.height * 0.8)
                vline(size.width * 0.28, u * 2, size.height * 0.8, strong, 1)
                hline(size.height * 0.8, 0, nil, strong, 1); hline(u * 2, 0, nil, strong, 1)
                label("CUES", CGPoint(x: m / 2, y: u * 2.2)); label("NOTES", CGPoint(x: size.width * 0.28 + 8 * fit, y: u * 2.2))
                label("SUMMARY", CGPoint(x: m / 2, y: size.height * 0.8 + 6 * fit))

            case .problems:
                // header + numbered problem boxes
                label("Topic", CGPoint(x: m, y: u * 0.8)); hline(u * 1.9, m, size.width * 0.6, strong, 0.8)
                label("Date", CGPoint(x: size.width * 0.65, y: u * 0.8)); hline(u * 1.9, size.width * 0.65, size.width - m, strong, 0.8)
                let top = u * 3, bottom = size.height - m, n = 4
                let bh = (bottom - top) / CGFloat(n)
                for i in 0..<n {
                    let r = CGRect(x: m, y: top + CGFloat(i) * bh + 6 * fit, width: size.width - m * 2, height: bh - 12 * fit)
                    grid(r, u / 2, .black.opacity(0.05))
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 6 * fit), with: .color(strong), lineWidth: 0.9)
                    ctx.fill(Path(ellipseIn: CGRect(x: r.minX + 8 * fit, y: r.minY + 8 * fit, width: 22 * fit, height: 22 * fit)), with: .color(.black.opacity(0.85)))
                    label("\(i + 1)", CGPoint(x: r.minX + 19 * fit, y: r.minY + 19 * fit), size: 11, weight: .bold, anchor: .center, color: .white)
                    label("ANSWER", CGPoint(x: r.maxX - 90 * fit, y: r.maxY - 26 * fit), size: 9)
                    ctx.stroke(Path(roundedRect: CGRect(x: r.maxX - 96 * fit, y: r.maxY - 30 * fit, width: 88 * fit, height: 24 * fit), cornerRadius: 4 * fit), with: .color(line), lineWidth: 0.8)
                }

            case .cartesian:
                grid(CGRect(x: 0, y: 0, width: size.width, height: size.height), u / 2, .black.opacity(0.05))
                grid(CGRect(x: 0, y: 0, width: size.width, height: size.height), u * 2, .black.opacity(0.12))
                // two coordinate planes stacked
                for cy in [size.height * 0.27, size.height * 0.73] {
                    let cx = size.width / 2
                    let half = min(size.width, size.height * 0.46) / 2 - u
                    var ax = Path()
                    ax.move(to: CGPoint(x: cx - half, y: cy)); ax.addLine(to: CGPoint(x: cx + half, y: cy))
                    ax.move(to: CGPoint(x: cx, y: cy - half)); ax.addLine(to: CGPoint(x: cx, y: cy + half))
                    ctx.stroke(ax, with: .color(.black.opacity(0.7)), lineWidth: 1.2)
                    var t = u; var k = 1
                    while t < half { for s in [-1.0, 1.0] {
                        hline(cy + CGFloat(s) * t, cx - 3 * fit, cx + 3 * fit, .black.opacity(0.6), 1)
                        vline(cx + CGFloat(s) * t, cy - 3 * fit, cy + 3 * fit, .black.opacity(0.6), 1)
                    }; if k % 2 == 0 { label("\(k)", CGPoint(x: cx + t, y: cy + 5 * fit), size: 8, weight: .regular, anchor: .top); label("\(k)", CGPoint(x: cx - 6 * fit, y: cy - t), size: 8, weight: .regular, anchor: .trailing) }; t += u; k += 1 }
                    label("x", CGPoint(x: cx + half + 4 * fit, y: cy), size: 12, weight: .regular, anchor: .leading, color: .black.opacity(0.7))
                    label("y", CGPoint(x: cx, y: cy - half - 4 * fit), size: 12, weight: .regular, anchor: .bottom, color: .black.opacity(0.7))
                }

            case .polar:
                for cy in [size.height * 0.27, size.height * 0.73] {
                    let c = CGPoint(x: size.width / 2, y: cy)
                    let R = min(size.width, size.height * 0.46) / 2 - u
                    for i in 1...6 { let r = R * CGFloat(i) / 6; ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(i == 6 ? strong : line), lineWidth: 0.7) }
                    for d in stride(from: 0, to: 360, by: 15) {
                        let a = Double(d) * .pi / 180
                        let e = CGPoint(x: c.x + R * CGFloat(cos(a)), y: c.y - R * CGFloat(sin(a)))
                        ctx.stroke(Path { p in p.move(to: c); p.addLine(to: e) }, with: .color(d % 90 == 0 ? .black.opacity(0.5) : faint), lineWidth: d % 90 == 0 ? 1 : 0.6)
                        if d % 30 == 0 { label("\(d)°", CGPoint(x: c.x + (R + 14 * fit) * CGFloat(cos(a)), y: c.y - (R + 14 * fit) * CGFloat(sin(a))), size: 8, weight: .regular, anchor: .center) }
                    }
                }

            case .twoColumn:
                let split = size.width * 0.62
                label("WORKING", CGPoint(x: m, y: u * 0.9)); label("NOTES · RULES USED", CGPoint(x: split + 12 * fit, y: u * 0.9))
                hline(u * 2, 0, nil, strong, 1)
                grid(CGRect(x: 0, y: u * 2, width: split, height: size.height - u * 2), u / 2, .black.opacity(0.06))
                lines(from: u * 3, to: size.height, x0: split, x1: size.width)
                vline(split, u * 2, nil, strong, 1)

            case .formulaSheet:
                label("FORMULA SHEET", CGPoint(x: m, y: u * 0.9), size: 12, weight: .bold, color: .black.opacity(0.6))
                hline(u * 2, m, size.width - m, strong, 1)
                let cols = 2, rows = 6
                let top = u * 2.6, W = (size.width - m * 2) / CGFloat(cols), H = (size.height - top - m) / CGFloat(rows)
                for r in 0..<rows { for c in 0..<cols {
                    let rect = CGRect(x: m + CGFloat(c) * W + 4 * fit, y: top + CGFloat(r) * H + 4 * fit, width: W - 8 * fit, height: H - 8 * fit)
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 8 * fit), with: .color(line), lineWidth: 0.9)
                    hline(rect.minY + 26 * fit, rect.minX + 10 * fit, rect.maxX - 10 * fit, faint, 0.6)
                }}

            case .lab:
                let sections: [(String, CGFloat)] = [("AIM", 0.08), ("HYPOTHESIS", 0.08), ("APPARATUS", 0.1), ("METHOD", 0.16), ("DATA", 0.24), ("ANALYSIS & GRAPH", 0.18), ("CONCLUSION", 0.1)]
                label("Experiment", CGPoint(x: m, y: u * 0.7)); hline(u * 1.8, m, size.width * 0.62, strong, 0.8)
                label("Date", CGPoint(x: size.width * 0.66, y: u * 0.7)); hline(u * 1.8, size.width * 0.66, size.width - m, strong, 0.8)
                var y = u * 2.5
                let avail = size.height - y - m
                for (name, f) in sections {
                    let h = avail * f
                    label(name, CGPoint(x: m, y: y + 4 * fit), size: 10, weight: .bold, color: .black.opacity(0.55))
                    hline(y, m, size.width - m, strong, 0.9)
                    if name == "DATA" {
                        // table: 5 columns × 6 rows
                        let r = CGRect(x: m, y: y + 22 * fit, width: size.width - m * 2, height: h - 30 * fit)
                        ctx.stroke(Path(r), with: .color(strong), lineWidth: 0.8)
                        for c in 1..<5 { vline(r.minX + r.width * CGFloat(c) / 5, r.minY, r.maxY, line) }
                        for k in 1..<7 { hline(r.minY + r.height * CGFloat(k) / 7, r.minX, r.maxX, k == 1 ? strong : line) }
                    } else if name == "ANALYSIS & GRAPH" {
                        grid(CGRect(x: m, y: y + 22 * fit, width: size.width - m * 2, height: h - 28 * fit), u / 2, .black.opacity(0.07))
                    } else {
                        lines(from: y + u * 1.2, to: y + h - 4 * fit, x0: m, x1: size.width - m)
                    }
                    y += h
                }

            case .journal:
                let d = date ?? Date()
                let f = DateFormatter(); f.dateFormat = "EEEE"
                let g = DateFormatter(); g.dateFormat = "d MMMM yyyy"
                ctx.draw(Text(f.string(from: d)).font(.system(size: 26 * fit, weight: .bold, design: .serif)).foregroundColor(.black.opacity(0.85)), at: CGPoint(x: m, y: u * 1.2), anchor: .topLeading)
                ctx.draw(Text(g.string(from: d).uppercased()).font(.system(size: 10 * fit, weight: .semibold)).foregroundColor(.black.opacity(0.45)), at: CGPoint(x: m, y: u * 2.4), anchor: .topLeading)
                // mood row
                let moods = ["☹︎", "–", "○", "☺︎", "★"]
                for (i, s) in moods.enumerated() {
                    let c = CGPoint(x: size.width - m - CGFloat(4 - i) * 30 * fit - 11 * fit, y: u * 1.8)
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 11 * fit, y: c.y - 11 * fit, width: 22 * fit, height: 22 * fit)), with: .color(line), lineWidth: 0.9)
                    ctx.draw(Text(s).font(.system(size: 10 * fit)).foregroundColor(.black.opacity(0.4)), at: c, anchor: .center)
                }
                hline(u * 3.4, m, size.width - m, strong, 1)
                // three boxes: focus / grateful / learned
                let boxes = ["TODAY'S FOCUS", "LEARNED", "GRATEFUL FOR"]
                let bw = (size.width - m * 2 - 16 * fit) / 3, by = u * 3.9, bh = u * 3.4
                for (i, t) in boxes.enumerated() {
                    let r = CGRect(x: m + CGFloat(i) * (bw + 8 * fit), y: by, width: bw, height: bh)
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 8 * fit), with: .color(line), lineWidth: 0.9)
                    label(t, CGPoint(x: r.minX + 8 * fit, y: r.minY + 6 * fit), size: 8)
                }
                lines(from: by + bh + u * 1.2, to: size.height - m, x0: m, x1: size.width - m)
            }
        }
        .background(Color.white)
    }
}

/// Visual template chooser, grouped (Basic / Maths / Physics / Journal).
struct TemplatePicker: View {
    @Binding var selection: PaperTemplate
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(PaperTemplate.groups, id: \.0) { g in
                Text(g.0.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(g.1) { t in
                            Button { selection = t; Haptic.select() } label: {
                                VStack(spacing: 6) {
                                    PaperView(template: t, fit: 0.12)
                                        .frame(width: 92, height: 130)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selection == t ? Color.primary : Color.primary.opacity(0.15), lineWidth: selection == t ? 2.5 : 1))
                                        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
                                    Text(t.title).font(.caption).lineLimit(1).frame(width: 92)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 4).padding(.horizontal, 2)
                }
            }
        }
    }
}
