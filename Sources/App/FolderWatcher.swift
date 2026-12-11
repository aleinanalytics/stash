import AppKit

/// Watches folders for new files. The kernel wakes the app when a folder changes
/// (a vnode event on the folder), so idle cost is zero.
@MainActor
final class FolderWatcher {
    /// Called with the folder path and the new files in it.
    var onNewFiles: ((String, [URL]) -> Void)?

    private struct Watch {
        let source: DispatchSourceFileSystemObject
        var known: Set<String>
    }

    private var watches: [String: Watch] = [:]
    private var pending: [String: DispatchWorkItem] = [:]
    private var wanted: [String] = []

    init() {
        // A folder on a disk that is not mounted yet (or was ejected) is retried when a disk appears.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.update(self.wanted) }
        }
    }

    /// Files still being written by browsers and other apps.
    private static let partialExtensions: Set<String> = ["download", "crdownload", "part", "partial", "tmp", "opdownload"]

    func update(_ paths: [String]) {
        self.wanted = paths
        let wanted = Set(paths)
        for (path, watch) in watches where !wanted.contains(path) {
            watch.source.cancel()
            watches[path] = nil
        }
        for path in wanted where watches[path] == nil { start(path) }
    }

    private func start(_ path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke],
                                                               queue: .main)
        source.setEventHandler { [weak self, weak source] in
            MainActor.assumeIsolated {
                guard let self, let source else { return }
                if !source.data.intersection([.delete, .revoke]).isEmpty {
                    // The folder went away (deleted, or its disk was ejected): stop and wait for a mount.
                    source.cancel()
                    self.watches[path] = nil
                    return
                }
                self.scheduleScan(path)
            }
        }
        source.setCancelHandler { close(fd) }
        watches[path] = Watch(source: source, known: Set(Self.list(path)))
        source.resume()
    }

    /// Waits a moment so files that are renamed right after being created settle down.
    private func scheduleScan(_ path: String) {
        pending[path]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scan(path) }
        }
        pending[path] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func scan(_ path: String) {
        guard var watch = watches[path] else { return }
        let current = Set(Self.list(path))
        let added = current.subtracting(watch.known)
        watch.known = current
        watches[path] = watch

        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let files = added.sorted()
            .filter { !Self.partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { folder.appendingPathComponent($0) }
        if !files.isEmpty { onNewFiles?(path, files) }
    }

    private static func list(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }
    }
}
