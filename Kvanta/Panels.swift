import SwiftUI

/// The side panel for the notebook's mode. Hidden until you ask for it.
struct ModePanel: View {
    @Binding var nb: Notebook
    let onInsert: (ItemKind, String) -> Void
    let onBlock: (String, Double) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(nb.mode.title, systemImage: nb.mode.icon).font(.subheadline.weight(.semibold))
                Spacer()
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close panel")
            }
            .padding(.horizontal, 14).padding(.top, 12)
            switch nb.mode {
            case .science: FormulaPanel(subject: $nb.subject, onInsert: onInsert)
            case .notes: NotesPanel(onBlock: onBlock)
            case .languages: LanguagesPanel(onBlock: onBlock)
            case .journal: JournalPanel(onBlock: onBlock)
            }
        }
    }
}

private struct BlockRow: View {
    let title: String, preview: String, icon: String
    let action: () -> Void
    var body: some View {
        Button(action: { action(); Haptic.tap() }) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.medium))
                    Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
    }
}

private func section(_ t: String) -> some View {
    Text(t.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
}

/// Notion-style blocks placed as text on the page.
struct NotesPanel: View {
    let onBlock: (String, Double) -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                section("Structure")
                BlockRow(title: "Heading", preview: "Big title", icon: "textformat.size.larger") { onBlock("Heading", 1.8) }
                BlockRow(title: "Subheading", preview: "Section title", icon: "textformat.size") { onBlock("Subheading", 1.35) }
                BlockRow(title: "Text", preview: "Plain paragraph", icon: "text.alignleft") { onBlock("", 1) }
                BlockRow(title: "Divider", preview: "────────", icon: "minus") { onBlock(String(repeating: "─", count: 34), 1) }
                section("Lists")
                BlockRow(title: "Checklist", preview: "☐ To do", icon: "checklist") { onBlock("☐ \n☐ \n☐ ", 1) }
                BlockRow(title: "Bullets", preview: "• Point", icon: "list.bullet") { onBlock("• \n• \n• ", 1) }
                BlockRow(title: "Numbered", preview: "1. First", icon: "list.number") { onBlock("1. \n2. \n3. ", 1) }
                section("Callouts")
                BlockRow(title: "Key idea", preview: "💡 Remember this", icon: "lightbulb") { onBlock("💡 ", 1.1) }
                BlockRow(title: "Warning", preview: "⚠️ Watch out", icon: "exclamationmark.triangle") { onBlock("⚠️ ", 1.1) }
                BlockRow(title: "Question", preview: "❓ Ask about", icon: "questionmark.circle") { onBlock("❓ ", 1.1) }
                BlockRow(title: "Summary", preview: "Summary: …", icon: "text.quote") { onBlock("Summary\n", 1.1) }
                section("Meeting / lecture")
                BlockRow(title: "Lecture header", preview: "Course · Date · Topic", icon: "calendar") {
                    onBlock("Course:\nDate: " + Date().formatted(date: .abbreviated, time: .omitted) + "\nTopic:", 1)
                }
                BlockRow(title: "Action items", preview: "☐ Who · what · when", icon: "person.crop.circle.badge.checkmark") { onBlock("Action items\n☐ \n☐ ", 1) }
            }
            .padding(14)
        }
    }
}

/// Accents and special letters for language notes, plus vocab blocks.
struct LanguagesPanel: View {
    let onBlock: (String, Double) -> Void
    @AppStorage("lang.set") private var set = "Finnish"
    @State private var buffer = ""

    static let sets: [(String, [String])] = [
        ("Finnish", ["ä", "ö", "å", "Ä", "Ö", "Å", "š", "ž"]),
        ("Swedish", ["å", "ä", "ö", "Å", "Ä", "Ö"]),
        ("German", ["ä", "ö", "ü", "ß", "Ä", "Ö", "Ü", "„", "“"]),
        ("French", ["é", "è", "ê", "ë", "à", "â", "ç", "î", "ï", "ô", "ù", "û", "œ", "«", "»"]),
        ("Spanish", ["á", "é", "í", "ó", "ú", "ñ", "ü", "¿", "¡", "Ñ"]),
        ("Italian", ["à", "è", "é", "ì", "ò", "ù"]),
        ("Portuguese", ["ã", "õ", "á", "â", "à", "ç", "é", "ê", "í", "ó", "ô", "ú"]),
        ("IPA", ["ə", "ɪ", "ʊ", "æ", "ʌ", "ɑ", "ɔ", "θ", "ð", "ʃ", "ʒ", "ŋ", "ˈ", "ː"]),
    ]
    private var chars: [String] { Self.sets.first { $0.0 == set }?.1 ?? [] }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Self.sets, id: \.0) { s in Button(s.0) { withAnimation(.snappy) { set = s.0 }; Haptic.select() }.chip(set == s.0) } }
                }.buttonStyle(.plain)
                section("Type here, then place it")
                HStack {
                    TextField("Word or phrase", text: $buffer).textInputAutocapitalization(.never)
                    Button { guard !buffer.isEmpty else { return }; onBlock(buffer, 1.1); buffer = "" } label: { Image(systemName: "arrow.down.doc") }
                        .disabled(buffer.isEmpty)
                }
                .padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                    ForEach(chars, id: \.self) { c in
                        Button { buffer += c } label: {
                            Text(c).font(.system(size: 22)).frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(KeyStyle())
                    }
                }
                section("Blocks")
                BlockRow(title: "Vocabulary list", preview: "word — meaning", icon: "list.bullet.indent") { onBlock("Vocabulary\n —  \n —  \n —  ", 1.1) }
                BlockRow(title: "Verb table", preview: "I · you · he/she · we · you · they", icon: "tablecells") {
                    onBlock("Verb:\n1sg  \n2sg  \n3sg  \n1pl  \n2pl  \n3pl  ", 1)
                }
                BlockRow(title: "Example sentence", preview: "→ sentence / translation", icon: "text.bubble") { onBlock("→ \n   (translation)", 1) }
                BlockRow(title: "Grammar rule", preview: "📐 Rule + exceptions", icon: "ruler") { onBlock("📐 Rule:\nExceptions:", 1.1) }
            }
            .padding(14)
        }
    }
}

/// Journal prompts.
struct JournalPanel: View {
    let onBlock: (String, Double) -> Void
    static let prompts = [
        "Today I'm grateful for…", "What went well today?", "What did I learn?", "What's on my mind?",
        "One thing to do better tomorrow", "Top 3 for tomorrow", "How am I feeling (1–10)? Why?",
    ]
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                section("Prompts")
                ForEach(Self.prompts, id: \.self) { p in
                    BlockRow(title: p, preview: "Tap to add", icon: "quote.opening") { onBlock(p + "\n", 1.1) }
                }
                BlockRow(title: "Today's date", preview: Date().formatted(date: .complete, time: .omitted), icon: "calendar") {
                    onBlock(Date().formatted(date: .complete, time: .omitted), 1.35)
                }
            }
            .padding(14)
        }
    }
}
