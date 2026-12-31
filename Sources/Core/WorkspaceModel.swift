import Foundation

/// Which workspace is active and which apps belong on screen. Knows nothing about macOS, so every
/// rule here has a test.
public struct WorkspaceModel: Equatable, Sendable {
    public enum Visibility: Sendable { case shown, hidden, untouched }

    public private(set) var workspaces: [Workspace]
    public private(set) var activeIndex = 0
    /// Apps hidden with ⌘H stay hidden when coming back to their workspace.
    private var hiddenByHand: Set<String> = []

    /// Starts in the workspace of the frontmost app, or in the first one with something open.
    public init(_ workspaces: [Workspace], frontmost: String?, running: Set<String>) {
        self.workspaces = workspaces
        activeIndex = frontmost.flatMap(owner) ?? workspaces.firstIndex { Self.isOpen($0, running) } ?? 0
    }

    public var active: Workspace { workspaces[activeIndex] }

    /// An app can be in several workspaces; the active one wins.
    public func owner(of app: String) -> Int? {
        if active.apps[app] != nil { return activeIndex }
        return workspaces.firstIndex { $0.apps[app] != nil }
    }

    /// Apps without a workspace follow you everywhere, so nobody touches them.
    public func visibility(of app: String) -> Visibility {
        guard let owner = owner(of: app) else { return .untouched }
        if owner != activeIndex { return .hidden }
        return hiddenByHand.contains(app) ? .untouched : .shown
    }

    /// The workspaces you can move through, in rows of `columns`, or all in a line with 0. Rows and columns
    /// where every app is closed are left out. An empty workspace between open ones stays, so nothing ever
    /// ends up on another side of its neighbors, and so does one with no apps yet: you just made it.
    public func grid(columns: Int, running: Set<String>) -> Set<Int> {
        let width = columns > 0 ? columns : workspaces.count
        let used = workspaces.indices.filter {
            $0 == activeIndex || workspaces[$0].apps.isEmpty || Self.isOpen(workspaces[$0], running)
        }
        let usedRows = Set(used.map { $0 / width })
        let usedColumns = Set(used.map { $0 % width })
        return Set(workspaces.indices.filter { usedRows.contains($0 / width) && usedColumns.contains($0 % width) })
    }

    /// The closest workspace of the grid in that direction. It stops at the edges.
    public func neighbor(_ direction: Direction, columns: Int, running: Set<String>) -> Int? {
        let width = columns > 0 ? columns : workspaces.count
        let grid = grid(columns: columns, running: running)
        let row = grid.filter { $0 / width == activeIndex / width }
        let column = grid.filter { $0 % width == activeIndex % width }
        return switch direction {
        case .left: row.filter { $0 < activeIndex }.max()
        case .right: row.filter { $0 > activeIndex }.min()
        case .up: column.filter { $0 < activeIndex }.max()
        case .down: column.filter { $0 > activeIndex }.min()
        }
    }

    public mutating func activate(_ index: Int) {
        guard workspaces.indices.contains(index) else { return }
        activeIndex = index
    }

    /// Only counts while the app's workspace is active: anywhere else it was hidden by the switch.
    public mutating func didHide(_ app: String) {
        if active.apps[app] != nil { hiddenByHand.insert(app) }
    }

    public mutating func didUnhide(_ app: String) { hiddenByHand.remove(app) }

    /// Takes edited workspaces and stays in the same one: by name or, if that changed, by place.
    public mutating func replace(_ workspaces: [Workspace]) {
        let name = active.name
        self.workspaces = workspaces
        activeIndex = workspaces.firstIndex { $0.name == name } ?? min(activeIndex, workspaces.count - 1)
    }

    private static func isOpen(_ workspace: Workspace, _ running: Set<String>) -> Bool {
        workspace.apps.keys.contains(where: running.contains)
    }
}
