import WidgetKit
import SwiftUI

struct ShelvesEntry: TimelineEntry {
    let date: Date
    let shelves: [WidgetShelf]
}

struct ShelvesProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShelvesEntry { ShelvesEntry(date: .now, shelves: []) }

    func getSnapshot(in context: Context, completion: @escaping (ShelvesEntry) -> Void) {
        completion(load())
    }

    /// The app reloads the widget whenever a shelf changes, so no schedule is needed.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShelvesEntry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .never))
    }

    private func load() -> ShelvesEntry {
        let data = try? Data(contentsOf: StashPaths.widgetJSON)
        let snap = data.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
        return ShelvesEntry(date: .now, shelves: snap?.shelves ?? [])
    }
}

private func thumbnail(_ s: WidgetShelf) -> Image {
    if let name = s.thumb, let img = NSImage(contentsOf: StashPaths.widgetDir.appendingPathComponent(name)) {
        return Image(nsImage: img)
    }
    return Image(systemName: "tray.full")
}

struct ShelfTile: View {
    let shelf: WidgetShelf
    var showTitle = true

    var body: some View {
        VStack(spacing: 3) {
            thumbnail(shelf)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showTitle {
                Text(shelf.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(itemCountText(shelf.count))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

struct EmptyShelves: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text(L("No shelves yet"))
                .font(.caption.weight(.semibold))
            Text(L("Shake the pointer while dragging files."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(4)
    }
}

struct Header: View {
    var body: some View {
        HStack {
            Text(L("Recent Shelves")).font(.headline)
            Spacer()
            Link(destination: StashURL.newShelf) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct StashWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ShelvesEntry

    var body: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: grid(columns: 3, rows: 3)
        default: grid(columns: 4, rows: 1)
        }
    }

    @ViewBuilder private var small: some View {
        if let s = entry.shelves.first {
            ShelfTile(shelf: s).widgetURL(StashURL.shelf(s.id))
        } else {
            EmptyShelves().widgetURL(StashURL.newShelf)
        }
    }

    private func grid(columns: Int, rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Header()
            if entry.shelves.isEmpty {
                EmptyShelves().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let shown = Array(entry.shelves.prefix(columns * rows))
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    ForEach(0..<rows, id: \.self) { r in
                        GridRow {
                            ForEach(0..<columns, id: \.self) { c in
                                let i = r * columns + c
                                if i < shown.count {
                                    Link(destination: StashURL.shelf(shown[i].id)) {
                                        ShelfTile(shelf: shown[i], showTitle: rows > 1)
                                    }
                                } else {
                                    Color.clear
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct StashWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RecentShelves", provider: ShelvesProvider()) { entry in
            StashWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(nsColor: .windowBackgroundColor) }
        }
        .configurationDisplayName(L("Recent Shelves"))
        .description(L("Reopen your recent shelves."))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct StashWidgets: WidgetBundle {
    var body: some Widget { StashWidget() }
}
