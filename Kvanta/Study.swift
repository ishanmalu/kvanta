import SwiftUI

// MARK: flashcards (spaced repetition)

struct Card: Codable, Identifiable, Equatable {
    var id = UUID()
    var image: String?          // picture of what you selected
    var front: String = ""      // typed front (read from the ink)
    var back: String = ""
    var notebook: UUID?
    var level = 0               // 0…6: how well you know it
    var due = Date()
    var created = Date()
}

@MainActor
final class CardStore: ObservableObject {
    static let shared = CardStore()
    @Published private(set) var cards: [Card] = []
    /// Days until the next review for each level.
    static let intervals: [Double] = [0, 1, 3, 7, 14, 30, 60]

    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("cards", isDirectory: true)
    private var file: URL { dir.appendingPathComponent("cards.json") }

    init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode([Card].self, from: d) { cards = c }
    }
    private func save() { if let d = try? JSONEncoder().encode(cards) { try? d.write(to: file, options: .atomic) } }

    var due: [Card] { cards.filter { $0.due <= Date() }.sorted { $0.due < $1.due } }

    func add(image: UIImage?, front: String, back: String, notebook: UUID?) {
        var c = Card(front: front, back: back, notebook: notebook)
        if let image, let png = image.pngData() {
            let name = "\(c.id.uuidString).png"
            try? png.write(to: dir.appendingPathComponent(name))
            c.image = name
        }
        cards.append(c); save()
    }
    func image(_ c: Card) -> UIImage? { c.image.flatMap { UIImage(contentsOfFile: dir.appendingPathComponent($0).path) } }

    enum Grade { case again, good, easy }
    func grade(_ c: Card, _ g: Grade) {
        guard let i = cards.firstIndex(where: { $0.id == c.id }) else { return }
        var x = cards[i]
        switch g {
        case .again: x.level = 0; x.due = Date().addingTimeInterval(60)          // back in this session
        case .good: x.level = min(6, x.level + 1)
        case .easy: x.level = min(6, x.level + 2)
        }
        if g != .again { x.due = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Self.intervals[x.level] * 86400 + 3600 * 4) }
        cards[i] = x; save()
    }
    func update(_ c: Card) { if let i = cards.firstIndex(where: { $0.id == c.id }) { cards[i] = c; save() } }
    func delete(_ c: Card) {
        if let f = c.image { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        cards.removeAll { $0.id == c.id }; save()
    }
}

/// Make a card from a selection: the picture is the front, you type the answer on the back.
struct CardMaker: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage?
    let read: String
    let notebook: UUID?
    @State private var front = ""
    @State private var back = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Front") {
                    if let image { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180).frame(maxWidth: .infinity) }
                    TextField("Question (optional)", text: $front, axis: .vertical)
                }
                Section("Back") {
                    TextField("Answer", text: $back, axis: .vertical).lineLimit(2...6)
                }
                Section {} footer: { Text("Review due cards from the home screen. Ones you know come back less often.") }
            }
            .navigationTitle("New flashcard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        CardStore.shared.add(image: image, front: front, back: back, notebook: notebook)
                        Haptic.success(); dismiss()
                    }.bold().disabled(back.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { back = read }
        }
    }
}

/// Review the cards that are due, one at a time.
struct CardReview: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store = CardStore.shared
    @State private var queue: [Card] = []
    @State private var shown = false
    @State private var done = 0
    @State private var showAll = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let c = queue.first {
                    Text("\(done + 1) of \(done + queue.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    VStack(spacing: 16) {
                        if let img = store.image(c) { Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 260) }
                        if !c.front.isEmpty { Text(c.front).font(.title2.weight(.semibold)).multilineTextAlignment(.center) }
                        if shown {
                            Divider()
                            Text(c.back.isEmpty ? "(no answer written)" : c.back).font(.title3).multilineTextAlignment(.center)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 560, minHeight: 280)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.primary.opacity(0.1)))
                    .environment(\.colorScheme, .light)
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
                    .onTapGesture { withAnimation(.snappy) { shown = true } }
                    if shown {
                        HStack(spacing: 12) {
                            gradeButton("Again", .again, .red)
                            gradeButton("Good", .good, .blue)
                            gradeButton("Easy", .easy, .green)
                        }
                    } else {
                        Button { withAnimation(.snappy) { shown = true } } label: { Text("Show answer").frame(maxWidth: 260).padding(.vertical, 6) }
                            .buttonStyle(.borderedProminent).tint(Color.ink).foregroundStyle(Color.inkText)
                    }
                } else {
                    ContentUnavailableView(store.cards.isEmpty ? "No flashcards yet" : "All done for today",
                                           systemImage: store.cards.isEmpty ? "rectangle.on.rectangle" : "checkmark.seal",
                                           description: Text(store.cards.isEmpty ? "Select something on a page with the box tool and choose Make flashcard." : "\(done) reviewed. Come back tomorrow."))
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Flashcards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("All cards") { showAll = true } }
            }
            .sheet(isPresented: $showAll) { CardList() }
            .onAppear { queue = store.due }
        }
    }

    private func gradeButton(_ title: String, _ g: CardStore.Grade, _ tint: Color) -> some View {
        Button {
            guard let c = queue.first else { return }
            store.grade(c, g)
            withAnimation(.snappy) {
                queue.removeFirst(); shown = false
                if g == .again, let again = store.cards.first(where: { $0.id == c.id }) { queue.append(again) } else { done += 1 }
            }
            g == .again ? Haptic.warn() : Haptic.tap()
        } label: { Text(title).frame(minWidth: 80).padding(.vertical, 6) }
            .buttonStyle(.bordered).tint(tint)
    }
}

struct CardList: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store = CardStore.shared
    var body: some View {
        NavigationStack {
            List {
                if store.cards.isEmpty { Text("No cards yet").foregroundStyle(.secondary) }
                ForEach(store.cards) { c in
                    HStack(spacing: 12) {
                        if let img = store.image(c) { Image(uiImage: img).resizable().scaledToFit().frame(width: 70, height: 46).background(Color.white) }
                        VStack(alignment: .leading) {
                            Text(c.front.isEmpty ? c.back : c.front).lineLimit(2)
                            Text(c.due <= Date() ? "Due now" : "Next: " + c.due.formatted(.relative(presentation: .named)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions { Button(role: .destructive) { store.delete(c) } label: { Label("Delete", systemImage: "trash") } }
                }
            }
            .navigationTitle("All cards (\(store.cards.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: exams

struct Exam: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var date: Date
    var tag: String = ""        // which notebooks it covers
    var daysLeft: Int { max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: date)).day ?? 0) }
}

@MainActor
final class StudyStore: ObservableObject {
    static let shared = StudyStore()
    @Published var exams: [Exam] = []
    /// "yyyy-MM-dd" → notebook id → minutes
    @Published var log: [String: [String: Double]] = [:]
    // focus timer
    @Published var timerEnd: Date? = nil
    @Published var timerNotebook: UUID? = nil
    @Published var timerStart: Date? = nil

    init() {
        let d = UserDefaults.standard
        if let x = d.data(forKey: "study.exams"), let e = try? JSONDecoder().decode([Exam].self, from: x) { exams = e }
        if let x = d.data(forKey: "study.log"), let l = try? JSONDecoder().decode([String: [String: Double]].self, from: x) { log = l }
    }
    func saveExams() { UserDefaults.standard.set(try? JSONEncoder().encode(exams), forKey: "study.exams") }
    private func saveLog() { UserDefaults.standard.set(try? JSONEncoder().encode(log), forKey: "study.log") }

    var upcoming: [Exam] { exams.filter { $0.date >= Calendar.current.startOfDay(for: Date()) }.sorted { $0.date < $1.date } }

    static func day(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func startTimer(minutes: Double, notebook: UUID) {
        stopTimer()
        timerStart = Date(); timerEnd = Date().addingTimeInterval(minutes * 60); timerNotebook = notebook
    }
    /// Stops the timer and logs the time actually studied.
    func stopTimer() {
        guard let s = timerStart, let nb = timerNotebook else { timerEnd = nil; return }
        let mins = min(Date(), timerEnd ?? Date()).timeIntervalSince(s) / 60
        if mins >= 0.5 { log[Self.day(s), default: [:]][nb.uuidString, default: 0] += mins.rounded(); saveLog() }
        timerStart = nil; timerEnd = nil; timerNotebook = nil
    }

    /// Minutes in the last 7 days per tag (untagged notebooks count as "Other").
    func week(_ notebooks: [Notebook]) -> [(String, Double)] {
        var out: [String: Double] = [:]
        for i in 0..<7 {
            guard let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) else { continue }
            for (nb, m) in log[Self.day(d)] ?? [:] {
                let tags = notebooks.first { $0.id.uuidString == nb }?.tags ?? []
                if tags.isEmpty { out["Other", default: 0] += m } else { for t in tags { out[t, default: 0] += m } }
            }
        }
        return out.sorted { $0.value > $1.value }
    }
}

struct ExamEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var study = StudyStore.shared
    var exam: Exam? = nil
    @State private var name = ""
    @State private var date = Calendar.current.date(byAdding: .day, value: 14, to: Date()) ?? Date()
    @State private var tag = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Exam name, like Physics final", text: $name)
                DatePicker("Date", selection: $date, in: Date()..., displayedComponents: .date)
                Picker("Notebooks with tag", selection: $tag) {
                    Text("None").tag("")
                    ForEach(store.tags, id: \.self) { Text($0).tag($0) }
                }
                if exam != nil {
                    Button("Delete exam", role: .destructive) {
                        study.exams.removeAll { $0.id == exam?.id }; study.saveExams(); dismiss()
                    }
                }
            }
            .navigationTitle(exam == nil ? "Add exam" : "Edit exam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var e = exam ?? Exam(name: "", date: date)
                        e.name = name.trimmingCharacters(in: .whitespaces); e.date = date; e.tag = tag
                        if let i = study.exams.firstIndex(where: { $0.id == e.id }) { study.exams[i] = e } else { study.exams.append(e) }
                        study.saveExams(); Haptic.success(); dismiss()
                    }.bold().disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { if let exam { name = exam.name; date = exam.date; tag = exam.tag } }
        }
    }
}

/// The running focus timer as a small chip (notebook toolbar).
struct TimerChip: View {
    @ObservedObject var study = StudyStore.shared
    var body: some View {
        if let end = study.timerEnd {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, end.timeIntervalSince(ctx.date))
                Button {
                    study.stopTimer(); Haptic.tap()
                } label: {
                    Label(left > 0 ? String(format: "%d:%02d", Int(left) / 60, Int(left) % 60) : "Done!", systemImage: left > 0 ? "timer" : "checkmark")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .glass(Capsule(), tint: left > 0 ? nil : Color.green.opacity(0.4), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Focus timer, tap to stop")
                .onChange(of: left == 0) { _, finished in if finished { Haptic.success() } }
            }
        }
    }
}
