import SwiftUI

/// Overview of every page: jump, reorder, duplicate, bookmark, delete.
struct PageSorter: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @Binding var nb: Notebook
    let current: Int
    let onJump: (Int) -> Void
    let onChange: () -> Void
    @State private var bookmarksOnly = false

    private var indices: [Int] { nb.pages.indices.filter { !bookmarksOnly || nb.pages[$0].bookmarked } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if indices.isEmpty {
                    Text("No bookmarked pages").foregroundStyle(.secondary).padding(.top, 60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16)], spacing: 20) {
                    ForEach(indices, id: \.self) { i in
                        let p = nb.pages[i]
                        Button { onJump(i) } label: {
                            VStack(spacing: 6) {
                                Image(uiImage: store.pageThumbnail(nb, page: p))
                                    .resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(i == current ? Color.primary : Color.primary.opacity(0.15), lineWidth: i == current ? 2 : 1))
                                    .overlay(alignment: .topTrailing) {
                                        if p.bookmarked { Image(systemName: "bookmark.fill").font(.caption).padding(6) }
                                    }
                                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { nb.pages[i].bookmarked.toggle(); onChange() } label: {
                                Label(p.bookmarked ? "Remove bookmark" : "Bookmark", systemImage: "bookmark")
                            }
                            Button { duplicate(i) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button { insertBlank(after: i) } label: { Label("Insert blank page after", systemImage: "doc.badge.plus") }
                            Button { move(i, -1) } label: { Label("Move earlier", systemImage: "arrow.left") }.disabled(i == 0)
                            Button { move(i, 1) } label: { Label("Move later", systemImage: "arrow.right") }.disabled(i == nb.pages.count - 1)
                            Divider()
                            Button(role: .destructive) { delete(i) } label: { Label("Delete", systemImage: "trash") }.disabled(nb.pages.count < 2)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle(nb.pages.count == 1 ? "1 page" : "\(nb.pages.count) pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { bookmarksOnly.toggle() } label: { Image(systemName: bookmarksOnly ? "bookmark.fill" : "bookmark") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold() }
            }
        }
    }

    private func duplicate(_ i: Int) {
        var copy = nb.pages[i]
        let old = copy
        copy.id = UUID()
        copy.items = copy.items.map { var it = $0; it.id = UUID(); return it }
        let d = store.drawing(nb, page: old)
        nb.pages.insert(copy, at: i + 1)
        try? d.dataRepresentation().write(to: store.dir(nb.id).appendingPathComponent("\(copy.id).drawing"))
        onChange()
    }

    private func insertBlank(after i: Int) { nb.pages.insert(Page(), at: i + 1); onChange() }

    private func move(_ i: Int, _ d: Int) {
        let j = i + d
        guard nb.pages.indices.contains(j) else { return }
        nb.pages.swapAt(i, j)
        onChange()
    }

    private func delete(_ i: Int) {
        guard nb.pages.count > 1 else { return }
        let p = nb.pages.remove(at: i)
        store.deletePageFiles(nb, page: p)
        onChange()
    }
}
