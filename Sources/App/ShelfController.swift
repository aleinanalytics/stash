import AppKit
import Quartz

/// A floating panel that never activates the app, so a drag in progress is not interrupted.
final class ShelfPanel: NSPanel {
    weak var shelfController: ShelfController?

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        applySpaces()
    }

    /// All Spaces, or only the one the shelf was created on.
    func applySpaces() {
        collectionBehavior = MainActor.assumeIsolated { Prefs.shared.currentSpaceOnly }
            ? [.fullScreenAuxiliary] : [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = shelfController
        panel.delegate = shelfController
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

@MainActor
final class ShelfController: NSObject, NSWindowDelegate, NSDraggingSource,
                             QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    nonisolated static let compactSize = NSSize(width: 168, height: 196)
    nonisolated static let listSize = NSSize(width: 260, height: 320)

    let id: UUID
    let panel: ShelfPanel
    weak var app: AppDelegate?
    private var view: ShelfView!
    private var dragged: [ShelfItem] = []
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    var selection: UUID? { didSet { view.reload(shelf, selection: selection) } }
    var shelf: Shelf { Store.shared.shelf(id) ?? Shelf(id: id) }

    init(id: UUID, origin: CGPoint) {
        self.id = id
        let size = Self.size(for: Store.shared.shelf(id) ?? Shelf(id: id))
        panel = ShelfPanel(frame: NSRect(origin: origin, size: size))
        super.init()
        view = ShelfView(controller: self, frame: NSRect(origin: .zero, size: size))
        panel.contentView = view
        panel.delegate = self
        panel.shelfController = self
        panel.initialFirstResponder = view
        reload()
    }

    func show(activate: Bool) {
        panel.orderFrontRegardless()
        if activate { panel.makeKey() }
    }

    // MARK: State

    static func size(for s: Shelf) -> NSSize {
        (s.expanded && !s.items.isEmpty) ? listSize : compactSize
    }

    func reload() {
        // Files deleted while sitting on the shelf leave it.
        let missing = Set(shelf.items.filter(\.isMissing).map(\.id))
        if !missing.isEmpty { Store.shared.removeItems(missing, from: id) }
        let s = shelf
        if let sel = selection, !s.items.contains(where: { $0.id == sel }) { selection = nil }
        view.reload(s, selection: selection)
        resize(to: Self.size(for: s))
    }

    private func resize(to size: NSSize) {
        guard panel.frame.size != size else { return }
        var f = panel.frame
        f.origin.y += f.height - size.height   // keep the top edge in place
        f.size = size
        if let screen = panel.screen ?? NSScreen.main {
            let vf = screen.visibleFrame
            f.origin.x = min(max(f.origin.x, vf.minX + 8), vf.maxX - f.width - 8)
            f.origin.y = min(max(f.origin.y, vf.minY + 8), vf.maxY - f.height - 8)
        }
        panel.setFrame(f, display: true, animate: panel.isVisible)
        panel.invalidateShadow()
    }

    func add(_ new: [ShelfItem]) {
        guard !new.isEmpty else { return }
        Store.shared.update(id) { s in
            for item in new where !s.items.contains(where: { $0.kind == item.kind && $0.path == item.path && $0.link == item.link }) {
                s.items.append(item)
            }
        }
        reload()
    }

    func remove(_ ids: Set<UUID>) {
        Store.shared.removeItems(ids, from: id)
        reload()
    }

    func toggleList() {
        Store.shared.update(id, touch: false) { $0.expanded.toggle() }
        reload()
    }

    func close() { panel.close() }

    // MARK: Receiving drops

    func accept(_ pb: NSPasteboard) -> Bool {
        let dir = Store.shared.filesDir(for: id)
        let (items, promises) = collect(pb, into: dir)
        add(items)
        receive(promises, into: dir) { [weak self] urls in self?.add(urls.map { .file($0, owned: true) }) }
        return !items.isEmpty || !promises.isEmpty
    }

    /// Reads what was dropped: files, links, promised files (browser images, Mail attachments),
    /// and as a fallback plain text or image data, saved as files.
    private func collect(_ pb: NSPasteboard, into dir: URL) -> ([ShelfItem], [NSFilePromiseReceiver]) {
        var items: [ShelfItem] = []
        var promises: [NSFilePromiseReceiver] = []
        let titles = (pb.pasteboardItems ?? []).map { $0.string(forType: NSPasteboard.PasteboardType("public.url-name")) }

        let objects = pb.readObjects(forClasses: [NSFilePromiseReceiver.self, NSURL.self], options: nil) ?? []
        for (i, obj) in objects.enumerated() {
            if let r = obj as? NSFilePromiseReceiver {
                promises.append(r)
            } else if let url = obj as? URL {
                items.append(url.isFileURL ? .file(url) : .web(url, title: i < titles.count ? titles[i] : nil))
            }
        }

        if objects.isEmpty {
            if let text = pb.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let url = saveFile(named: L("Text"), ext: "txt", data: Data(text.utf8), in: dir) { items.append(.file(url, owned: true)) }
            } else if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff),
                      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                if let url = saveFile(named: L("Image"), ext: "png", data: png, in: dir) { items.append(.file(url, owned: true)) }
            }
        }

        return (items, promises)
    }

    /// Calls `done` once per promise as each file arrives.
    private func receive(_ promises: [NSFilePromiseReceiver], into dir: URL, each done: @escaping ([URL]) -> Void) {
        guard !promises.isEmpty else { return }
        for r in promises {
            r.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: promiseQueue) { url, error in
                guard error == nil else { return }
                DispatchQueue.main.async { done([url]) }
            }
        }
    }

    /// Instant action: share what was dropped without keeping it on the shelf.
    func share(_ pb: NSPasteboard, with action: InstantAction) -> Bool {
        // Data that is not a file yet goes to a temporary folder, not the shelf's own folder:
        // that one is deleted when this empty shelf closes, before the share has read it.
        let dir = Self.shareDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (items, promises) = collect(pb, into: dir)
        var urls = items.compactMap(\.url)
        var left = promises.count
        let perform = { [weak self] in
            guard let self, !urls.isEmpty, let service = action.service else { return }
            NSApp.activate(ignoringOtherApps: true)
            service.perform(withItems: urls)
            if self.shelf.items.isEmpty { self.close() }
        }
        if left == 0 { perform() }
        receive(promises, into: dir) { got in
            urls += got
            left -= 1
            if left == 0 { perform() }
        }
        return !items.isEmpty || !promises.isEmpty
    }

    /// Temporary files for instant actions. Emptied at each launch.
    static let shareDir = FileManager.default.temporaryDirectory.appendingPathComponent("Stash-share", isDirectory: true)

    private func saveFile(named base: String, ext: String, data: Data, in dir: URL) -> URL? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = dir.appendingPathComponent("\(base) \(f.string(from: Date())).\(ext)")
        return (try? data.write(to: url)) != nil ? url : nil
    }

    // MARK: Dragging out

    func beginDrag(_ items: [ShelfItem], event: NSEvent, from source: NSView) {
        let p = source.convert(event.locationInWindow, from: nil)
        let drags: [NSDraggingItem] = items.enumerated().compactMap { i, item in
            guard item.isAvailable, let url = item.url else { return nil }
            let di = NSDraggingItem(pasteboardWriter: url as NSURL)
            let img = Thumbs.shared.image(for: item, size: 128)
            let o = CGFloat(min(i, 4)) * 4
            di.setDraggingFrame(NSRect(x: p.x - 32 + o, y: p.y - 32 - o, width: 64, height: 64), contents: img)
            return di
        }
        guard !drags.isEmpty else { return }
        dragged = items
        let session = source.beginDraggingSession(with: drags, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    nonisolated func draggingSession(_ session: NSDraggingSession,
                                     sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        guard context == .outsideApplication else { return .copy }
        let copyOnly = MainActor.assumeIsolated { Prefs.shared.copyInsteadOfMove }
        return copyOnly ? [.copy, .link, .generic] : [.copy, .move, .link, .generic, .delete]
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                                     operation: NSDragOperation) {
        MainActor.assumeIsolated {
            app?.shake.resync()
            let items = dragged
            dragged = []
            guard !operation.isEmpty else { return }
            if Prefs.shared.closeAfterDragOut, Set(items.map(\.id)) == Set(shelf.items.map(\.id)) {
                close()   // everything was taken; the shelf stays in Recent Shelves
            }
            // If the drop moved the files away (Finder on the same disk, or the Trash),
            // they have left the shelf. Finder moves after the drop, so look a bit later.
            for delay in [0.8, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, Store.shared.shelf(self.id) != nil else { return }
                    let gone = items.filter { $0.kind == .file && !FileManager.default.fileExists(atPath: $0.path ?? "") }
                    let still = Set(self.shelf.items.map(\.id))
                    let ids = Set(gone.map(\.id)).intersection(still)
                    guard !ids.isEmpty else { return }
                    self.remove(ids)
                    if self.shelf.items.isEmpty { self.close() }
                }
            }
        }
    }

    // MARK: Actions

    var fileURLs: [URL] { shelf.items.compactMap(\.url) }

    private func targets() -> [ShelfItem] {
        if let sel = selection, let item = shelf.items.first(where: { $0.id == sel }) { return [item] }
        return shelf.items
    }

    func open(_ item: ShelfItem) {
        if let url = item.url { NSWorkspace.shared.open(url) }
    }

    func reveal(_ items: [ShelfItem]) {
        let urls = items.filter { $0.kind == .file }.compactMap(\.url)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    func copy(_ items: [ShelfItem]) {
        let urls = items.compactMap(\.url) as [NSURL]
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
    }

    func share(from view: NSView) {
        let picker = NSSharingServicePicker(items: fileURLs)
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func saveToFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Save")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let fm = FileManager.default
        for item in shelf.items where item.kind == .file {
            guard let src = item.url else { continue }
            var dst = dir.appendingPathComponent(src.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: dst.path) {
                let base = src.deletingPathExtension().lastPathComponent
                let ext = src.pathExtension
                dst = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
                n += 1
            }
            try? fm.copyItem(at: src, to: dst)
        }
    }

    func clear() {
        remove(Set(shelf.items.map(\.id)))
    }

    func actionsMenu() -> NSMenu {
        let m = NSMenu()
        let empty = shelf.items.isEmpty
        func add(_ title: String, _ enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, action: action)
            item.isEnabled = enabled
            m.addItem(item)
        }
        add(L("Share…"), !empty) { [weak self] in
            guard let self else { return }
            self.share(from: self.view.menuAnchor)
        }
        add(L("Copy"), !empty) { [weak self] in self?.copy(self?.targets() ?? []) }
        add(L("Show in Finder"), !empty) { [weak self] in self?.reveal(self?.targets() ?? []) }
        add(L("Save to Folder…"), !empty) { [weak self] in self?.saveToFolder() }
        m.addItem(.separator())
        add(shelf.expanded ? L("Show as Pile") : L("Show as List"), !empty) { [weak self] in self?.toggleList() }
        add(L("Clear Shelf"), !empty) { [weak self] in self?.clear() }
        m.addItem(.separator())
        add(L("Close Shelf")) { [weak self] in self?.close() }
        m.autoenablesItems = false
        return m
    }

    func itemMenu(for item: ShelfItem) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(ClosureMenuItem(title: L("Open")) { [weak self] in self?.open(item) })
        if item.kind == .file {
            m.addItem(ClosureMenuItem(title: L("Quick Look")) { [weak self] in
                self?.selection = item.id
                self?.toggleQuickLook()
            })
            m.addItem(ClosureMenuItem(title: L("Show in Finder")) { [weak self] in self?.reveal([item]) })
        }
        m.addItem(ClosureMenuItem(title: L("Copy")) { [weak self] in self?.copy([item]) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: L("Remove from Shelf")) { [weak self] in self?.remove([item.id]) })
        return m
    }

    // MARK: Quick Look

    private var previewURLs: [URL] { targets().filter { $0.kind == .file }.compactMap(\.url) }

    func toggleQuickLook() {
        guard let ql = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && ql.isVisible {
            ql.orderOut(nil)
        } else if !previewURLs.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
            ql.makeKeyAndOrderFront(nil)
            ql.reloadData()
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated {
            let urls = previewURLs
            return index < urls.count ? urls[index] as NSURL : nil
        }
    }

    // MARK: Window

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated {
            let o = panel.frame.origin
            Store.shared.update(id, touch: false) { $0.origin = o }
        }
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            if QLPreviewPanel.sharedPreviewPanelExists(), let ql = QLPreviewPanel.shared(), ql.isVisible,
               ql.dataSource === self { ql.orderOut(nil) }
            Store.shared.update(id) { $0.isOpen = false }
            app?.shelfClosed(self)
        }
    }

    /// Where a new shelf goes, on the screen the pointer is on.
    static func placement(_ location: ShelfLocation, pointer p: CGPoint, size: NSSize = compactSize) -> CGPoint {
        let screen = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame, m: CGFloat = 16
        switch location {
        case .pointer: return placement(near: p, size: size)
        case .topRight: return CGPoint(x: vf.maxX - size.width - m, y: vf.maxY - size.height - m)
        case .topLeft: return CGPoint(x: vf.minX + m, y: vf.maxY - size.height - m)
        case .bottomRight: return CGPoint(x: vf.maxX - size.width - m, y: vf.minY + m)
        case .bottomLeft: return CGPoint(x: vf.minX + m, y: vf.minY + m)
        case .center: return CGPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2)
        }
    }

    /// Beside the pointer, inside the screen it is on.
    static func placement(near p: CGPoint, size: NSSize = compactSize) -> CGPoint {
        let screen = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        var x = p.x + 36
        if x + size.width > vf.maxX - 8 { x = p.x - 36 - size.width }
        var y = p.y - size.height / 2
        x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
        y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
        return CGPoint(x: x, y: y)
    }
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
