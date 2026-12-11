import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let shake = ShakeDetector()
    private let watcher = FolderWatcher()
    private var statusItem: NSStatusItem!
    private var shelves: [UUID: ShelfController] = [:]
    /// The shelf that collects new files from each watched folder.
    private var folderShelves: [String: UUID] = [:]
    private let prefs = Prefs.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.removeItem(at: ShelfController.shareDir)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Store.shared.onChange = { WidgetBridge.shared.schedule() }
        for s in Store.shared.shelves where s.isOpen {
            if s.items.isEmpty { Store.shared.update(s.id, touch: false) { $0.isOpen = false } } else { open(s.id, activate: false) }
        }

        shake.onShake = { [weak self] point in self?.newShelf(near: point, activate: false) }
        watcher.onNewFiles = { [weak self] folder, files in self?.folderGotFiles(folder, files) }
        NotificationCenter.default.addObserver(forName: Prefs.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyPrefs() }
        }
        applyPrefs()

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "launchedBefore") {
            defaults.set(true, forKey: "launchedBefore")
            if shelves.isEmpty, let screen = NSScreen.main {
                newShelf(near: CGPoint(x: screen.visibleFrame.midX - 120, y: screen.visibleFrame.midY), activate: false)
            }
        }
        WidgetBridge.shared.schedule()

        // `--settings-tab N` opens Settings on a tab (handy for screenshots).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--settings-tab"), i + 1 < args.count, let tab = Int(args[i + 1]) {
            SettingsWindowController.show(tab: tab)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Store.shared.saveNow()
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) shows Settings. This is also
    /// the way back in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.show()
        return false
    }

    /// Links from the widget: stash-app://new and stash-app://shelf/<id>.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == StashURL.scheme {
            switch url.host {
            case "new":
                newShelfFromMenu()
            case "shelf":
                if let id = UUID(uuidString: url.lastPathComponent), Store.shared.shelf(id) != nil {
                    open(id, activate: true)
                }
            default:
                break
            }
        }
    }

    // MARK: Settings

    private func applyPrefs() {
        shake.shakeEnabled = prefs.shakeEnabled
        shake.sensitivity = prefs.shakeSensitivity
        shake.modifier = prefs.modifierEnabled ? prefs.modifierKey.flag : nil
        shake.ignoredApps = Set(prefs.ignoredApps)
        shake.apply()

        statusItem.isVisible = prefs.showMenuBarIcon
        statusItem.button?.image = prefs.menuBarIcon.image

        HotkeyCenter.shared.register(id: 1, prefs.hotkeyNewShelf) { [weak self] in self?.newShelfFromMenu() }
        HotkeyCenter.shared.register(id: 2, prefs.hotkeyClipboard) { [weak self] in self?.newShelfFromClipboard() }

        watcher.update(prefs.watchedFolders)
        shelves.values.forEach { $0.panel.applySpaces() }
    }

    // MARK: Shelves

    @discardableResult
    func newShelf(near point: CGPoint, activate: Bool) -> ShelfController {
        newShelf(at: ShelfController.placement(near: point), activate: activate)
    }

    /// For shelves not created by shaking: menu, shortcut, widget, watched folders.
    @discardableResult
    func newShelfFromMenu(activate: Bool = true) -> ShelfController {
        let origin = ShelfController.placement(prefs.shelfLocation, pointer: NSEvent.mouseLocation)
        return newShelf(at: cascade(origin), activate: activate)
    }

    func newShelfFromClipboard() {
        let c = newShelfFromMenu()
        if !c.accept(NSPasteboard.general) {
            NSSound.beep()
            c.close()
        }
    }

    private func newShelf(at origin: CGPoint, activate: Bool) -> ShelfController {
        let shelf = Shelf(origin: origin)
        Store.shared.add(shelf)
        return open(shelf.id, activate: activate)
    }

    /// Moves a new shelf down a little while another one already sits in that spot.
    private func cascade(_ origin: CGPoint) -> CGPoint {
        var p = origin
        while shelves.values.contains(where: { abs($0.panel.frame.minX - p.x) < 4 && abs($0.panel.frame.maxY - (p.y + ShelfController.compactSize.height)) < 4 }) {
            p.y -= 28
            p.x -= 28
        }
        return p
    }

    @discardableResult
    func open(_ id: UUID, activate: Bool) -> ShelfController {
        if let c = shelves[id] {
            c.show(activate: true)
            return c
        }
        Store.shared.update(id, touch: false) { $0.isOpen = true }
        let shelf = Store.shared.shelf(id) ?? Shelf(id: id)
        var origin = shelf.origin ?? ShelfController.placement(near: NSEvent.mouseLocation)
        let frame = NSRect(origin: origin, size: ShelfController.size(for: shelf))
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            origin = ShelfController.placement(near: NSEvent.mouseLocation)   // its screen is gone
        }
        let c = ShelfController(id: id, origin: origin)
        c.app = self
        shelves[id] = c
        c.show(activate: activate)
        return c
    }

    func shelfClosed(_ c: ShelfController) {
        shelves[c.id] = nil
        if shelves.isEmpty { Thumbs.shared.purge() }
    }

    private func folderGotFiles(_ folder: String, _ files: [URL]) {
        let items = files.map { ShelfItem.file($0) }
        if let id = folderShelves[folder], let c = shelves[id] {
            c.add(items)
            c.show(activate: false)
        } else {
            let c = newShelfFromMenu(activate: false)
            c.add(items)
            folderShelves[folder] = c.id
        }
    }

    // MARK: Menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(ClosureMenuItem(title: L("New Shelf")) { [weak self] in self?.newShelfFromMenu() })
        menu.addItem(ClosureMenuItem(title: L("New Shelf from Clipboard")) { [weak self] in self?.newShelfFromClipboard() })
        if !shelves.isEmpty {
            menu.addItem(ClosureMenuItem(title: L("Close All Shelves")) { [weak self] in
                self?.shelves.values.forEach { $0.close() }
            })
        }

        let recent = Store.shared.recent.prefix(8)
        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: L("Recent Shelves")))
            for s in recent {
                let item = ClosureMenuItem(title: s.title) { [weak self] in self?.open(s.id, activate: true) }
                let img = Thumbs.shared.icon(for: s.items[0]).copy() as! NSImage
                img.size = NSSize(width: 16, height: 16)
                item.image = img
                item.state = s.isOpen ? .on : .off
                menu.addItem(item)
            }
            if recent.contains(where: { !$0.isOpen }) {
                menu.addItem(ClosureMenuItem(title: L("Clear History")) { Store.shared.clearHistory() })
            }
        }

        menu.addItem(.separator())
        let settings = ClosureMenuItem(title: L("Settings…")) { SettingsWindowController.show() }
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(ClosureMenuItem(title: L("About Stash")) {
            NSApp.activate(ignoringOtherApps: true)
            let link = "https://github.com/aleinanalytics/stash"
            let credits = NSAttributedString(string: link, attributes: [.link: URL(string: link)!,
                                                                        .font: NSFont.systemFont(ofSize: 11)])
            NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        })
        menu.addItem(NSMenuItem(title: L("Quit Stash"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}
