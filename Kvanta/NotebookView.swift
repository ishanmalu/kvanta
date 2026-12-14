import SwiftUI
import PencilKit
import PhotosUI

struct NotebookView: View {
    @EnvironmentObject var store: Store
    @Environment(\.horizontalSizeClass) private var hsc
    @State private var nb: Notebook
    @State private var pageIndex = 0
    @State private var showPanel = false
    @State private var showRail = false
    @State private var box: BoxSel? = nil
    @State private var inkLines: InkLinesReq? = nil
    @State private var stepRes: StepsReq? = nil
    @State private var cardReq: CardReq? = nil
    @State private var showFind = false
    @State private var showLink = false
    @State private var showBesidePicker = false
    @AppStorage("beside.nb") private var besideRaw = ""
    @State private var protractor = false
    @State private var compass = false
    @State private var compassDraft: (page: Int, c: CGPoint, r: CGFloat)? = nil
    @State private var savingTemplate = false
    @State private var templateName = ""
    @ObservedObject private var myTemplates = MyTemplates.shared
    @State private var boxDrag: CGSize = .zero
    @State private var marquee: (page: Int, rect: CGRect)? = nil
    @State private var showShortcuts = false
    @State private var liveScale: CGFloat = 1
    @State private var track = ScrollTrack()
    @State private var hPos: UUID? = nil
    @AppStorage("scroll.horizontal") private var horizontal = false
    @State private var fingerDraws = UIDevice.current.userInterfaceIdiom == .phone
    @State private var drawing = true
    @State private var selected: UUID? = nil
    @State private var editing: PageItem? = nil
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showWeb = false
    @State private var renaming = false
    @State private var title = ""
    @State private var zoom: CGFloat = 1
    @State private var pinchBase: CGFloat? = nil
    @State private var showSorter = false
    @State private var showCover = false
    @State private var showTemplates = false
    @State private var exportURL: URL? = nil
    @State private var pen = PenState()
    @State private var scrollTarget: UUID? = nil
    @StateObject private var canvas = CanvasController()
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var player = AudioPlayer()
    @StateObject private var spell = SpellCheck()
    @AppStorage("spell.on") private var spellOn = true
    @AppStorage("math.on") private var mathOn = true
    @AppStorage("math.show") private var mathShow = true
    @State private var revealed = Set<String>()
    @State private var showCalc = false
    @State private var showLive = false
    @State private var showExport = false
    @AppStorage("penbar.edge") private var barEdgeRaw = "bottom"
    @State private var barHover: BarEdge? = nil
    /// Focus mode: top bar (and status bar) hidden, a small button brings it back.
    @State private var hideTop = false
    private var barEdge: BarEdge { BarEdge(rawValue: barEdgeRaw) ?? .bottom }
    @ObservedObject private var live = LiveBoard.shared
    @State private var showTeach = false
    @State private var fixing: (MathHint, UUID)? = nil
    @State private var fixText = ""
    @State private var aiReq: AIRequest? = nil
    @State private var showAISettings = false
    @State private var dragRect: CGRect? = nil
    @State private var dragPage: Int? = nil
    @State private var newPageTemplate: PaperTemplate = .grid

    init(notebook: Notebook) {
        _nb = State(initialValue: notebook)
        // reopen where you left off (saved by page id, so reordering pages is fine)
        let saved = UserDefaults.standard.string(forKey: "page.\(notebook.id)").flatMap { s in notebook.pages.firstIndex { $0.id.uuidString == s } }
        _pageIndex = State(initialValue: saved ?? (notebook.journal ? max(0, notebook.pages.count - 1) : 0))
    }

    private var idx: Int { min(pageIndex, nb.pages.count - 1) }
    private var page: Page { nb.pages[idx] }
    private var regular: Bool { hsc == .regular }

    private var spring: Animation { .spring(response: 0.36, dampingFraction: 0.86) }
    private var scrollLocked: Bool { (fingerDraws && drawing && pen.kind != .ai && player.recording == nil) || canvas.penDown }

    var body: some View { extras(main) }

    private var main: some View {
        ZStack {
            GeometryReader { geo in
                Group {
                    if horizontal { horizontalPages(geo.size) } else { verticalPages(geo.size) }
                }
            }
            .background(Color(.secondarySystemBackground))

            // left: page thumbnails (iPad)
            HStack(spacing: 0) {
                if showRail && regular {
                    PageRail(nb: $nb, current: idx, onJump: { jump($0) }, onChange: { persist() })
                        .frame(width: 168)
                        .floatingCard()
                        .allowsHitTesting(!canvas.penDown)   // palm guard: a resting hand can't jump pages
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                if showPanel && regular {
                    ModePanel(nb: $nb, onInsert: insert, onBlock: insertBlock, onClose: { withAnimation(spring) { showPanel = false } })
                        .frame(width: 340)
                        .floatingCard()
                        .allowsHitTesting(!canvas.penDown)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(10)

            if showCalc {
                FloatingCalculator(onInsert: insert, onClose: { withAnimation(spring) { showCalc = false } })
                    .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
            }

            VStack(spacing: 10) {
                if live.running {
                    Button { showLive = true } label: {
                        HStack(spacing: 7) {
                            Circle().fill(.red).frame(width: 8, height: 8)
                            Text("LIVE").font(.caption.weight(.heavy))
                            Text(live.viewers == 1 ? "1 watching" : "\(live.viewers) watching").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glass(Capsule(), interactive: true)
                    }.buttonStyle(.plain).padding(.top, 6)
                }
                if let t = canvas.toast {
                    Text(t).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .glass(Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, 8)
                }
                Spacer()
                if pen.kind == .ai && drawing {
                    Label("Drag over a problem: AI or convert to text", systemImage: "sparkles")
                        .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.quanta, in: Capsule())
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if recorder.isRecording {
                    Button { stopRecording() } label: {
                        HStack(spacing: 8) {
                            Circle().fill(.red).frame(width: 9, height: 9)
                            Text("Recording " + fmt(recorder.elapsed)).font(.subheadline.monospacedDigit().weight(.medium))
                            Text("Stop").font(.subheadline.weight(.bold))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glass(Capsule(), interactive: true)
                    }.buttonStyle(.plain)
                }
                PlaybackBar(player: player)
            }
            .padding(.bottom, barEdge == .bottom ? 74 : 14)
            .padding(.top, barEdge == .top ? 64 : 0)
            .padding(.horizontal, 10)
            .allowsHitTesting(true)
        }
        .overlay {
            // the pen bar, docked to whichever edge you dragged it to
            GeometryReader { g in
                ZStack {
                    // glowing drop zone on the edge the bar will snap to
                    if let h = barHover {
                        let side = h == .left || h == .right
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.quanta.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.quanta.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [7, 6])))
                            .frame(width: side ? 62 : g.size.width * 0.8, height: side ? g.size.height * 0.62 : 62)
                            .padding(10)
                            .frame(width: g.size.width, height: g.size.height, alignment: h.alignment)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            .id(h)
                            .allowsHitTesting(false)
                    }
                    PenBar(pen: $pen, controller: canvas, fingerDraws: fingerDraws, drawing: $drawing, compact: !regular,
                           edge: barEdge, container: g.size,
                           onMove: { e in withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { barEdgeRaw = e.rawValue } },
                           onHover: { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { barHover = h } })
                        .padding(barEdge == .bottom ? 14 : 10)
                        .allowsHitTesting(!canvas.penDown)   // palm guard while writing
                        .frame(width: g.size.width, height: g.size.height, alignment: barEdge.alignment)
                }
            }
            .coordinateSpace(name: "nbroot")
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: canvas.toast)
        .animation(spring, value: pen.kind == .ai)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: Binding(get: { showPanel && !regular }, set: { showPanel = $0 })) {
            ModePanel(nb: $nb, onInsert: { k, t in insert(k, t); showPanel = false }, onBlock: { t, sc in insertBlock(t, sc); showPanel = false }, onClose: { showPanel = false })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editing) { item in
            if item.kind == .graph {
                GraphEditor(item: item) { updated in update(updated) }
            } else {
                ItemEditor(item: item) { updated in update(updated) }
            }
        }
        .sheet(isPresented: $showSorter) {
            PageSorter(nb: $nb, current: idx) { i in jump(i); showSorter = false } onChange: { persist() }
        }
        .sheet(item: $aiReq) { r in
            AISheet(image: r.image, text: r.text) { answer in insertAnswer(answer, below: r.rect, page: r.page) }
        }
        .sheet(isPresented: $showAISettings) { SettingsSheet() }
        .sheet(isPresented: $showShortcuts) { ShortcutsSheet() }
        .sheet(isPresented: $showWeb) { ImageSearchSheet(initialQuery: "") { addImage($0) } }
        .sheet(isPresented: $showCover) { CoverPicker(nb: nb) { nb = $0; persist() } }
        .sheet(isPresented: $showTemplates) {
            NavigationStack {
                ScrollView { TemplatePicker(selection: $newPageTemplate).padding().padding(.bottom, 70) }
                    .navigationTitle("Page template").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showTemplates = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Apply to this page") { nb.pages[idx].template = newPageTemplate; persist(); showTemplates = false; Haptic.success() }.bold()
                        }
                        ToolbarItem(placement: .bottomBar) {
                            Button("Add as new page") { addPage(template: newPageTemplate); showTemplates = false }
                        }
                    }
            }
            .presentationDetents([.large])
        }
        .sheet(item: Binding(get: { exportURL.map(ExportFile.init) }, set: { if $0 == nil { exportURL = nil } })) { f in
            ShareSheet(items: [f.url])
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { addImage(img) }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { addImage($0) }.ignoresSafeArea() }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $title)
            Button("Save") { nb.title = title; persist() }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: nb.subject) { _, _ in persist() }
        .onChange(of: nb.mode) { _, _ in persist(); Haptic.select() }
        .onAppear {
            canvas.onPencil = { handlePencil($0) }
            let id = nb.id, st = store
            spell.onText = { [weak st] page, text in st?.setHandwriting(text, nb: id, page: page) }
        }
        .onChange(of: spellOn) { _, on in if !on { spell.clear() } }
        .onChange(of: mathOn) { _, on in if !on { spell.clearMath() } }

        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-spelltest") {
            spell.debugRun(page: nb.pages[0].id, size: CGSize(width: pageWidth, height: nb.pages[0].height))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                _ = writeInk("75   12 r 1   3.14   1089", page: 0, origin: CGPoint(x: 70, y: nb.pages[0].height * 0.705), height: 40)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                _ = writeInk("48", page: 0, origin: CGPoint(x: 500, y: nb.pages[0].height * 0.2), height: 40)
            }
        } }
        #endif
        .onChange(of: player.recording) { _, r in if r != nil { store.flush() } }
        .onDisappear { if recorder.isRecording { stopRecording() }; player.stop(); store.flush(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Backup.shared.run(); Sync.shared.run(store) } }
        #if DEBUG
        .onAppear {
            let a = ProcessInfo.processInfo.arguments
            if a.contains("-sorter") { showSorter = true }
            if a.contains("-graph"), let g = page.items.first(where: { $0.kind == .graph }) { editing = g }
            if a.contains("-formula"), let f = page.items.first(where: { $0.kind == .formula }) { selected = f.id }
            if a.contains("-zoom") { zoom = 2 }; if a.contains("-zoomout") { zoom = 0.5 }; if a.contains("-fcalc") { showCalc = true }; if a.contains("-teach") { showTeach = true }; if a.contains("-barhover") { barHover = .left }; if a.contains("-hidetop") { hideTop = true }; if a.contains("-share") { showExport = true }; if a.contains("-live") { LiveBoard.shared.start(); liveShow(); try? LiveBoard.shared.key.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("live.txt"), atomically: true, encoding: .utf8) }
            if a.contains("-export") { exportURL = store.exportPDF(nb) }
            if a.contains("-web") { showWeb = true }
            if a.contains("-cover") { showCover = true }
            if a.contains("-aitool") { pen.kind = .ai }
            if a.contains("-aisheet") { aiReq = AIRequest(image: nil, text: "v² = u² + 2as, u = 0, a = 9.81, s = 20. Find v.", rect: CGRect(x: 60, y: 200, width: 400, height: 40), page: 0) }
            if a.contains("-aisettings") { showAISettings = true }
            if a.contains("-templates") { showTemplates = true }
            if a.contains("-panel") || a.contains("-calc") || a.contains("-symbols") { showPanel = true }
            if a.contains("-rail") { showRail = true }
            if a.contains("-steptest") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { stepRes = StepsReq(results: StepChecker.check(["2x + 3 = 7", "2x = 10", "x = 5"])) } }
            if a.contains("-totext") {
                jump(0); pen.kind = .select; drawing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    selectIn(CGRect(x: 40, y: nb.pages[0].height * 0.68, width: pageWidth - 80, height: 120), page: 0)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { a.contains("-cardtest") ? boxCard() : a.contains("-covertest") ? boxCover() : boxToText() }
                }
            }
            if a.contains("-besidetest"), let o = store.notebooks.first(where: { $0.id != nb.id && !$0.isBoard }) { besideRaw = o.id.uuidString }
            if a.contains("-protractor") { protractor = true }
            if a.contains("-timertest") { StudyStore.shared.startTimer(minutes: 25, notebook: nb.id) }
            if a.contains("-findtest") { showFind = true }
            if a.contains("-linktest"), let o = store.notebooks.first(where: { $0.id != nb.id && !$0.isBoard }) { jump(0); addLink(to: o, page: 0) }
            if a.contains("-axestest") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { stampAxes() } }
            if a.contains("-compasstest") { compass = true }
            if a.contains("-selecttest") {
                pen.kind = .select; drawing = true; jump(0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    selectIn(CGRect(x: 0, y: 0, width: pageWidth, height: 420), page: 0)
                    if a.contains("-selmove") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { moveBox(by: CGSize(width: 120, height: 260)) } }
                }
            }
            if a.contains("-horizontal") { horizontal = true }
            if a.contains("-vertical") { horizontal = false }
            if a.contains("-shortcuts") { showShortcuts = true }
            if a.contains("-notesmode") { nb.mode = .notes; showPanel = true }
            if a.contains("-langmode") { nb.mode = .languages; showPanel = true }
            if a.contains("-pencil") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { canvas.pencil(.doubleTap) } }
        }
        #endif
        .animation(spring, value: showPanel)
        .animation(spring, value: showRail)
        .animation(.snappy, value: recorder.isRecording)
        .animation(.snappy, value: player.recording)
    }

    // MARK: page layouts

    private func pageCell(_ i: Int, _ p: Page, fit: CGFloat) -> some View {
        VStack(spacing: 6) {
            pageView(i, fit: fit)
                .frame(width: pageWidth * fit, height: p.height * fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            Text("\(i + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
        }
        .transition(.asymmetric(insertion: .scale(scale: 0.96).combined(with: .opacity), removal: .opacity))
    }

    /// Continuous vertical scroll (default). Pinch zooms live with a cheap transform,
    /// then re-lays the pages out once when the fingers lift.
    private func verticalPages(_ size: CGSize) -> some View {
        let fit = max(0.2, (size.width - 32) / pageWidth) * zoom
        return ScrollViewReader { proxy in
            ScrollView(zoom > 1.01 ? [.vertical, .horizontal] : .vertical) {
                LazyVStack(spacing: 22) {
                    ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                        pageCell(i, p, fit: fit)
                            .background(GeometryReader { g in
                                Color.clear.preference(key: PageTopsKey.self, value: [i: g.frame(in: .named("scroll")).minY])
                            })
                            .id(p.id)
                    }
                    if !nb.isSheet { addPageButton.padding(.bottom, 140) } else { Color.clear.frame(height: 140) }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "scroll")
            .onPreferenceChange(PageTopsKey.self) { tops in
                // keep positions in a reference box: no view update per scroll frame
                // only pages laid out right now: off-screen lazy cells leave stale positions
                // that made the page number flip back and forth → endless re-render (freeze)
                track.tops = tops
                track.viewportH = size.height
                let line = size.height * 0.4
                guard let cur = track.current(line: line, count: nb.pages.count), cur != pageIndex, !track.pending else { return }
                track.pending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    track.pending = false
                    if let now = track.current(line: track.viewportH * 0.4, count: nb.pages.count), now != pageIndex { pageIndex = now }
                }
            }
            .onChange(of: scrollTarget) { _, t in
                guard let t else { return }
                withAnimation(spring) { proxy.scrollTo(t, anchor: .top) }
                scrollTarget = nil
            }
            .onAppear { if pageIndex > 0 { DispatchQueue.main.async { proxy.scrollTo(nb.pages[idx].id, anchor: .top) } } }
        }
        .scrollDisabled(scrollLocked)
        .scaleEffect(liveScale, anchor: .center)
        .simultaneousGesture(pinch)
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                guard !canvas.penDown else { return }
                // pinch in → pages shrink (overview), pinch out → zoom in; soft rubber-band past the ends
                var target = zoom * v.magnification
                if target < 0.45 { target = 0.45 - (0.45 - target) * 0.3 }
                if target > 4 { target = 4 + (target - 4) * 0.3 }
                let crossed = (zoom * liveScale - 1) * (target - 1) < 0
                liveScale = target / zoom
                if crossed { Haptic.select() }
            }
            .onEnded { _ in
                var z = min(4, max(0.45, zoom * liveScale))
                if abs(z - 1) < 0.07 { z = 1 }      // sticky 100%
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { zoom = z; liveScale = 1 }
                Haptic.soft()
            }
    }

    /// Page-by-page horizontal swiping, like a book.
    private func horizontalPages(_ size: CGSize) -> some View {
        let tallest = nb.pages.map(\.height).max() ?? pageWidth * 1.3
        let fit = max(0.2, min((size.width - 40) / pageWidth, (size.height - 110) / tallest))
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                    pageCell(i, p, fit: fit)
                        .frame(width: size.width, height: size.height, alignment: .top)
                        .padding(.top, 12)
                        .id(p.id)
                }
                if !nb.isSheet { addPageButton.frame(width: size.width * 0.5) }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $hPos)
        .scrollIndicators(.hidden)
        .scrollDisabled(scrollLocked)
        .onChange(of: hPos) { _, id in
            if let id, let i = nb.pages.firstIndex(where: { $0.id == id }), i != pageIndex { pageIndex = i; Haptic.select() }
        }
        .onChange(of: scrollTarget) { _, t in
            guard let t else { return }
            withAnimation(spring) { hPos = t }
            scrollTarget = nil
        }
        .onAppear { hPos = nb.pages[idx].id }
    }

    private var addPageButton: some View {
        Button { addPage() } label: { Label(nb.mode == .journal ? "New entry" : "Add page", systemImage: "plus") }
            .chip(false).buttonStyle(.plain)
    }

    private func insertBlock(_ text: String, _ scale: Double) {
        var item = PageItem(kind: .text, text: text, x: 0.08, y: slot(), width: 0.8)
        item.scale = scale
        if text.isEmpty { insert(.text, ""); return }
        nb.pages[idx].items.append(item)
        persist()
        Haptic.tap()
        selected = item.id
        editing = item
    }

    private func handlePencil(_ g: PencilGesture) {
        let pref = PencilPreference.current(g)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            switch pref {
            case .ignore: return
            case .eraser: pen.kind = pen.kind == .eraser ? (pen.previous == .eraser ? .pen : pen.previous) : .eraser
            case .previous: pen.kind = pen.previous
            case .palette:
                if [.pen, .pencil, .marker].contains(pen.kind) { pen.color = (pen.color + 1) % PenState.colors.count }
                else { pen.kind = .pen }
            }
            drawing = true
        }
        Haptic.select()
        let names = PenState.colors.indices.map(PenState.name)
        canvas.show(pref == .palette ? names[pen.color] : pen.kind.rawValue.capitalized)
    }

    // MARK: page

    @ViewBuilder
    private func pageView(_ pi: Int, fit: CGFloat) -> some View {
        let p = nb.pages[pi]
        let w = pageWidth * fit, h = p.height * fit
        ZStack(alignment: .topLeading) {
            if let i = p.pdfIndex, let img = store.pdfImage(nb, index: i) {
                Image(uiImage: img).resizable().frame(width: w, height: h).background(Color.white)
            } else {
                PaperView(template: nb.paper(for: p), fit: fit, date: p.date)
            }
            ForEach(p.items.filter(\.locked)) { item in
                ItemView(item: item, nb: nb, w: w, h: h, fit: fit, selected: false, onSelect: {}, onMove: { _ in }, action: { _ in })
                    .allowsHitTesting(false)
            }
            CanvasRep(
                pageID: p.id,
                pageSize: CGSize(width: pageWidth, height: p.height),
                fit: fit,
                fingerDraws: fingerDraws,
                enabled: drawing && pen.kind != .ai && pen.kind != .select && !compass && player.recording == nil,
                tool: pen.tool,
                controller: canvas,
                load: { [nb, p] in store.drawing(nb, page: p) },
                onChange: { [nb, p] d in
                    store.saveDrawing(d, nb: nb, page: p)
                    spell.schedule(d, page: p.id, size: CGSize(width: pageWidth, height: p.height))
                }
            )
            .opacity(player.recording == nil ? 1 : 0)
            if spellOn && player.recording == nil {
                ForEach(spell.issues[p.id] ?? []) { issue in spellMark(issue, page: pi, fit: fit) }
            }
            if mathOn && player.recording == nil {
                ForEach(spell.answers[p.id] ?? []) { h in answerBubble(h, page: pi, fit: fit) }
            }
            if let date = player.replayDate {
                ReplayInk(drawing: store.drawing(nb, page: p), date: Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 4).rounded() / 4), size: CGSize(width: pageWidth, height: p.height), fit: fit)
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { loc in seekToStroke(at: CGPoint(x: loc.x / fit, y: loc.y / fit), page: p) }
            }
            if pen.kind == .ai && drawing { aiOverlay(pi, w: w, h: h, fit: fit) }
            ForEach(p.items.filter { !$0.locked }) { item in
                ItemView(item: item, nb: nb, w: w, h: h, fit: fit, selected: selected == item.id,
                         onSelect: { selected = selected == item.id ? nil : item.id; pageIndex = pi; Haptic.select() },
                         onMove: { moved in update(moved); Haptic.soft() },
                         action: { act in handle(act, item) })
                    .allowsHitTesting(!canvas.penDown)
                    .opacity(box?.page == pi && box!.items.contains(item.id) && boxDrag != .zero ? 0.35 : 1)
            }
            if pen.kind == .select && drawing { selectOverlay(pi, fit: fit) }
            if compass { compassOverlay(pi, fit: fit) }
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }

    // MARK: box select (move ink, text and pictures together)

    private func itemRect(_ it: PageItem, _ p: Page) -> CGRect {
        CGRect(x: it.x * pageWidth, y: it.y * p.height, width: max(40, it.width * pageWidth * it.scale), height: it.kind == .text ? 44 * it.scale : it.width * pageWidth * 0.75 * it.scale)
    }

    @ViewBuilder private func selectOverlay(_ pi: Int, fit: CGFloat) -> some View {
        let p = nb.pages[pi]
        ZStack(alignment: .topLeading) {
            // drag on empty paper = draw a selection box
            Color.white.opacity(0.001)
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { v in
                        let a = CGPoint(x: v.startLocation.x / fit, y: v.startLocation.y / fit), b = CGPoint(x: v.location.x / fit, y: v.location.y / fit)
                        marquee = (pi, CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
                        if box != nil { box = nil }
                    }
                    .onEnded { _ in
                        defer { marquee = nil }
                        guard let m = marquee, m.page == pi, m.rect.width > 6 || m.rect.height > 6 else { return }
                        selectIn(m.rect, page: pi)
                    })
                .onTapGesture { if box != nil { withAnimation(.snappy) { box = nil } } }
            if let m = marquee, m.page == pi {
                Rectangle().fill(Color.quanta.opacity(0.08))
                    .overlay(Rectangle().strokeBorder(Color.quanta, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .frame(width: m.rect.width * fit, height: m.rect.height * fit)
                    .offset(x: m.rect.minX * fit, y: m.rect.minY * fit)
                    .allowsHitTesting(false)
            }
            if let b = box, b.page == pi {
                let r = b.rect
                ZStack {
                    if let ghost = b.ghost, boxDrag != .zero {
                        Image(uiImage: ghost).resizable().frame(width: r.width * fit, height: r.height * fit).opacity(0.85)
                    }
                    Rectangle().fill(Color.quanta.opacity(0.06))
                        .overlay(Rectangle().strokeBorder(Color.quanta, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }
                .frame(width: r.width * fit, height: r.height * fit)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in boxDrag = v.translation }
                    .onEnded { v in moveBox(by: CGSize(width: v.translation.width / fit, height: v.translation.height / fit)); boxDrag = .zero })
                .overlay(alignment: .top) {
                    HStack(spacing: 2) {
                        Text("\(b.count) selected").font(.caption.weight(.semibold)).padding(.horizontal, 8)
                        Button { duplicateBox() } label: { Image(systemName: "plus.square.on.square").frame(width: 34, height: 30) }
                            .accessibilityLabel("Duplicate")
                        Menu {
                            Button { boxToText() } label: { Label("To text", systemImage: "textformat") }
                            Button { boxSteps() } label: { Label("Check my steps", systemImage: "checklist") }
                            Button { boxGraph() } label: { Label("Graph it", systemImage: "chart.xyaxis.line") }
                            Button { boxCard() } label: { Label("Make flashcard", systemImage: "rectangle.on.rectangle") }
                            Button { boxCover() } label: { Label("Hide (tap to reveal)", systemImage: "eye.slash") }
                        } label: { Image(systemName: "ellipsis.circle").frame(width: 34, height: 30) }
                        .accessibilityLabel("More")
                        Button(role: .destructive) { deleteBox() } label: { Image(systemName: "trash").frame(width: 34, height: 30) }
                            .accessibilityLabel("Delete")
                        Button { withAnimation(.snappy) { box = nil } } label: { Image(systemName: "xmark").frame(width: 30, height: 30) }
                            .accessibilityLabel("Deselect")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(4)
                    .glass(Capsule())
                    .fixedSize()
                    .offset(y: r.minY * fit > 50 ? -46 : r.height * fit + 8)
                    .opacity(boxDrag == .zero ? 1 : 0)
                }
                .offset(x: r.minX * fit + boxDrag.width, y: r.minY * fit + boxDrag.height)
                .transition(.opacity)
            }
        }
        .frame(width: pageWidth * fit, height: p.height * fit, alignment: .topLeading)
        .allowsHitTesting(!canvas.penDown || pen.kind == .select)
    }

    private func selectIn(_ area: CGRect, page pi: Int) {
        let p = nb.pages[pi]
        guard let d = canvas.ink(page: p.id) else { return }
        let idx = d.strokes.indices.filter { d.strokes[$0].renderBounds.intersects(area) }
        let items = p.items.filter { !$0.locked && itemRect($0, p).intersects(area) }
        guard !idx.isEmpty || !items.isEmpty else { Haptic.warn(); canvas.show("Nothing there"); return }
        var r = idx.reduce(CGRect.null) { $0.union(d.strokes[$1].renderBounds) }
        for it in items { r = r.union(itemRect(it, p)) }
        r = r.insetBy(dx: -8, dy: -8).intersection(CGRect(x: 0, y: 0, width: pageWidth, height: p.height))
        var ghost: UIImage? = nil
        if !idx.isEmpty {
            let sub = PKDrawing(strokes: idx.map { d.strokes[$0] })
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent { ghost = sub.image(from: r, scale: 2) }
        }
        withAnimation(.snappy) { box = BoxSel(page: pi, rect: r, strokes: idx, total: d.strokes.count, items: items.map(\.id), ghost: ghost) }
        Haptic.select()
    }

    private func moveBox(by d: CGSize, copy: Bool = false) {
        guard var b = box, nb.pages.indices.contains(b.page), d != .zero else { return }
        let p = nb.pages[b.page]
        if !b.strokes.isEmpty {
            canvas.editInk(page: p.id, indices: b.strokes, expected: b.total, by: CGAffineTransform(translationX: d.width, y: d.height), copy: copy)
        }
        var newIDs: [UUID] = []
        for id in b.items {
            guard let k = nb.pages[b.page].items.firstIndex(where: { $0.id == id }) else { continue }
            var it = nb.pages[b.page].items[k]
            it.x = min(0.95, max(0, it.x + d.width / pageWidth)); it.y = min(0.97, max(0, it.y + d.height / p.height))
            if copy { it.id = UUID(); nb.pages[b.page].items.append(it); newIDs.append(it.id) } else { nb.pages[b.page].items[k] = it }
        }
        if !b.items.isEmpty { persist() }
        // the moved (or new copied) things stay selected
        b.rect = b.rect.offsetBy(dx: d.width, dy: d.height)
        if copy {
            b.strokes = b.strokes.indices.map { b.total + $0 }; b.total += b.strokes.count; b.items = newIDs
        }
        box = b
        Haptic.soft()
    }

    private func duplicateBox() { moveBox(by: CGSize(width: 24, height: 24), copy: true); canvas.show("Duplicated") }

    private func deleteBox() {
        guard let b = box, nb.pages.indices.contains(b.page) else { return }
        let p = nb.pages[b.page]
        if !b.strokes.isEmpty { canvas.editInk(page: p.id, indices: b.strokes, expected: b.total, by: nil) }
        if !b.items.isEmpty { nb.pages[b.page].items.removeAll { b.items.contains($0.id) }; persist() }
        withAnimation(.snappy) { box = nil }
        Haptic.warn(); canvas.show("Deleted")
    }

    // MARK: things to do with a selection

    private func readBox(_ b: BoxSel) async -> [String] {
        guard nb.pages.indices.contains(b.page), let d = canvas.ink(page: nb.pages[b.page].id) else { return [] }
        let strokes = b.strokes.filter { $0 < d.strokes.count }.map { d.strokes[$0] }
        guard !strokes.isEmpty else { return [] }
        return await InkOCR.lines(PKDrawing(strokes: strokes), in: b.rect)
    }

    private func boxToText() {
        guard let b = box else { return }
        canvas.show("Reading…")
        Task { let l = await readBox(b); inkLines = InkLinesReq(lines: l, box: b) }
    }

    /// Typed text replaces the selected ink, in the same place.
    private func placeText(_ text: String, _ b: BoxSel) {
        guard nb.pages.indices.contains(b.page) else { return }
        let p = nb.pages[b.page]
        if !b.strokes.isEmpty { canvas.editInk(page: p.id, indices: b.strokes, expected: b.total, by: nil) }
        let item = PageItem(kind: .text, text: text, x: b.rect.minX / pageWidth, y: b.rect.minY / p.height, width: max(0.2, min(1 - b.rect.minX / pageWidth, b.rect.width / pageWidth + 0.05)))
        nb.pages[b.page].items.append(item); persist()
        box = nil; Haptic.success()
    }

    private func boxSteps() {
        guard let b = box else { return }
        canvas.show("Checking…")
        Task { let l = await readBox(b); stepRes = StepsReq(results: StepChecker.check(l)) }
    }

    private func boxGraph() {
        guard let b = box else { return }
        canvas.show("Reading…")
        Task {
            let l = await readBox(b)
            guard let f = l.lazy.compactMap(MathText.function).first, nb.pages.indices.contains(b.page) else {
                Haptic.warn(); canvas.show("No y = … with x in it"); return
            }
            let p = nb.pages[b.page]
            let g = PageItem(kind: .graph, text: f, x: min(0.4, b.rect.minX / pageWidth), y: min(0.7, (b.rect.maxY + 12) / p.height), width: 0.6)
            nb.pages[b.page].items.append(g); selected = g.id; persist()
            box = nil; Haptic.success()
        }
    }

    private func boxCard() {
        guard let b = box, nb.pages.indices.contains(b.page) else { return }
        let p = nb.pages[b.page]
        let full = store.pageImage(nb, page: p, width: pageWidth * 2)
        let r = CGRect(x: b.rect.minX * 2, y: b.rect.minY * 2, width: b.rect.width * 2, height: b.rect.height * 2)
        let img = full.cgImage?.cropping(to: r).map { UIImage(cgImage: $0) }
        Task { let l = await readBox(b); cardReq = CardReq(image: img, read: l.joined(separator: " ")) }
    }

    /// A grey block over the selection: tap it to peek, tap away to hide again.
    private func boxCover() {
        guard let b = box, nb.pages.indices.contains(b.page) else { return }
        let p = nb.pages[b.page]
        var c = PageItem(kind: .cover, x: b.rect.minX / pageWidth, y: b.rect.minY / p.height, width: b.rect.width / pageWidth)
        c.height = b.rect.height / p.height
        nb.pages[b.page].items.append(c); persist()
        box = nil; Haptic.success(); canvas.show("Hidden · tap to reveal")
    }

    private func addLink(to target: Notebook, page i: Int) {
        let label = target.id == nb.id ? "Page \(i + 1)" : "\(target.title) · p\(i + 1)"
        let item = PageItem(kind: .link, text: "\(target.id.uuidString)|\(target.pages[i].id.uuidString)|\(label)", x: 0.08, y: slot(), width: 0.4)
        nb.pages[idx].items.append(item); persist(); Haptic.success()
    }

    private func openLink(_ item: PageItem) {
        let parts = item.text.split(separator: "|").map(String.init)
        guard parts.count >= 2, let n = UUID(uuidString: parts[0]), let pg = UUID(uuidString: parts[1]) else { return }
        Haptic.tap()
        if n == nb.id {
            if let i = nb.pages.firstIndex(where: { $0.id == pg }) { jump(i) } else { canvas.show("That page was deleted") }
        } else if store.notebooks.contains(where: { $0.id == n }) {
            store.flush(); Nav.go(notebook: n, page: pg)
        } else { canvas.show("That notebook was deleted") }
    }

    private func stampAxes() {
        let p = nb.pages[idx]
        let c = CGPoint(x: pageWidth / 2, y: min(p.height - 220, max(220, (track.tops[idx].map { -$0 } ?? 0) / max(0.2, zoom) + 400)))
        canvas.addInk(page: p.id, Geometry.axes(center: c, color: PenState.colors[pen.color]))
        Haptic.success(); canvas.show("Axes added")
    }

    @ViewBuilder private func compassOverlay(_ pi: Int, fit: CGFloat) -> some View {
        let p = nb.pages[pi]
        ZStack(alignment: .topLeading) {
            Color.white.opacity(0.001)
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        let c = CGPoint(x: v.startLocation.x / fit, y: v.startLocation.y / fit)
                        compassDraft = (pi, c, hypot(v.translation.width, v.translation.height) / fit)
                    }
                    .onEnded { _ in
                        if let d = compassDraft, d.r > 6 {
                            let ink = (pen.tool as? PKInkingTool).map { PKInk($0.inkType, color: $0.color) } ?? PKInk(.pen, color: .black)
                            canvas.addInk(page: p.id, [Geometry.circle(center: d.c, radius: d.r, ink: ink)])
                            Haptic.snap()
                        }
                        compassDraft = nil
                    })
            if let d = compassDraft, d.page == pi {
                Circle().stroke(Color.quanta, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: d.r * 2 * fit, height: d.r * 2 * fit)
                    .offset(x: (d.c.x - d.r) * fit, y: (d.c.y - d.r) * fit)
                    .allowsHitTesting(false)
                Text("r = \(Int(d.r))").font(.caption.monospacedDigit().weight(.semibold)).padding(5).glass(Capsule())
                    .offset(x: d.c.x * fit + 8, y: d.c.y * fit - 30).allowsHitTesting(false)
            }
        }
        .frame(width: pageWidth * fit, height: p.height * fit, alignment: .topLeading)
    }

    private func addPage(from t: MyTemplate) {
        var p = Page(aspect: t.aspect)
        if t.paper != nb.template { p.template = t.paper }
        p.items = t.items.map { var x = $0; x.id = UUID(); return x }
        let at = idx + 1
        withAnimation(spring) { nb.pages.insert(p, at: at) }
        store.saveDrawing(myTemplates.ink(t), nb: nb, page: p)
        store.flush(); persist(); Haptic.tap()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { jump(at) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button { showSorter = true } label: {
                VStack(spacing: 0) {
                    Text(nb.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(subtitle).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: 240)
            }
            .buttonStyle(.plain)
        }
        ToolbarItem(placement: .topBarLeading) {
            Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { hideTop = true }; Haptic.select() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .accessibilityLabel("Hide top bar")
            .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        ToolbarItem(placement: .topBarLeading) {
            Button { if regular { withAnimation(spring) { showRail.toggle() } } else { showSorter = true }; Haptic.select() } label: {
                Image(systemName: "sidebar.left")
            }.accessibilityLabel("Pages")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Group {
            Menu {
                Button { startRecording() } label: { Label("Record audio", systemImage: "mic") }
                    .disabled(recorder.isRecording)
                if !nb.recordings.isEmpty {
                    Section("Replay with ink") {
                        ForEach(nb.recordings.reversed()) { r in
                            Button { player.load(r, dir: store.dir(nb.id)) } label: {
                                Label(r.start.formatted(date: .abbreviated, time: .shortened) + " · " + fmt(r.duration), systemImage: "play.circle")
                            }
                        }
                    }
                    Section {
                        Menu("Delete recording") {
                            ForEach(nb.recordings) { r in
                                Button(role: .destructive) { deleteRecording(r) } label: { Text(r.start.formatted(date: .abbreviated, time: .shortened)) }
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: recorder.isRecording ? "mic.fill" : "mic").foregroundStyle(recorder.isRecording ? .red : .primary)
            }
            // tap: bookmark this page · hold: jump to any bookmarked page
            Menu {
                let marked = nb.pages.indices.filter { nb.pages[$0].bookmarked }
                if marked.isEmpty { Text("No bookmarks yet") }
                ForEach(marked, id: \.self) { i in
                    Button { jump(i); Haptic.select() } label: {
                        Label("Page \(i + 1)" + (i == idx ? " (this page)" : ""), systemImage: "bookmark.fill")
                    }
                }
            } label: {
                Image(systemName: page.bookmarked ? "bookmark.fill" : "bookmark")
            } primaryAction: {
                nb.pages[idx].bookmarked.toggle(); persist(); Haptic.tap()
                canvas.show(nb.pages[idx].bookmarked ? "Bookmarked · hold to see all" : "Bookmark removed")
            }
            .accessibilityLabel("Bookmark page")
            Menu {
                Section {
                    Button { insert(.text, "") } label: { Label("Text box", systemImage: "textformat") }
                    Button { insert(.formula, "") } label: { Label("Formula", systemImage: "function") }
                    Button { insert(.graph, "") } label: { Label("Graph", systemImage: "chart.xyaxis.line") }
                }
                Section {
                    Button { showPhotos = true } label: { Label("Photo", systemImage: "photo") }
                    Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button { showWeb = true } label: { Label("Find image online", systemImage: "globe") }
                    Button { pasteImage() } label: { Label("Paste image", systemImage: "doc.on.clipboard") }
                        .disabled(!UIPasteboard.general.hasImages)
                }
                Section {
                    Button { addPage() } label: { Label(nb.journal ? "New journal entry" : "New page", systemImage: "doc.badge.plus") }
                    Button { newPageTemplate = nb.paper(for: page); showTemplates = true } label: { Label("Page template…", systemImage: "square.grid.3x3.square") }
                }
                if !myTemplates.all.isEmpty {
                    Section("New page from my templates") {
                        ForEach(myTemplates.all) { t in Button { addPage(from: t) } label: { Label(t.name, systemImage: "doc.on.doc") } }
                    }
                }
            } label: { Image(systemName: "plus.circle") }
            Button { showExport = true; Haptic.select() } label: { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share or export")
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button { withAnimation(spring) { showCalc.toggle() }; Haptic.select() } label: {
                Image(systemName: "plus.forwardslash.minus").symbolVariant(showCalc ? .circle.fill : .none)
            }
            .accessibilityLabel("Calculator")
            .keyboardShortcut("k", modifiers: [.command, .shift])
            Button { withAnimation(spring) { showPanel.toggle() }; Haptic.select() } label: {
                Image(systemName: nb.mode.panelIcon).symbolVariant(showPanel ? .fill : .none)
            }
            .accessibilityLabel(nb.mode == .science ? "Formulas and calculator" : "Blocks")
            .keyboardShortcut("k", modifiers: .command)
            Menu {
                Picker("Mode", selection: $nb.mode) {
                    ForEach(NotebookMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                Picker(selection: Binding(get: { barEdgeRaw }, set: { v in withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) { barEdgeRaw = v } })) {
                    ForEach(BarEdge.allCases, id: \.self) { e in Label(e.rawValue.capitalized, systemImage: e.icon).tag(e.rawValue) }
                } label: { Label("Pen bar position", systemImage: "rectangle.3.group") }
                .pickerStyle(.menu)
                Toggle("Draw with finger", isOn: $fingerDraws)
                Toggle(isOn: $mathOn) { Label("Solve sums ending in =", systemImage: "equal.circle") }
                Button { showTeach = true } label: { Label("Teach my handwriting…", systemImage: "hand.draw") }
                Button { showLive = true } label: { Label(live.running ? "Live whiteboard (on)" : "Live whiteboard…", systemImage: "dot.radiowaves.left.and.right") }
                if mathOn {
                    Picker("Answers", selection: $mathShow) {
                        Label("Show the answer", systemImage: "eye").tag(true)
                        Label("Practice: hide until tapped", systemImage: "questionmark.circle").tag(false)
                    }
                }
                Toggle(isOn: $spellOn) { Label("Check spelling while writing", systemImage: "textformat.abc.dottedunderline") }
                Toggle(isOn: Binding(get: { UserDefaults.standard.bool(forKey: "shapes.auto") }, set: { UserDefaults.standard.set($0, forKey: "shapes.auto") })) {
                    Label("Auto shapes (no hold)", systemImage: "skew")
                }
                Picker("Scrolling", selection: $horizontal) {
                    Label("Vertical, continuous", systemImage: "arrow.up.and.down").tag(false)
                    Label("Horizontal, page by page", systemImage: "arrow.left.and.right").tag(true)
                }
                Button { showShortcuts = true } label: { Label("Pencil & gestures", systemImage: "applepencil") }
                Menu {
                    Button { if let c = canvas.canvas { c.isRulerActive.toggle(); canvas.show(c.isRulerActive ? "Ruler: two fingers to turn it" : "Ruler hidden") } } label: { Label("Ruler", systemImage: "ruler") }
                    Button { withAnimation(.snappy) { protractor.toggle() } } label: { Label(protractor ? "Hide protractor" : "Protractor", systemImage: "angle") }
                    Button { compass.toggle(); if compass { pen.kind = pen.kind == .select ? .pen : pen.kind; canvas.show("Compass: drag from the centre outwards") } } label: {
                        Label(compass ? "Stop compass" : "Compass (draw circles)", systemImage: "circle.dashed")
                    }
                    Button { stampAxes() } label: { Label("Add x–y axes", systemImage: "plus") }
                } label: { Label("Geometry", systemImage: "triangle") }
                Menu {
                    ForEach([15.0, 25, 45, 60], id: \.self) { m in
                        Button("\(Int(m)) minutes") { StudyStore.shared.startTimer(minutes: m, notebook: nb.id); Haptic.success() }
                    }
                    if StudyStore.shared.timerEnd != nil { Button("Stop timer", role: .destructive) { StudyStore.shared.stopTimer() } }
                } label: { Label("Focus timer", systemImage: "timer") }
                Button { showFind = true } label: { Label("Find in notebook", systemImage: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: .command)
                Button { showLink = true } label: { Label("Link to a page…", systemImage: "link") }
                Button { if besideRaw.isEmpty { showBesidePicker = true } else { withAnimation(spring) { besideRaw = "" } } } label: {
                    Label(besideRaw.isEmpty ? "Open a notebook beside…" : "Close side notebook", systemImage: "rectangle.split.2x1")
                }
                Button { templateName = "My template"; savingTemplate = true } label: { Label("Save page as template", systemImage: "square.and.arrow.down.on.square") }
                Divider()
                Button { showSorter = true } label: { Label("All pages", systemImage: "square.grid.2x2") }
                Button { newPageTemplate = nb.paper(for: page); showTemplates = true } label: { Label("Page template", systemImage: "square.grid.3x3.square") }
                Button { showCover = true } label: { Label("Cover", systemImage: "book.closed") }
                Button { title = nb.title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                Button { showExport = true } label: { Label("Share / Export PDF…", systemImage: "square.and.arrow.up") }
                Button { showAISettings = true } label: { Label("Settings", systemImage: "gearshape") }
                Button { unlockAll() } label: { Label("Unlock items on page", systemImage: "lock.open") }
                    .disabled(!page.items.contains(where: \.locked))
                Button(role: .destructive) { deletePage() } label: { Label("Delete page", systemImage: "trash") }
                    .disabled(nb.pages.count < 2)
            } label: { Image(systemName: "ellipsis.circle") }
            }
            .allowsHitTesting(!canvas.penDown)   // palm guard
        }
    }

    private var subtitle: String {
        if nb.journal, let d = page.date { return d.formatted(date: .abbreviated, time: .omitted) + " · \(idx + 1)/\(nb.pages.count)" }
        return "Page \(idx + 1) of \(nb.pages.count)" + (abs(zoom - 1) > 0.01 ? " · \(Int(zoom * 100))%" : "")
    }

    // MARK: actions


    /// Sheets/alerts for handwriting, live board (split out so the compiler copes with `body`).
    private func extras<V: View>(_ v: V) -> some View {
        HStack(spacing: 0) {
            v
            if regular, let id = UUID(uuidString: besideRaw), store.notebooks.contains(where: { $0.id == id }) {
                Divider()
                ReferencePane(id: id) { withAnimation(spring) { besideRaw = "" } }
                    .frame(width: 380)
                    .transition(.move(edge: .trailing))
            }
        }
        .overlay(alignment: .top) { TimerChip().padding(.top, 8) }
        .overlay { if protractor { Protractor { withAnimation(.snappy) { protractor = false } } } }
        .sheet(item: $inkLines) { r in InkTextSheet(lines: r.lines) { placeText($0, r.box) }.presentationDetents([.medium, .large]) }
        .sheet(item: $stepRes) { r in StepSheet(results: r.results).presentationDetents([.medium, .large]) }
        .sheet(item: $cardReq) { r in CardMaker(image: r.image, read: r.read, notebook: nb.id) }
        .sheet(isPresented: $showFind) { FindSheet(nb: nb) { i, _ in jump(i) } }
        .sheet(isPresented: $showLink) { LinkPicker { addLink(to: $0, page: $1) } }
        .sheet(isPresented: $showBesidePicker) {
            NavigationStack {
                List(store.notebooks.filter { $0.id != nb.id && !$0.isBoard }) { o in
                    Button { withAnimation(spring) { besideRaw = o.id.uuidString }; showBesidePicker = false } label: { Text(o.title).foregroundStyle(.primary) }
                }
                .navigationTitle("Open beside").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showBesidePicker = false } } }
            }
        }
        .alert("Save page as template", isPresented: $savingTemplate) {
            TextField("Name", text: $templateName)
            Button("Save") {
                myTemplates.add(name: templateName.isEmpty ? "My template" : templateName, page: page, paper: nb.paper(for: page), ink: canvas.ink(page: page.id) ?? store.drawing(nb, page: page))
                Haptic.success(); canvas.show("Saved · find it under + ")
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("New pages can start with this page's paper, ink and blocks.") }
        .toolbar(hideTop ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(hideTop)
        .overlay(alignment: barEdge == .right ? .topLeading : .topTrailing) {
            if hideTop {
                Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { hideTop = false }; Haptic.select() } label: {
                    Image(systemName: "chevron.compact.down")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 44, height: 30)
                        .glass(Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14).padding(.top, 6)
                .accessibilityLabel("Show top bar")
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showTeach) { TeachSheet() }
        .sheet(isPresented: $showLive) { LiveSheet(onStart: liveShow) }
        .sheet(isPresented: $showExport) { ExportSheet(nb: nb, current: idx).environmentObject(store) }
        .onChange(of: pen.kind) { _, k in if k != .select { box = nil } }
        .onChange(of: pageIndex) { _, _ in
            liveShow()
            if nb.pages.indices.contains(idx) { UserDefaults.standard.set(nb.pages[idx].id.uuidString, forKey: "page.\(nb.id)") }
        }
        .onDisappear { LiveBoard.shared.stop() }
        .alert("What did you write?", isPresented: Binding(get: { fixing != nil }, set: { if !$0 { fixing = nil } })) {
            TextField("e.g. 48+27", text: $fixText).keyboardType(.numbersAndPunctuation)
            Button("Cancel", role: .cancel) { fixing = nil }
            Button("Fix") {
                if let (h, pid) = fixing { spell.correct(h, to: fixText, page: pid); Haptic.success(); canvas.show("Got it, learning your writing") }
                fixing = nil
            }
        } message: { Text("Kvanta learns from this, so it reads your writing better next time.") }
    }

    private func persist() { store.save(nb) }

    /// Tell the live board which page is on screen (and every page's paper).
    private func liveShow() {
        guard LiveBoard.shared.running, nb.pages.indices.contains(idx) else { return }
        LiveBoard.shared.templates = Dictionary(uniqueKeysWithValues: nb.pages.map { ($0.id, (nb.paper(for: $0).rawValue, CGSize(width: pageWidth, height: $0.height))) })
        LiveBoard.shared.show(page: nb.pages[idx].id, drawing: store.drawing(nb, page: nb.pages[idx]))
    }

    /// Red squiggle under a misspelt handwritten word; tap for fixes.
    private func spellMark(_ issue: SpellIssue, page pi: Int, fit: CGFloat) -> some View {
        let r = issue.rect
        return Menu {
            Section("“\(issue.word)”") {
                ForEach(issue.guesses, id: \.self) { g in
                    Button { fixSpelling(issue, with: g, page: pi) } label: { Label("Replace with “\(g)”", systemImage: "character.cursor.ibeam") }
                }
            }
            Button { spell.ignore(issue, page: nb.pages[pi].id, learn: false) } label: { Label("Ignore", systemImage: "eye.slash") }
            Button { spell.ignore(issue, page: nb.pages[pi].id, learn: true) } label: { Label("Learn spelling", systemImage: "book") }
        } label: {
            Squiggle().stroke(Color.red.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                .frame(width: max(r.width * fit, 16), height: 4)
                .frame(height: 18).contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .position(x: r.midX * fit, y: (r.maxY + 5) * fit)
        .allowsHitTesting(!canvas.penDown)
        .transition(.opacity)
    }

    /// Little bubble after a handwritten "12 + 35 =": tap to write the answer in.
    private func answerBubble(_ h: MathHint, page pi: Int, fit: CGFloat) -> some View {
        let r = h.rect, pid = nb.pages[pi].id
        let shown = mathShow || revealed.contains(h.expr)
        let full = h.remainder.map { h.bracket && $0.hasSuffix(" r 0") ? h.answer : "\($0)  ·  \(h.answer)" } ?? h.answer
        let label: String
        let tint: Color
        switch h.correct {
        case true?: label = "✓"; tint = .green
        case false?: label = revealed.contains(h.expr) ? "✗  " + full : "✗  try again"; tint = .red
        case nil: label = shown ? (h.bracket ? "" : "= ") + full : "?"; tint = Color.quanta
        }
        return Button {
            if h.written != nil || !shown {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { _ = revealed.insert(h.expr) }
                Haptic.select()
            } else { placeAnswer(h, h.bracket ? (h.remainder ?? h.answer) : h.answer, page: pi) }
        } label: {
            Text(label).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .padding(.horizontal, label.count < 3 ? 12 : 10).padding(.vertical, 5)
                .glass(Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if h.written == nil {
                Button { placeAnswer(h, h.answer, page: pi) } label: { Label("Write \(h.answer) for me", systemImage: "pencil.and.scribble") }
                if let rem = h.remainder { Button { placeAnswer(h, rem, page: pi) } label: { Label("Write \(rem) for me", systemImage: "divide") } }
                Button { spell.writeMyself(h, page: pid) } label: { Label("I'll write it myself", systemImage: "hand.draw") }
            } else if !revealed.contains(h.expr) {
                Button { _ = revealed.insert(h.expr) } label: { Label("Show the answer", systemImage: "eye") }
            }
            Section("Read as \(h.expr)") {
                Button { fixText = h.expr.replacingOccurrences(of: " ", with: ""); fixing = (h, pid) } label: {
                    Label("Wrong? Fix the reading", systemImage: "pencil.line")
                }
            }
            if !h.steps.isEmpty { Section("Steps") { ForEach(h.steps, id: \.self) { Text($0) } } }
            Button { UIPasteboard.general.string = h.answer } label: { Label("Copy answer", systemImage: "doc.on.doc") }
            Button { spell.remove(h, page: pid) } label: { Label("Hide", systemImage: "eye.slash") }
        }
        .fixedSize()
        .position(x: h.bracket ? (r.midX + r.width * 0.2) * fit : (r.maxX + 46) * fit,
                  y: h.bracket ? (r.minY - 26) * fit : r.midY * fit)
        .allowsHitTesting(!canvas.penDown)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    /// The pen you're using (falls back to the chosen colour/width if a non-ink tool is selected).
    private var handInk: (PKInk, CGFloat) {
        let t = (pen.tool as? PKInkingTool) ?? PKInkingTool(.pen, color: PenState.colors[pen.color], width: PenState.widths[pen.width])
        let type: PKInk.InkType = t.inkType == .marker ? .pen : t.inkType
        return (PKInk(type, color: t.color.withAlphaComponent(1)), t.inkType == .marker ? PenState.widths[pen.width] : t.width)
    }

    /// Write `text` as ink in your handwriting at `origin`; typed text if a letter isn't learned yet.
    private func writeInk(_ text: String, page pi: Int, origin: CGPoint, height h: CGFloat) -> Bool {
        let (ink, w) = handInk
        guard let strokes = GlyphBook.shared.strokes(text, origin: origin, height: h, ink: ink, width: w),
              canvas.addInk(page: nb.pages[pi].id, strokes) else {
            var item = PageItem(kind: .text, text: text, x: min(0.95, origin.x / pageWidth), y: max(0, origin.y) / nb.pages[pi].height,
                                width: min(0.6, max(80, CGFloat(text.count) * h) / pageWidth))
            item.scale = max(0.6, min(4, h * 0.85 / 18))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { nb.pages[pi].items.append(item) }
            persist()
            return false
        }
        return true
    }

    private func placeAnswer(_ h: MathHint, _ text: String, page pi: Int) {
        let r = h.rect
        spell.remove(h, page: nb.pages[pi].id)
        let text = h.bracket && text.hasSuffix(" r 0") ? String(text.dropLast(4)) : text
        let origin = h.bracket ? CGPoint(x: r.minX + r.width * 0.4, y: r.minY - r.height * 1.2) : CGPoint(x: r.maxX + r.height * 0.3, y: r.minY)
        _ = writeInk(text, page: pi, origin: origin, height: r.height)
        Haptic.success()
    }

    /// Swap the misspelt ink for the corrected word, written in your hand.
    private func fixSpelling(_ issue: SpellIssue, with word: String, page pi: Int) {
        let r = issue.rect
        spell.remove(issue, page: nb.pages[pi].id)
        guard canvas.removeInk(page: nb.pages[pi].id, in: r) else { canvas.show("Couldn't find that ink"); Haptic.warn(); return }
        let inked = writeInk(word, page: pi, origin: CGPoint(x: r.minX, y: r.minY), height: r.height)
        Haptic.success()
        canvas.show(inked ? "Fixed" : "Fixed (typed: still learning your letters)")
    }

    private func jump(_ i: Int) {
        selected = nil
        pageIndex = max(0, min(nb.pages.count - 1, i))
        scrollTarget = nb.pages[pageIndex].id
        Haptic.select()
    }

    private func addPage(template: PaperTemplate? = nil) {
        var p = Page()
        if let template, template != nb.template { p.template = template }
        if nb.journal { p.date = Date() }
        let at = nb.journal ? nb.pages.count : idx + 1
        withAnimation(spring) { nb.pages.insert(p, at: at) }
        persist()
        Haptic.tap()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { jump(at) }
    }

    private func deletePage() {
        guard nb.pages.count > 1 else { return }
        let p = nb.pages.remove(at: idx)
        store.deletePageFiles(nb, page: p)
        pageIndex = max(0, min(idx, nb.pages.count - 1))
        persist()
        Haptic.warn()
    }

    private func unlockAll() {
        for i in nb.pages[idx].items.indices { nb.pages[idx].items[i].locked = false }
        persist()
    }

    /// Where on the current page the screen is looking (0…1).
    private var visibleY: Double {
        guard !horizontal, let top = track.tops[idx] else { return 0.1 }
        let h = page.height * max(0.2, zoom)
        let fitH = (track.tops[idx + 1].map { $0 - top - 22 - 16 } ?? h)
        return min(0.85, max(0.03, Double((-top + track.viewportH * 0.3) / max(fitH, 1))))
    }

    /// New items land where you're looking, nudged so they don't stack exactly.
    private func slot() -> Double {
        let taken = Set(page.items.map { Int($0.y * 40) })
        var y = visibleY
        while taken.contains(Int(y * 40)) && y < 0.9 { y += 0.05 }
        return y
    }

    private func insert(_ kind: ItemKind, _ text: String) {
        var item = PageItem(kind: kind, text: text, x: 0.08, y: slot(), width: kind == .text ? 0.6 : 0.5)
        if kind == .formula { item.width = 0.8 }
        if kind == .graph { item.width = 0.6; item.text = text }
        nb.pages[idx].items.append(item)
        persist()
        Haptic.tap()
        selected = item.id
        if text.isEmpty { editing = item }
    }

    private func pasteImage() {
        if let img = UIPasteboard.general.image { addImage(img) }
    }

    private func addImage(_ img: UIImage) {
        guard let file = store.addImage(img, nb: nb) else { return }
        let item = PageItem(kind: .image, imageFile: file, x: 0.1, y: slot(), width: 0.6)
        nb.pages[idx].items.append(item)
        selected = item.id
        persist()
        Haptic.success()
    }

    /// Finds which page holds an item.
    private func locate(_ id: UUID) -> (Int, Int)? {
        for (pi, p) in nb.pages.enumerated() { if let ii = p.items.firstIndex(where: { $0.id == id }) { return (pi, ii) } }
        return nil
    }

    private func update(_ item: PageItem) {
        guard let (pi, i) = locate(item.id) else { return }
        store.invalidate(nb, page: nb.pages[pi])
        if item.kind != .image && item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            nb.pages[pi].items.remove(at: i)
        } else {
            nb.pages[pi].items[i] = item
        }
        persist()
    }

    private func handle(_ act: ItemAction, _ item: PageItem) {
        guard let (pi, _) = locate(item.id) else { return }
        var it = item
        switch act {
        case .open: openLink(item)
        case .edit: if item.kind != .cover && item.kind != .link { editing = item }
        case .graph:
            var src = item.text
            if let eq = src.firstIndex(of: "=") { src = String(src[src.index(after: eq)...]) }
            let g = PageItem(kind: .graph, text: src.trimmingCharacters(in: .whitespaces), x: item.x, y: min(0.9, item.y + 0.06), width: 0.6)
            nb.pages[pi].items.append(g); selected = g.id; persist(); Haptic.success()
        case .bigger: if it.kind == .image || it.kind == .graph { it.width = min(1, it.width * 1.15) } else { it.scale = min(4, it.scale * 1.15) }; update(it); Haptic.soft()
        case .smaller: if it.kind == .image || it.kind == .graph { it.width = max(0.1, it.width / 1.15) } else { it.scale = max(0.4, it.scale / 1.15) }; update(it); Haptic.soft()
        case .lock: it.locked = true; selected = nil; update(it); Haptic.tap()
        case .delete: withAnimation(.snappy) { nb.pages[pi].items.removeAll { $0.id == item.id } }; selected = nil; persist(); Haptic.warn()
        case .done: selected = nil
        case .ai: aiReq = AIRequest(image: nil, text: item.text, rect: CGRect(x: item.x * pageWidth, y: item.y * nb.pages[pi].height, width: pageWidth * 0.6, height: 40), page: pi)
        }
    }

    // MARK: audio

    private func startRecording() {
        store.flush()
        Task {
            if await recorder.start(in: store.dir(nb.id)) { Haptic.success() } else { Haptic.warn() }
        }
    }

    private func stopRecording() {
        if let r = recorder.stop() { nb.recordings.append(r); persist(); Haptic.success() }
    }

    private func deleteRecording(_ r: Recording) {
        if player.recording?.id == r.id { player.stop() }
        try? FileManager.default.removeItem(at: store.dir(nb.id).appendingPathComponent(r.file))
        nb.recordings.removeAll { $0.id == r.id }
        persist()
    }

    /// Tap a stroke during replay → jump the audio to when it was written.
    private func seekToStroke(at pt: CGPoint, page p: Page) {
        guard let r = player.recording else { return }
        let d = store.drawing(nb, page: p)
        let hit = d.strokes.filter { $0.renderBounds.insetBy(dx: -12, dy: -12).contains(pt) }
            .filter { $0.path.creationDate >= r.start && $0.path.creationDate <= r.start.addingTimeInterval(r.duration) }
            .min { $0.renderBounds.width * $0.renderBounds.height < $1.renderBounds.width * $1.renderBounds.height }
        if let s = hit { player.seek(s.path.creationDate.timeIntervalSince(r.start) - 1); player.play(); Haptic.select() }
    }

    // MARK: AI area select

    private func aiOverlay(_ pi: Int, w: CGFloat, h: CGFloat, fit: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.quanta.opacity(0.04)
            if let r = dragRect, dragPage == pi {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.quanta.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.quanta, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let a = v.startLocation, b = v.location
                    dragPage = pi
                    dragRect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                        .intersection(CGRect(x: 0, y: 0, width: w, height: h))
                }
                .onEnded { _ in
                    defer { dragRect = nil; dragPage = nil }
                    guard let r = dragRect, r.width > 20, r.height > 14 else { return }
                    let logical = CGRect(x: r.minX / fit, y: r.minY / fit, width: r.width / fit, height: r.height / fit)
                    aiReq = AIRequest(image: crop(logical, page: pi), text: nil, rect: logical, page: pi)
                    Haptic.tap()
                }
        )
    }

    /// Renders the page (with ink not yet saved) and cuts out the selected area.
    private func crop(_ r: CGRect, page pi: Int) -> UIImage? {
        let scale: CGFloat = 2
        store.flush()
        let full = store.pageImage(nb, page: nb.pages[pi], width: pageWidth * scale)
        let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale).integral
        guard let cg = full.cgImage?.cropping(to: px) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func insertAnswer(_ text: String, below r: CGRect, page pi: Int) {
        let p = nb.pages[pi]
        let y = min(0.92, Double((r.maxY + 10) / p.height))
        let x = min(0.6, max(0.02, Double(r.minX / pageWidth)))
        let item = PageItem(kind: .text, text: text, x: x, y: y, width: max(0.45, min(0.95 - x, Double(r.width / pageWidth))))
        nb.pages[pi].items.append(item)
        selected = item.id
        persist()
    }
}

/// Scroll positions, kept out of SwiftUI state so scrolling doesn't re-render the notebook.
final class ScrollTrack {
    var tops: [Int: CGFloat] = [:]
    var viewportH: CGFloat = 800
    var pending = false
    func current(line: CGFloat, count: Int) -> Int? {
        tops.filter { $0.key < count && $0.value <= line }.max(by: { $0.key < $1.key })?.key ?? tops.keys.min()
    }
}

extension View {
    /// Floating rounded panel over the page (doesn't resize the pages → no jank).
    func floatingCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return self.frame(maxHeight: .infinity)
            .clipShape(shape)
            .glass(shape)
            .padding(.bottom, 74)
    }
}

/// GoodNotes-style page sidebar: tap to jump, long-press and drag to reorder.
struct PageRail: View {
    @EnvironmentObject var store: Store
    @Binding var nb: Notebook
    let current: Int
    let onJump: (Int) -> Void
    let onChange: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                    Button { onJump(i) } label: {
                        VStack(spacing: 4) {
                            Image(uiImage: store.pageThumbnail(nb, page: p))
                                .resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(i == current ? Color.primary : Color.primary.opacity(0.12), lineWidth: i == current ? 2.5 : 1))
                                .overlay(alignment: .topTrailing) { if p.bookmarked { Image(systemName: "bookmark.fill").font(.caption2).padding(5) } }
                                .scaleEffect(i == current ? 1 : 0.94)
                                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: current)
                            Text("\(i + 1)").font(.caption2.monospacedDigit().weight(i == current ? .bold : .regular))
                                .foregroundStyle(i == current ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .id(p.id)
                    .contextMenu {
                        Button { nb.pages[i].bookmarked.toggle(); onChange() } label: { Label(p.bookmarked ? "Remove bookmark" : "Bookmark", systemImage: "bookmark") }
                        Button { nb.pages.insert(Page(), at: i + 1); onChange() } label: { Label("Insert blank page after", systemImage: "doc.badge.plus") }
                        Button(role: .destructive) {
                            guard nb.pages.count > 1 else { return }
                            let gone = nb.pages.remove(at: i); store.deletePageFiles(nb, page: gone); onChange()
                        } label: { Label("Delete", systemImage: "trash") }.disabled(nb.pages.count < 2)
                    }
                }
                .onMove { from, to in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { nb.pages.move(fromOffsets: from, toOffset: to) }
                    onChange(); Haptic.soft()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onChange(of: current) { _, c in
                guard nb.pages.indices.contains(c) else { return }
                withAnimation(.snappy) { proxy.scrollTo(nb.pages[c].id, anchor: .center) }
            }
        }
        .padding(.vertical, 6)
    }
}

struct PageTopsKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue()) { $1 } }
}

struct AIRequest: Identifiable {
    let id = UUID()
    let image: UIImage?
    let text: String?
    let rect: CGRect
    let page: Int
}

/// What the box select tool is holding.
struct BoxSel {
    var page: Int
    var rect: CGRect
    var strokes: [Int]
    var total: Int
    var items: [UUID]
    var ghost: UIImage?
    var count: Int { strokes.count + items.count }
}

enum ItemAction { case open, edit, bigger, smaller, lock, delete, done, graph, ai }

struct ItemView: View {
    @EnvironmentObject var store: Store
    let item: PageItem
    let nb: Notebook
    let w: CGFloat, h: CGFloat, fit: CGFloat
    let selected: Bool
    let onSelect: () -> Void
    let onMove: (PageItem) -> Void
    let action: (ItemAction) -> Void
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        content
            .padding(item.kind == .image || item.kind == .graph ? 0 : 6 * fit)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).opacity(selected ? 1 : 0))
            .overlay(alignment: item.y < 0.08 ? .bottomLeading : .topLeading) {
                if selected { bar.offset(y: item.y < 0.08 ? 50 : -50).transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity)) }
            }
            .offset(x: item.x * w + drag.width, y: item.y * h + drag.height)
            .onTapGesture(count: 2) { if item.kind != .image { action(.edit) } }
            .onTapGesture { onSelect() }
            .gesture(
                DragGesture(minimumDistance: 4)
                    .updating($drag) { v, s, _ in s = v.translation }
                    .onEnded { v in
                        var m = item
                        m.x = min(0.95, max(0, item.x + v.translation.width / w))
                        m.y = min(0.97, max(0, item.y + v.translation.height / h))
                        onMove(m)
                    }
            )
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .formula:
            Text(item.text)
                .font(.system(size: 26 * fit * item.scale, design: .serif))
                .foregroundStyle(.black)
                .fixedSize()
        case .text:
            Text(item.text)
                .font(.system(size: 18 * fit * item.scale))
                .foregroundStyle(.black)
                .frame(width: item.width * w, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        case .graph:
            GraphView(functions: item.text.split(separator: "\n").map(String.init), xMin: item.xMin, xMax: item.xMax, yMin: item.yMin, yMax: item.yMax, scale: fit)
                .frame(width: item.width * w, height: item.width * w * 0.75)
                .overlay(Rectangle().stroke(Color.black.opacity(0.2), lineWidth: 0.5))
        case .cover:
            RoundedRectangle(cornerRadius: 8 * fit, style: .continuous)
                .fill(Color(white: 0.84).opacity(selected ? 0.12 : 1))
                .overlay { if !selected { Label("Tap to reveal", systemImage: "eye").font(.system(size: 13 * fit, weight: .semibold)).foregroundStyle(Color(white: 0.4)) } }
                .frame(width: item.width * w, height: max(20, item.height * h))
                .animation(.snappy, value: selected)
        case .link:
            Button { action(.open) } label: {
                Label(item.text.split(separator: "|").last.map(String.init) ?? "Link", systemImage: "arrow.up.right.square.fill")
                    .font(.system(size: 16 * fit, weight: .semibold))
                    .padding(.horizontal, 10 * fit).padding(.vertical, 6 * fit)
                    .foregroundStyle(.white)
                    .background(Color.blue, in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        case .sticky:
            EmptyView()
        case .image:
            if let f = item.imageFile, let img = store.image(nb, file: f) {
                Image(uiImage: img).resizable().scaledToFit().frame(width: item.width * w)
            } else {
                Rectangle().fill(Color.black.opacity(0.08)).frame(width: item.width * w, height: item.width * w * 0.6)
            }
        }
    }

    private var graphSource: String {
        guard let eq = item.text.firstIndex(of: "=") else { return item.text }
        return String(item.text[item.text.index(after: eq)...])
    }

    private var bar: some View {
        HStack(spacing: 2) {
            if item.kind != .image { b("pencil", .edit) }
            if item.kind == .formula || item.kind == .text { b("sparkles", .ai) }
            if item.kind == .formula && MathParser.usesX(graphSource) { b("chart.xyaxis.line", .graph) }
            b("minus", .smaller)
            b("plus", .bigger)
            b("lock", .lock)
            b("trash", .delete)
            b("checkmark", .done)
        }
        .padding(4)
        .background(.black, in: Capsule())
        .fixedSize()
    }

    private func b(_ icon: String, _ a: ItemAction) -> some View {
        Button { action(a) } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 36)
        }.buttonStyle(.plain)
    }
}

/// Editor for formula and text items, with a symbol strip for maths input.
struct ItemEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var item: PageItem
    let onSave: (PageItem) -> Void
    init(item: PageItem, onSave: @escaping (PageItem) -> Void) {
        _item = State(initialValue: item); original = item; self.onSave = onSave
    }
    private let original: PageItem
    private var liveValue: Double? {
        let t = item.text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !t.contains("="), !MathParser.usesX(t), t.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }
        return MathParser.evaluate(t)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $item.text)
                    .font(item.kind == .formula ? .system(size: 24, design: .serif) : .body)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                do {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Library.symbols + Library.units, id: \.self) { s in
                                Button(s) { item.text += s }
                                    .font(.system(size: 18, design: .serif))
                                    .frame(minWidth: 36, minHeight: 36)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }.buttonStyle(.plain)
                }
                if let v = liveValue {
                    HStack {
                        Text("= \(NumberFormat.pretty(v))").font(.system(size: 22, design: .serif))
                        Spacer()
                        Button("Insert result") { item.text += " = " + NumberFormat.pretty(v) }.chip(true)
                    }.buttonStyle(.plain)
                }
                if item.kind == .formula {
                    Button { store.addCustomFormula(item.text) } label: { Label("Save to My formulas", systemImage: "star") }
                        .chip(false).buttonStyle(.plain)
                        .disabled(item.text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding()
            .navigationTitle(item.kind == .formula ? "Formula" : "Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onSave(original); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onSave(item); dismiss() }.bold() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ExportFile: Identifiable { let url: URL; var id: String { url.path } }

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Cheat sheet for the Pencil and finger shortcuts.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) var dismiss
    private let rows: [(String, String, String)] = [
        ("scribble", "Scribble to erase", "Scratch back and forth over ink to delete it"),
        ("pencil.tip", "Double-tap Pencil", "Eraser ↔ pen (follows Settings → Apple Pencil)"),
        ("hand.raised", "Squeeze Pencil Pro", "Previous tool, or next colour"),
        ("circle", "Draw and hold", "Snaps to a straight line, circle, triangle or rectangle"),
        ("hand.point.up.left", "Two-finger tap", "Undo"),
        ("hand.point.up.left.and.text", "Three-finger tap", "Redo"),
        ("arrow.up.left.and.arrow.down.right", "Pinch", "Zoom the page (up to 400%)"),
        ("lasso", "Lasso", "Circle ink to move, resize or recolour it"),
        ("character.cursor.ibeam", "Scribble in text fields", "Handwrite into search, calculator and text boxes"),
        ("keyboard", "Keyboard", "⌘Z undo · ⇧⌘Z redo · ⌘1–6 tools · ⌘K panel"),
    ]
    var body: some View {
        NavigationStack {
            List(rows, id: \.1) { r in
                HStack(spacing: 14) {
                    Image(systemName: r.0).font(.system(size: 17, weight: .medium)).frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.1).font(.subheadline.weight(.semibold))
                        Text(r.2).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
            .navigationTitle("Pencil & gestures").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() } }
        }
        .presentationDetents([.medium, .large])
    }
}


struct InkLinesReq: Identifiable { let id = UUID(); let lines: [String]; let box: BoxSel }
struct StepsReq: Identifiable { let id = UUID(); let results: [StepResult] }
struct CardReq: Identifiable { let id = UUID(); let image: UIImage?; let read: String }
