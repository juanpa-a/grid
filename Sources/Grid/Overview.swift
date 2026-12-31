import AppKit
import Core

/// ⌃ ;: every workspace at once, to go to one or to rearrange them. It stays open until you choose.
@MainActor
final class Overview {
    private(set) var isOpen = false
    let grid = WorkspaceGrid()
    let panel: GlassPanel

    private var index = 0
    private var isTyping = false
    /// Who gets the focus back after a name is typed.
    private var inUse: (pid: pid_t, window: CGWindowID?)?
    /// Its keys are shortcuts that only exist while it is open, so the app in use never loses the focus.
    private let keys = HotKeys()
    private var clicksOutside: Any?
    private let icons = AppIcons()
    private let store: ConfigStore
    private let windows: WindowList
    private let previews: Previews
    private let workspaces: Workspaces

    init(store: ConfigStore, windows: WindowList, previews: Previews, workspaces: Workspaces) {
        self.store = store
        self.windows = windows
        self.previews = previews
        self.workspaces = workspaces
        panel = GlassPanel(grid: grid)

        grid.onHover = { [weak self] in self?.select($0) }
        grid.onClick = { [weak self] in self?.choose($0) }
        grid.onMoveApp = { [weak self] app, place in
            let index: Int? = if case .tile(let index) = place { index } else { nil }
            self?.edit { $0.assign(app.id, name: app.name, to: index) }
        }
        grid.onMoveWorkspace = { [weak self] index, destination in
            self?.index = destination
            self?.edit { $0.moveWorkspace(index, to: destination) }
        }
        grid.onRename = { [weak self] in self?.rename($0, to: $1) }
        grid.onAdd = { [weak self] in self?.add() }
        grid.onMenu = { [weak self] in self?.showMenu(for: $0, at: $1) }
        grid.onTyping = { [weak self] in self?.typing($0) }
        panel.warmUp()
    }

    /// Reads the icons it will need.
    func prepare() {
        icons.load(workspaces.model.workspaces.flatMap(\.apps.keys) + workspaces.open) { [weak self] in
            if self?.isOpen == true { self?.show() }
        }
    }

    func toggle() { isOpen ? close() : open() }

    func close() {
        guard isOpen else { return }
        isOpen = false
        grid.finish()
        keys.removeAll()
        if let clicksOutside { NSEvent.removeMonitor(clicksOutside) }
        clicksOutside = nil
        panel.orderOut(nil)
    }

    func move(_ direction: Direction) {
        switch direction {
        case .left, .right:
            let step = direction == .left ? -1 : 1
            select(Selection.step(index, by: step, count: workspaces.model.workspaces.count, wraps: true))
        case .up: select(grid.row(from: index, by: -1))
        case .down: select(grid.row(from: index, by: 1))
        }
    }

    /// Leaves no picture in the panel.
    func forget() {
        close()
        grid.forget()
    }

    func update(_ subject: Previews.Subject, _ image: CGImage) {
        if isOpen { grid.update(subject, image) }
    }

    private func open() {
        index = workspaces.model.activeIndex
        isOpen = true
        show()
        takeKeys()
        clicksOutside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.inUse = nil // The click already chose who gets the focus.
                self?.close()
            }
        }
        takePicture(maxAge: 1)
    }

    /// The other workspaces are not on screen, so only the active one can have a new picture.
    private func takePicture(maxAge: TimeInterval) {
        guard isOpen, let screen = NSScreen.main else { return }
        let subject = Previews.Subject.workspace(workspaces.model.active.name)
        previews.refresh([.init(subject: subject, size: screen.frame.size)], maxAge: maxAge)
    }

    private func show() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let open = workspaces.open
        let reachable = workspaces.reachable
        panel.present(workspaces.model.workspaces.enumerated().map { position, workspace in
            let isOpen = workspaces.isOpen(workspace)
            return Tile(
                id: .workspace(workspace.name),
                title: workspace.name,
                icon: NSImage(systemSymbolName: workspace.icon, accessibilityDescription: nil),
                hint: position < 9 ? "\(position + 1)" : "",
                size: screen.frame.size,
                preview: isOpen ? previews.image(of: .workspace(workspace.name)) : nil,
                // An app that was uninstalled keeps its workspace in the file, in case it comes back.
                badges: workspace.apps.sorted { $0.value < $1.value }.compactMap { app, name in
                    icons.icon(of: app).map { Badge(id: app, name: name, icon: $0, isOpen: open.contains(app)) }
                },
                isDimmed: !reachable.contains(position)
            )
        }, selected: index, columns: store.config.columns, hasTray: true)
        grid.show(
            tray: store.problem.map { "Error in config.json: \($0)" } ?? "In all workspaces",
            workspaces.unassigned.map { app, name in
                Badge(id: app, name: name, icon: icons.icon(of: app), isOpen: true)
            }
        )
    }

    private func select(_ index: Int) {
        guard index != self.index else { return }
        self.index = index
        grid.select(index)
    }

    private func choose(_ index: Int) {
        guard workspaces.model.workspaces.indices.contains(index) else { return }
        close()
        workspaces.go(to: index)
    }

    // MARK: - Keys

    private func takeKeys() {
        on("left", "h", "shift+tab") { $0.move(.left) }
        on("right", "l", "tab") { $0.move(.right) }
        on("up", "k") { $0.move(.up) }
        on("down", "j") { $0.move(.down) }
        on("return", "space") { $0.choose($0.index) }
        on("escape") { $0.close() }
        for number in 1...9 { on("\(number)") { $0.choose(number - 1) } }
    }

    private func on(_ names: String..., action: @escaping (Overview) -> Void) {
        for shortcut in names.compactMap(Shortcut.init) {
            keys.add(shortcut) { [weak self] in
                if let self { action(self) }
            }
        }
    }

    /// A name needs the real keyboard, so meanwhile this app takes the focus.
    private func typing(_ isTyping: Bool) {
        self.isTyping = isTyping
        panel.takesKeys = isTyping
        if isTyping {
            keys.removeAll()
            if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier {
                inUse = (front, windows.visible().first { $0.pid == front }?.id)
            }
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            if isOpen { takeKeys() }
            if let inUse {
                if let window = inUse.window {
                    WindowFocus.focus(window, pid: inUse.pid)
                } else {
                    WindowFocus.focus(app: inUse.pid)
                }
            }
            inUse = nil
        }
    }

    // MARK: - Editing

    private func edit(_ change: (inout Config) -> Void) {
        var config = store.config
        change(&config)
        store.save(config)
        guard isOpen else { return }
        show()
        after(0.4) { [weak self] in self?.takePicture(maxAge: 0) }
    }

    private func add() {
        guard !store.isBroken else { return }
        index = store.config.workspaces.count
        edit { $0.addWorkspace() }
        grid.rename(index)
    }

    private func rename(_ index: Int, to name: String) {
        guard store.config.workspaces.indices.contains(index) else { return }
        edit { config in
            let old = config.workspaces[index].name
            config.renameWorkspace(index, to: name)
            previews.rename(old, to: config.workspaces[index].name)
            workspaces.rename(old, to: config.workspaces[index].name)
        }
    }

    func remove(_ index: Int) {
        self.index = min(self.index, max(0, store.config.workspaces.count - 2))
        edit { $0.removeWorkspace(index) }
    }

    private func showMenu(for index: Int, at point: CGPoint) {
        guard !store.isBroken, store.config.workspaces.indices.contains(index) else { return }
        select(index)
        keys.removeAll()
        let count = store.config.workspaces.count
        let menu = WorkspaceMenu.make(for: store.config.workspaces[index], canRemove: count > 1) { [weak self] choice in
            // The menu stays open on its own even if the panel closes.
            guard let self, isOpen, store.config.workspaces.indices.contains(index) else { return }
            switch choice {
            case .rename: grid.rename(index)
            case .icon(let symbol): edit { $0.workspaces[index].icon = symbol }
            case .remove: remove(index)
            }
        }
        menu.popUp(positioning: nil, at: point, in: grid)
        if isOpen, !isTyping { takeKeys() }
    }
}
