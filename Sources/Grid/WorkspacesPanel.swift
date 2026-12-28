import AppKit

/// ⌃ ;: every workspace at once, to go to one or to rearrange them. Says to Blood what the mouse does.
@MainActor
final class WorkspacesPanel {
    let grid = WorkspaceGrid()
    let panel: Panel
    private var clicksOutside: Any?

    init() {
        panel = Panel(grid: grid)
        grid.onHover = { Core.send(.hover, 1, $0) }
        grid.onClick = { Core.send(.click, 1, $0) }
        grid.onMoveApp = { app, place in
            let index: Int? = if case .tile(let index) = place { index } else { nil }
            Core.assign(app.id, app.name, to: index)
        }
        grid.onMoveWorkspace = { Core.send(.moveWorkspace, $0, $1) }
        grid.onRename = { Core.rename($0, to: $1) }
        grid.onAdd = { Core.send(.add) }
        grid.onMenu = { [weak self] in self?.showMenu(for: $0, at: $1) }
        grid.onTyping = { Core.send(.typing, $0 ? 1 : 0) }
    }

    func rename(_ index: Int) {
        if panel.isOpen { grid.rename(index) }
    }

    /// A name needs the real keyboard, so meanwhile this app takes the focus.
    func takeKeyboard(_ isTyping: Bool) {
        panel.glass.takesKeys = isTyping
        guard isTyping else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.glass.makeKeyAndOrderFront(nil)
    }

    func watchClicks(_ isOn: Bool) {
        if let clicksOutside { NSEvent.removeMonitor(clicksOutside) }
        clicksOutside = isOn ? NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { Core.send(.clickOutside) }
        } : nil
    }

    private func showMenu(for index: Int, at point: CGPoint) {
        let workspaces = Core.config.workspaces
        guard !Core.info.is_broken, workspaces.indices.contains(index) else { return }
        Core.send(.menuOpens, index)
        let menu = WorkspaceMenu.make(for: workspaces[index], canRemove: workspaces.count > 1) { [weak self] choice in
            // The menu stays open on its own even if the panel closes.
            guard self?.panel.isOpen == true, Core.config.workspaces.indices.contains(index) else { return }
            switch choice {
            case .rename: self?.rename(index)
            case .icon(let symbol): Core.setIcon(index, to: symbol)
            case .remove: Core.send(.removeWorkspace, index)
            }
        }
        menu.popUp(positioning: nil, at: point, in: grid)
        Core.send(.menuClosed)
    }
}
