import AppKit
import ServiceManagement

/// The menu bar icon. It shows which workspace you are in and holds what has no shortcut.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// The workspace on screen.
    func show(_ name: String, icon: String) {
        let fallback = "rectangle.on.rectangle"
        item.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: name)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: name)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let info = Core.info
        let workspaces = Core.config.workspaces
        if let problem = Core.problem {
            menu.addItem(withTitle: "Error in config.json: \(problem)", action: nil, keyEquivalent: "")
        }
        if !info.is_listening {
            menu.addItem(ActionItem("Allow Accessibility Access…") { Self.openPrivacy("Accessibility") })
        }
        if !CGPreflightScreenCaptureAccess() {
            menu.addItem(ActionItem("Allow Screen Recording…") { Self.openPrivacy("ScreenCapture") })
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }

        for (index, workspace) in workspaces.enumerated() {
            let isActive = index == info.active
            menu.addItem(ActionItem(workspace.name, icon: workspace.icon, isOn: isActive) {
                Core.send(.go, index)
            })
        }
        if !info.is_broken, let app = NSWorkspace.shared.frontmostApplication, app != .current,
           let id = app.bundleIdentifier, let name = app.localizedName {
            menu.addItem(.separator())
            let move = NSMenuItem(title: "Move \(name) to", action: nil, keyEquivalent: "")
            move.submenu = destinations(for: id, name, workspaces)
            menu.addItem(move)
        }

        menu.addItem(.separator())
        menu.addItem(ActionItem("Edit Workspaces and Shortcuts…") { NSWorkspace.shared.open(Core.file) })
        let login = SMAppService.mainApp
        menu.addItem(ActionItem("Open at Login", isOn: login.status == .enabled) {
            if login.status == .enabled { try? login.unregister() } else { try? login.register() }
        })
        menu.addItem(ActionItem("Quit Grid") { NSApplication.shared.terminate(nil) })
    }

    private func destinations(for app: String, _ name: String, _ workspaces: [Config.Workspace]) -> NSMenu {
        let menu = NSMenu()
        let owner = Core.owner(of: app)
        for (index, workspace) in workspaces.enumerated() {
            menu.addItem(ActionItem(workspace.name, icon: workspace.icon, isOn: index == owner) {
                Core.assign(app, name, to: index, following: true)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("All Workspaces", isOn: owner == nil) {
            Core.assign(app, name, to: nil, following: true)
        })
        return menu
    }

    private static func openPrivacy(_ pane: String) {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
