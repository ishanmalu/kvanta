import SwiftUI

/// Black & white function plot. Curves are told apart by dash pattern, not colour.
struct GraphView: View {
    let functions: [String]
    let xMin: Double, xMax: Double, yMin: Double, yMax: Double
    var scale: CGFloat = 1

    static let dashes: [[CGFloat]] = [[], [8, 5], [2, 4], [12, 4, 2, 4]]

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height
            func px(_ x: Double) -> CGFloat { CGFloat((x - xMin) / (xMax - xMin)) * W }
            func py(_ y: Double) -> CGFloat { H - CGFloat((y - yMin) / (yMax - yMin)) * H }

            // grid
            let sx = Self.niceStep((xMax - xMin) / 10), sy = Self.niceStep((yMax - yMin) / 8)
            var grid = Path()
            var gx = (xMin / sx).rounded(.up) * sx
            while gx <= xMax { grid.move(to: CGPoint(x: px(gx), y: 0)); grid.addLine(to: CGPoint(x: px(gx), y: H)); gx += sx }
            var gy = (yMin / sy).rounded(.up) * sy
            while gy <= yMax { grid.move(to: CGPoint(x: 0, y: py(gy))); grid.addLine(to: CGPoint(x: W, y: py(gy))); gy += sy }
            ctx.stroke(grid, with: .color(.black.opacity(0.08)), lineWidth: 0.6)

            // axes
            let ax = min(max(px(0), 0), W), ay = min(max(py(0), 0), H)
            var axes = Path()
            axes.move(to: CGPoint(x: 0, y: ay)); axes.addLine(to: CGPoint(x: W, y: ay))
            axes.move(to: CGPoint(x: ax, y: 0)); axes.addLine(to: CGPoint(x: ax, y: H))
            ctx.stroke(axes, with: .color(.black.opacity(0.7)), lineWidth: 1)

            // tick labels
            let font = Font.system(size: 9 * scale, design: .monospaced)
            gx = (xMin / sx).rounded(.up) * sx
            while gx <= xMax {
                if abs(gx) > sx / 2 {
                    ctx.draw(Text(NumberFormat.pretty(gx)).font(font).foregroundColor(.black.opacity(0.55)), at: CGPoint(x: px(gx), y: min(ay + 9 * scale, H - 6 * scale)))
                }
                gx += sx
            }
            gy = (yMin / sy).rounded(.up) * sy
            while gy <= yMax {
                if abs(gy) > sy / 2 {
                    ctx.draw(Text(NumberFormat.pretty(gy)).font(font).foregroundColor(.black.opacity(0.55)), at: CGPoint(x: max(ax - 4 * scale, 14 * scale), y: py(gy)), anchor: .trailing)
                }
                gy += sy
            }

            // curves
            let n = max(200, Int(W))
            for (k, f) in functions.enumerated() {
                guard let e = MathParser.parse(f) else { continue }
                var path = Path()
                var pen = false
                var lastY: CGFloat = 0
                for s in 0...n {
                    let x = xMin + (xMax - xMin) * Double(s) / Double(n)
                    let y = e.eval(x)
                    guard y.isFinite else { pen = false; continue }
                    let p = CGPoint(x: px(x), y: py(y))
                    // break the line across asymptotes (e.g. tan x, 1/x)
                    if pen && abs(p.y - lastY) > H * 1.5 { pen = false }
                    if pen { path.addLine(to: p) } else { path.move(to: p); pen = true }
                    lastY = p.y
                }
                ctx.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round, dash: Self.dashes[k % 4].map { $0 * scale }))
            }
        }
        .background(Color.white)
        .clipped()
    }

    static func niceStep(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 1 }
        let p = pow(10, floor(log10(raw)))
        let f = raw / p
        return (f < 1.5 ? 1 : f < 3.5 ? 2 : f < 7.5 ? 5 : 10) * p
    }
}

/// Editor for a graph item: up to four functions, pan/pinch to change the window.
struct GraphEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var item: PageItem
    @State private var fns: [String]
    @State private var dragStart: (Double, Double, Double, Double)? = nil
    @State private var pinchStart: (Double, Double, Double, Double)? = nil
    let onSave: (PageItem) -> Void
    private let original: PageItem

    init(item: PageItem, onSave: @escaping (PageItem) -> Void) {
        _item = State(initialValue: item)
        let lines = item.text.split(separator: "\n").map(String.init)
        _fns = State(initialValue: lines.isEmpty ? [""] : lines)
        original = item
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GeometryReader { g in
                        GraphView(functions: fns, xMin: item.xMin, xMax: item.xMax, yMin: item.yMin, yMax: item.yMax)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.15)))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .gesture(pan(g.size))
                            .simultaneousGesture(pinch)
                    }
                    .aspectRatio(4 / 3, contentMode: .fit)

                    HStack(spacing: 8) {
                        Button("Reset") { setWindow(-10, 10, -7.5, 7.5) }.chip(false)
                        Button("Trig") { setWindow(-2 * .pi, 2 * .pi, -2, 2) }.chip(false)
                        Button("Zoom in") { zoom(0.5) }.chip(false)
                        Button("Zoom out") { zoom(2) }.chip(false)
                    }.buttonStyle(.plain)

                    ForEach(fns.indices, id: \.self) { i in
                        HStack(spacing: 10) {
                            Canvas { ctx, size in
                                var p = Path(); p.move(to: CGPoint(x: 0, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                                ctx.stroke(p, with: .color(.primary), style: StrokeStyle(lineWidth: 2, dash: GraphView.dashes[i % 4]))
                            }.frame(width: 28, height: 12)
                            Text("y =").font(.system(.body, design: .serif)).foregroundStyle(.secondary)
                            TextField("e.g. x^2 − 3sin x", text: $fns[i])
                                .font(.system(.body, design: .serif))
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            if !fns[i].isEmpty && MathParser.parse(fns[i]) == nil {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                            }
                            if fns.count > 1 {
                                Button { fns.remove(at: i) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if fns.count < 4 {
                        Button { fns.append("") } label: { Label("Add function", systemImage: "plus") }.chip(false).buttonStyle(.plain)
                    }
                    Text("Drag to pan · pinch to zoom · use x, ^, sin, cos, tan, ln, log, sqrt, abs, π, e")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Graph")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onSave(original); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        item.text = fns.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
                        onSave(item); dismiss()
                    }.bold()
                }
            }
        }
        .presentationDetents([.large])
    }

    private func setWindow(_ a: Double, _ b: Double, _ c: Double, _ d: Double) {
        item.xMin = a; item.xMax = b; item.yMin = c; item.yMax = d
    }

    private func zoom(_ f: Double) {
        let cx = (item.xMin + item.xMax) / 2, cy = (item.yMin + item.yMax) / 2
        let hw = (item.xMax - item.xMin) / 2 * f, hh = (item.yMax - item.yMin) / 2 * f
        setWindow(cx - hw, cx + hw, cy - hh, cy + hh)
    }

    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { v in
                if dragStart == nil { dragStart = (item.xMin, item.xMax, item.yMin, item.yMax) }
                guard let s = dragStart else { return }
                let dx = -Double(v.translation.width / size.width) * (s.1 - s.0)
                let dy = Double(v.translation.height / size.height) * (s.3 - s.2)
                setWindow(s.0 + dx, s.1 + dx, s.2 + dy, s.3 + dy)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = (item.xMin, item.xMax, item.yMin, item.yMax) }
                guard let s = pinchStart else { return }
                let f = 1 / max(0.05, v.magnification)
                let cx = (s.0 + s.1) / 2, cy = (s.2 + s.3) / 2
                let hw = (s.1 - s.0) / 2 * f, hh = (s.3 - s.2) / 2 * f
                setWindow(cx - hw, cx + hw, cy - hh, cy + hh)
            }
            .onEnded { _ in pinchStart = nil }
    }
}
