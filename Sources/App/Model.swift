import AppKit

enum ItemKind: String, Codable { case file, link }

struct ShelfItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: ItemKind
    var name: String
    /// Where the file was when it was dropped.
    var path: String?
    /// Lets the item follow the file if it is moved or renamed.
    var bookmark: Data?
    /// Web address, for .link items.
    var link: String?
    /// The file lives in Stash's own folder (text, images and promised files that had no file of their own).
    var owned = false

    static func file(_ url: URL, owned: Bool = false) -> ShelfItem {
        ShelfItem(kind: .file,
                  name: FileManager.default.displayName(atPath: url.path),
                  path: url.path,
                  bookmark: try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
                  owned: owned)
    }

    static func web(_ url: URL, title: String?) -> ShelfItem {
        let name = (title?.isEmpty == false ? title! : nil) ?? url.host ?? url.absoluteString
        return ShelfItem(kind: .link, name: name, link: url.absoluteString)
    }

    /// Current location of the item.
    var url: URL? {
        switch kind {
        case .link:
            return link.flatMap(URL.init(string:))
        case .file:
            if let path, FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
            if let bookmark {
                var stale = false
                if let u = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                    relativeTo: nil, bookmarkDataIsStale: &stale) { return u }
            }
            return path.map { URL(fileURLWithPath: $0) }
        }
    }

    /// The file can be used right now.
    var isAvailable: Bool {
        guard kind == .file else { return true }
        return url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The disk the file was on is connected. An external disk that is not mounted
    /// (yet) must not make its files look deleted.
    var volumeIsMounted: Bool {
        guard let path, path.hasPrefix("/Volumes/") else { return true }
        let parts = path.split(separator: "/")
        return parts.count < 2 || FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])")
    }

    /// Deleted for good: not there, and not just on a disk that is unplugged.
    var isMissing: Bool {
        kind == .file && volumeIsMounted && !isAvailable
    }
}

struct Shelf: Codable, Identifiable {
    var id = UUID()
    var created = Date()
    var updated = Date()
    var isOpen = true
    var expanded = false
    var origin: CGPoint?
    var items: [ShelfItem] = []

    var title: String {
        switch items.count {
        case 0: return L("Empty shelf")
        case 1: return items[0].name
        default: return String(format: L("%@ and %d more"), items[0].name, items.count - 1)
        }
    }
}

/// All shelves, saved as JSON in ~/Library/Application Support/Stash.
@MainActor
final class Store {
    static let shared = Store()

    private(set) var shelves: [Shelf] = []
    var onChange: (() -> Void)?

    private let file = StashPaths.support.appendingPathComponent("shelves.json")
    private let filesRoot = StashPaths.support.appendingPathComponent("Files", isDirectory: true)
    private var saveScheduled = false
    private let historyLimit = 20

    private init() {
        if let data = try? Data(contentsOf: file),
           let list = try? JSONDecoder().decode([Shelf].self, from: data) {
            shelves = list
        }
    }

    func shelf(_ id: UUID) -> Shelf? { shelves.first { $0.id == id } }

    /// Shelves worth showing in menus and in the widget, newest first.
    var recent: [Shelf] {
        shelves.filter { !$0.items.isEmpty }.sorted { $0.updated > $1.updated }
    }

    func add(_ shelf: Shelf) {
        shelves.insert(shelf, at: 0)
        changed()
    }

    /// `touch` moves the shelf to the top of the recent list.
    func update(_ id: UUID, touch: Bool = true, _ body: (inout Shelf) -> Void) {
        guard let i = shelves.firstIndex(where: { $0.id == id }) else { return }
        body(&shelves[i])
        if touch { shelves[i].updated = Date() }
        changed()
    }

    func removeItems(_ ids: Set<UUID>, from id: UUID) {
        guard let s = shelf(id) else { return }
        for item in s.items where ids.contains(item.id) { deleteIfOwned(item) }
        update(id) { $0.items.removeAll { ids.contains($0.id) } }
    }

    func clearHistory() {
        for s in shelves where !s.isOpen { deleteFiles(of: s) }
        shelves.removeAll { !$0.isOpen }
        changed()
    }

    /// Folder for files Stash has to create itself (dropped text, images, promised files).
    func filesDir(for id: UUID) -> URL {
        let dir = filesRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func saveNow() {
        try? FileManager.default.createDirectory(at: StashPaths.support, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(shelves) { try? data.write(to: file, options: .atomic) }
    }

    private func changed() {
        prune()
        if !saveScheduled {
            saveScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.saveScheduled = false
                self?.saveNow()
            }
        }
        onChange?()
    }

    /// Closed empty shelves are dropped; closed ones beyond the history limit too.
    private func prune() {
        var gone: [Shelf] = shelves.filter { !$0.isOpen && $0.items.isEmpty }
        let closed = shelves.filter { !$0.isOpen && !$0.items.isEmpty }.sorted { $0.updated > $1.updated }
        if closed.count > historyLimit { gone += closed[historyLimit...] }
        guard !gone.isEmpty else { return }
        let ids = Set(gone.map(\.id))
        gone.forEach(deleteFiles(of:))
        shelves.removeAll { ids.contains($0.id) }
    }

    private func deleteFiles(of shelf: Shelf) {
        let dir = filesRoot.appendingPathComponent(shelf.id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    private func deleteIfOwned(_ item: ShelfItem) {
        guard item.owned, let path = item.path, path.hasPrefix(filesRoot.path) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }
}
