import Foundation

/// Code compiled into both the app and the widget extension.

enum StashPaths {
    /// The real home folder. Inside the sandboxed widget NSHomeDirectory() points at the
    /// extension's container, so the user database is asked directly.
    static var home: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static var support: URL { home.appendingPathComponent("Library/Application Support/Stash", isDirectory: true) }

    /// The only folder the widget may read (see Resources/Widget.entitlements).
    static var widgetDir: URL { support.appendingPathComponent("Widget", isDirectory: true) }
    static var widgetJSON: URL { widgetDir.appendingPathComponent("recent.json") }
}

enum StashURL {
    static let scheme = "stash-app"
    static var newShelf: URL { URL(string: "\(scheme)://new")! }
    static func shelf(_ id: UUID) -> URL { URL(string: "\(scheme)://shelf/\(id.uuidString)")! }
}

/// What the app publishes for the widget.
struct WidgetShelf: Codable, Identifiable, Hashable {
    let id: UUID
    let title: String
    let count: Int
    let updated: Date
    let isOpen: Bool
    let thumb: String?
}

struct WidgetSnapshot: Codable {
    var shelves: [WidgetShelf]
}

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func itemCountText(_ n: Int) -> String {
    n == 1 ? L("1 item") : String(format: L("%d items"), n)
}
