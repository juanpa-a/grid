import AppKit
import Core

/// Applies the workspace rules to the Mac: shows, hides and focuses apps.
@MainActor
final class Workspaces {
    private(set) var model: WorkspaceModel
    var columns = 0
    /// The active workspace, or the list of them, is a different one.
    var onChange: (() -> Void)?

    private static let settleTime = 0.25
    /// What was read this long ago, right before a switch, is still true.
    private static let freshness = 0.3
    /// How long the old workspace waits for the new one. The slide gives up a bit later.
    private static let hideLimit = 0.12

    private let windows: WindowList
    /// What was on screen in each workspace when it was last seen, front to back. That includes the
    /// guests: if one was in front, it will be in front again.
    private var lastSeen: [String: (windows: [WindowInfo], apps: Set<String>, date: Date)] = [:]
    /// Guests are the windows of apps without a workspace, which show in all of them. As of the last switch.
    private var guests: Set<CGWindowID> = []
    /// The app of the guest that got the focus on arrival, if any.
    private var focusedGuest: pid_t?
    /// The window that got the focus on arrival, and which request that was.
    private var arrival: (window: CGWindowID, pid: pid_t, turn: Int)?
    /// What each app was last asked to be. Apps answer a little later than a fast series of switches.
    private var requested: [pid_t: WorkspaceModel.Visibility] = [:]
    /// The apps asked to hide that haven't answered. Any other app that hides did it by hand.
    private var hiding: [String: Date] = [:]
    private var lastSwitch = Date.distantPast
    private var settling: DispatchWorkItem?
    private var leaving: DispatchWorkItem?
    private var observation: NSKeyValueObservation?
    /// Asking macOS for the open apps and the windows takes some 10 ms each, and one switch needs them several times.
    private var knownApps: (list: [App], date: Date)?
    private var knownWindows: (list: [WindowInfo], date: Date)?

    init(windows: WindowList, workspaces: [Workspace]) {
        self.windows = windows
        model = Self.fresh(workspaces)
    }

    func start() {
        observe(NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.didActivate($0) }
        observe(NSWorkspace.didHideApplicationNotification) { [weak self] in self?.didHide($0) }
        observe(NSWorkspace.didUnhideApplicationNotification) { [weak self] in self?.model.didUnhide($0) }
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            onMain { self?.knownApps = nil }
        }
        settle(focusing: false)
    }

    /// Leaves the Mac as if this app had never been here.
    func showEverything() {
        settling?.cancel()
        leaving?.cancel()
        for (id, app) in Self.running where model.visibility(of: id) == .hidden { app.unhide() }
    }

    /// With `destination`, goes there instead of staying: that is how an app you move takes you along.
    func replace(_ workspaces: [Workspace], goingTo destination: Int? = nil) {
        guard workspaces != model.workspaces else { return }
        let before = model
        model.replace(workspaces)
        let names = Set(workspaces.map(\.name))
        lastSeen = lastSeen.filter { names.contains($0.key) }
        // An app that belongs nowhere now shows everywhere, so it has to come out of hiding.
        for (id, app) in running where before.owner(of: id) != nil && model.owner(of: id) == nil { app.unhide() }
        if let destination, destination != model.activeIndex {
            go(to: destination, focusing: false)
        } else {
            settle(focusing: false)
        }
        onChange?()
    }

    func rename(_ workspace: String, to name: String) { lastSeen[name] = lastSeen.removeValue(forKey: workspace) }

    /// Bundle IDs of the apps that are open.
    var open: Set<String> { Set(running.map(\.id)) }

    /// Open apps without a workspace, by name.
    var unassigned: [(id: String, name: String)] {
        running.filter { model.owner(of: $0.id) == nil }
            .map { (id: $0.id, name: $0.app.localizedName ?? "") }
            .sorted { $0.name < $1.name }
    }

    /// The ones you can move through with the shortcuts.
    var reachable: Set<Int> { model.grid(columns: columns, running: open) }

    func isOpen(_ workspace: Workspace) -> Bool { running.contains { workspace.apps[$0.id] != nil } }

    // MARK: - Switching

    /// Reads now what a switch will need in a moment.
    func prepare() {
        knownApps = (Self.running, Date())
        knownWindows = (windows.visible(), Date())
    }

    func neighbor(_ direction: Direction) -> Int? {
        model.neighbor(direction, columns: columns, running: open)
    }

    /// Whether a picture of a workspace taken at `date` shows it as it will look on arrival. It has to be
    /// from when you left, and since then apps may have been closed or given to another workspace, and
    /// guests moved.
    func isFaithful(_ index: Int, from date: Date) -> Bool {
        let workspace = model.workspaces[index]
        guard let seen = lastSeen[workspace.name], date > seen.date - 0.6 else { return false }
        let open = open
        guard seen.apps == Set(workspace.apps.keys), seen.windows.allSatisfy({
            // A program that isn't a proper app has no ID.
            $0.bundleID.isEmpty || open.contains($0.bundleID) && (workspace.apps[$0.bundleID] != nil || model.owner(of: $0.bundleID) == nil)
        }) else { return false }
        let guests = onScreen.filter { model.owner(of: $0.bundleID) == nil }
        guard let front = seen.windows.first else { return guests.isEmpty }
        guard model.owner(of: front.bundleID) == nil else { return true }
        return guests.contains { $0.id == front.id && $0.frame == front.frame }
    }

    /// Whether the active workspace has something on screen, if it has anything to show, and the others nothing.
    var isUncovered: Bool {
        let shown = windows.visible().map { model.visibility(of: $0.bundleID) }
        return !shown.contains(.hidden)
            && (shown.contains(.shown) || !running.contains { model.visibility(of: $0.id) == .shown })
    }

    /// Apps take a moment to show and hide. This tells when the screen finally has the active workspace.
    var hasArrived: Bool {
        let visible = windows.visible()
        if let arrival, !hasChosen(since: arrival.turn) {
            // Another app in front would show for a moment, until the focus is put right.
            guard visible.first?.pid == arrival.pid,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == arrival.pid else { return false }
        }
        let shown = Set(visible.map(\.bundleID))
        let expected = Set((lastSeen[model.active.name]?.windows ?? []).map(\.bundleID)).intersection(open)
            .filter { model.visibility(of: $0) == .shown }
        return expected.isSubset(of: shown) && !shown.contains { model.visibility(of: $0) == .hidden }
    }

    /// With `focusing` off, the app that brought us here keeps the focus.
    func go(to index: Int, focusing: Bool = true) {
        guard index != model.activeIndex, model.workspaces.indices.contains(index) else { return }
        // Halfway through another switch the screen still shows a bit of both.
        if isSettled {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let visible = Arrival.order(onScreen) { $0.pid == front }
            lastSeen[model.active.name] = (
                visible.filter { model.visibility(of: $0.bundleID) != .hidden }, Set(model.active.apps.keys), Date()
            )
            guests = Set(visible.filter { model.owner(of: $0.bundleID) == nil }.map(\.id))
            requested.removeAll()
        }
        knownWindows = nil
        arrival = nil
        model.activate(index)
        lastSwitch = Date()

        // The new workspace comes to the front before the old one hides. That way it looks instant,
        // and macOS never has to pick another app to activate.
        let members = running.filter { model.visibility(of: $0.id) == .shown }
        members.forEach { request(.shown, $0.app) }
        if focusing { focusFront(of: members.map(\.app)) }
        leaving?.cancel()
        if arrival == nil { hideOthers() } else { hideOthers(before: Date() + Self.hideLimit) }

        onChange?()
        settling?.cancel()
        settling = after(Self.settleTime) { [weak self] in self?.settle(focusing: focusing) }
    }

    /// The app that gets the focus says it is active before its window is on screen. If the old workspace
    /// hides in between, macOS activates whichever app of the new one showed up first.
    private func hideOthers(before limit: Date) {
        leaving = after(0.008) { [weak self] in
            guard let self else { return }
            if windows.visible().first?.pid == arrival?.pid || Date() > limit {
                hideOthers()
            } else {
                hideOthers(before: limit)
            }
        }
    }

    private func hideOthers() {
        for (id, app) in running where model.visibility(of: id) == .hidden { request(.hidden, app) }
    }

    private var onScreen: [WindowInfo] {
        knownWindows.flatMap { $0.date > Date() - Self.freshness ? $0.list : nil } ?? windows.visible()
    }

    /// Until then the screen can have a bit of two workspaces.
    var isSettled: Bool { Date().timeIntervalSince(lastSwitch) > Self.settleTime }

    private func focusFront(of members: [NSRunningApplication]) {
        let pids = Set(members.map(\.processIdentifier))
        focusedGuest = nil
        let seen = lastSeen[model.active.name]?.windows ?? []
        if let window = seen.first(where: { pids.contains($0.pid) || guests.contains($0.id) }) {
            if !pids.contains(window.pid) { focusedGuest = window.pid }
            arrival = (window.id, window.pid, WindowFocus.focus(window.id, pid: window.pid))
        } else if let app = members.first {
            WindowFocus.focus(app: app.processIdentifier)
        } else if model.visibility(of: Self.finder) != .hidden,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.finder).first {
            WindowFocus.focus(app: app.processIdentifier)
        } else {
            // Nothing to show here, and the app that is leaving shouldn't get what you type.
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    /// Some apps are slow or stubborn, so the result is checked once things calm down.
    private func settle(focusing: Bool, isRetry: Bool = false) {
        requested.removeAll()
        for (id, app) in running { request(model.visibility(of: id), app) }

        let visible = windows.visible()
        let mine = visible.filter { model.active.apps[$0.bundleID] != nil || $0.pid == focusedGuest }
        let front = NSWorkspace.shared.frontmostApplication
        if focusing, let arrival, !hasChosen(since: arrival.turn) {
            switch Arrival.step(
                target: arrival.pid, frontmost: front?.processIdentifier, visible: visible.map(\.pid), isRetry: isRetry
            ) {
            case .done: return
            case .focus:
                let window = visible.first { $0.id == arrival.window } ?? visible.first { $0.pid == arrival.pid }
                guard let window else { return }
                self.arrival = (window.id, window.pid, WindowFocus.focus(window.id, pid: window.pid))
                return
            case .wait:
                settling = after(0.6) { [weak self] in self?.settle(focusing: true, isRetry: true) }
                return
            case .giveUp: break
            }
        }
        if let own = mine.first(where: { $0.pid == front?.processIdentifier }) {
            // Apps that reappear can cover the one in use.
            if visible.first?.pid != own.pid { WindowFocus.focus(own.id, pid: own.pid) }
        } else if focusing, let first = mine.first {
            // The focus went to an app without a window here. It may also be on its way to its own
            // full screen space, so it gets a moment before the focus moves on.
            if !isRetry, model.active.apps[front?.bundleIdentifier ?? ""] != nil {
                settling = after(0.6) { [weak self] in self?.settle(focusing: true, isRetry: true) }
            } else {
                WindowFocus.focus(first.id, pid: first.pid)
            }
        }
    }

    /// Whether the person picked a window after arriving, with ⌘ Tab or a click. Then that one keeps the focus.
    private func hasChosen(since turn: Int) -> Bool {
        let click = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown)
        return !WindowFocus.isLatest(turn) || click < Date().timeIntervalSince(lastSwitch)
    }

    private func request(_ visibility: WorkspaceModel.Visibility, _ app: NSRunningApplication) {
        let current = requested[app.processIdentifier] ?? (app.isHidden ? .hidden : .shown)
        guard visibility != .untouched, visibility != current else { return }
        requested[app.processIdentifier] = visibility
        if visibility == .shown {
            app.unhide()
        } else {
            if let id = app.bundleIdentifier { hiding[id] = Date() }
            app.hide()
        }
    }

    // MARK: - Following the person

    /// Opening an app from the Dock, a launcher or a notification takes you to its workspace.
    private func didActivate(_ id: String) {
        model.didUnhide(id)
        guard isSettled, let owner = model.owner(of: id), owner != model.activeIndex else { return }
        go(to: owner, focusing: false)
    }

    private func didHide(_ id: String) {
        guard let asked = hiding.removeValue(forKey: id), asked > Date() - 5 else { return model.didHide(id) }
        // A slow app can hide after you are already back.
        guard model.visibility(of: id) == .shown else { return }
        let apps = running.filter { $0.id == id }
        apps.forEach { $0.app.unhide() }
        // By hiding it gave the focus away.
        if let arrival, apps.contains(where: { $0.app.processIdentifier == arrival.pid }) {
            settling?.cancel()
            settling = after(Self.settleTime) { [weak self] in self?.settle(focusing: true) }
        }
    }

    // MARK: - Reading the Mac

    private typealias App = (id: String, app: NSRunningApplication)

    private var running: [App] {
        if let knownApps, knownApps.date > Date() - 1 { return knownApps.list }
        let apps = Self.running
        knownApps = (apps, Date())
        return apps
    }

    private static var running: [App] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return (id, app)
        }
    }

    private static let finder = "com.apple.finder"

    private static func fresh(_ workspaces: [Workspace]) -> WorkspaceModel {
        WorkspaceModel(
            workspaces, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            running: Set(running.map(\.id))
        )
    }

    private func observe(_ name: Notification.Name, _ body: @escaping @MainActor (String) -> Void) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let id = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated { body(id) }
        }
    }
}
