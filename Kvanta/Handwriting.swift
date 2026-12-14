import SwiftUI
import PencilKit

/// Small white writing area (Pencil or finger) that reports its strokes.
struct InkPad: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var lineWidth: CGFloat = 3

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> PKCanvasView {
        let c = PKCanvasView()
        c.drawingPolicy = .default   // follows "Only Draw with Apple Pencil", so fingers can scroll
        c.tool = PKInkingTool(.pen, color: .black, width: lineWidth)
        c.backgroundColor = .white
        c.overrideUserInterfaceStyle = .light
        c.isScrollEnabled = false
        c.delegate = context.coordinator
        c.drawing = drawing
        return c
    }
    func updateUIView(_ c: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if c.drawing != drawing { c.drawing = drawing }
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: InkPad
        init(_ p: InkPad) { parent = p }
        func canvasViewDrawingDidChange(_ c: PKCanvasView) {
            if parent.drawing != c.drawing { parent.drawing = c.drawing }
        }
    }
}

extension PKDrawing {
    /// Strokes as point lists (for the stroke reader).
    var points: InkRecognizer.Strokes {
        strokes.map { s in s.path.interpolatedPoints(by: .distance(3)).map { $0.location.applying(s.transform) } }
    }
}

/// "Teach my handwriting": write each symbol a few times so messy digits read right.
struct TeachSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pads: [Character: PKDrawing] = [:]
    @State private var counts: [Character: Int] = [:]
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Write each one **2–4 times, side by side**, the way you normally do. Kvanta also learns every time you fix a sum it misread.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(InkRecognizer.alphabet, id: \.self) { c in
                        HStack(spacing: 12) {
                            VStack(spacing: 2) {
                                Text(String(c)).font(.system(size: 28, design: .serif))
                                Text("\(counts[c] ?? 0) saved").font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(width: 58)
                            InkPad(drawing: Binding(get: { pads[c] ?? PKDrawing() }, set: { pads[c] = $0 }))
                                .frame(height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.12)))
                            Button { pads[c] = PKDrawing() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.plain)
                                .opacity((pads[c]?.strokes.isEmpty ?? true) ? 0 : 1)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Section {
                    Button("Forget my handwriting", role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle("Teach my handwriting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(pads.values.allSatisfy(\.strokes.isEmpty))
                }
            }
            .confirmationDialog("Forget everything Kvanta learned about your handwriting?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { InkRecognizer.forgetAll(); refresh(); Haptic.warn() }
            }
            .onAppear(perform: refresh)
        }
    }

    private func refresh() {
        counts = Dictionary(uniqueKeysWithValues: InkRecognizer.alphabet.map { ($0, InkRecognizer.learnedCount($0)) })
    }

    private func save() {
        var n = 0
        for (c, d) in pads where !d.strokes.isEmpty {
            // one pad may hold several examples: split them into characters first
            for row in InkRecognizer.rows(d.points) {
                for g in row.glyphs { InkRecognizer.learn(c, g.strokes); n += 1 }
            }
        }
        pads = [:]
        refresh()
        Haptic.success()
        if n > 0 { dismiss() }
    }
}

/// Calculator in a small glass window you can drag anywhere over the page.
struct FloatingCalculator: View {
    let onInsert: (ItemKind, String) -> Void
    let onClose: () -> Void
    @State private var expr = ""
    @AppStorage("calc.fx") private var fx: Double = -1
    @AppStorage("calc.fy") private var fy: Double = 90
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let w: CGFloat = min(330, geo.size.width - 20)
            let x = fx < 0 ? geo.size.width - w - 14 : min(max(0, fx), geo.size.width - w)
            let y = min(max(0, fy), max(0, geo.size.height - 200))
            VStack(spacing: 0) {
                HStack {
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) {
                            Label("Calculator", systemImage: "plus.forwardslash.minus").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    Button { onClose() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Close calculator")
                }
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 2)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(coordinateSpace: .global)
                        .updating($drag) { v, s, _ in s = v.translation }
                        .onEnded { v in
                            fx = Double(min(max(0, x + v.translation.width), geo.size.width - w))
                            fy = Double(min(max(0, y + v.translation.height), geo.size.height - 120))
                            Haptic.soft()
                        }
                )
                ScrollView { CalculatorView(onInsert: onInsert, expr: $expr, compact: true) }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: w)
            .frame(maxHeight: geo.size.height - y - 80)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .offset(x: x + drag.width, y: y + drag.height)
            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.86), value: drag)
        }
    }
}
