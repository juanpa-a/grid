import AppKit
import ApplicationServices

/// Opens and closes the app, and tells Blood what macOS says about apps and screens.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var isLocked = false
    /// Another user has the screen.
    private var isSwitchedOut = false
    private var isAway: Bool { isLocked || isSwitchedOut }
    private var screens = AppDelegate.geometry
    private var activity: NSObjectProtocol?
    private var observation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOlderCopies()
        // Without this macOS puts apps with no windows to sleep, and the first shortcut feels slow.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Answer shortcuts right away"
        )
        Core.start()
        watchApps()
        watchLock()
        if Core.info.is_new { welcome() }
        askForPermissions()

        #if BENCH
        BenchDriver.start()
        #endif
        #if DEBUG
        let check = SelfCheck()
        Task { await check?.run() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        // When a newer copy takes over, the workspaces are already its business.
        Core.stop(showingApps: otherCopies.isEmpty)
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

    // MARK: - What macOS says

    private func watchApps() {
        let center = NSWorkspace.shared.notificationCenter
        let changes: [(Notification.Name, (NSRunningApplication) -> Void)] = [
            (NSWorkspace.didActivateApplicationNotification, { Core.send(.activated, $0.bundleIdentifier ?? "") }),
            (NSWorkspace.didHideApplicationNotification, { Core.send(.hidden, $0.bundleIdentifier ?? "") }),
            (NSWorkspace.didUnhideApplicationNotification, { Core.send(.shown, $0.bundleIdentifier ?? "") }),
            (NSWorkspace.didTerminateApplicationNotification, {
                Core.send(.appQuit, Int($0.processIdentifier))
                Host.shared.icons.forget($0.processIdentifier)
            }),
        ]
        for (name, change) in changes {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { change(app) }
            }
        }
        observation = NSWorkspace.shared.observe(\.runningApplications) { _, _ in
            onMain { Core.send(.appsChanged) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    /// macOS also says the screens changed when the brightness does, over and over.
    private func screensChanged() {
        guard Self.geometry != screens else { return }
        screens = Self.geometry
        Core.send(.screensChanged)
    }

    private static var geometry: [String] {
        NSScreen.screens.map { "\($0.displayID ?? 0) \($0.frame) \($0.backingScaleFactor)" }
    }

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
                    if self.isAway != wasAway { Core.send(.away, self.isAway ? 1 : 0) }
                }
            }
        }
    }

    // MARK: - Permissions

    private func askForPermissions() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }
}
