import SwiftUI

/// Share a notebook (or some pages) as PDF or images: WhatsApp, AirDrop, Mail, Files, Print…
struct ExportSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let nb: Notebook
    let current: Int

    enum Scope: String, CaseIterable { case page = "This page", all = "All pages", pick = "Choose" }
    enum Format: String, CaseIterable { case pdf = "PDF", image = "Images" }

    @State private var scope: Scope = .all
    @State private var format: Format = .pdf
    @State private var paper = true
    @State private var picked = Set<UUID>()
    @State private var busy = false
    @State private var files: [URL] = []
    @State private var sharing = false

    private var pages: [Page] {
        switch scope {
        case .page: return nb.pages.indices.contains(current) ? [nb.pages[current]] : []
        case .all: return nb.pages
        case .pick: return nb.pages.filter { picked.contains($0.id) }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Pages", selection: $scope.animation(.snappy)) {
                        ForEach(Scope.allCases, id: \.self) { Text($0 == .all ? "All \(nb.pages.count)" : $0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if scope == .pick { pickGrid }
                }
                Section {
                    Picker("Format", selection: $format) {
                        Label("PDF", systemImage: "doc.richtext").tag(Format.pdf)
                        Label("Images", systemImage: "photo").tag(Format.image)
                    }
                    Toggle("Paper lines and grid", isOn: $paper)
                } footer: {
                    Text(format == .pdf ? "One PDF with \(pages.count) page\(pages.count == 1 ? "" : "s"). Works with WhatsApp, AirDrop, Mail, Files and Print."
                                        : "\(pages.count) picture\(pages.count == 1 ? "" : "s"), good for sending one page in a chat.")
                }
                Section {
                    Button { share() } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Label(busy ? "Preparing…" : "Share", systemImage: "square.and.arrow.up").font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(pages.isEmpty || busy)
                }
            }
            .navigationTitle("Share \(nb.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $sharing, onDismiss: { files = [] }) { ShareSheet(items: files).ignoresSafeArea() }
            .onAppear { picked = nb.pages.indices.contains(current) ? [nb.pages[current].id] : [] }
        }
        .presentationDetents([.medium, .large])
    }

    private var pickGrid: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                    let on = picked.contains(p.id)
                    Button {
                        if on { picked.remove(p.id) } else { picked.insert(p.id) }
                        Haptic.select()
                    } label: {
                        VStack(spacing: 4) {
                            Image(uiImage: store.pageThumbnail(nb, page: p)).resizable().scaledToFit()
                                .frame(height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.quanta : Color.primary.opacity(0.15), lineWidth: on ? 3 : 1))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(on ? Color.quanta : .secondary).background(Circle().fill(.white)).padding(5)
                                }
                            Text("\(i + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func share() {
        busy = true
        let pages = pages
        // let the spinner draw before the (main-thread) rendering starts
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            HangWatch.shared.doing = "export \(pages.count) pages"
            defer { HangWatch.shared.doing = "idle" }
            let suffix = scope == .page ? " p\(current + 1)" : scope == .pick ? " (\(pages.count) pages)" : ""
            files = format == .pdf ? (store.exportPDF(nb, pages: pages, paper: paper, suffix: suffix).map { [$0] } ?? [])
                                   : store.exportImages(nb, pages: pages, paper: paper)
            busy = false
            if files.isEmpty { Haptic.warn() } else { Haptic.success(); sharing = true }
        }
    }
}
