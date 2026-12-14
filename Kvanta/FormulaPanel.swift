import SwiftUI

/// Side panel (iPad) / sheet (iPhone): formulas for the notebook's subject,
/// symbols, units, constants and your own saved formulas. Tap to place on the page.
struct FormulaPanel: View {
    @EnvironmentObject var store: Store
    @Binding var subject: Subject
    let onInsert: (ItemKind, String) -> Void
    @State private var tab = 0
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Menu {
                    Picker("Topic", selection: $subject) {
                        ForEach(Subject.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                } label: {
                    HStack {
                        Image(systemName: subject.icon)
                        Text(subject.title).fontWeight(.semibold)
                        Image(systemName: "chevron.down").font(.caption)
                        Spacer()
                    }
                    .foregroundStyle(.primary)
                }
                HStack(spacing: 6) {
                    ForEach(Array([("function", "Formulas"), ("sum", "Symbols"), ("c.circle", "Constants"), ("star", "Mine"), ("plus.forwardslash.minus", "Calc")].enumerated()), id: \.offset) { i, t in
                        Button { withAnimation(.snappy(duration: 0.22)) { tab = i }; Haptic.select() } label: {
                            VStack(spacing: 3) {
                                Image(systemName: t.0).font(.system(size: 15, weight: .medium))
                                Text(t.1).font(.system(size: 10, weight: .medium))
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(tab == i ? Color.inkText : .primary)
                            .background(tab == i ? Color.ink : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
                if tab == 0 || tab == 2 {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search", text: $query).textInputAutocapitalization(.never)
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            .padding(14)
            .animation(.snappy(duration: 0.22), value: tab)
            Divider()
            ScrollView {
                switch tab {
                case 0: formulas
                case 1: symbols
                case 2: list(Library.constants.filter(match))
                case 3: mine
                default: calculator
                }
            }
        }
        #if DEBUG
        .onAppear {
            let a = ProcessInfo.processInfo.arguments
            if a.contains("-calc") { tab = 4; calc = "9.81 × 2.5² / 2" }
            if a.contains("-symbols") { tab = 1 }
        }
        #endif
    }

    private func match(_ f: Formula) -> Bool {
        query.isEmpty || f.name.localizedCaseInsensitiveContains(query) || f.text.localizedCaseInsensitiveContains(query)
    }

    private var formulas: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(Library.groups(for: subject)) { g in
                let items = g.items.filter(match)
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14)
                        ForEach(items) { row($0) }
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func list(_ items: [Formula]) -> some View {
        LazyVStack(alignment: .leading, spacing: 6) { ForEach(items) { row($0) } }.padding(.vertical, 12)
    }

    private func row(_ f: Formula) -> some View {
        Button { onInsert(.formula, f.text) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(f.name).font(.caption).foregroundStyle(.secondary)
                Text(f.text).font(.system(size: 17, design: .serif)).foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .contextMenu {
            Button { store.addCustomFormula(f.text) } label: { Label("Save to Mine", systemImage: "star") }
            Button { UIPasteboard.general.string = f.text } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
    }

    private var symbols: some View {
        VStack(alignment: .leading, spacing: 14) {
            grid(Library.symbols)
            Text("UNITS").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            grid(Library.units)
        }
        .padding(14)
    }

    private func grid(_ items: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
            ForEach(items, id: \.self) { s in
                Button { onInsert(.formula, s) } label: {
                    Text(s).font(.system(size: 20, design: .serif))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
        }
    }

    @State private var calc = ""
    private var calculator: some View { CalculatorView(onInsert: onInsert, expr: $calc) }

    private var mine: some View {
        VStack(spacing: 10) {
            if store.customFormulas.isEmpty {
                Text("Save formulas here from the editor or by long-pressing one in the library.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(30)
            }
            ForEach(store.customFormulas, id: \.self) { t in
                row(Formula(name: "Mine", text: t))
                    .contextMenu {
                        Button(role: .destructive) { store.removeCustomFormula(t) } label: { Label("Remove", systemImage: "trash") }
                    }
            }
        }
        .padding(.vertical, 12)
    }
}
