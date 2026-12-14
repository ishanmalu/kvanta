import SwiftUI
import PencilKit

/// Scientific calculator: big live display, Apple-calculator-style keys,
/// DEG/RAD, Ans, history, and "put it on the page" / "graph it".
struct CalculatorView: View {
    let onInsert: (ItemKind, String) -> Void
    @Binding var expr: String
    var compact = false
    @AppStorage("calc.history") private var historyRaw = ""
    @AppStorage("calc.degrees") private var degrees = false
    @AppStorage("calc.sci") private var sci = true
    @AppStorage("calc.ans") private var ansRaw = ""
    @AppStorage("calc.pad") private var padOn = false
    @State private var justSolved = false
    @State private var error: String? = nil
    @State private var pad = PKDrawing()
    @State private var padRead = ""
    @State private var padWork: DispatchWorkItem?

    /// Ans survives closing the panel/app.
    private var ans: Double? {
        get { Double(ansRaw) }
        nonmutating set { ansRaw = newValue.map { "\($0)" } ?? "" }
    }

    private var history: [String] { historyRaw.split(separator: "\n").map(String.init) }

    private var prepared: String {
        expr.replacingOccurrences(of: "Ans", with: ans.map { "(\(NumberFormat.pretty($0)))" } ?? "Ans")
    }
    private var value: Double? {
        guard !expr.isEmpty, !MathParser.usesX(prepared) else { return nil }
        Expr.angle = degrees ? .pi / 180 : 1
        defer { Expr.angle = 1 }
        return MathParser.evaluate(prepared)
    }
    private var canGraph: Bool { MathParser.usesX(expr) && MathParser.parse(expr) != nil }

    var body: some View {
        VStack(spacing: compact ? 10 : 12) {
            display
            if padOn { writingPad.transition(.move(edge: .top).combined(with: .opacity)) }
            HStack(spacing: 8) {
                Button { withAnimation(.snappy) { degrees.toggle() }; Haptic.select() } label: {
                    Text(degrees ? "DEG" : "RAD").font(.caption.weight(.bold).monospaced())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { sci.toggle() }; Haptic.select() } label: {
                    Label(sci ? "Basic" : "Scientific", systemImage: sci ? "chevron.up" : "function")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { padOn.toggle() }; Haptic.select() } label: {
                    Image(systemName: "pencil.and.scribble").font(.caption.weight(.bold))
                        .foregroundStyle(padOn ? Color.inkText : .primary)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(padOn ? Color.ink : Color.primary.opacity(0.07), in: Capsule())
                }.accessibilityLabel("Write with Pencil")
                Spacer()
                if canGraph {
                    Button { onInsert(.graph, expr); Haptic.success() } label: { Label("Graph", systemImage: "chart.xyaxis.line") }
                        .font(.caption.weight(.semibold)).chip(false)
                }
                Button {
                    if let v = value { onInsert(.formula, expr + " = " + NumberFormat.pretty(v)); remember(v) }
                } label: { Label("Insert", systemImage: "arrow.down.doc") }
                    .font(.caption.weight(.semibold)).chip(true)
                    .disabled(value == nil).opacity(value == nil ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            if sci {
                keys([["sin", "cos", "tan", "ln", "log"], ["x²", "√", "^", "π", "e"], ["sin⁻¹", "cos⁻¹", "tan⁻¹", "Ans", "x"]], columns: 5, small: true)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            keys([["AC", "(", ")", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["⌫", "0", ".", "="]], columns: 4, small: false)
            if !history.isEmpty && !compact { historyList }
        }
        .padding(14)
    }

    /// Write the sum by hand; it fills in the display as you go. End with "=" to solve.
    private var writingPad: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                InkPad(drawing: $pad)
                    .frame(height: compact ? 96 : 120)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.12)))
                if pad.strokes.isEmpty {
                    Text("Write here, e.g. 48 + 27 =").font(.caption).foregroundStyle(.black.opacity(0.3))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                } else {
                    Button { pad = PKDrawing(); padRead = "" ; Haptic.select() } label: {
                        Image(systemName: "eraser").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.55))
                            .frame(width: 30, height: 30)
                    }.buttonStyle(.plain).padding(4).accessibilityLabel("Clear writing")
                }
            }
            .frame(height: compact ? 96 : 120)
            if !padRead.isEmpty {
                Text("Read as  \(padRead)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
        }
        .onChange(of: pad) { _, d in readPad(d) }
        #if DEBUG
        .onAppear {
            guard ProcessInfo.processInfo.arguments.contains("-padtest"), pad.strokes.isEmpty else { return }
            var x: CGFloat = 20
            var strokes: [PKStroke] = []
            for c in "48+27=" {
                let g: [[CGPoint]] = c == "+" ? [[CGPoint(x: 0, y: 0.5), CGPoint(x: 0.6, y: 0.5)], [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.3, y: 0.8)]]
                    : c == "=" ? [[CGPoint(x: 0, y: 0.38), CGPoint(x: 0.6, y: 0.37)], [CGPoint(x: 0, y: 0.66), CGPoint(x: 0.6, y: 0.65)]]
                    : StrokeFont.glyph(c)!.strokes
                for st in g {
                    let pts = StrokeFont.smooth(st).enumerated().map { i, p in
                        PKStrokePoint(location: CGPoint(x: x + (p.x + 0.2 * (0.5 - p.y)) * 50, y: 25 + p.y * 50), timeOffset: Double(i) * 0.01,
                                      size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                    }
                    strokes.append(PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: Date())))
                }
                x += 44
            }
            pad = PKDrawing(strokes: strokes)
        }
        #endif
    }

    private func readPad(_ d: PKDrawing) {
        padWork?.cancel()
        guard !d.strokes.isEmpty else { return }
        let pts = d.points
        let w = DispatchWorkItem {
            DispatchQueue.global(qos: .userInitiated).async {
                let text = InkRecognizer.rows(pts).sorted { $0.rect.minY < $1.rect.minY }
                    .map { r in String(r.glyphs.map { $0.score < InkRecognizer.good * 2 ? $0.label : "?" }) }.joined()
                DispatchQueue.main.async {
                    withAnimation(.snappy) { padRead = text }
                    var t = text
                    let solve = t.hasSuffix("=")
                    if solve { t.removeLast() }
                    guard !t.contains("?") else { return }
                    expr = t; justSolved = false; error = nil
                    if solve { press("=") }
                }
            }
        }
        padWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
    }

    private var display: some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextField("0", text: $expr)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 22, design: .serif))
                .foregroundStyle(.secondary)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { press("=") }
            Text(error ?? value.map { NumberFormat.pretty($0) } ?? (expr.isEmpty ? "0" : (canGraph ? "f(x)" : "…")))
                .font(.system(size: compact ? 38 : 46, weight: .light, design: .serif))
                .lineLimit(1).minimumScaleFactor(0.4)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: value)
                .foregroundStyle(error != nil ? Color.red : justSolved ? Color.quanta : .primary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func keys(_ rows: [[String]], columns: Int, small: Bool) -> some View {
        VStack(spacing: 7) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 7) {
                    ForEach(row, id: \.self) { k in
                        Button { press(k) } label: {
                            Text(k)
                                .font(small ? .system(size: 15, weight: .medium, design: .serif) : .system(size: 24, weight: .regular, design: .serif))
                                .frame(maxWidth: .infinity, minHeight: small ? (compact ? 34 : 38) : (compact ? 44 : 52))
                                .foregroundStyle(fg(k))
                                .background(bg(k), in: RoundedRectangle(cornerRadius: small ? 10 : 14, style: .continuous))
                        }
                        .buttonStyle(KeyStyle())
                        .accessibilityLabel(k == "⌫" ? "Delete" : k)
                    }
                }
            }
        }
    }

    private func isOp(_ k: String) -> Bool { ["÷", "×", "−", "+"].contains(k) }
    private func fg(_ k: String) -> Color {
        if k == "=" { return .white }
        if isOp(k) { return Color.inkText }
        return .primary
    }
    private func bg(_ k: String) -> Color {
        if k == "=" { return .quanta }
        if isOp(k) { return .ink }
        if ["AC", "⌫", "(", ")"].contains(k) { return Color.primary.opacity(0.13) }
        return Color.primary.opacity(0.06)
    }

    private func press(_ k: String) {
        Haptic.select()
        error = nil
        let insertion: String
        switch k {
        case "AC": withAnimation(.snappy) { expr = "" }; justSolved = false; return
        case "⌫": if !expr.isEmpty { expr.removeLast() }; justSolved = false; return
        case "=":
            guard let v = value else {
                Haptic.warn()
                if !expr.isEmpty && !canGraph {
                    withAnimation(.snappy) { error = expr.contains("÷0") || expr.contains("/0") ? "Can't divide by 0" : "Error" }
                }
                return
            }
            remember(v)
            // full precision, in a form the parser reads back (no "1.2e+07" → 1.2·e+7 bug)
            withAnimation(.snappy) { expr = NumberFormat.exact(v); justSolved = true }
            Haptic.success()
            return
        case "sin", "cos", "tan", "ln", "log", "√": insertion = k + "("
        case "sin⁻¹": insertion = "asin("
        case "cos⁻¹": insertion = "acos("
        case "tan⁻¹": insertion = "atan("
        case "x²": insertion = "²"
        default: insertion = k
        }
        // typing a digit right after "=" starts fresh; an operator continues from the answer
        if justSolved && !isOp(k) && !["x²", "^"].contains(k) { expr = "" }
        justSolved = false
        expr += insertion
    }

    private func remember(_ v: Double) {
        ans = v
        let line = expr + " = " + NumberFormat.pretty(v)
        var h = history.filter { $0 != line }
        h.insert(line, at: 0)
        historyRaw = h.prefix(20).joined(separator: "\n")
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("HISTORY").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { withAnimation(.snappy) { historyRaw = "" } }.font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
            ForEach(history, id: \.self) { h in
                Button {
                    if let eq = h.range(of: " = ", options: .backwards) { expr = String(h[..<eq.lowerBound]) }
                    justSolved = false; Haptic.select()
                } label: {
                    Text(h).font(.system(size: 16, design: .serif)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { onInsert(.formula, h) } label: { Label("Insert on page", systemImage: "arrow.down.doc") }
                    Button { UIPasteboard.general.string = h } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
            }
        }
    }
}

/// Keys dip and dim slightly while pressed, like a real keypad.
struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
