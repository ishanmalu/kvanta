import SwiftUI
import PencilKit

// MARK: your own page templates

struct MyTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var paper: PaperTemplate
    var aspect: Double
    var items: [PageItem]
}

/// A page saved as a template: its paper, ink and blocks, copied onto new pages.
@MainActor
final class MyTemplates: ObservableObject {
    static let shared = MyTemplates()
    @Published private(set) var all: [MyTemplate] = []
    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("page-templates", isDirectory: true)
    private var file: URL { dir.appendingPathComponent("templates.json") }

    init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: file), let t = try? JSONDecoder().decode([MyTemplate].self, from: d) { all = t }
    }
    private func save() { if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) } }

    func add(name: String, page: Page, paper: PaperTemplate, ink: PKDrawing) {
        let t = MyTemplate(name: name, paper: paper, aspect: page.aspect, items: page.items.filter { $0.kind != .image && $0.kind != .link })
        try? ink.dataRepresentation().write(to: dir.appendingPathComponent("\(t.id).drawing"))
        all.append(t); save()
    }
    func ink(_ t: MyTemplate) -> PKDrawing {
        (try? Data(contentsOf: dir.appendingPathComponent("\(t.id).drawing"))).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
    }
    func delete(_ t: MyTemplate) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(t.id).drawing"))
        all.removeAll { $0.id == t.id }; save()
    }
}

// MARK: links between pages

/// Pick a notebook and page to link to.
struct LinkPicker: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let onPick: (Notebook, Int) -> Void
    @State private var nbID: UUID? = nil

    var body: some View {
        NavigationStack {
            Group {
                if let id = nbID, let nb = store.notebooks.first(where: { $0.id == id }) {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 14)], spacing: 16) {
                            ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                                Button { onPick(nb, i); dismiss() } label: {
                                    VStack(spacing: 4) {
                                        Image(uiImage: store.pageThumbnail(nb, page: p)).resizable().scaledToFit()
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                                        Text("Page \(i + 1)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding()
                    }
                    .navigationTitle(nb.title)
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { nbID = nil } label: { Label("Notebooks", systemImage: "chevron.left") } } }
                } else {
                    List(store.notebooks.filter { !$0.isBoard }) { nb in
                        Button { nbID = nb.id } label: {
                            HStack { Text(nb.title).foregroundStyle(.primary); Spacer(); Text("\(nb.pages.count) p").foregroundStyle(.secondary) }
                        }
                    }
                    .navigationTitle("Link to…")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Open a notebook at a page from anywhere (page links, widgets).
enum Nav {
    static let open = Notification.Name("kvanta.open")
    static func go(notebook: UUID, page: UUID?) {
        if let page { UserDefaults.standard.set(page.uuidString, forKey: "page.\(notebook)") }
        NotificationCenter.default.post(name: open, object: nil, userInfo: ["nb": notebook, "page": page as Any])
    }
}

// MARK: find in notebook

struct FindSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let nb: Notebook
    let onJump: (Int, String) -> Void
    @State private var q = ""
    @FocusState private var focus: Bool

    private var hits: [(Int, String)] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        return nb.pages.indices.compactMap { i in
            let text = store.pageText(nb, page: nb.pages[i])
            guard let r = text.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
            let from = text.index(r.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex
            let to = text.index(r.upperBound, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
            return (i, (from > text.startIndex ? "…" : "") + text[from..<to].replacingOccurrences(of: "\n", with: " ") + (to < text.endIndex ? "…" : ""))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Find in \(nb.title)", text: $q).focused($focus).submitLabel(.search)
                        .onSubmit { if let h = hits.first { onJump(h.0, q); dismiss() } }
                }
                Section {
                    if q.count >= 2 && hits.isEmpty { Text("Not found. Handwriting is searchable a few seconds after you write it.").foregroundStyle(.secondary) }
                    ForEach(hits, id: \.0) { i, snip in
                        Button { onJump(i, q); dismiss() } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Page \(i + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(snip).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                } header: { if !hits.isEmpty { Text("\(hits.count) page\(hits.count == 1 ? "" : "s")") } }
            }
            .navigationTitle("Find")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { focus = true }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: another notebook beside this one (read-only, for copying from)

struct ReferencePane: View {
    @EnvironmentObject var store: Store
    let id: UUID
    let onClose: () -> Void
    @State private var zoom: CGFloat = 1

    var body: some View {
        let nb = store.notebooks.first { $0.id == id }
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "rectangle.split.2x1").foregroundStyle(.secondary)
                Text(nb?.title ?? "Notebook").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Button { zoom = max(0.6, zoom - 0.2) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { zoom = min(2.4, zoom + 0.2) } label: { Image(systemName: "plus.magnifyingglass") }
                Button { onClose() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close side notebook")
            }
            .buttonStyle(.plain)
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            GeometryReader { g in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(spacing: 14) {
                        if let nb {
                            ForEach(nb.pages) { p in
                                RefPage(nb: nb, page: p).frame(width: (g.size.width - 24) * zoom)
                            }
                        }
                    }.padding(12)
                }
            }
        }
        .background(Color(.secondarySystemBackground))
    }
}

private struct RefPage: View {
    @EnvironmentObject var store: Store
    let nb: Notebook
    let page: Page
    @State private var img: UIImage? = nil
    var body: some View {
        Group {
            if let img { Image(uiImage: img).resizable().scaledToFit() }
            else { Color.white.aspectRatio(1 / page.aspect, contentMode: .fit).overlay(ProgressView()) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
        .onAppear { if img == nil { img = store.pageImage(nb, page: page, width: 900) } }
    }
}

// MARK: geometry

enum Geometry {
    /// A pair of axes with ticks and arrowheads, centred at `c` (page coordinates).
    static func axes(center c: CGPoint, half: CGFloat = 180, color: UIColor = .black) -> [PKStroke] {
        let ink = PKInk(.pen, color: color)
        func line(_ a: CGPoint, _ b: CGPoint, w: CGFloat = 2) -> PKStroke {
            let pts = (0...12).map { i -> PKStrokePoint in
                let t = CGFloat(i) / 12
                return PKStrokePoint(location: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), timeOffset: Double(i) * 0.01,
                                     size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()))
        }
        var s = [line(CGPoint(x: c.x - half, y: c.y), CGPoint(x: c.x + half, y: c.y)),
                 line(CGPoint(x: c.x, y: c.y + half), CGPoint(x: c.x, y: c.y - half))]
        // arrowheads
        s.append(line(CGPoint(x: c.x + half - 12, y: c.y - 7), CGPoint(x: c.x + half, y: c.y)))
        s.append(line(CGPoint(x: c.x + half - 12, y: c.y + 7), CGPoint(x: c.x + half, y: c.y)))
        s.append(line(CGPoint(x: c.x - 7, y: c.y - half + 12), CGPoint(x: c.x, y: c.y - half)))
        s.append(line(CGPoint(x: c.x + 7, y: c.y - half + 12), CGPoint(x: c.x, y: c.y - half)))
        // ticks every 30 pt
        for k in stride(from: -half + 30, through: half - 30, by: 30) where abs(k) > 1 {
            s.append(line(CGPoint(x: c.x + k, y: c.y - 5), CGPoint(x: c.x + k, y: c.y + 5), w: 1.4))
            s.append(line(CGPoint(x: c.x - 5, y: c.y + k), CGPoint(x: c.x + 5, y: c.y + k), w: 1.4))
        }
        return s
    }

    /// A circle stroke (compass).
    static func circle(center c: CGPoint, radius r: CGFloat, ink: PKInk) -> PKStroke {
        let n = max(36, Int(r / 3))
        let w = ink.inkType == .marker ? 8.0 : 2.2
        let pts = (0...n).map { i -> PKStrokePoint in
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            return PKStrokePoint(location: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)), timeOffset: Double(i) * 0.005,
                                 size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()))
    }
}

/// See-through protractor you drag and turn with two fingers; read angles off it while you draw.
struct Protractor: View {
    let onClose: () -> Void
    @State private var pos = CGSize(width: 0, height: 0)
    @GestureState private var drag = CGSize.zero
    @State private var angle = Angle.zero
    @GestureState private var turn = Angle.zero

    var body: some View {
        let size: CGFloat = 320
        ZStack(alignment: .bottom) {
            Canvas { ctx, s in
                let c = CGPoint(x: s.width / 2, y: s.height)
                let r = s.width / 2 - 2
                var arc = Path()
                arc.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                arc.closeSubpath()
                ctx.fill(arc, with: .color(Color.quanta.opacity(0.10)))
                ctx.stroke(arc, with: .color(Color.quanta.opacity(0.8)), lineWidth: 1.5)
                for d in 0...180 {
                    let a = Double(180 + d) * .pi / 180
                    let len: CGFloat = d % 10 == 0 ? 18 : (d % 5 == 0 ? 11 : 6)
                    var t = Path()
                    t.move(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
                    t.addLine(to: CGPoint(x: c.x + (r - len) * cos(a), y: c.y + (r - len) * sin(a)))
                    ctx.stroke(t, with: .color(.black.opacity(0.75)), lineWidth: d % 10 == 0 ? 1.2 : 0.6)
                    if d % 30 == 0 {
                        let p = CGPoint(x: c.x + (r - 32) * cos(a), y: c.y + (r - 32) * sin(a))
                        ctx.draw(Text("\(d)").font(.system(size: 11, weight: .semibold)).foregroundColor(.black), at: p)
                    }
                }
                var dot = Path(); dot.addEllipse(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
                ctx.fill(dot, with: .color(.black))
            }
            .frame(width: size, height: size / 2)
            Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                .offset(x: size / 2 - 4, y: -size / 2 + 10)
                .accessibilityLabel("Close protractor")
        }
        .rotationEffect(angle + turn, anchor: .bottom)
        .offset(x: pos.width + drag.width, y: pos.height + drag.height)
        .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }.onEnded { v in pos.width += v.translation.width; pos.height += v.translation.height })
        .simultaneousGesture(RotateGesture().updating($turn) { v, s, _ in s = v.rotation }.onEnded { v in angle += v.rotation })
    }
}
