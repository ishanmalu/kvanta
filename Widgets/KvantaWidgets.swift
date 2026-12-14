import WidgetKit
import SwiftUI

/// Quick actions on the Home Screen / Lock Screen. (A free developer account can't share
/// app data with widgets, so these are shortcuts that open Kvanta in the right place.)
struct Entry: TimelineEntry { let date: Date }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // refresh at midnight so the date stays right
        let next = Calendar.current.startOfDay(for: .now).addingTimeInterval(86_400)
        completion(Timeline(entries: [Entry(date: .now)], policy: .after(next)))
    }
}

private let orange = Color(red: 1.0, green: 0.42, blue: 0.21)

struct QuickView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack { AccessoryWidgetBackground(); Image(systemName: "pencil.and.scribble").font(.title3) }
                .widgetURL(URL(string: "kvanta://continue"))
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Kvanta", systemImage: "pencil.and.scribble").font(.headline)
                Text("Continue writing").font(.caption)
            }
            .widgetURL(URL(string: "kvanta://continue"))
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "pencil.and.scribble").font(.title2).foregroundStyle(orange)
                Spacer()
                Text("Continue").font(.headline)
                Text("your last notebook").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(URL(string: "kvanta://continue"))
        default:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Kvanta").font(.headline)
                    Spacer()
                    Text(entry.date, format: .dateTime.weekday(.wide).day().month()).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    button("Continue", "pencil.and.scribble", "continue", tint: orange)
                    button("Quick page", "doc.badge.plus", "page")
                    button("Journal", "book.pages", "journal")
                    button("Cards", "rectangle.on.rectangle", "cards")
                }
            }
        }
    }

    private func button(_ title: String, _ icon: String, _ host: String, tint: Color = .primary) -> some View {
        Link(destination: URL(string: "kvanta://\(host)")!) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title3).foregroundStyle(tint)
                Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct KvantaQuick: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KvantaQuick", provider: Provider()) { e in
            QuickView(entry: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Kvanta")
        .description("Jump back into your notes, start a quick page, today's journal or flashcards.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct KvantaWidgets: WidgetBundle {
    var body: some Widget { KvantaQuick() }
}
