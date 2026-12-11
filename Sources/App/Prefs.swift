import AppKit
import ServiceManagement

enum ShelfLocation: Int, CaseIterable {
    case pointer, topRight, topLeft, bottomRight, bottomLeft, center

    var title: String {
        [L("Next to the pointer"), L("Top right corner"), L("Top left corner"),
         L("Bottom right corner"), L("Bottom left corner"), L("Center of the screen")][rawValue]
    }
}

enum ModifierKey: Int, CaseIterable {
    case shift, option, control, command

    var flag: NSEvent.ModifierFlags { [.shift, .option, .control, .command][rawValue] }
    var title: String { ["⇧ Shift", "⌥ Option", "⌃ Control", "⌘ Command"][rawValue] }
}

enum MenuBarIcon: Int, CaseIterable {
    case trayFull, tray, stack, archive

    var symbol: String { ["tray.full", "tray", "square.stack", "archivebox"][rawValue] }
    var image: NSImage? {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stash")
        img?.isTemplate = true
        return img
    }
}

enum InstantAction: String, CaseIterable {
    case airDrop, messages, mail

    var service: NSSharingService? {
        switch self {
        case .airDrop: return NSSharingService(named: .sendViaAirDrop)
        case .messages: return NSSharingService(named: .composeMessage)
        case .mail: return NSSharingService(named: .composeEmail)
        }
    }

    var title: String { [L("AirDrop"), L("Messages"), L("Mail")][Self.allCases.firstIndex(of: self)!] }
    var image: NSImage? { service?.image }
}

/// A global keyboard shortcut. `modifiers` uses Carbon flags (cmdKey, optionKey...).
struct Hotkey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String
}

/// Every setting, stored in UserDefaults. Changing one posts `Prefs.changed`.
@MainActor
final class Prefs {
    static let shared = Prefs()
    static let changed = Notification.Name("StashPrefsChanged")

    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "shakeEnabled": true,
            "shakeSensitivity": ShakeDetector.Sensitivity.medium.rawValue,
            "modifierEnabled": false,
            "modifierKey": ModifierKey.shift.rawValue,
            "shelfLocation": ShelfLocation.pointer.rawValue,
            "copyInsteadOfMove": false,
            "closeAfterDragOut": false,
            "currentSpaceOnly": false,
            "showMenuBarIcon": true,
            "menuBarIcon": MenuBarIcon.trayFull.rawValue,
            "instantActionsEnabled": true,
            "instantActions": InstantAction.allCases.map(\.rawValue),
        ])
    }

    private func post() { NotificationCenter.default.post(name: Self.changed, object: nil) }

    private func bool(_ key: String) -> Bool { d.bool(forKey: key) }
    private func set(_ value: Any?, _ key: String) { d.set(value, forKey: key); post() }

    var shakeEnabled: Bool { get { bool("shakeEnabled") } set { set(newValue, "shakeEnabled") } }

    var shakeSensitivity: ShakeDetector.Sensitivity {
        get { .init(rawValue: d.integer(forKey: "shakeSensitivity")) ?? .medium }
        set { set(newValue.rawValue, "shakeSensitivity") }
    }

    var modifierEnabled: Bool { get { bool("modifierEnabled") } set { set(newValue, "modifierEnabled") } }

    var modifierKey: ModifierKey {
        get { .init(rawValue: d.integer(forKey: "modifierKey")) ?? .shift }
        set { set(newValue.rawValue, "modifierKey") }
    }

    var shelfLocation: ShelfLocation {
        get { .init(rawValue: d.integer(forKey: "shelfLocation")) ?? .pointer }
        set { set(newValue.rawValue, "shelfLocation") }
    }

    var copyInsteadOfMove: Bool { get { bool("copyInsteadOfMove") } set { set(newValue, "copyInsteadOfMove") } }
    var closeAfterDragOut: Bool { get { bool("closeAfterDragOut") } set { set(newValue, "closeAfterDragOut") } }
    var currentSpaceOnly: Bool { get { bool("currentSpaceOnly") } set { set(newValue, "currentSpaceOnly") } }
    var showMenuBarIcon: Bool { get { bool("showMenuBarIcon") } set { set(newValue, "showMenuBarIcon") } }

    var menuBarIcon: MenuBarIcon {
        get { .init(rawValue: d.integer(forKey: "menuBarIcon")) ?? .trayFull }
        set { set(newValue.rawValue, "menuBarIcon") }
    }

    /// Bundle identifiers of apps whose drags never open a shelf.
    var ignoredApps: [String] {
        get { d.stringArray(forKey: "ignoredApps") ?? [] }
        set { set(newValue, "ignoredApps") }
    }

    /// Folders whose new files open in a shelf.
    var watchedFolders: [String] {
        get { d.stringArray(forKey: "watchedFolders") ?? [] }
        set { set(newValue, "watchedFolders") }
    }

    var instantActionsEnabled: Bool {
        get { bool("instantActionsEnabled") }
        set { set(newValue, "instantActionsEnabled") }
    }

    var instantActions: [InstantAction] {
        get { (d.stringArray(forKey: "instantActions") ?? []).compactMap(InstantAction.init(rawValue:)) }
        set { set(newValue.map(\.rawValue), "instantActions") }
    }

    var activeInstantActions: [InstantAction] {
        instantActionsEnabled ? InstantAction.allCases.filter { instantActions.contains($0) && $0.service != nil } : []
    }

    var hotkeyNewShelf: Hotkey? { get { hotkey("hotkeyNewShelf") } set { setHotkey(newValue, "hotkeyNewShelf") } }
    var hotkeyClipboard: Hotkey? { get { hotkey("hotkeyClipboard") } set { setHotkey(newValue, "hotkeyClipboard") } }

    private func hotkey(_ key: String) -> Hotkey? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(Hotkey.self, from: $0) }
    }

    private func setHotkey(_ value: Hotkey?, _ key: String) {
        set(value.flatMap { try? JSONEncoder().encode($0) }, key)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            post()
        }
    }
}
