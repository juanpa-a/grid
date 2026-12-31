import AppKit
import Core

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let bundleID: String
    let title: String
    let frame: CGRect
}

/// Reads the visible windows straight from the WindowServer, front to back. That order is the
/// most-recently-used order, so there is no history to track or to fall out of sync.
@MainActor
final class WindowList {
    private struct App {
        let running: NSRunningApplication
        let bundleID: String
        let name: String
        var icon: NSImage?
    }

    private var apps: [pid_t: App] = [:]
    private var ghosts: Set<CGWindowID> = []
    private let queue = DispatchQueue(label: "grid.windows", qos: .userInitiated)

    func start() {
        NSWorkspace.shared.runningApplications.forEach { _ = app($0.processIdentifier) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier else { return }
            MainActor.assumeIsolated { _ = self?.apps.removeValue(forKey: pid) }
        }
    }

    func icon(for pid: pid_t) -> NSImage? {
        guard let app = app(pid) else { return nil }
        // Some apps start without a Dock icon and get one later.
        if app.icon == nil { readIcon(of: app.running) }
        return app.icon
    }

    /// Apps of other workspaces are hidden, except for a moment right after a switch.
    func visible() -> [WindowInfo] {
        onScreen().filter { !ghosts.contains($0.id) }
    }

    private func onScreen() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 100, frame.height >= 60,
                  let app = app(pid), app.running.activationPolicy == .regular, !app.running.isHidden
            else { return nil }
            let title = entry[kCGWindowName as String] as? String ?? ""
            return WindowInfo(
                id: id, pid: pid, bundleID: app.bundleID,
                title: title.isEmpty ? app.name : title, frame: frame
            )
        }
    }

    /// Some apps keep invisible or helper windows on screen. Accessibility tells them apart, and since
    /// it can be slow it runs in the background and only updates what the next opening skips.
    func findGhosts() {
        let windows = onScreen()
        let byApp = Dictionary(grouping: windows, by: \.pid)
        let checked = Set(windows.map(\.id))
        queue.async { [weak self] in
            var found: Set<CGWindowID> = []
            for (pid, windows) in byApp {
                guard let real = AX.windows(of: pid), !real.isEmpty else { continue }
                found.formUnion(Set(windows.map(\.id)).subtracting(real.map(\.id)))
            }
            let ghosts = found
            onMain {
                guard let self else { return }
                self.ghosts = self.ghosts.subtracting(checked).union(ghosts)
            }
        }
    }

    private func app(_ pid: pid_t) -> App? {
        // macOS reuses the numbers of the ones that quit.
        if let known = apps[pid], !known.running.isTerminated { return known }
        guard let running = NSRunningApplication(processIdentifier: pid) else { return nil }
        let app = App(
            running: running, bundleID: running.bundleIdentifier ?? "", name: running.localizedName ?? "", icon: nil
        )
        apps[pid] = app
        if running.activationPolicy == .regular { readIcon(of: running) }
        return app
    }

    /// The first read of an icon can take tens of milliseconds.
    private func readIcon(of app: NSRunningApplication) {
        queue.async { [weak self] in
            guard let icon = app.icon?.drawn() else { return }
            onMain { self?.apps[app.processIdentifier]?.icon = icon }
        }
    }
}
