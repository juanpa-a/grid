import AppKit
import ApplicationServices
import Core

/// Creates every part and connects them.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigStore()
    private let windows = WindowList()
    private let previews = Previews()
    private let hotKeys = HotKeys()
    private let swipe = SwipeTap()
    private let resizer = WindowResizer()
    private lazy var workspaces = Workspaces(windows: windows, workspaces: store.config.workspaces)
    private lazy var switcher = Switcher(windows: windows, previews: previews, workspaces: workspaces)
    private lazy var overview = Overview(
        store: store, windows: windows, previews: previews, workspaces: workspaces
    )
    private lazy var slide = Slide(previews: previews, workspaces: workspaces)
    private lazy var menu = StatusMenu(store: store, workspaces: workspaces)
    private lazy var keys = EventTap(shortcut: store.config.shortcuts.windows) { [switcher, overview] action in
        onMain {
            overview.close()
            switcher.handle(action)
        }
    }

    private var isListening = false
    private var isLocked = false
    /// Another user has the screen.
    private var isSwitchedOut = false
    private var isAway: Bool { isLocked || isSwitchedOut }
    private var screens = AppDelegate.geometry
    private var warmUp: DispatchWorkItem?
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOlderCopies()
        // Without this macOS puts apps with no windows to sleep, and the first shortcut feels slow.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Answer shortcuts right away"
        )

        windows.start()
        previews.onUpdate = { [weak self] subject, image in
            self?.switcher.update(subject, image)
            self?.overview.update(subject, image)
        }
        keys.onModifiers = { [weak self] held in
            onMain { self?.getReady(held) }
        }
        switcher.isShortcutHeld = { [weak self] in self?.keys.isHeld ?? false }
        switcher.onSessionEnd = { [weak self] in self?.keys.reset() }
        swipe.onSwipe = { [weak self] in
            // Like scrolling: the map follows the fingers, so swiping left brings what is on the right.
            self?.move($0.opposite)
        }
        swipe.onTouch = { [weak self] in
            if self?.overview.isOpen == false, self?.isAway == false { self?.slide.prepare() }
        }
        slide.onEnd = { [weak self] in
            self?.scheduleWarmUp()
            self?.getReady(EventTap.held)
        }
        menu.isListening = { [weak self] in self?.isListening ?? false }

        store.onChange = { [weak self] in self?.configure() }
        workspaces.onChange = { [weak self] in self?.workspaceChanged() }
        workspaces.start()
        configure()
        workspaceChanged()

        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleWarmUp() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        watchLock()
        listen()
        if store.isNew { welcome() }
        askForPermissions()

        #if DEBUG
        let check = SelfCheck(
            store: store, windows: windows, previews: previews, workspaces: workspaces, overview: overview, swipe: swipe,
            slide: slide
        )
        Task { await check?.run() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        // When a newer copy takes over, the workspaces are already its business.
        if otherCopies.isEmpty { workspaces.showEverything() }
    }

    private var otherCopies: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current && !$0.isTerminated }
    }

    /// Opening a newer build replaces the one already running.
    private func quitOlderCopies() { otherCopies.forEach { $0.terminate() } }

    /// Nothing in the app opens a window, so without this it looks like nothing happened.
    private func welcome() {
        let alert = NSAlert()
        alert.messageText = "Grid is in your menu bar"
        alert.informativeText = """
            1. Press ⌃; and click + to make a workspace.
            2. Drag apps to it. The ones you leave out show in every workspace.
            3. Move with ⌃H, ⌃J, ⌃K and ⌃L.

            macOS will ask for two permissions. Accessibility is for ⌘Tab. Screen Recording is for the previews \
            and the animation; pictures never leave this Mac's memory.
            """
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Lock screen

    /// The keys of the workspace panel are shortcuts: behind the lock screen they would take part of the password.
    /// And nobody is looking, so no picture is kept either.
    private func watchLock() {
        let system = DistributedNotificationCenter.default(), session = NSWorkspace.shared.notificationCenter
        let changes: [(NotificationCenter, Notification.Name, (AppDelegate) -> Void)] = [
            (system, Notification.Name("com.apple.screenIsLocked"), { $0.isLocked = true }),
            (system, Notification.Name("com.apple.screenIsUnlocked"), { $0.isLocked = false }),
            (session, NSWorkspace.sessionDidResignActiveNotification, { $0.isSwitchedOut = true }),
            (session, NSWorkspace.sessionDidBecomeActiveNotification, { $0.isSwitchedOut = false }),
        ]
        for (center, name, change) in changes {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let wasAway = self.isAway
                    change(self)
                    if self.isAway != wasAway { self.awayChanged() }
                }
            }
        }
    }

    private func awayChanged() {
        configure()
        if isAway {
            warmUp?.cancel()
            overview.forget()
            switcher.forget()
            slide.forget()
            previews.forget()
        } else {
            scheduleWarmUp()
        }
    }

    // MARK: - Shortcuts

    /// Puts the config to work.
    private func configure() {
        let config = store.config
        workspaces.columns = config.columns
        workspaces.replace(config.workspaces)
        previews.keep(Set(config.workspaces.map(\.name)))
        keys.shortcut = config.shortcuts.windows
        swipe.fingers = isAway ? 0 : config.swipeFingers

        hotKeys.removeAll()
        guard !isAway else { return }
        // With nowhere to go, these keys are more useful to other apps.
        if config.workspaces.count > 1 {
            for direction in Direction.allCases {
                hotKeys.add(config.shortcuts[direction]) { [weak self] in self?.move(direction) }
            }
        }
        for shortcut in config.shortcuts.overview {
            hotKeys.add(shortcut) { [weak self] in
                // The welcome message would keep the clicks for itself.
                if NSApplication.shared.modalWindow == nil { self?.overview.toggle() }
            }
        }
        for (action, shortcut) in config.shortcuts.resize {
            hotKeys.add(shortcut) { [weak self] in
                // The window in use is under the panel, or on its way out.
                guard let self, !self.overview.isOpen, !self.switcher.isOpen, !self.slide.isShowing else { return }
                self.resizer.perform(action)
            }
        }
    }

    private func move(_ direction: Direction) {
        if overview.isOpen { overview.move(direction) } else { slide.move(direction) }
    }

    // MARK: - Staying ready

    /// ⌃ goes down a moment before the letter, long enough to have everything done by then.
    private func getReady(_ held: Modifiers) {
        let shortcuts = store.config.shortcuts
        guard !held.isEmpty, !isAway, !overview.isOpen, workspaces.model.workspaces.count > 1,
              Direction.allCases.contains(where: { !shortcuts[$0].isOff && shortcuts[$0].modifiers == held }) else { return }
        slide.prepare()
    }

    /// macOS also says the screens changed when the brightness does, over and over.
    private func screensChanged() {
        guard Self.geometry != screens else { return }
        screens = Self.geometry
        previews.forgetScreens()
        scheduleWarmUp()
    }

    private static var geometry: [String] {
        NSScreen.screens.map { "\($0.displayID ?? 0) \($0.frame) \($0.backingScaleFactor)" }
    }

    private func workspaceChanged() {
        previews.workspace = workspaces.model.active.name
        menu.refresh()
        scheduleWarmUp()
    }

    /// After each change, takes the pictures the next opening will need.
    private func scheduleWarmUp() {
        warmUp?.cancel()
        warmUp = after(0.35) { [weak self] in
            guard let self, !self.isAway, !self.switcher.isOpen, !self.overview.isOpen, !self.slide.isShowing else { return }
            self.overview.prepare()
            self.windows.findGhosts()
            let visible = self.windows.visible()
            let missing = visible.dropFirst().filter { self.previews.image(of: .window($0.id)) == nil }
            var requests = (visible.prefix(1) + missing).map {
                Previews.Request(subject: .window($0.id), size: $0.frame.size)
            }
            if let name = self.previews.workspace, let screen = NSScreen.main {
                let whole: [Previews.Subject] = [.desktop, .workspace(name)]
                requests = whole.map { .init(subject: $0, size: screen.frame.size) } + requests
            }
            self.previews.refresh(requests, maxAge: 3)
        }
    }

    // MARK: - Permissions

    private func askForPermissions() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    /// Keeps an eye on the permission: it can be granted or taken away at any moment.
    private func listen() {
        if AXIsProcessTrusted() {
            isListening = keys.start()
            // It relies on something undocumented. If that breaks, the rest goes on.
            _ = swipe.start()
        } else {
            isListening = false
            keys.stop()
            swipe.stop()
        }
        after(1) { [weak self] in self?.listen() }
    }
}
