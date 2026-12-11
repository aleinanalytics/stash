import AppKit
import UniformTypeIdentifiers

/// The Settings window: a toolbar with one tab per pane. It is created when opened and
/// released when closed, so it costs no memory the rest of the time.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static var current: SettingsWindowController?

    static func show(tab: Int? = nil) {
        if current == nil { current = SettingsWindowController() }
        if let tab, let tabs = current?.contentViewController as? SettingsTabs, tab < tabs.tabViewItems.count {
            tabs.selectedTabViewItemIndex = tab
        }
        NSApp.activate(ignoringOtherApps: true)
        current?.window?.makeKeyAndOrderFront(nil)
    }

    private init() {
        let tabs = SettingsTabs()
        tabs.tabStyle = .toolbar
        let panes: [(Pane, String)] = [
            (GeneralPane(), "gearshape"),
            (ShelvesPane(), "tray.2"),
            (ShortcutsPane(), "keyboard"),
            (ActionsPane(), "bolt.circle"),
            (FoldersPane(), "folder.badge.plus"),
        ]
        for (pane, symbol) in panes {
            let item = NSTabViewItem(viewController: pane)
            item.label = pane.title ?? ""
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.label)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        tabs.fitWindow(animate: false)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated { Self.current = nil }
    }
}

final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow(animate: true)
    }

    /// Resizes the window to the selected pane, keeping its top edge in place.
    func fitWindow(animate: Bool) {
        guard let window = view.window, let pane = tabViewItems[selectedTabViewItemIndex].viewController else { return }
        let size = pane.view.fittingSize
        let content = NSRect(x: 0, y: 0, width: max(size.width, 520), height: size.height)
        var frame = window.frameRect(forContentRect: content)
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animate && window.isVisible)
    }
}

// MARK: Building blocks

private let handlerKey = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)

private final class Handler: NSObject {
    let run: (NSControl) -> Void
    init(_ run: @escaping (NSControl) -> Void) { self.run = run }
    @objc func fire(_ sender: NSControl) { run(sender) }
}

extension NSControl {
    func onAction(_ run: @escaping (NSControl) -> Void) {
        let handler = Handler(run)
        objc_setAssociatedObject(self, handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        target = handler
        action = #selector(Handler.fire(_:))
    }
}

/// Base pane: a two column grid (labels on the left, controls on the right).
@MainActor
class Pane: NSViewController {
    let prefs = Prefs.shared
    private var grid: NSGridView!
    private var sectionCount = 0

    override func loadView() {
        view = NSView()
        rebuild()
    }

    /// Subclasses add their rows here.
    func build() {}

    func rebuild() {
        grid?.removeFromSuperview()
        sectionCount = 0
        grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        build()
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -24),
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 30),
        ])
        (parent as? SettingsTabs)?.fitWindow(animate: true)
    }

    /// One labelled section: the label sits next to the first control.
    func section(_ label: String?, _ views: [NSView]) {
        for (i, v) in views.enumerated() {
            let title: NSView
            if i == 0, let label {
                title = NSTextField(labelWithString: label)
            } else {
                title = NSGridCell.emptyContentView
            }
            let row = grid.addRow(with: [title, v])
            if i == 0 && sectionCount > 0 { row.topPadding = 12 }
        }
        sectionCount += 1
    }

    func checkbox(_ title: String, _ value: Bool, _ set: @escaping (Bool) -> Void) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = value ? .on : .off
        b.onAction { set(($0 as! NSButton).state == .on) }
        return b
    }

    func popup(_ titles: [String], images: [NSImage?] = [], selected: Int, _ set: @escaping (Int) -> Void) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: titles)
        for (i, img) in images.enumerated() where i < p.numberOfItems { p.item(at: i)?.image = img }
        p.selectItem(at: selected)
        p.onAction { set(($0 as! NSPopUpButton).indexOfSelectedItem) }
        return p
    }

    func button(_ title: String, _ run: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .push
        b.onAction { _ in run() }
        return b
    }

    func note(_ text: String) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: text)
        t.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        t.textColor = .secondaryLabelColor
        t.preferredMaxLayoutWidth = 340
        return t
    }

    func hstack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        s.alignment = .firstBaseline
        return s
    }

    /// A rounded list with one removable row per entry.
    func list(_ rows: [(icon: NSImage?, title: String, tip: String?, remove: () -> Void)], empty: String) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        if rows.isEmpty {
            let t = NSTextField(labelWithString: empty)
            t.textColor = .tertiaryLabelColor
            stack.addArrangedSubview(t)
        }
        for r in rows {
            let icon = NSImageView(image: r.icon ?? NSImage())
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
            let label = NSTextField(labelWithString: r.title)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = r.tip
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle.fill", accessibilityDescription: L("Remove"))!,
                                  target: nil, action: nil)
            remove.isBordered = false
            remove.contentTintColor = .secondaryLabelColor
            remove.toolTip = L("Remove")
            remove.onAction { _ in r.remove() }
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            let row = NSStackView(views: [icon, label, spacer, remove])
            row.spacing = 6
            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -14).isActive = true
        }
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: 340),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        return box
    }
}

// MARK: Panes

final class GeneralPane: Pane {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        title = L("General")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        section(L("Startup:"), [
            checkbox(L("Open Stash at login"), prefs.launchAtLogin) { [prefs] in prefs.launchAtLogin = $0 },
        ])
        section(L("Menu bar:"), [
            checkbox(L("Show the icon in the menu bar"), prefs.showMenuBarIcon) { [prefs] in prefs.showMenuBarIcon = $0 },
            hstack([NSTextField(labelWithString: L("Icon:")),
                    popup(MenuBarIcon.allCases.map { _ in "" }, images: MenuBarIcon.allCases.map(\.image),
                          selected: prefs.menuBarIcon.rawValue) { [prefs] in prefs.menuBarIcon = MenuBarIcon(rawValue: $0) ?? .trayFull }]),
            note(L("With the icon hidden, open Stash again from the Applications folder to get here.")),
        ])
        section(L("History:"), [
            button(L("Clear Recent Shelves")) { Store.shared.clearHistory() },
        ])
        section(L("Data:"), [
            button(L("Show in Finder")) {
                try? FileManager.default.createDirectory(at: StashPaths.support, withIntermediateDirectories: true)
                NSWorkspace.shared.open(StashPaths.support)
            },
        ])
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let link = NSButton(title: "github.com/aleinanalytics/stash", target: nil, action: nil)
        link.isBordered = false
        link.contentTintColor = .linkColor
        link.onAction { _ in NSWorkspace.shared.open(URL(string: "https://github.com/aleinanalytics/stash")!) }
        section(L("Version:"), [NSTextField(labelWithString: "Stash \(version)"), link])
    }
}

final class ShelvesPane: Pane {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        title = L("Shelves")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        section(L("Open a shelf:"), [
            checkbox(L("When shaking the pointer while dragging"), prefs.shakeEnabled) { [prefs] in prefs.shakeEnabled = $0 },
            hstack([NSTextField(labelWithString: L("Sensitivity:")),
                    popup([L("Low"), L("Medium"), L("High")], selected: prefs.shakeSensitivity.rawValue) { [prefs] in
                        prefs.shakeSensitivity = .init(rawValue: $0) ?? .medium
                    }]),
            hstack([checkbox(L("When holding this key while dragging:"), prefs.modifierEnabled) { [prefs] in prefs.modifierEnabled = $0 },
                    popup(ModifierKey.allCases.map(\.title), selected: prefs.modifierKey.rawValue) { [prefs] in
                        prefs.modifierKey = .init(rawValue: $0) ?? .shift
                    }]),
        ])
        section(L("Position:"), [
            popup(ShelfLocation.allCases.map(\.title), selected: prefs.shelfLocation.rawValue) { [prefs] in
                prefs.shelfLocation = .init(rawValue: $0) ?? .pointer
            },
            note(L("For shelves opened from the menu, a shortcut, the widget or a watched folder. Shaking always opens the shelf next to the pointer.")),
        ])
        section(L("Dragging out:"), [
            checkbox(L("Always copy, never move"), prefs.copyInsteadOfMove) { [prefs] in prefs.copyInsteadOfMove = $0 },
            note(L("Otherwise Finder moves the files when you drop them on the same disk, and they leave the shelf.")),
            checkbox(L("Close the shelf after taking everything"), prefs.closeAfterDragOut) { [prefs] in prefs.closeAfterDragOut = $0 },
        ])
        section(L("Spaces:"), [
            checkbox(L("Keep each shelf on the desktop where it was opened"), prefs.currentSpaceOnly) { [prefs] in prefs.currentSpaceOnly = $0 },
        ])
        let apps = prefs.ignoredApps.map { id -> (icon: NSImage?, title: String, tip: String?, remove: () -> Void) in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            return (icon, name, id, { [weak self] in
                self?.prefs.ignoredApps.removeAll { $0 == id }
                self?.rebuild()
            })
        }
        section(L("Ignored apps:"), [
            list(apps, empty: L("None")),
            button(L("Add App…")) { [weak self] in self?.addApp() },
            note(L("Shaking or holding the key never opens a shelf while dragging from these apps.")),
        ])
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        prefs.ignoredApps = Array(Set(prefs.ignoredApps + ids)).sorted()
        rebuild()
    }
}

final class ShortcutsPane: Pane {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        title = L("Shortcuts")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let newShelf = ShortcutRecorder(hotkey: prefs.hotkeyNewShelf)
        newShelf.onChange = { [prefs] in prefs.hotkeyNewShelf = $0 }
        let clipboard = ShortcutRecorder(hotkey: prefs.hotkeyClipboard)
        clipboard.onChange = { [prefs] in prefs.hotkeyClipboard = $0 }
        section(L("New shelf:"), [newShelf])
        section(L("New shelf from clipboard:"), [
            clipboard,
            note(L("Click a field and press the keys, with Command, Option or Control. Esc cancels, Delete removes the shortcut. They work from any app.")),
        ])
    }
}

final class ActionsPane: Pane {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        title = L("Actions")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        section(L("Instant actions:"), [
            checkbox(L("Show them when dragging over an empty shelf"), prefs.instantActionsEnabled) { [prefs] in
                prefs.instantActionsEnabled = $0
            },
            note(L("Drop on an action to share right away, without keeping the files on the shelf.")),
        ])
        let boxes: [NSView] = InstantAction.allCases.map { action in
            let b = checkbox(action.title, prefs.instantActions.contains(action)) { [prefs] on in
                var list = prefs.instantActions.filter { $0 != action }
                if on { list.append(action) }
                prefs.instantActions = InstantAction.allCases.filter(list.contains)
            }
            // The icon goes inside the title: setting `image` would replace the check box itself.
            if let img = action.image?.copy() as? NSImage {
                let attachment = NSTextAttachment()
                attachment.image = img
                attachment.bounds = NSRect(x: 0, y: -4, width: 18, height: 18)
                let title = NSMutableAttributedString(attachment: attachment)
                title.append(NSAttributedString(string: "  " + action.title))
                title.addAttribute(.font, value: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                                   range: NSRange(location: 0, length: title.length))
                b.attributedTitle = title
            }
            b.isEnabled = action.service != nil
            return b
        }
        section(L("Show:"), boxes)
    }
}

final class FoldersPane: Pane {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        title = L("Folders")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let rows = prefs.watchedFolders.map { path -> (icon: NSImage?, title: String, tip: String?, remove: () -> Void) in
            (NSWorkspace.shared.icon(forFile: path), FileManager.default.displayName(atPath: path), path, { [weak self] in
                self?.prefs.watchedFolders.removeAll { $0 == path }
                self?.rebuild()
            })
        }
        section(L("Watched folders:"), [
            note(L("When a new file appears in one of these folders, it opens in a shelf. Stash waits for the system to report changes, so it uses nothing while idle.")),
            list(rows, empty: L("None")),
            hstack([
                button(L("Add Folder…")) { [weak self] in self?.chooseFolder() },
                button(L("Add Screenshots")) { [weak self] in self?.add(Self.screenshotsFolder) },
                button(L("Add Downloads")) { [weak self] in
                    self?.add(StashPaths.home.appendingPathComponent("Downloads").path)
                },
            ]),
            note(L("macOS may ask for permission the first time Stash reads a folder.")),
        ])
    }

    private static var screenshotsFolder: String {
        let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        let path = (custom.map { ($0 as NSString).expandingTildeInPath }) ?? StashPaths.home.appendingPathComponent("Desktop").path
        return path
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { add($0.path) }
    }

    private func add(_ path: String) {
        guard !prefs.watchedFolders.contains(path) else { return }
        prefs.watchedFolders.append(path)
        rebuild()
    }
}
