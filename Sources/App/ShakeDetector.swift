import AppKit

/// Notices when the user shakes the pointer, or holds a modifier key, while dragging something.
///
/// How it stays cheap:
/// - A global monitor for `leftMouseDragged` only wakes the app while a mouse button is held
///   and the pointer moves. It needs no Accessibility or Input Monitoring permission.
/// - While the button is held, a 60 Hz timer samples the pointer. It stops on release,
///   so at rest Stash runs no timer at all.
/// - The system drag pasteboard changes when a real drag (files, text, images) starts.
///   Moving windows or selecting text never touches it, so those never open a shelf.
@MainActor
final class ShakeDetector {
    enum Sensitivity: Int, CaseIterable {
        case low, medium, high
        /// Minimum distance of each stroke (points) and how many turns are needed.
        var travel: CGFloat { [70, 45, 28][rawValue] }
        var turns: Int { [4, 3, 3][rawValue] }
    }

    var onShake: ((CGPoint) -> Void)?
    var sensitivity: Sensitivity = .medium
    var shakeEnabled = true
    /// Holding this key during a drag opens a shelf right away. nil turns it off.
    var modifier: NSEvent.ModifierFlags?
    /// Bundle identifiers of apps whose drags are left alone.
    var ignoredApps: Set<String> = []

    /// Starts or stops listening according to the settings above.
    func apply() {
        (shakeEnabled || modifier != nil) ? start() : stop()
    }

    private var monitor: Any?
    private var timer: Timer?
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var baseline = 0
    private var fired = false
    private var dragSeen = false

    private var startX: CGFloat?
    private var direction: CGFloat = 0
    private var extreme: CGFloat = 0
    private var turns: [TimeInterval] = []
    private let window: TimeInterval = 0.8

    init() { baseline = dragPasteboard.changeCount }

    /// Stash's own drags write to the drag pasteboard too; call this after them.
    func resync() { baseline = dragPasteboard.changeCount }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginGesture() }
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        endGesture()
    }

    private func beginGesture() {
        guard timer == nil else { return }
        dragSeen = false
        startX = nil
        direction = 0
        turns.removeAll()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func endGesture() {
        timer?.invalidate()
        timer = nil
        fired = false
        baseline = dragPasteboard.changeCount
    }

    private func tick() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { endGesture(); return }
        guard !fired, dragPasteboard.changeCount != baseline else { return }
        if !dragSeen {
            // First moment of a real drag: skip it entirely if it comes from an ignored app.
            dragSeen = true
            if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, ignoredApps.contains(id) {
                fired = true
                return
            }
        }
        if let modifier, NSEvent.modifierFlags.contains(modifier) {
            fire()
            return
        }
        if shakeEnabled { feed(NSEvent.mouseLocation.x, ProcessInfo.processInfo.systemUptime) }
    }

    private func fire() {
        fired = true   // one shelf per drag
        onShake?(NSEvent.mouseLocation)
    }

    private func feed(_ x: CGFloat, _ now: TimeInterval) {
        let travel = sensitivity.travel
        guard let s = startX else { startX = x; extreme = x; return }

        if direction == 0 {
            if abs(x - s) >= travel { direction = x > s ? 1 : -1; extreme = x }
            return
        }
        if (x - extreme) * direction > 0 { extreme = x; return }   // still moving the same way
        guard abs(x - extreme) >= travel else { return }            // small wobble

        direction = -direction
        extreme = x
        turns.append(now)
        turns.removeAll { now - $0 > window }
        if turns.count >= sensitivity.turns { fire() }
    }
}
