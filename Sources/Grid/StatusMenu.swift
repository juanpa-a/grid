import AppKit
import Core
import ServiceManagement

/// The menu bar icon. It shows which workspace you are in and holds what has no shortcut.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var isListening: (() -> Bool)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let store: ConfigStore
    private let workspaces: Workspaces

    init(store: ConfigStore, workspaces: Workspaces) {
        self.store = store
        self.workspaces = workspaces
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    func refresh() {
        let active = workspaces.model.active
        let fallback = "rectangle.on.rectangle"
        item.button?.image = NSImage(
            systemSymbolName: active.icon, accessibilityDescription: active.name
        ) ?? NSImage(systemSymbolName: fallback, accessibilityDescription: active.name)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let problem = store.problem {
            menu.addItem(withTitle: "Error in config.json: \(problem)", action: nil, keyEquivalent: "")
        }
        if isListening?() == false {
            menu.addItem(ActionItem("Allow Accessibility Access…") { Self.openPrivacy("Accessibility") })
        }
        if !CGPreflightScreenCaptureAccess() {
            menu.addItem(ActionItem("Allow Screen Recording…") { Self.openPrivacy("ScreenCapture") })
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }

        for (index, workspace) in workspaces.model.workspaces.enumerated() {
            let isActive = index == workspaces.model.activeIndex
            menu.addItem(ActionItem(workspace.name, icon: workspace.icon, isOn: isActive) { [workspaces] in
                workspaces.go(to: index)
            })
        }
        if !store.isBroken, let app = NSWorkspace.shared.frontmostApplication, app != .current,
           let id = app.bundleIdentifier, let name = app.localizedName {
            menu.addItem(.separator())
            let move = NSMenuItem(title: "Move \(name) to", action: nil, keyEquivalent: "")
            move.submenu = destinations(for: id, name)
            menu.addItem(move)
        }

        menu.addItem(.separator())
        menu.addItem(ActionItem("Edit Workspaces and Shortcuts…") { NSWorkspace.shared.open(ConfigStore.file) })
        let login = SMAppService.mainApp
        menu.addItem(ActionItem("Open at Login", isOn: login.status == .enabled) {
            if login.status == .enabled { try? login.unregister() } else { try? login.register() }
        })
        menu.addItem(ActionItem("Quit Grid") { NSApplication.shared.terminate(nil) })
    }

    private func destinations(for app: String, _ name: String) -> NSMenu {
        let menu = NSMenu()
        let owner = workspaces.model.owner(of: app)
        for (index, workspace) in workspaces.model.workspaces.enumerated() {
            menu.addItem(ActionItem(workspace.name, icon: workspace.icon, isOn: index == owner) { [weak self] in
                self?.assign(app, name, to: index)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("All Workspaces", isOn: owner == nil) { [weak self] in
            self?.assign(app, name, to: nil)
        })
        return menu
    }

    private func assign(_ app: String, _ name: String, to index: Int?) {
        var config = store.config
        config.assign(app, name: name, to: index)
        // Before saving, which applies the change too but without going along with the app.
        workspaces.replace(config.workspaces, goingTo: index)
        store.save(config)
    }

    private static func openPrivacy(_ pane: String) {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
