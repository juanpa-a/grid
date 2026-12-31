import AppKit
import Core

/// What a right click on a workspace offers.
@MainActor
enum WorkspaceMenu {
    enum Choice { case rename, icon(String), remove }

    static func make(for workspace: Workspace, canRemove: Bool, choose: @escaping (Choice) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem("Rename", icon: "pencil") { choose(.rename) })

        let icon = NSMenuItem(title: "Icon", action: nil, keyEquivalent: "")
        icon.image = NSImage(systemSymbolName: workspace.icon, accessibilityDescription: nil)
        let icons = NSMenu()
        for (symbol, name) in symbols {
            icons.addItem(ActionItem(name, icon: symbol, isOn: symbol == workspace.icon) { choose(.icon(symbol)) })
        }
        icon.submenu = icons
        menu.addItem(icon)

        menu.addItem(.separator())
        let remove = ActionItem("Delete", icon: "trash") { choose(.remove) }
        remove.isEnabled = canRemove
        if !workspace.apps.isEmpty {
            let count = workspace.apps.count
            remove.subtitle = count == 1 ? "Its app will appear in all workspaces" : "Its \(count) apps will appear in all workspaces"
        }
        menu.addItem(remove)
        return menu
    }

    /// Any other SF Symbol works too, written in `config.json`.
    private static let symbols: KeyValuePairs = [
        "globe": "Web", "message": "Messages", "envelope": "Mail", "calendar": "Calendar",
        "apple.terminal": "Terminal", "chevron.left.forwardslash.chevron.right": "Code",
        "hammer": "Tools", "wand.and.sparkles": "Magic", "brain": "AI",
        "paintbrush": "Design", "photo": "Photos", "video": "Video", "music.note": "Music",
        "gamecontroller": "Games", "skateboard": "Skateboard", "book": "Reading",
        "doc.text": "Documents", "chart.bar": "Data", "folder": "Files", "briefcase": "Work",
        "house": "Home", "cart": "Shopping", "star": "Star", "bolt": "Bolt", "moon": "Moon",
        "square.grid.2x2": "Grid",
    ]
}
