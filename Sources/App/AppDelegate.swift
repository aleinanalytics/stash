import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let shake = ShakeDetector()
    private var statusItem: NSStatusItem!
    private var shelves: [UUID: ShelfController] = [:]
    private let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["shakeEnabled": true, "shakeSensitivity": ShakeDetector.Sensitivity.medium.rawValue])

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "tray.full", accessibilityDescription: "Stash")
        icon?.isTemplate = true
        statusItem.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Store.shared.onChange = { WidgetBridge.shared.schedule() }
        for s in Store.shared.shelves where s.isOpen {
            if s.items.isEmpty { Store.shared.update(s.id, touch: false) { $0.isOpen = false } } else { open(s.id, activate: false) }
        }

        shake.onShake = { [weak self] point in self?.newShelf(near: point, activate: false) }
        applyShakeSettings()

        if !defaults.bool(forKey: "launchedBefore") {
            defaults.set(true, forKey: "launchedBefore")
            if shelves.isEmpty, let screen = NSScreen.main {
                newShelf(near: CGPoint(x: screen.visibleFrame.midX - 120, y: screen.visibleFrame.midY), activate: false)
            }
        }
        WidgetBridge.shared.schedule()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Store.shared.saveNow()
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) gives a new shelf.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        newShelf(near: NSEvent.mouseLocation, activate: true)
        return false
    }

    /// Links from the widget: stash-app://new and stash-app://shelf/<id>.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == StashURL.scheme {
            switch url.host {
            case "new":
                newShelf(near: NSEvent.mouseLocation, activate: true)
            case "shelf":
                if let id = UUID(uuidString: url.lastPathComponent), Store.shared.shelf(id) != nil {
                    open(id, activate: true)
                }
            default:
                break
            }
        }
    }

    // MARK: Shelves

    @discardableResult
    func newShelf(near point: CGPoint, activate: Bool) -> ShelfController {
        let shelf = Shelf(origin: ShelfController.placement(near: point))
        Store.shared.add(shelf)
        return open(shelf.id, activate: activate)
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

    // MARK: Settings

    private var sensitivity: ShakeDetector.Sensitivity {
        ShakeDetector.Sensitivity(rawValue: defaults.integer(forKey: "shakeSensitivity")) ?? .medium
    }

    private func applyShakeSettings() {
        shake.sensitivity = sensitivity
        shake.isEnabled = defaults.bool(forKey: "shakeEnabled")
    }

    // MARK: Menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(ClosureMenuItem(title: L("New Shelf")) { [weak self] in
            self?.newShelf(near: NSEvent.mouseLocation, activate: true)
        })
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
        let shakeItem = ClosureMenuItem(title: L("Shake to Open a Shelf")) { [weak self] in
            guard let self else { return }
            self.defaults.set(!self.defaults.bool(forKey: "shakeEnabled"), forKey: "shakeEnabled")
            self.applyShakeSettings()
        }
        shakeItem.state = defaults.bool(forKey: "shakeEnabled") ? .on : .off
        menu.addItem(shakeItem)

        let sensMenu = NSMenu()
        for (level, title) in [(ShakeDetector.Sensitivity.low, L("Low")), (.medium, L("Medium")), (.high, L("High"))] {
            let item = ClosureMenuItem(title: title) { [weak self] in
                self?.defaults.set(level.rawValue, forKey: "shakeSensitivity")
                self?.applyShakeSettings()
            }
            item.state = level == sensitivity ? .on : .off
            sensMenu.addItem(item)
        }
        let sensItem = NSMenuItem(title: L("Shake Sensitivity"), action: nil, keyEquivalent: "")
        sensItem.submenu = sensMenu
        menu.addItem(sensItem)

        let login = ClosureMenuItem(title: L("Open at Login")) {
            let service = SMAppService.mainApp
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: L("About Stash")) {
            NSApp.activate(ignoringOtherApps: true)
            let link = "https://github.com/aleinanalytics/stash"
            let credits = NSAttributedString(string: link, attributes: [.link: URL(string: link)!,
                                                                        .font: NSFont.systemFont(ofSize: 11)])
            NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        })
        let quit = NSMenuItem(title: L("Quit Stash"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }
}
