import AppKit
import Core

/// ⌘ Tab: the windows of the workspace you are in.
@MainActor
final class Switcher {
    /// A quick tap switches without drawing the panel at all.
    private static let revealDelay = 0.06

    private struct Session {
        let id = UUID()
        var windows: [WindowInfo]
        var index: Int
        var isRevealed = false
        var reveal: DispatchWorkItem?
    }

    /// Tells the key listener that the session ended without it: by a click or a missed key release.
    var onSessionEnd: (() -> Void)?
    var isShortcutHeld: (() -> Bool)?

    var isOpen: Bool { session != nil }

    private var session: Session?
    private let windows: WindowList
    private let previews: Previews
    private let workspaces: Workspaces
    private let grid = GridView()
    private let panel: GlassPanel

    init(windows: WindowList, previews: Previews, workspaces: Workspaces) {
        self.windows = windows
        self.previews = previews
        self.workspaces = workspaces
        panel = GlassPanel(grid: grid)
        grid.onHover = { [weak self] in self?.select($0) }
        grid.onClick = { [weak self] index in
            self?.select(index)
            self?.commit()
            self?.onSessionEnd?()
        }
        panel.warmUp()
    }

    func handle(_ action: HotkeyMachine.Action) {
        switch action {
        case .begin(let backward): begin(backward: backward)
        case .step(let delta, let wraps):
            guard let session else { return }
            select(Selection.step(session.index, by: delta, count: session.windows.count, wraps: wraps))
            reveal()
        case .row(let delta):
            reveal()
            if let session { select(grid.row(from: session.index, by: delta)) }
        case .commit: commit()
        case .cancel: end()
        }
    }

    func update(_ subject: Previews.Subject, _ image: CGImage) {
        if session?.isRevealed == true { grid.update(subject, image) }
    }

    /// Leaves no picture in the panel.
    func forget() {
        end()
        grid.forget()
    }

    private func begin(backward: Bool) {
        end()
        // An app from another workspace can still be on its way out right after a switch.
        var list = windows.visible().filter { workspaces.model.visibility(of: $0.bundleID) != .hidden }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = list.firstIndex { $0.pid == front }
        if let own, own > 0 { list.insert(list.remove(at: own), at: 0) }

        var session = Session(
            windows: list,
            index: Selection.initial(count: list.count, frontmostIsFirst: own != nil, backward: backward)
        )
        let id = session.id
        session.reveal = after(Self.revealDelay) { [weak self] in
            if self?.session?.id == id { self?.reveal() }
        }
        self.session = session
        watchKeys(for: id)
    }

    private func reveal() {
        guard var session, !session.isRevealed, !session.windows.isEmpty else { return }
        session.reveal?.cancel()
        session.isRevealed = true
        self.session = session

        panel.present(session.windows.map { window in
            Tile(
                id: .window(window.id), title: window.title, icon: windows.icon(for: window.pid),
                size: window.frame.size, preview: previews.image(of: .window(window.id))
            )
        }, selected: session.index)

        var order = session.windows
        order.insert(order.remove(at: session.index), at: 0)
        previews.refresh(order.map { Previews.Request(subject: .window($0.id), size: $0.frame.size) }, maxAge: 1)
    }

    private func select(_ index: Int) {
        guard let session, session.windows.indices.contains(index), index != session.index else { return }
        self.session?.index = index
        if session.isRevealed { grid.select(index) }
    }

    private func commit() {
        guard let session else { return }
        end()
        guard session.windows.indices.contains(session.index) else { return }
        let target = session.windows[session.index]
        WindowFocus.focus(target.id, pid: target.pid)
    }

    private func end() {
        guard let session else { return }
        session.reveal?.cancel()
        self.session = nil
        panel.orderOut(nil)
    }

    /// Password fields can hide the key release from us, so the real key state is checked too.
    private func watchKeys(for id: UUID) {
        after(0.15) { [weak self] in
            guard let self, self.session?.id == id else { return }
            if self.isShortcutHeld?() == false {
                self.commit()
                self.onSessionEnd?()
            } else {
                self.watchKeys(for: id)
            }
        }
    }
}
