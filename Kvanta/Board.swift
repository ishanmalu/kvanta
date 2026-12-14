import SwiftUI
import PencilKit

/// Where the whiteboard camera is, so sticky notes can float over the right spot.
final class BoardCam: ObservableObject {
    @Published var offset: CGPoint = .zero
    @Published var zoom: CGFloat = 1
    weak var canvas: PKCanvasView?
    /// Board point at the middle of the screen.
    var center: CGPoint {
        guard let c = canvas else { return CGPoint(x: BoardCanvas.side / 2, y: BoardCanvas.side / 2) }
        return CGPoint(x: (offset.x + c.bounds.width / 2) / zoom, y: (offset.y + c.bounds.height / 2) / zoom)
    }
}

/// Endless whiteboard: one huge canvas you scroll and zoom in every direction,
/// with your own pen bar, sticky notes and arrows.
struct BoardView: View {
    @EnvironmentObject var store: Store
    @State var nb: Notebook
    @State private var fit = 0
    @State private var sharing: [URL] = []
    @StateObject private var controller = CanvasController()
    @StateObject private var cam = BoardCam()
    @State private var pen = PenState()
    @State private var drawing = true
    @State private var arrows = false
    @State private var editingNote: PageItem? = nil
    @State private var noteText = ""
    @AppStorage("board.fingerDraws") private var fingerDraws = false

    init(notebook: Notebook) { _nb = State(initialValue: notebook) }

    static let noteColors: [Color] = [Color(red: 1, green: 0.93, blue: 0.55), Color(red: 0.75, green: 0.92, blue: 1),
                                      Color(red: 1, green: 0.8, blue: 0.85), Color(red: 0.8, green: 0.95, blue: 0.75)]

    var body: some View {
        GeometryReader { g in
            ZStack {
                BoardCanvas(nb: nb, store: store, fit: fit, tool: pen.tool, enabled: drawing, fingerDraws: fingerDraws, arrows: arrows, controller: controller, cam: cam)
                    .ignoresSafeArea(edges: .bottom)
                // sticky notes ride along with the canvas
                ForEach(nb.pages.first?.items.filter { $0.kind == .sticky } ?? []) { n in note(n) }
                if let t = controller.toast {
                    Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                        .glass(Capsule()).frame(maxHeight: .infinity, alignment: .top).padding(.top, 12)
                        .transition(.opacity).allowsHitTesting(false)
                }
                PenBar(pen: $pen, controller: controller, fingerDraws: fingerDraws, drawing: $drawing, compact: g.size.width < 600, edge: .bottom, container: g.size)
                    .padding(14)
                    .allowsHitTesting(!controller.penDown)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .background(Color.white)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: controller.toast)
        .navigationTitle(nb.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Group {
                    Button { addNote() } label: { Image(systemName: "note.text.badge.plus") }.accessibilityLabel("Sticky note")
                    Button { arrows.toggle(); controller.show(arrows ? "Arrows on: lines become arrows" : "Arrows off"); Haptic.select() } label: {
                        Image(systemName: arrows ? "arrow.up.right.circle.fill" : "arrow.up.right")
                    }.accessibilityLabel("Arrows")
                    Button { fit += 1; Haptic.select() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                        .accessibilityLabel("Show everything")
                    Menu {
                        Toggle("Draw with finger", isOn: $fingerDraws)
                        Button { share() } label: { Label("Share as picture", systemImage: "square.and.arrow.up") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                .allowsHitTesting(!controller.penDown)
            }
        }
        .alert("Sticky note", isPresented: Binding(get: { editingNote != nil }, set: { if !$0 { editingNote = nil } })) {
            TextField("Note", text: $noteText)
            Button("Save") { if var n = editingNote { n.text = noteText; updateNote(n) }; editingNote = nil }
            Button("Delete", role: .destructive) { if let n = editingNote { deleteNote(n) }; editingNote = nil }
            Button("Cancel", role: .cancel) { editingNote = nil }
        }
        .sheet(isPresented: Binding(get: { !sharing.isEmpty }, set: { if !$0 { sharing = [] } })) { ShareSheet(items: sharing).ignoresSafeArea() }
        .onDisappear { store.flush() }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-boardnote") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { addNote(); noteText = "Sticky test"; if var n = editingNote { n.text = noteText; updateNote(n) }; editingNote = nil }
            }
        }
        #endif
    }

    // MARK: sticky notes (stored as page items; x/y are board fractions)

    private func note(_ n: PageItem) -> some View {
        let side = BoardCanvas.side
        let size = 190 * cam.zoom
        let x = n.x * side * cam.zoom - cam.offset.x, y = n.y * side * cam.zoom - cam.offset.y
        return Text(n.text.isEmpty ? "Tap to write" : n.text)
            .font(.system(size: 17 * cam.zoom, weight: .medium))
            .foregroundStyle(n.text.isEmpty ? .black.opacity(0.35) : .black)
            .multilineTextAlignment(.leading)
            .padding(12 * cam.zoom)
            .frame(width: size, height: size, alignment: .topLeading)
            .background(Self.noteColors[Int(n.scale) % Self.noteColors.count], in: RoundedRectangle(cornerRadius: 6 * cam.zoom))
            .shadow(color: .black.opacity(0.15), radius: 6 * cam.zoom, y: 3 * cam.zoom)
            .position(x: x + size / 2, y: y + size / 2)
            .onTapGesture { noteText = n.text; editingNote = n }
            .gesture(DragGesture(minimumDistance: 4).onEnded { v in
                var m = n
                m.x += v.translation.width / cam.zoom / side
                m.y += v.translation.height / cam.zoom / side
                updateNote(m); Haptic.soft()
            })
            .allowsHitTesting(!controller.penDown)
    }

    private func addNote() {
        guard !nb.pages.isEmpty else { return }
        let c = cam.center
        var n = PageItem(kind: .sticky, text: "", x: (c.x - 95) / BoardCanvas.side, y: (c.y - 95) / BoardCanvas.side, width: 0)
        n.scale = Double(nb.pages[0].items.filter { $0.kind == .sticky }.count % Self.noteColors.count)
        nb.pages[0].items.append(n); store.save(nb)
        noteText = ""; editingNote = n; Haptic.tap()
    }
    private func updateNote(_ n: PageItem) {
        guard !nb.pages.isEmpty, let i = nb.pages[0].items.firstIndex(where: { $0.id == n.id }) else { return }
        nb.pages[0].items[i] = n; store.save(nb)
    }
    private func deleteNote(_ n: PageItem) {
        guard !nb.pages.isEmpty else { return }
        nb.pages[0].items.removeAll { $0.id == n.id }; store.save(nb); Haptic.warn()
    }

    private func share() {
        let img = store.boardImage(nb, width: 2400)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(nb.title).png")
        guard let d = img.pngData(), (try? d.write(to: u)) != nil else { Haptic.warn(); return }
        sharing = [u]
    }
}

/// 40 000 pt square canvas, starting in the middle: room to keep going in every direction.
struct BoardCanvas: UIViewRepresentable {
    static let side: CGFloat = 40_000
    let nb: Notebook
    let store: Store
    let fit: Int
    let tool: PKTool
    let enabled: Bool
    let fingerDraws: Bool
    let arrows: Bool
    let controller: CanvasController
    let cam: BoardCam

    func makeCoordinator() -> Co { Co(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let c = PKCanvasView()
        c.backgroundColor = .white
        c.overrideUserInterfaceStyle = .light
        c.isScrollEnabled = true
        c.minimumZoomScale = 0.1
        c.maximumZoomScale = 5
        c.bouncesZoom = true
        c.contentInsetAdjustmentBehavior = .never
        c.showsVerticalScrollIndicator = false
        c.showsHorizontalScrollIndicator = false
        c.contentSize = CGSize(width: Self.side, height: Self.side)
        if let page = nb.pages.first { c.drawing = store.drawing(nb, page: page); controller.register(c, page: page.id) }
        context.coordinator.strokeCount = c.drawing.strokes.count
        c.delegate = context.coordinator
        controller.canvas = c
        cam.canvas = c
        apply(c)
        DispatchQueue.main.async { context.coordinator.center(c) }
        return c
    }

    func updateUIView(_ c: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        apply(c)
        if context.coordinator.lastFit != fit { context.coordinator.lastFit = fit; context.coordinator.fitAll(c) }
    }

    private func apply(_ c: PKCanvasView) {
        c.tool = tool
        c.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        c.drawingGestureRecognizer.isEnabled = enabled
    }

    final class Co: NSObject, PKCanvasViewDelegate {
        var parent: BoardCanvas
        var lastFit = 0
        var strokeCount = 0
        var busy = false
        init(_ p: BoardCanvas) { parent = p; lastFit = p.fit }

        /// Open on what you drew last time, or the middle of an empty board.
        func center(_ c: PKCanvasView) {
            let b = c.drawing.bounds
            if b.isNull || b.isEmpty {
                c.contentOffset = CGPoint(x: (BoardCanvas.side - c.bounds.width) / 2, y: (BoardCanvas.side - c.bounds.height) / 2)
            } else { fitAll(c, animated: false) }
            sync(c)
        }

        func fitAll(_ c: PKCanvasView, animated: Bool = true) {
            let b = c.drawing.bounds
            guard !(b.isNull || b.isEmpty) else { return }
            c.zoom(to: b.insetBy(dx: -80, dy: -80), animated: animated)
        }

        func sync(_ s: UIScrollView) {
            parent.cam.offset = s.contentOffset
            parent.cam.zoom = s.zoomScale
        }
        func scrollViewDidScroll(_ s: UIScrollView) { sync(s) }
        func scrollViewDidZoom(_ s: UIScrollView) { sync(s) }

        func canvasViewDidBeginUsingTool(_ c: PKCanvasView) { parent.controller.canvas = c; parent.controller.pen(true) }
        func canvasViewDidEndUsingTool(_ c: PKCanvasView) { parent.controller.pen(false) }

        func canvasViewDrawingDidChange(_ c: PKCanvasView) {
            guard !busy, let page = parent.nb.pages.first else { return }
            let strokes = c.drawing.strokes
            if strokes.count == strokeCount + 1, let last = strokes.last, c.tool is PKInkingTool {
                if parent.arrows, let a = Self.arrow(last) {
                    replaceLast(c, with: a); Haptic.snap()
                } else if let (snapped, name) = ShapeSnap.snap(last, auto: UserDefaults.standard.bool(forKey: "shapes.auto")) {
                    replaceLast(c, with: [snapped]); Haptic.snap(); parent.controller.show(name)
                }
            }
            strokeCount = c.drawing.strokes.count
            parent.store.saveDrawing(c.drawing, nb: parent.nb, page: page)
        }

        private func replaceLast(_ c: PKCanvasView, with new: [PKStroke]) {
            var d = c.drawing
            d.strokes.removeLast()
            d.strokes.append(contentsOf: new)
            busy = true; c.drawing = d; busy = false
        }

        /// A stroke → straight arrow from where it started to where it ended.
        static func arrow(_ s: PKStroke) -> [PKStroke]? {
            let pts = s.path.map { $0.location.applying(s.transform) }
            guard let a = pts.first, let b = pts.last, hypot(b.x - a.x, b.y - a.y) > 30 else { return nil }
            let w = s.path.first?.size.width ?? 3
            func line(_ p: CGPoint, _ q: CGPoint) -> PKStroke {
                let cp = (0...10).map { i -> PKStrokePoint in
                    let t = CGFloat(i) / 10
                    return PKStrokePoint(location: CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), timeOffset: Double(i) * 0.01,
                                         size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                return PKStroke(ink: s.ink, path: PKStrokePath(controlPoints: cp, creationDate: Date()))
            }
            let ang = atan2(b.y - a.y, b.x - a.x), head = max(14, w * 5)
            let l = CGPoint(x: b.x - head * cos(ang - .pi / 7), y: b.y - head * sin(ang - .pi / 7))
            let r = CGPoint(x: b.x - head * cos(ang + .pi / 7), y: b.y - head * sin(ang + .pi / 7))
            return [line(a, b), line(l, b), line(r, b)]
        }
    }
}
