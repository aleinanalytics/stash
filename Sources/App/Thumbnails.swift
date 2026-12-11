import AppKit
import QuickLookThumbnailing

/// Small, cached thumbnails. Generated only when a shelf shows them and dropped
/// from memory when no shelf is open.
@MainActor
final class Thumbs {
    static let shared = Thumbs()

    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [NSString: [(NSImage) -> Void]] = [:]
    private var failed = Set<NSString>()

    private init() { cache.countLimit = 120 }

    /// Returns the best image available now. When a better one is generated later,
    /// `completion` is called with it (only once, and only if it was not cached yet).
    func image(for item: ShelfItem, size: CGFloat, completion: ((NSImage) -> Void)? = nil) -> NSImage {
        let name = "\(item.id.uuidString)-\(Int(size))"
        let key = name as NSString
        if let img = cache.object(forKey: key) { return img }
        let fallback = icon(for: item)
        guard item.kind == .file, let url = item.url, !failed.contains(key) else { return fallback }

        if waiting[key] != nil {
            if let completion { waiting[key]?.append(completion) }
            return fallback
        }
        waiting[key] = completion.map { [$0] } ?? []

        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            let img = rep?.nsImage
            DispatchQueue.main.async {
                let key = name as NSString
                let callbacks = self.waiting.removeValue(forKey: key) ?? []
                guard let img else { self.failed.insert(key); return }
                self.cache.setObject(img, forKey: key)
                callbacks.forEach { $0(img) }
            }
        }
        return fallback
    }

    func icon(for item: ShelfItem) -> NSImage {
        if item.kind == .link { return Self.linkCard }
        if let path = item.url?.path { return NSWorkspace.shared.icon(forFile: path) }
        return NSWorkspace.shared.icon(for: .data)
    }

    func purge() {
        cache.removeAllObjects()
        failed.removeAll()
    }

    /// A card with a link symbol, drawn on demand so it follows light and dark mode.
    static let linkCard: NSImage = {
        let img = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            let card = rect.insetBy(dx: 14, dy: 14)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
            let cfg = NSImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
                .applying(.init(paletteColors: [.systemBlue]))
            if let sym = NSImage(systemSymbolName: "link", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                sym.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
        return img
    }()
}

/// Draws up to three images as a small fanned pile. Used by the shelf and for widget images.
enum StackRenderer {
    static func draw(_ images: [NSImage], in rect: NSRect) {
        let pile = Array(images.prefix(3))
        guard !pile.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let side = min(rect.width, rect.height) * (pile.count == 1 ? 0.92 : 0.8)
        let angles: [CGFloat] = pile.count == 1 ? [0] : pile.count == 2 ? [5, -6] : [0, 7, -9]

        for i in stride(from: pile.count - 1, through: 0, by: -1) {
            let img = pile[i]
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: angles[i] * .pi / 180)
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 5
            shadow.shadowOffset = NSSize(width: 0, height: -1.5)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.set()
            img.draw(in: fit(img.size, in: side), from: .zero, operation: .sourceOver, fraction: 1)
            ctx.restoreGState()
        }
    }

    private static func fit(_ size: NSSize, in side: CGFloat) -> NSRect {
        guard size.width > 0, size.height > 0 else { return NSRect(x: -side / 2, y: -side / 2, width: side, height: side) }
        let k = min(side / size.width, side / size.height)
        let w = size.width * k, h = size.height * k
        return NSRect(x: -w / 2, y: -h / 2, width: w, height: h)
    }
}
