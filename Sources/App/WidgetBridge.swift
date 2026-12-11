import AppKit
import WidgetKit

/// Writes what the widget shows (a JSON file and one small PNG per shelf) into the
/// only folder the sandboxed widget may read, then asks WidgetKit to refresh.
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()
    private var pending: DispatchWorkItem?

    func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.publish() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func publish() {
        let fm = FileManager.default
        let dir = StashPaths.widgetDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var entries: [WidgetShelf] = []
        var keep = Set<String>()
        for s in Store.shared.recent.prefix(9) {
            let name = "\(s.id.uuidString)-\(Int(s.updated.timeIntervalSince1970)).png"
            keep.insert(name)
            let url = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: url.path) { render(s, to: url) }
            entries.append(WidgetShelf(id: s.id, title: s.title, count: s.items.count,
                                       updated: s.updated, isOpen: s.isOpen, thumb: name))
        }

        for old in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where old.hasSuffix(".png") && !keep.contains(old) {
            try? fm.removeItem(at: dir.appendingPathComponent(old))
        }
        if let data = try? JSONEncoder().encode(WidgetSnapshot(shelves: entries)) {
            try? data.write(to: StashPaths.widgetJSON, options: .atomic)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func render(_ shelf: Shelf, to url: URL) {
        // If a thumbnail is still being generated, draw with the icon now and redo it when ready.
        let images = shelf.items.prefix(3).map { item in
            Thumbs.shared.image(for: item, size: 128) { [weak self] _ in
                try? FileManager.default.removeItem(at: url)
                self?.schedule()
            }
        }
        let px = 240
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = NSSize(width: 120, height: 120)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        StackRenderer.draw(images, in: NSRect(x: 0, y: 0, width: 120, height: 120).insetBy(dx: 10, dy: 10))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
