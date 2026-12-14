import SwiftUI
import PhotosUI

enum CoverPattern { case none, grid, lines, dots, diagonal, orbit }

struct CoverStyle: Identifiable {
    let id: String
    let name: String
    let bg: Color
    let fg: Color
    let pattern: CoverPattern

    static let all: [CoverStyle] = [
        CoverStyle(id: "ink", name: "Ink", bg: Color(white: 0.07), fg: .white, pattern: .none),
        CoverStyle(id: "paper", name: "Paper", bg: Color(white: 0.97), fg: .black, pattern: .grid),
        CoverStyle(id: "graphite", name: "Graphite", bg: Color(white: 0.32), fg: .white, pattern: .lines),
        CoverStyle(id: "quanta", name: "Quanta", bg: Color(red: 1.0, green: 0.42, blue: 0.21), fg: .white, pattern: .orbit),
        CoverStyle(id: "navy", name: "Navy", bg: Color(red: 0.10, green: 0.16, blue: 0.30), fg: .white, pattern: .dots),
        CoverStyle(id: "forest", name: "Forest", bg: Color(red: 0.12, green: 0.27, blue: 0.20), fg: .white, pattern: .diagonal),
        CoverStyle(id: "oxblood", name: "Oxblood", bg: Color(red: 0.42, green: 0.10, blue: 0.12), fg: .white, pattern: .none),
        CoverStyle(id: "sand", name: "Sand", bg: Color(red: 0.90, green: 0.85, blue: 0.76), fg: .black, pattern: .lines),
        CoverStyle(id: "sky", name: "Sky", bg: Color(red: 0.62, green: 0.78, blue: 0.92), fg: .black, pattern: .dots),
        CoverStyle(id: "blueprint", name: "Blueprint", bg: Color(red: 0.11, green: 0.31, blue: 0.62), fg: .white, pattern: .grid),
    ]

    static func get(_ id: String) -> CoverStyle { all.first { $0.id == id } ?? all[0] }
}

/// A notebook drawn as a book: spine, pattern, subject mark and title.
struct CoverView: View {
    @EnvironmentObject var store: Store
    let nb: Notebook
    var compact = false

    var body: some View {
        let st = CoverStyle.get(nb.cover)
        let photo = nb.coverImage.flatMap { store.image(nb, file: $0) }
        GeometryReader { g in
            ZStack(alignment: .bottomLeading) {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                } else {
                    st.bg
                    PatternView(pattern: st.pattern, color: st.fg.opacity(0.13))
                }
                // spine
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.05)], startPoint: .leading, endPoint: .trailing).frame(width: g.size.width * 0.07)
                    Rectangle().fill(.white.opacity(0.18)).frame(width: 1)
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: nb.hasPDF ? "doc.text" : nb.subject.icon)
                        .font(.system(size: g.size.width * 0.09, weight: .semibold))
                        .opacity(0.8)
                    Spacer()
                    Text(nb.title)
                        .font(.system(size: max(11, g.size.width * (compact ? 0.11 : 0.095)), weight: .semibold, design: .serif))
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(photo == nil ? st.fg : .white)
                .padding(.leading, g.size.width * 0.13)
                .padding([.trailing, .top, .bottom], g.size.width * 0.08)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .aspectRatio(0.74, contentMode: .fit)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4, bottomTrailingRadius: 12, topTrailingRadius: 12))
        .shadow(color: .black.opacity(0.18), radius: 8, x: 2, y: 5)
    }
}

struct PatternView: View {
    let pattern: CoverPattern
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 9
            switch pattern {
            case .none: break
            case .grid, .lines:
                var p = Path()
                var y = s; while y < size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y += s }
                if pattern == .grid { var x = s; while x < size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += s } }
                ctx.stroke(p, with: .color(color), lineWidth: 0.7)
            case .dots:
                var y = s; while y < size.height { var x = s; while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)), with: .color(color)); x += s }; y += s }
            case .diagonal:
                var p = Path(); var x = -size.height
                while x < size.width { p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0)); x += s }
                ctx.stroke(p, with: .color(color), lineWidth: 0.8)
            case .orbit:
                let c = CGPoint(x: size.width * 0.72, y: size.height * 0.3)
                for r in stride(from: s, through: s * 6, by: s) {
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(color), lineWidth: 1)
                }
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)), with: .color(color.opacity(3)))
            }
        }
    }
}

/// Choose a cover style or a photo.
struct CoverPicker: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var nb: Notebook
    @State private var photo: PhotosPickerItem? = nil
    let onSave: (Notebook) -> Void

    private func styled(_ st: CoverStyle) -> Notebook { var n = nb; n.cover = st.id; n.coverImage = nil; return n }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    CoverView(nb: nb).frame(width: 170)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(nb.coverImage == nil ? "Use a photo" : "Change photo", systemImage: "photo")
                    }.chip(false).buttonStyle(.plain)
                    if nb.coverImage != nil {
                        Button("Remove photo") { nb.coverImage = nil; Haptic.tap() }.chip(false).buttonStyle(.plain)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 14)], spacing: 16) {
                        ForEach(CoverStyle.all) { st in
                            Button { nb.cover = st.id; nb.coverImage = nil; Haptic.select() } label: {
                                VStack(spacing: 6) {
                                    CoverView(nb: styled(st), compact: true)
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary, lineWidth: nb.cover == st.id && nb.coverImage == nil ? 2.5 : 0))
                                    Text(st.name).font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle("Cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onSave(nb); Haptic.success(); dismiss() }.bold() }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                        nb.coverImage = store.addImage(img, nb: nb)
                    }
                    photo = nil
                }
            }
        }
    }
}
