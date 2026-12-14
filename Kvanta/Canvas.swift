import SwiftUI
import PencilKit

/// PencilKit canvas fixed at the logical page size and zoomed to fit the screen.
/// The page view (SwiftUI) handles scrolling, so the canvas never scrolls itself.
/// Holds the live canvas so the pen bar can undo/redo.
final class CanvasController: ObservableObject {
    weak var canvas: PKCanvasView?
    /// True while the Pencil is on the glass: palm/finger gestures are frozen (palm guard).
    @Published var penDown = false
    private var release: DispatchWorkItem?
    private var watchdog: DispatchWorkItem?
    func pen(_ down: Bool) {
        release?.cancel()
        watchdog?.cancel()
        if down {
            if !penDown { penDown = true }
            // Safety net: if iOS never tells us the Pencil lifted (a sheet popped up mid-stroke,
            // the page scrolled away…), don't leave scrolling locked forever.
            let w = DispatchWorkItem { [weak self] in self?.penDown = false }
            watchdog = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
        }
        else {
            // keep the guard briefly after lifting so a resting palm can't flick-scroll between strokes
            let w = DispatchWorkItem { [weak self] in self?.penDown = false }
            release = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        }
    }
    /// Short message shown over the page ("Undo", "Eraser"…).
    @Published var toast: String? = nil
    /// Pencil double-tap / squeeze, handled by the notebook (it owns the pen state).
    var onPencil: ((PencilGesture) -> Void)?
    private var lastPencil = Date.distantPast
    private var toastWork: DispatchWorkItem?

    private final class Weak { weak var c: PKCanvasView?; init(_ c: PKCanvasView) { self.c = c } }
    private var pages: [UUID: Weak] = [:]
    func register(_ c: PKCanvasView, page: UUID) { pages[page] = Weak(c) }

    /// Remove the ink inside `rect` (page points) on a page; used by the spell fix.
    @discardableResult func removeInk(page: UUID, in rect: CGRect) -> Bool {
        guard let c = pages[page]?.c else { return false }
        let area = rect.insetBy(dx: -3, dy: -6)
        var d = c.drawing
        let before = d.strokes.count
        d.strokes.removeAll { s in
            let b = s.renderBounds
            let i = b.intersection(area)
            return !i.isNull && i.width * i.height > b.width * b.height * 0.5
        }
        guard d.strokes.count < before else { return false }
        c.drawing = d          // delegate saves it
        return true
    }

    /// Add strokes to a page's ink (answers / fixes written in your hand).
    /// Ink of a page that's on screen (box select reads it).
    func ink(page: UUID) -> PKDrawing? { pages[page]?.c?.drawing }
    /// Box select: move (or copy) these strokes by `t`, or delete them (t == nil). Undoable.
    func editInk(page: UUID, indices: [Int], expected: Int, by t: CGAffineTransform?, copy: Bool = false) {
        guard let c = pages[page]?.c, c.drawing.strokes.count == expected else { return }
        let old = c.drawing
        var d = old
        let set = Set(indices)
        if let t {
            let moved = indices.filter { $0 < d.strokes.count }.map { i -> PKStroke in var s = d.strokes[i]; s.transform = s.transform.concatenating(t); return s }
            if copy { d.strokes.append(contentsOf: moved) } else { for (k, i) in indices.enumerated() where i < d.strokes.count { d.strokes[i] = moved[k] } }
        } else {
            d.strokes = d.strokes.enumerated().filter { !set.contains($0.offset) }.map(\.element)
        }
        c.drawing = d   // delegate saves it
        c.undoManager?.registerUndo(withTarget: c) { $0.drawing = old }
    }
    @discardableResult func addInk(page: UUID, _ strokes: [PKStroke]) -> Bool {
        guard let c = pages[page]?.c, !strokes.isEmpty else { return false }
        var d = c.drawing
        d.strokes.append(contentsOf: strokes)
        c.drawing = d
        return true
    }

    func undo() {
        guard canvas?.undoManager?.canUndo == true else { Haptic.warn(); show("Nothing to undo"); return }
        canvas?.undoManager?.undo(); Haptic.undo(); show("Undo")
    }
    func redo() {
        guard canvas?.undoManager?.canRedo == true else { Haptic.warn(); show("Nothing to redo"); return }
        canvas?.undoManager?.redo(); Haptic.undo(); show("Redo")
    }
    func show(_ t: String) {
        toastWork?.cancel()
        toast = t
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: w)
    }
    /// Every page has its own canvas + pencil interaction; only act once per gesture.
    func pencil(_ g: PencilGesture) {
        guard Date().timeIntervalSince(lastPencil) > 0.25 else { return }
        lastPencil = Date()
        onPencil?(g)
    }
}

enum PencilGesture { case doubleTap, squeeze }

/// What the user picked for Pencil gestures in iPadOS Settings → Apple Pencil.
enum PencilPreference { case eraser, previous, palette, ignore }

/// PencilKit canvas fixed at the logical page size and zoomed to fit the screen.
/// The page view (SwiftUI) handles scrolling, so the canvas never scrolls itself.
struct CanvasRep: UIViewRepresentable {
    let pageID: UUID
    let pageSize: CGSize
    let fit: CGFloat
    let fingerDraws: Bool
    let enabled: Bool
    let tool: PKTool
    let controller: CanvasController
    let load: () -> PKDrawing
    let onChange: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKCanvasView {
        let c = PKCanvasView()
        c.backgroundColor = .clear
        c.isOpaque = false
        c.isScrollEnabled = false
        c.overrideUserInterfaceStyle = .light   // paper is always white: keep black ink black
        c.showsVerticalScrollIndicator = false
        c.showsHorizontalScrollIndicator = false
        c.contentInsetAdjustmentBehavior = .never
        c.delegate = context.coordinator
        context.coordinator.loading = true
        c.drawing = load()
        context.coordinator.loading = false
        context.coordinator.pageID = pageID
        context.coordinator.onChange = onChange
        context.coordinator.controller = controller
        context.coordinator.strokeCount = c.drawing.strokes.count
        controller.register(c, page: pageID)
        if controller.canvas == nil { controller.canvas = c }
        // Two-finger tap = undo, three-finger tap = redo (GoodNotes / Notability style).
        let two = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.twoFinger))
        two.numberOfTouchesRequired = 2
        let three = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.threeFinger))
        three.numberOfTouchesRequired = 3
        two.require(toFail: three)
        c.addGestureRecognizer(two); c.addGestureRecognizer(three)
        let watch = LiveTouches(target: nil, action: nil)
        watch.canvas = c
        let co = context.coordinator
        watch.pageID = { [weak co] in co?.pageID }
        c.addGestureRecognizer(watch)
        let pencil = UIPencilInteraction()
        pencil.delegate = context.coordinator
        c.addInteraction(pencil)
        // Pencil hover (Pencil Pro / 2nd gen): a dot shows where the tip will land
        c.addGestureRecognizer(UIHoverGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hover(_:))))
        apply(c, context: context)
        return c
    }

    func updateUIView(_ c: PKCanvasView, context: Context) {
        let co = context.coordinator
        co.onChange = onChange
        co.controller = controller
        if co.pageID != pageID {
            co.pageID = pageID
            co.loading = true
            c.drawing = load()
            co.loading = false
            co.strokeCount = c.drawing.strokes.count
            c.undoManager?.removeAllActions()
            controller.register(c, page: pageID)
        }
        apply(c, context: context)
    }

    private func apply(_ c: PKCanvasView, context: Context) {
        c.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        c.drawingGestureRecognizer.isEnabled = enabled
        c.tool = tool
        let co = context.coordinator
        if co.fit != fit || co.size != pageSize {
            co.fit = fit; co.size = pageSize
            c.minimumZoomScale = 0.05
            c.maximumZoomScale = 10
            c.zoomScale = fit
            c.minimumZoomScale = fit
            c.maximumZoomScale = fit
            c.contentSize = CGSize(width: pageSize.width * fit, height: pageSize.height * fit)
            c.contentOffset = .zero
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate {
        var pageID: UUID?
        var onChange: ((PKDrawing) -> Void)?
        var loading = false
        var fit: CGFloat = 0
        var size: CGSize = .zero
        var strokeCount = 0
        weak var controller: CanvasController?

        @objc func twoFinger() { controller?.undo() }
        @objc func threeFinger() { controller?.redo() }

        private lazy var dot: CAShapeLayer = { let l = CAShapeLayer(); l.zPosition = 10; return l }()
        @objc func hover(_ g: UIHoverGestureRecognizer) {
            guard let c = g.view as? PKCanvasView else { return }
            // a mouse/trackpad pointer hovers at height 0: only the Pencil gets the preview
            guard g.state == .began || g.state == .changed, g.zOffset > 0, c.drawingGestureRecognizer.isEnabled else { dot.removeFromSuperlayer(); return }
            let p = g.location(in: c)
            let r: CGFloat, fill: UIColor, line: UIColor
            if let ink = c.tool as? PKInkingTool {
                r = max(2, ink.width * c.zoomScale / 2)
                fill = ink.color.withAlphaComponent(0.45); line = .clear
            } else {
                r = 10; fill = .clear; line = UIColor(white: 0.4, alpha: 0.8)
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            dot.path = UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).cgPath
            dot.fillColor = fill.cgColor; dot.strokeColor = line.cgColor; dot.lineWidth = 1.2
            dot.opacity = Float(max(0.35, 1 - g.zOffset))
            if dot.superlayer !== c.layer { c.layer.addSublayer(dot) }
            CATransaction.commit()
        }

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { controller?.pencil(.doubleTap) }
        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            if squeeze.phase == .ended { controller?.pencil(.squeeze) }
        }

        func canvasViewDidBeginUsingTool(_ c: PKCanvasView) { controller?.canvas = c; controller?.pen(true) }
        func canvasViewDidEndUsingTool(_ c: PKCanvasView) { controller?.pen(false) }

        func canvasViewDrawingDidChange(_ c: PKCanvasView) {
            if controller?.penDown == true, c.drawingGestureRecognizer.state == .possible { controller?.pen(false) }
            guard !loading else { return }
            controller?.canvas = c
            let strokes = c.drawing.strokes
            // Scribble to erase: a scratch over ink removes the scratch and the ink under it.
            if strokes.count == strokeCount + 1, let last = strokes.last, let ink = c.tool as? PKInkingTool, ink.inkType != .marker,
               ScratchOut.isScratch(last) {
                let rest = Array(strokes.dropLast())
                let hit = ScratchOut.victims(rest, scratch: last)
                if !hit.isEmpty {
                    var d = c.drawing
                    let gone = Set(hit)
                    d.strokes = rest.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
                    loading = true
                    c.drawing = d
                    loading = false
                    Haptic.success()
                    controller?.show("Erased")
                    strokeCount = c.drawing.strokes.count
                    onChange?(c.drawing)
                    return
                }
            }
            // A new stroke that ended with a hold → snap it to a clean shape.
            if strokes.count == strokeCount + 1, let last = strokes.last, c.tool is PKInkingTool, let (snapped, name) = ShapeSnap.snap(last, auto: UserDefaults.standard.bool(forKey: "shapes.auto")) {
                var d = c.drawing
                d.strokes[d.strokes.count - 1] = snapped
                loading = true
                c.drawing = d
                loading = false
                Haptic.snap()
                controller?.show(name)
            }
            strokeCount = c.drawing.strokes.count
            onChange?(c.drawing)
            if LiveBoard.isOn, let id = pageID {
                let d = c.drawing
                Task { @MainActor in LiveBoard.shared.changed(page: id, drawing: d) }
            }
        }
    }
}

// MARK: pen bar

enum PenKind: String, CaseIterable { case pen, pencil, marker, eraser, lasso, select, ai
    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .pencil: "pencil"
        case .marker: "highlighter"
        case .eraser: "eraser"
        case .lasso: "lasso"
        case .select: "rectangle.dashed"
        case .ai: "sparkles"
        }
    }
}

struct PenState {
    var kind: PenKind = .pen { didSet { if oldValue != kind { previous = oldValue } } }
    var previous: PenKind = .eraser
    var color = 0
    var width = 1
    static let defaultColors: [UIColor] = [
        .black,
        UIColor(white: 0.45, alpha: 1),
        UIColor(red: 1.0, green: 0.42, blue: 0.21, alpha: 1),
        UIColor(red: 0.16, green: 0.36, blue: 0.86, alpha: 1),
        UIColor(red: 0.86, green: 0.2, blue: 0.22, alpha: 1),
    ]
    /// Your five pen colours (long-press one in the pen bar to change it).
    static var colors: [UIColor] {
        let saved = (UserDefaults.standard.stringArray(forKey: "pen.colors") ?? []).map(UIColor.init(hex:))
        return defaultColors.indices.map { i in i < saved.count ? (saved[i] ?? defaultColors[i]) : defaultColors[i] }
    }
    static func setColor(_ i: Int, _ c: UIColor) {
        var list = colors.map(\.hex)
        list[i] = c.hex
        UserDefaults.standard.set(list, forKey: "pen.colors")
    }
    static func resetColors() { UserDefaults.standard.removeObject(forKey: "pen.colors") }
    static func name(_ i: Int) -> String {
        UserDefaults.standard.stringArray(forKey: "pen.colors") == nil ? ["Black", "Graphite", "Orange", "Blue", "Red"][i] : "Colour \(i + 1)"
    }
    static let widths: [CGFloat] = [1.6, 3, 6]

    var tool: PKTool {
        let c = Self.colors[color], w = Self.widths[width]
        switch kind {
        case .pen: return PKInkingTool(.pen, color: c, width: w)
        case .pencil: return PKInkingTool(.pencil, color: c, width: w * 1.6)
        case .marker: return PKInkingTool(.marker, color: c.withAlphaComponent(0.5), width: w * 5)
        case .eraser: return PKEraserTool(width == 0 ? .bitmap : .vector)
        case .lasso, .select, .ai: return PKLassoTool()
        }
    }
}

extension PencilPreference {
    static func current(_ g: PencilGesture) -> PencilPreference {
        let a: UIPencilPreferredAction
        if g == .squeeze, #available(iOS 17.5, *) { a = UIPencilInteraction.preferredSqueezeAction } else { a = UIPencilInteraction.preferredTapAction }
        switch a {
        case .ignore: return .ignore
        case .switchEraser: return .eraser
        case .switchPrevious: return .previous
        default: return g == .squeeze ? .palette : .eraser
        }
    }
}

/// Floating monochrome tool bar replacing Apple's colourful palette.
struct PenBar: View {
    @Binding var pen: PenState
    @ObservedObject var controller: CanvasController
    let fingerDraws: Bool
    @Binding var drawing: Bool
    var compact: Bool

    var edge: BarEdge = .bottom
    /// Size of the area the bar lives in, to work out which edge it was dropped on.
    var container: CGSize = .zero
    var onMove: (BarEdge) -> Void = { _ in }
    /// The edge it would snap to while you drag (nil when not dragging).
    var onHover: (BarEdge?) -> Void = { _ in }
    @State private var hovering: BarEdge? = nil

    @Namespace private var ns
    @AppStorage("shapes.auto") private var autoShapes = false
    @GestureState private var drag: CGSize = .zero
    @State private var editingColor: Int? = nil
    @State private var pick = Color.black

    private var vertical: Bool { edge == .left || edge == .right }

    var body: some View {
        Group {
            if compact || vertical {
                // Never longer than the screen: if it doesn't fit, the tools scroll and
                // the handle stays put at the start so you can always move the bar.
                ViewThatFits(in: vertical ? .vertical : .horizontal) {
                    bar(grip: true).glass(Capsule())
                    scrolled
                }
                .frame(maxWidth: vertical ? nil : max(120, container.width - 24),
                       maxHeight: vertical ? max(120, container.height - 24) : nil)
            } else {
                bar(grip: true).glass(Capsule())
            }
        }
        .shadow(color: .black.opacity(drag == .zero ? 0 : 0.22), radius: drag == .zero ? 0 : 22, y: drag == .zero ? 0 : 12)
        .scaleEffect(drag == .zero ? 1 : 1.04)
        .offset(drag)
        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.86), value: drag)
    }

    private func nearest(_ p: CGPoint) -> BarEdge {
        let W = container.width, H = container.height
        let d: [(BarEdge, CGFloat)] = [(.top, p.y / max(H, 1) * W), (.bottom, (H - p.y) / max(H, 1) * W), (.left, p.x), (.right, W - p.x)]
        return d.min { $0.1 < $1.1 }!.0
    }

    /// Drag this handle to move the bar to another edge. Double-tap: back to the bottom.
    private var grip: some View {
        // solid grey (not a vibrant label colour, which vanishes on glass)
        Capsule().fill(Color(uiColor: drag == .zero ? .systemGray2 : .systemGray))
            .frame(width: vertical ? 26 : 5, height: vertical ? 5 : 26)
            .frame(width: vertical ? 40 : 26, height: vertical ? 26 : 40)
            .contentShape(Rectangle().inset(by: -6))
            .onTapGesture(count: 2) { Haptic.snap(); onMove(.bottom) }
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("nbroot"))
                    .updating($drag) { v, s, _ in s = v.translation }
                    .onChanged { v in
                        guard container.width > 0 else { return }
                        let e = nearest(v.location)
                        if e != hovering { hovering = e; onHover(e); Haptic.select() }
                    }
                    .onEnded { v in
                        hovering = nil; onHover(nil)
                        guard container.width > 0 else { return }
                        let e = nearest(v.location)
                        Haptic.snap()
                        onMove(e)
                    }
            )
            .accessibilityLabel("Move pen bar")
            .accessibilityHint("Drag to another edge of the screen")
    }

    private var scrolled: some View {
        let L = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return L {
            grip.padding(vertical ? .top : .leading, 6)
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) { bar(grip: false) }
                .scrollBounceBehavior(.basedOnSize)
        }
        .clipShape(Capsule())
        .glass(Capsule())
    }

    private func bar(grip showGrip: Bool) -> some View {
        let L = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: compact ? 4 : 6))
        return L {
            if showGrip { grip }
            icon("arrow.uturn.backward") { controller.undo() }.keyboardShortcut("z", modifiers: .command)
            icon("arrow.uturn.forward") { controller.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            divider
            ForEach(Array(PenKind.allCases.enumerated()), id: \.element) { n, k in
                let on = pen.kind == k && drawing
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { pen.kind = k; drawing = true }
                    Haptic.select()
                } label: {
                    Image(systemName: k.icon)
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 38, height: 38)
                        .foregroundStyle(on ? Color.inkText : (k == .ai ? Color.quanta : .primary))
                        .background {
                            if on { Circle().fill(k == .ai ? Color.quanta : Color.ink).matchedGeometryEffect(id: "tool", in: ns) }
                        }

                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")), modifiers: .command)
            }
            Button {
                autoShapes.toggle(); Haptic.select()
                controller.show(autoShapes ? "Auto shapes on" : "Auto shapes off · hold to snap")
            } label: {
                Image(systemName: "skew")
                    .font(.system(size: 16, weight: .medium)).frame(width: 38, height: 38)
                    .foregroundStyle(autoShapes ? Color.inkText : .primary)
                    .background { if autoShapes { Circle().fill(Color.ink) } }
            }.buttonStyle(.plain).accessibilityLabel("Auto shapes")
            if fingerDraws {
                Button { drawing.toggle(); Haptic.select() } label: {
                    Image(systemName: "hand.point.up.left")
                        .font(.system(size: 16, weight: .medium)).frame(width: 38, height: 38)
                        .foregroundStyle(!drawing ? Color.inkText : .primary)
                        .background { if !drawing { Circle().fill(Color.ink) } }
                }.buttonStyle(.plain).accessibilityLabel("Scroll mode")
            }
            if [.pen, .pencil, .marker].contains(pen.kind) {
                divider
                if compact && !vertical {
                    Menu { options } label: { swatch(pen.color, selected: true) }
                } else {
                    ForEach(PenState.colors.indices, id: \.self) { i in
                        Button { pen.color = i; Haptic.select() } label: { swatch(i, selected: pen.color == i) }
                            .buttonStyle(.plain)
                            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                pick = Color(PenState.colors[i]); editingColor = i; Haptic.tap()
                            })
                            .popover(isPresented: Binding(get: { editingColor == i }, set: { if !$0 { editingColor = nil } })) { colorEditor(i) }
                    }
                    divider
                    ForEach(PenState.widths.indices, id: \.self) { i in
                        Button { pen.width = i; Haptic.select() } label: {
                            Circle().fill(Color.primary).frame(width: 4 + CGFloat(i) * 4, height: 4 + CGFloat(i) * 4)
                                .frame(width: vertical ? 38 : 28, height: vertical ? 28 : 38)
                                .opacity(pen.width == i ? 1 : 0.3)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, vertical ? 6 : 10).padding(.vertical, vertical ? 10 : 6)
    }

    /// Long-press a colour: pick any colour for that slot.
    private func colorEditor(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pen colour \(i + 1)").font(.headline)
            let presets: [UIColor] = [.black, UIColor(white: 0.45, alpha: 1), UIColor(red: 1, green: 0.42, blue: 0.21, alpha: 1),
                                      UIColor(red: 0.16, green: 0.36, blue: 0.86, alpha: 1), UIColor(red: 0.86, green: 0.2, blue: 0.22, alpha: 1),
                                      UIColor(red: 0.13, green: 0.6, blue: 0.35, alpha: 1), UIColor(red: 0.55, green: 0.3, blue: 0.85, alpha: 1),
                                      UIColor(red: 0.95, green: 0.7, blue: 0.1, alpha: 1), UIColor(red: 0.1, green: 0.6, blue: 0.7, alpha: 1),
                                      UIColor(red: 0.9, green: 0.35, blue: 0.6, alpha: 1), UIColor(red: 0.45, green: 0.3, blue: 0.2, alpha: 1),
                                      UIColor(red: 0.12, green: 0.18, blue: 0.4, alpha: 1)]
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 10), count: 6), spacing: 10) {
                ForEach(presets.indices, id: \.self) { k in
                    Button { apply(i, presets[k]) } label: { Circle().fill(Color(presets[k])).frame(width: 30, height: 30) }.buttonStyle(.plain)
                }
            }
            ColorPicker("Any colour", selection: Binding(get: { pick }, set: { pick = $0; apply(i, UIColor($0), close: false) }), supportsOpacity: false)
            Button("Reset all colours") { PenState.resetColors(); pen.color = i; editingColor = nil; Haptic.select() }
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 280)
        .presentationCompactAdaptation(.popover)
    }

    private func apply(_ i: Int, _ c: UIColor, close: Bool = true) {
        PenState.setColor(i, c)
        pen.color = i            // re-renders the bar and updates the tool
        pen.width = pen.width
        Haptic.select()
        if close { editingColor = nil }
    }

    @ViewBuilder private var options: some View {
        Picker("Colour", selection: $pen.color) {
            ForEach(PenState.colors.indices, id: \.self) { i in Text(PenState.name(i)).tag(i) }
        }
        Picker("Width", selection: $pen.width) {
            Text("Fine").tag(0); Text("Medium").tag(1); Text("Bold").tag(2)
        }
    }

    private func swatch(_ i: Int, selected: Bool) -> some View {
        Circle().fill(Color(PenState.colors[i])).frame(width: 22, height: 22)
            .overlay(Circle().stroke(Color.primary, lineWidth: 2).padding(-4).opacity(selected ? 1 : 0))
            .frame(width: 32, height: 38)
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.12))
            .frame(width: vertical ? 22 : 1, height: vertical ? 1 : 22)
            .padding(vertical ? .vertical : .horizontal, 2)
    }

    private func icon(_ name: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: name).font(.system(size: 16, weight: .medium)).frame(width: vertical ? 38 : 34, height: vertical ? 34 : 38) }.buttonStyle(.plain)
    }
}

/// Where the pen bar sits.
enum BarEdge: String, CaseIterable {
    case bottom, top, left, right
    var title: String { "Move to \(rawValue)" }
    var icon: String { ["bottom": "rectangle.bottomhalf.filled", "top": "rectangle.tophalf.filled", "left": "rectangle.lefthalf.filled", "right": "rectangle.righthalf.filled"][rawValue]! }
    var alignment: Alignment { [.bottom: .bottom, .top: .top, .left: .leading, .right: .trailing][self]! }
}

extension UIColor {
    convenience init?(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        h = ""
        self.init(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02x%02x%02x", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

/// Camera capture for "take a photo of the problem".
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
