import SwiftUI
import UniformTypeIdentifiers
import LocalAuthentication

struct HomeView: View {
    @Namespace private var ns
    @State private var appeared = false
    @EnvironmentObject var store: Store
    @State private var folder: String? = nil      // nil = all, "★" = pinned
    @State private var query = ""
    @State private var showNew = false
    @State private var importing = false
    @State private var path: [UUID] = []
    @State private var renaming: Notebook? = nil
    @State private var newTitle = ""
    @State private var moving: Notebook? = nil
    @State private var newFolder = ""
    @State private var coverFor: Notebook? = nil
    @State private var showAISettings = false
    @State private var newTodo = ""
    @FocusState private var todoFocus: Bool
    @State private var tag: String? = nil
    @State private var tagsFor: Notebook? = nil
    @State private var makingFolder = false
    @State private var folderName = ""
    @State private var renamingFolder: String? = nil
    @ObservedObject private var cards = CardStore.shared
    @ObservedObject private var study = StudyStore.shared
    @State private var reviewing = false
    @State private var editingExam: Exam? = nil
    @State private var addingExam = false

    private var shown: [Notebook] {
        store.notebooks.filter { nb in
            (folder == nil || (folder == "★" ? nb.pinned : nb.folder == folder)) &&
            (tag == nil || nb.tags.contains(tag!)) &&
            (query.isEmpty || store.searchable(nb).localizedCaseInsensitiveContains(query))
        }.sorted { ($0.pinned ? 1 : 0, $0.updated) > ($1.pinned ? 1 : 0, $1.updated) }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 ? "Late night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if query.isEmpty {
                        header.entrance(appeared, order: 0)
                        focusCard.entrance(appeared, order: 1)
                        studyRow.entrance(appeared, order: 1)
                        if store.notebooks.count > 1 { recents.entrance(appeared, order: 2) }
                    }
                    library.entrance(appeared, order: 3)
                }
                .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 60)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { appeared = true } }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search notes, handwriting, formulas")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showAISettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                    Button { importing = true } label: { Image(systemName: "doc.badge.plus") }.accessibilityLabel("Import PDF")
                    Menu {
                        Button { showNew = true } label: { Label("Notebook", systemImage: "book.closed") }
                        Button { newSheet() } label: { Label("Quick page", systemImage: "doc") }
                        Button { newBoard() } label: { Label("Whiteboard", systemImage: "rectangle.on.rectangle.angled") }
                        Divider()
                        Button { folderName = ""; makingFolder = true } label: { Label("Folder", systemImage: "folder.badge.plus") }
                    } label: { Image(systemName: "plus") } primaryAction: { showNew = true }
                    .accessibilityLabel("New")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let nb = store.notebooks.first(where: { $0.id == id }) {
                    LockGate(nb: nb) {
                        if nb.isBoard { BoardView(notebook: nb) } else { NotebookView(notebook: nb) }
                    }
                }
            }
            .sheet(isPresented: $showNew) {
                NewNotebookSheet(defaultFolder: (folder == nil || folder == "★") ? "" : folder!) { nb in path.append(nb.id) }
            }
            .sheet(isPresented: $showAISettings) { SettingsSheet() }
            .sheet(item: $coverFor) { nb in CoverPicker(nb: nb) { store.save($0) } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                let f = (folder == nil || folder == "★") ? "" : folder!
                let made = urls.compactMap { store.importPDF(from: $0, folder: f) }
                Haptic.success()
                if made.count == 1 { path.append(made[0].id) }
            }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Save") { if var nb = renaming { nb.title = newTitle; store.save(nb) }; renaming = nil }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .alert("New folder for “\(moving?.title ?? "")”", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
                TextField("Folder name", text: $newFolder)
                Button("Move") {
                    if var nb = moving { nb.folder = Store.cleanFolder(newFolder); store.save(nb); Haptic.success() }
                    moving = nil
                }
                Button("Cancel", role: .cancel) { moving = nil }
            } message: { Text("Use / for a folder inside a folder, like Uni/Physics.") }
            .alert("New folder", isPresented: $makingFolder) {
                TextField("Name", text: $folderName)
                Button("Create") {
                    let inside = (folder == nil || folder == "★") ? "" : folder! + "/"
                    let f = Store.cleanFolder(inside + folderName)
                    store.makeFolder(f); if !f.isEmpty { withAnimation(.snappy) { folder = f } }; Haptic.success()
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text((folder == nil || folder == "★") ? "On the home screen" : "Inside \(folder!)") }
            .alert("Rename folder", isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })) {
                TextField("Name", text: $folderName)
                Button("Save") {
                    if let old = renamingFolder {
                        let parent = old.split(separator: "/").dropLast().joined(separator: "/")
                        let new = Store.cleanFolder(parent + "/" + folderName.replacingOccurrences(of: "/", with: "-"))
                        store.renameFolder(old, to: new)
                        if folder == old { folder = new }
                    }
                    renamingFolder = nil
                }
                Button("Cancel", role: .cancel) { renamingFolder = nil }
            }
            .sheet(item: $tagsFor) { nb in TagSheet(nb: nb).presentationDetents([.medium, .large]) }
            .sheet(isPresented: $reviewing) { CardReview() }
            .sheet(isPresented: $addingExam) { ExamEditor() }
            .sheet(item: $editingExam) { e in ExamEditor(exam: e) }
            // page links in other notebooks
            .onReceive(NotificationCenter.default.publisher(for: Nav.open)) { n in
                if let id = n.userInfo?["nb"] as? UUID { path.append(id) }
            }
            // widgets & shortcuts: kvanta://continue · kvanta://page · kvanta://journal · kvanta://cards
            .onOpenURL { url in
                switch url.host {
                case "continue": if let id = store.notebooks.max(by: { $0.updated < $1.updated })?.id, path.last != id { path = [id] }
                case "page": path = []; newSheet()
                case "journal": path = []; openJournal()
                case "cards": reviewing = true
                case "board": path = []; newBoard()
                default: break
                }
            }
            .onAppear {
                // after a restart, go straight back into the notebook that was open
                guard path.isEmpty, !ProcessInfo.processInfo.arguments.contains("-demo"),
                      let s = UserDefaults.standard.string(forKey: "open.nb"), let id = UUID(uuidString: s),
                      store.notebooks.contains(where: { $0.id == id }) else { return }
                path = [id]
            }
            .onChange(of: path) { _, p in UserDefaults.standard.set(p.last?.uuidString, forKey: "open.nb") }
            #if DEBUG
            .onAppear(perform: debugSeed)
            #endif
        }
    }

    /// Opens the journal on today's entry, creating the journal or the entry if needed.
    private func openJournal() {
        var j = store.notebooks.first(where: \.journal) ?? {
            var n = store.create(title: "Journal", folder: "", subject: .free, template: .journal)
            n.journal = true; n.cover = "sand"; n.pages[0].date = Date(); return n
        }()
        if let last = j.pages.last, let d = last.date, Calendar.current.isDateInToday(d) {
            // already have today's page
        } else {
            var p = Page(); p.date = Date(); j.pages.append(p)
        }
        store.save(j)
        Haptic.tap()
        path.append(j.id)
    }

    // MARK: sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image("Logo").resizable().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7))
                Text("Kvanta").font(.system(size: 17, weight: .bold, design: .serif))
            }
            .padding(.bottom, 10)
            Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).textCase(.uppercase)
            HStack(alignment: .firstTextBaseline) {
                Text(greeting).font(.system(size: 34, weight: .bold, design: .serif))
                Spacer()
                Button { openJournal() } label: { Label("Today's journal", systemImage: "book.pages") }
                    .chip(true).buttonStyle(PressStyle())
            }
        }
    }

    private var focusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle().fill(Color.quanta).frame(width: 8, height: 8)
                Text("Focus").font(.headline)
                Spacer()
                let open = store.todos.filter { !$0.done }.count
                Text(store.todos.isEmpty ? "" : "\(open) left").font(.subheadline).foregroundStyle(.secondary)
                if store.todos.contains(where: \.done) {
                    Button("Clear done") { withAnimation { store.clearDoneTodos() }; Haptic.tap() }
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(store.todos) { t in
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.snappy) { store.toggleTodo(t) }
                        t.done ? Haptic.tap() : Haptic.success()
                    } label: {
                        Image(systemName: t.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(t.done ? Color.quanta : Color.primary.opacity(0.35))
                            .contentTransition(.symbolEffect(.replace))
                    }.buttonStyle(.plain)
                    Text(t.text).strikethrough(t.done).foregroundStyle(t.done ? .secondary : .primary)
                    Spacer()
                }
                .contextMenu { Button(role: .destructive) { withAnimation { store.removeTodo(t) } } label: { Label("Delete", systemImage: "trash") } }
            }
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary).frame(width: 22)
                TextField(store.todos.isEmpty ? "What do you want to focus on today?" : "Add a task", text: $newTodo)
                    .focused($todoFocus)
                    .submitLabel(.done)
                    .onSubmit {
                        withAnimation(.snappy) { store.addTodo(newTodo) }
                        if !newTodo.isEmpty { Haptic.tap() }
                        newTodo = ""
                    }
            }
        }
        .padding(18)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continue").font(.title3.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(store.notebooks.sorted { $0.updated > $1.updated }.prefix(8)) { nb in
                        NavigationLink(value: nb.id) {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverView(nb: nb, compact: true).frame(width: 110).zoomSource(nb.id, ns)
                                Text(nb.updated, format: .relative(presentation: .named))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(width: 110)
                        }
                        .buttonStyle(PressStyle())
                        .contextMenu { menu(nb) }
                    }
                }
                .padding(.vertical, 8).padding(.horizontal, 2)
            }
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(query.isEmpty ? "Library" : "Results").font(.title3.weight(.semibold))
            if query.isEmpty { folderBar }
            if shown.isEmpty { empty } else { grid }
        }
    }

    private var inFolder: String? { (folder == nil || folder == "★") ? nil : folder }

    private var folderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let f = inFolder {
                        let parent = f.split(separator: "/").dropLast().joined(separator: "/")
                        Button { withAnimation(.snappy) { folder = parent.isEmpty ? nil : parent }; Haptic.select() } label: {
                            Label(parent.isEmpty ? "All" : String(parent.split(separator: "/").last!), systemImage: "chevron.left")
                        }.chip(false)
                        .dropDestination(for: String.self) { ids, _ in drop(ids, into: parent) }
                        Label(String(f.split(separator: "/").last!), systemImage: "folder.fill").chip(true)
                            .contextMenu { folderMenu(f) }
                        ForEach(store.subfolders(of: f), id: \.self) { folderChip($0) }
                    } else {
                        Button("All") { withAnimation(.snappy) { folder = nil }; Haptic.select() }.chip(folder == nil)
                        Button { withAnimation(.snappy) { folder = "★" }; Haptic.select() } label: { Label("Pinned", systemImage: "pin") }.chip(folder == "★")
                        ForEach(store.subfolders(of: ""), id: \.self) { folderChip($0) }
                    }
                    Button { folderName = ""; makingFolder = true } label: { Image(systemName: "folder.badge.plus") }
                        .chip(false).accessibilityLabel("New folder")
                }
                .buttonStyle(.plain)
            }
            if !store.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.tags, id: \.self) { t in
                            Button { withAnimation(.snappy) { tag = tag == t ? nil : t }; Haptic.select() } label: {
                                HStack(spacing: 6) { Circle().fill(TagColor.of(t)).frame(width: 8, height: 8); Text(t) }
                            }.chip(tag == t)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func folderChip(_ f: String) -> some View {
        let n = store.notebooks.filter { $0.folder == f || $0.folder.hasPrefix(f + "/") }.count
        return Button { withAnimation(.snappy) { folder = f }; Haptic.select() } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(String(f.split(separator: "/").last ?? ""))
                if n > 0 { Text("\(n)").foregroundStyle(.secondary).monospacedDigit() }
            }
        }
        .chip(false)
        .dropDestination(for: String.self) { ids, _ in drop(ids, into: f) }   // drag a notebook onto a folder
        .contextMenu { folderMenu(f) }
    }

    @ViewBuilder private func folderMenu(_ f: String) -> some View {
        Button { folderName = String(f.split(separator: "/").last ?? ""); renamingFolder = f } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) {
            withAnimation { store.deleteFolder(f) }
            if let cur = folder, cur == f || cur.hasPrefix(f + "/") { folder = nil }
            Haptic.warn()
        } label: { Label("Delete folder (keeps notebooks)", systemImage: "folder.badge.minus") }
    }

    private func drop(_ ids: [String], into f: String) -> Bool {
        var moved = false
        for s in ids {
            guard let id = UUID(uuidString: s), var nb = store.notebooks.first(where: { $0.id == id }), nb.folder != f else { continue }
            nb.folder = f; withAnimation(.snappy) { store.save(nb) }; moved = true
        }
        if moved { Haptic.success() }
        return moved
    }

    private func newSheet() {
        let title = "Page · " + Date().formatted(.dateTime.day().month(.abbreviated))
        var n = store.create(title: title, folder: inFolder ?? "", subject: .free, template: .lined)
        n.form = "sheet"; n.mode = .notes; store.save(n)
        Haptic.tap(); path.append(n.id)
    }

    private func newBoard() {
        var n = store.create(title: "Whiteboard", folder: inFolder ?? "", subject: .free, template: .blank)
        n.form = "board"; store.save(n)
        Haptic.tap(); path.append(n.id)
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 22)], spacing: 26) {
            ForEach(shown) { nb in
                NavigationLink(value: nb.id) { NotebookCard(nb: nb, query: query).zoomSource(nb.id, ns) }
                    .buttonStyle(PressStyle())
                    .draggable(nb.id.uuidString)   // drop onto a folder chip to move it
                    .contextMenu { menu(nb) }
            }
        }
    }

    // MARK: study row: flashcards · exams · this week

    private var studyRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                Button { reviewing = true } label: {
                    studyCard(icon: "rectangle.on.rectangle", title: "Flashcards",
                              big: cards.cards.isEmpty ? "–" : "\(cards.due.count)",
                              small: cards.cards.isEmpty ? "Make one with the box tool" : (cards.due.isEmpty ? "All done today" : "due now · \(cards.cards.count) total"),
                              tint: cards.due.isEmpty ? .secondary : Color.quanta)
                }.buttonStyle(PressStyle())
                ForEach(study.upcoming.prefix(3)) { e in
                    Button { if !e.tag.isEmpty { withAnimation(.snappy) { tag = e.tag; folder = nil } }; Haptic.select() } label: {
                        studyCard(icon: "graduationcap", title: e.name, big: e.daysLeft == 0 ? "Today" : "\(e.daysLeft)",
                                  small: e.daysLeft == 0 ? "Good luck!" : "day\(e.daysLeft == 1 ? "" : "s") left" + (e.tag.isEmpty ? "" : " · \(e.tag)"),
                                  tint: e.daysLeft <= 3 ? .red : .primary)
                    }
                    .buttonStyle(PressStyle())
                    .contextMenu { Button { editingExam = e } label: { Label("Edit", systemImage: "pencil") } }
                }
                Button { addingExam = true } label: {
                    studyCard(icon: "plus", title: "Exam", big: "+", small: "Add a countdown", tint: .secondary)
                }.buttonStyle(PressStyle())
                let week = study.week(store.notebooks)
                if !week.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("This week", systemImage: "timer").font(.subheadline.weight(.semibold))
                        ForEach(week.prefix(4), id: \.0) { t, m in
                            HStack(spacing: 6) {
                                Circle().fill(t == "Other" ? Color.secondary : TagColor.of(t)).frame(width: 7, height: 7)
                                Text(t).font(.caption).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(m >= 60 ? String(format: "%.1f h", m / 60) : "\(Int(m)) min").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(14).frame(width: 190, height: 116, alignment: .topLeading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private func studyCard(icon: String, title: String, big: String, small: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Text(big).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(tint)
            Text(small).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(14).frame(width: 160, height: 116, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private func menu(_ nb: Notebook) -> some View {
        Button { var n = nb; n.pinned.toggle(); store.save(n); Haptic.tap() } label: {
            Label(nb.pinned ? "Unpin" : "Pin", systemImage: nb.pinned ? "pin.slash" : "pin")
        }
        Button { coverFor = nb } label: { Label("Change cover", systemImage: "book.closed") }
        Button { newTitle = nb.title; renaming = nb } label: { Label("Rename", systemImage: "pencil") }
        Menu {
            Button { var n = nb; n.folder = ""; store.save(n) } label: { Label("No folder", systemImage: nb.folder.isEmpty ? "checkmark" : "tray") }
            ForEach(store.folders, id: \.self) { f in
                Button { var n = nb; n.folder = f; store.save(n); Haptic.tap() } label: {
                    Label(f.replacingOccurrences(of: "/", with: " › "), systemImage: nb.folder == f ? "checkmark" : "folder")
                }
            }
            Divider()
            Button { newFolder = ""; moving = nb } label: { Label("New folder…", systemImage: "folder.badge.plus") }
        } label: { Label("Move to folder", systemImage: "folder") }
        Button { tagsFor = nb } label: { Label("Tags", systemImage: "tag") }
        Button {
            FaceLock.authenticate(nb.secured ? "Unlock \(nb.title)" : "Lock \(nb.title)") { ok in
                guard ok else { return }
                var n = nb; n.secured.toggle(); store.save(n); Haptic.success()
            }
        } label: { Label(nb.secured ? "Remove Face ID lock" : "Lock with Face ID", systemImage: nb.secured ? "lock.open" : "lock") }
        Button { store.duplicate(nb) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Divider()
        Button(role: .destructive) { withAnimation { store.delete(nb) }; Haptic.warn() } label: { Label("Delete", systemImage: "trash") }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 40, weight: .light))
            Text(query.isEmpty ? "No notebooks here yet" : "Nothing matches “\(query)”").font(.headline)
            if query.isEmpty {
                HStack {
                    Button("New notebook") { showNew = true }.chip(true)
                    Button("Import PDF") { importing = true }.chip(false)
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 50)
        .foregroundStyle(.secondary)
    }

    #if DEBUG
    private func debugSeed() {
        let a = ProcessInfo.processInfo.arguments
        guard a.contains("-demo"), path.isEmpty else { return }
        var nb = store.notebooks.first { $0.title == "Mechanics demo" } ?? store.create(title: "Mechanics demo", folder: "Physics", subject: .mechanics, template: .grid)
        if nb.pages[0].items.isEmpty {
            nb.pages[0].items = [
                PageItem(kind: .text, text: "Projectile problem — find max height", x: 0.06, y: 0.04, width: 0.8),
                PageItem(kind: .formula, text: "v² = u² + 2as", x: 0.08, y: 0.12),
                PageItem(kind: .formula, text: "Eₖ = ½mv²", x: 0.08, y: 0.2),
            ]
        }
        if !nb.pages[0].items.contains(where: { $0.kind == .graph }) {
            var g = PageItem(kind: .graph, text: "x^2 - 4\n3sin x\n1/x", x: 0.08, y: 0.32, width: 0.7)
            g.yMin = -6; g.yMax = 6
            nb.pages[0].items.append(g)
        }
        nb.cover = "quanta"
        if nb.pages.count == 1 {
            for t in [PaperTemplate.problems, .cartesian, .lab, .twoColumn, .polar, .formulaSheet] { var p = Page(); p.template = t; nb.pages.append(p) }
        }
        store.save(nb)
        if a.contains("-new") { showNew = true }
        if a.contains("-mathtest") { MathSelfTest.run() }
        if a.contains("-review") { CardStore.shared.add(image: nil, front: "What is Newton's second law?", back: "F = ma", notebook: nil); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { reviewing = true } }
        if a.contains("-examtest") { StudyStore.shared.exams = [Exam(name: "Physics final", date: Date().addingTimeInterval(86400 * 9), tag: "Physics")]; StudyStore.shared.log[StudyStore.day(Date())] = [store.notebooks.first?.id.uuidString ?? "": 75] }
        if a.contains("-board") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { newBoard() } }
        if a.contains("-sheet") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { newSheet() } }
        if a.contains("-tagtest") {
            for (i, n) in store.notebooks.prefix(4).enumerated() { var x = n; x.tags = i % 2 == 0 ? ["Exam", "Maths"] : ["Physics"]; if i == 1 { x.folder = "Physics/Mechanics" }; store.save(x) }
            if a.contains("-infolder") { folder = "Physics" }
        }
        if a.contains("-hangtest") { HangWatch.shared.start(); DispatchQueue.main.asyncAfter(deadline: .now() + 2) { HangWatch.shared.doing = "hang test"; Thread.sleep(forTimeInterval: 3.2); HangWatch.shared.doing = "idle" } }
        if a.contains("-inktest") { let r = InkRecognizer.selfTest(); try? r.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("ink.txt"), atomically: true, encoding: .utf8) }
        if a.contains("-settings") { showAISettings = true }
        if a.contains("-journal") { openJournal(); return }
        if a.contains("-backuptest") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bk", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            Backup.shared.setFolder(dir); Backup.shared.run(force: true)
        }
        if a.contains("-synctest") {
            Sync.shared.server = "http://localhost:5020"
            Task {
                var log = ""
                do { try await Sync.shared.login(password: "kvanta-dev"); log += "login ok\n" } catch { log += "login failed: \(error.localizedDescription)\n" }
                Sync.shared.run(store, quiet: false)
                while Sync.shared.busy { try? await Task.sleep(for: .milliseconds(300)) }
                log += "status: \(Sync.shared.status ?? "-")\nnotebooks: \(store.notebooks.map(\.title).sorted().joined(separator: ", "))\ntodos: \(store.todos.map(\.text).joined(separator: " | "))\n"
                try? log.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("sync.txt"), atomically: true, encoding: .utf8)
            }
        }
        if a.contains("-restoretest") {
            let n = Backup.shared.restore(from: FileManager.default.temporaryDirectory.appendingPathComponent("bk"), store: store, includeDeleted: true)
            try? "restored \(n), now \(store.notebooks.count)".write(to: FileManager.default.temporaryDirectory.appendingPathComponent("restore.txt"), atomically: true, encoding: .utf8)
        }
        if store.notebooks.count < 4 {
            for (t, f, s, c) in [("Calculus II", "Maths", Subject.calculus, "navy"), ("Electromagnetism", "Physics", .em, "ink"), ("Linear Algebra", "Maths", .linear, "forest"), ("Lab notes", "", .free, "sand")] {
                var n = store.create(title: t, folder: f, subject: s, template: .grid); n.cover = c; store.save(n)
            }
        }
        if store.todos.isEmpty {
            ["Finish SUVAT problem set", "Review Maxwell's equations", "Practise integration by parts"].forEach(store.addTodo)
            store.toggleTodo(store.todos[2])
        }
        if a.contains("-open") { let id = nb.id; DispatchQueue.main.asyncAfter(deadline: .now() + (a.contains("-slow") ? 2.5 : 0.1)) { path.append(id) } }
    }
    #endif
}

/// Gentle press-down scale for tappable cards.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

struct NotebookCard: View {
    @EnvironmentObject var store: Store
    let nb: Notebook
    var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if nb.isSheet || nb.isBoard {
                    Image(uiImage: store.thumbnail(nb) ?? UIImage()).resizable()
                        .aspectRatio(nb.isBoard ? 4.0 / 3 : 1 / 1.4142, contentMode: .fit)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12)))
                        .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
                        .overlay(alignment: .bottomLeading) {
                            Image(systemName: nb.isBoard ? "rectangle.on.rectangle.angled" : "doc")
                                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(7)
                        }
                } else { CoverView(nb: nb) }
            }
                .blur(radius: nb.secured ? 10 : 0)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { if nb.secured { Image(systemName: "lock.fill").font(.title2).foregroundStyle(.white).shadow(radius: 4) } }
                .overlay(alignment: .topTrailing) {
                    if nb.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 10, weight: .bold)).padding(6)
                            .foregroundStyle(.white).background(Color.quanta, in: Circle()).padding(7)
                    }
                }
            Text(nb.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            if !query.isEmpty, let i = store.firstMatch(nb, query) {
                Text("Found on page \(i + 1)").font(.caption.weight(.medium)).foregroundStyle(Color.quanta)
            } else {
                HStack(spacing: 4) {
                    Text(nb.folder.isEmpty ? (nb.mode == .science && nb.subject != .free ? nb.subject.title : nb.mode.title) : nb.folder)
                    Text("·")
                    Text(nb.isBoard ? "Whiteboard" : nb.isSheet ? "Page" : "\(nb.pages.count) p")
                    ForEach(nb.tags.prefix(3), id: \.self) { t in Circle().fill(TagColor.of(t)).frame(width: 7, height: 7) }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct NewNotebookSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let defaultFolder: String
    let onCreate: (Notebook) -> Void
    @State private var title = ""
    @State private var folder = ""
    @State private var subject: Subject = .free
    @State private var mode: NotebookMode = .science
    @State private var template: PaperTemplate = .grid
    @State private var cover = "ink"

    private var preview: Notebook {
        var n = Notebook(title: title.isEmpty ? "Untitled" : title, subject: subject, template: template); n.cover = cover; return n
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 18) {
                        CoverView(nb: preview, compact: true).frame(width: 96)
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Title", text: $title).font(.title3.weight(.semibold))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(CoverStyle.all) { st in
                                        Button { cover = st.id; Haptic.select() } label: {
                                            Circle().fill(st.bg).frame(width: 28, height: 28)
                                                .overlay(Circle().stroke(Color.primary.opacity(0.2)))
                                                .overlay(Circle().stroke(Color.primary, lineWidth: 2).padding(-4).opacity(cover == st.id ? 1 : 0))
                                        }.buttonStyle(.plain).padding(4)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Folder") {
                    TextField("None", text: $folder)
                    if !store.folders.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack { ForEach(store.folders, id: \.self) { f in Button(f) { folder = f }.chip(folder == f) } }
                        }.buttonStyle(.plain)
                    }
                }
                Section("Mode") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(NotebookMode.allCases) { m in
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { mode = m; template = m.defaultTemplate }
                                Haptic.select()
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: m.icon).font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(m == .science && mode == m ? Color.quanta : .primary)
                                    Text(m.title).font(.subheadline.weight(.semibold))
                                    Text(m.blurb).font(.caption2).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(Color.primary.opacity(mode == m ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary, lineWidth: mode == m ? 2 : 0))
                            }
                            .buttonStyle(KeyStyle())
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section("Template") {
                    TemplatePicker(selection: $template).padding(.vertical, 6)
                }
            }
            .navigationTitle("New notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        var nb = store.create(title: title, folder: folder.trimmingCharacters(in: .whitespaces), subject: subject, template: template)
                        nb.cover = cover
                        nb.mode = mode
                        if template == .journal || mode == .journal { nb.journal = true; nb.pages[0].date = Date() }
                        store.save(nb)
                        Haptic.success()
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onCreate(nb) }
                    }.bold()
                }
            }
            .onAppear { folder = defaultFolder }
        }
    }
}

extension View {
    /// iOS 18+: the notebook grows out of its cover (falls back to a push on 17).
    @ViewBuilder func zoomSource(_ id: UUID, _ ns: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }
    @ViewBuilder func zoomDestination(_ id: UUID, _ ns: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
    /// Fades and lifts content in, staggered by `order`, the first time it appears.
    func entrance(_ shown: Bool, order: Int) -> some View {
        self.opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(Double(order) * 0.06), value: shown)
    }
}

/// Launch: the logo pops, the quantum dot glows, then it lifts away into the app.
struct Splash: View {
    @State private var phase = 0
    let done: () -> Void
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 14) {
                Image("Logo").resizable().frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color.quanta.opacity(phase >= 1 ? 0.35 : 0), radius: 24)
                    .scaleEffect(phase == 0 ? 0.7 : (phase == 1 ? 1 : 1.08))
                Text("Kvanta").font(.system(size: 26, weight: .semibold, design: .serif))
                    .opacity(phase >= 1 ? 1 : 0).offset(y: phase >= 1 ? 0 : 8)
            }
            .opacity(phase == 2 ? 0 : 1)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { phase = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                withAnimation(.easeIn(duration: 0.28)) { phase = 2 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { done() }
            }
        }
    }
}


/// Stable colour per tag name.
enum TagColor {
    static let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .red, .indigo, .brown, .mint]
    static func of(_ t: String) -> Color {
        let h = t.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palette[Int(h % UInt32(palette.count))]
    }
}

/// Pick a notebook's tags, or make new ones.
struct TagSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let nb: Notebook
    @State private var picked: Set<String> = []
    @State private var newTag = ""

    private var all: [String] { Array(Set(store.tags).union(picked)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New tag, like Maths or Exam", text: $newTag).submitLabel(.done).onSubmit(add)
                        Button("Add", action: add).disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    if all.isEmpty { Text("No tags yet").foregroundStyle(.secondary) }
                    ForEach(all, id: \.self) { t in
                        Button {
                            if picked.contains(t) { picked.remove(t) } else { picked.insert(t) }
                            Haptic.select()
                        } label: {
                            HStack {
                                Circle().fill(TagColor.of(t)).frame(width: 12, height: 12)
                                Text(t).foregroundStyle(.primary)
                                Spacer()
                                if picked.contains(t) { Image(systemName: "checkmark").foregroundStyle(Color.quanta) }
                            }
                        }
                    }
                } footer: { Text("A notebook can have several tags. Filter by them on the home screen.") }
            }
            .navigationTitle("Tags · \(nb.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if var n = store.notebooks.first(where: { $0.id == nb.id }) { n.tags = all.filter(picked.contains); store.save(n) }
                        Haptic.success(); dismiss()
                    }.bold()
                }
            }
            .onAppear { picked = Set(nb.tags) }
        }
    }

    private func add() {
        let t = newTag.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let existing = all.first { $0.caseInsensitiveCompare(t) == .orderedSame }
        picked.insert(existing ?? String(t.prefix(30)))
        newTag = ""; Haptic.tap()
    }
}



/// Asks for Face ID (or the passcode) before showing a locked notebook.
struct LockGate<Content: View>: View {
    let nb: Notebook
    @ViewBuilder let content: () -> Content
    @State private var open = false

    var body: some View {
        if !nb.secured || open { content() }
        else {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 44))
                Text(nb.title).font(.title2.weight(.semibold))
                Button("Unlock") { ask() }.buttonStyle(.borderedProminent).tint(Color.ink).foregroundStyle(Color.inkText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear(perform: ask)
        }
    }
    private func ask() { FaceLock.authenticate("Open \(nb.title)") { ok in if ok { withAnimation(.snappy) { open = true } } } }

}

enum FaceLock {
    static func authenticate(_ reason: String, done: @escaping (Bool) -> Void) {
        let c = LAContext()
        var err: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { done(true); return }   // no passcode set: nothing to check against
        c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }
}
