import Foundation

public struct Workspace: Codable, Equatable, Sendable {
    public var name: String
    /// Name of an SF Symbol.
    public var icon: String
    /// Bundle ID → name. The ID is what counts; the name is for whoever reads the file, and for the order of the icons.
    public var apps: [String: String]

    public init(name: String, icon: String = "square.grid.2x2", apps: [String: String] = [:]) {
        self.name = name
        self.icon = icon
        self.apps = apps
    }
}

/// Everything that can be changed without recompiling. Lives in `~/.config/grid/config.json`.
public struct Config: Codable, Equatable, Sendable {
    public struct Shortcuts: Codable, Equatable, Sendable {
        public var windows = Shortcut("cmd+tab")!
        public var left = Shortcut("ctrl+h")!
        public var down = Shortcut("ctrl+j")!
        public var up = Shortcut("ctrl+k")!
        public var right = Shortcut("ctrl+l")!
        public var overview = [Shortcut("ctrl+;")!, Shortcut("f1")!]
        /// Off until they are chosen: any default would take keys that other apps use.
        public var resize: [WindowAction: Shortcut] = [:]

        init() {}

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Shortcuts()
            windows = try values.decodeIfPresent(Shortcut.self, forKey: .windows) ?? defaults.windows
            left = try values.decodeIfPresent(Shortcut.self, forKey: .left) ?? defaults.left
            down = try values.decodeIfPresent(Shortcut.self, forKey: .down) ?? defaults.down
            up = try values.decodeIfPresent(Shortcut.self, forKey: .up) ?? defaults.up
            right = try values.decodeIfPresent(Shortcut.self, forKey: .right) ?? defaults.right
            overview = try values.decodeIfPresent([Shortcut].self, forKey: .overview) ?? defaults.overview
            for (name, shortcut) in try values.decodeIfPresent([String: Shortcut].self, forKey: .resize) ?? [:] {
                guard let action = WindowAction(rawValue: name) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .resize, in: values, debugDescription: "unknown action \"\(name)\""
                    )
                }
                resize[action] = shortcut
            }

            func fail(_ key: CodingKeys, _ reason: String) -> DecodingError {
                .dataCorruptedError(forKey: key, in: values, debugDescription: reason)
            }
            if !windows.isOff {
                // Letting go of the modifier is what chooses the window, and shift is what goes backward.
                guard !windows.modifiers.subtracting(.shift).isEmpty else { throw fail(.windows, "needs cmd, opt or ctrl") }
                guard !windows.modifiers.contains(.shift) else { throw fail(.windows, "can't use shift, which goes backward") }
            }
            var taken: [Shortcut] = [windows]
            let others: [(CodingKeys, Shortcut)] =
                [(.left, left), (.down, down), (.up, up), (.right, right)] + overview.map { (.overview, $0) }
                + WindowAction.allCases.compactMap { action in resize[action].map { (.resize, $0) } }
            for (key, shortcut) in others where !shortcut.isOff {
                // Otherwise that key could never be typed again, not even to fix the file.
                guard shortcut.isSafe else { throw fail(key, "\"\(shortcut.text)\" needs cmd, opt or ctrl") }
                guard !taken.contains(where: { $0.key == shortcut.key && $0.modifiers == shortcut.modifiers }) else {
                    throw fail(key, "\"\(shortcut.text)\" is used twice")
                }
                taken.append(shortcut)
            }
        }

        public subscript(direction: Direction) -> Shortcut {
            switch direction {
            case .left: left
            case .right: right
            case .up: up
            case .down: down
            }
        }
    }

    public var workspaces: [Workspace]
    /// Workspaces per row. 0 leaves them all in a line.
    public var columns = 3
    public var shortcuts = Shortcuts()
    /// Fingers of the swipe that changes workspace. It starts at 0, which is off, because macOS uses three
    /// fingers for its own Spaces.
    public var swipeFingers = 0

    public init(workspaces: [Workspace]) { self.workspaces = workspaces }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        workspaces = try values.decode([Workspace].self, forKey: .workspaces)
        columns = try values.decodeIfPresent(Int.self, forKey: .columns) ?? columns
        shortcuts = try values.decodeIfPresent(Shortcuts.self, forKey: .shortcuts) ?? shortcuts
        swipeFingers = try values.decodeIfPresent(Int.self, forKey: .swipeFingers) ?? swipeFingers
        guard !workspaces.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .workspaces, in: values, debugDescription: "at least one workspace is required"
            )
        }
        guard Set(workspaces.map(\.name)).count == workspaces.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .workspaces, in: values, debugDescription: "two workspaces have the same name"
            )
        }
    }

    public init(json: Data) throws { self = try JSONDecoder().decode(Config.self, from: json) }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// One line for the menu, in the words of whoever has to fix the file.
    public static func explain(_ error: Error) -> String {
        func place(_ path: [CodingKey]) -> String {
            path.isEmpty ? "" : path.map { $0.intValue.map { "\($0 + 1)" } ?? $0.stringValue }.joined(separator: " → ") + ": "
        }
        switch error {
        case DecodingError.keyNotFound(let key, let context):
            return place(context.codingPath) + "missing \"\(key.stringValue)\""
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return place(context.codingPath) + "wrong type of value"
        case DecodingError.dataCorrupted(let context):
            return place(context.codingPath) + (context.codingPath.isEmpty ? "the JSON is not valid" : context.debugDescription)
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - Editing

extension Config {
    /// Moves an app to one workspace, or to none so it shows everywhere.
    public mutating func assign(_ app: String, name: String, to index: Int?) {
        for other in workspaces.indices { workspaces[other].apps[app] = nil }
        if let index, workspaces.indices.contains(index) { workspaces[index].apps[app] = name }
    }

    /// An empty one, at the end.
    public mutating func addWorkspace() { workspaces.append(Workspace(name: freeName("New Workspace"))) }

    public mutating func renameWorkspace(_ index: Int, to name: String) {
        if workspaces.indices.contains(index) { workspaces[index].name = freeName(name, for: index) }
    }

    public mutating func moveWorkspace(_ index: Int, to destination: Int) {
        guard workspaces.indices.contains(index), workspaces.indices.contains(destination) else { return }
        workspaces.insert(workspaces.remove(at: index), at: destination)
    }

    /// Its apps end up without a workspace, so they show everywhere. The last one can't be removed.
    public mutating func removeWorkspace(_ index: Int) {
        if workspaces.count > 1, workspaces.indices.contains(index) { workspaces.remove(at: index) }
    }

    /// Workspaces are told apart by name, so no two can share it.
    private func freeName(_ name: String, for index: Int? = nil) -> String {
        let taken = Set(workspaces.indices.filter { $0 != index }.map { workspaces[$0].name })
        var free = name
        var number = 2
        while taken.contains(free) {
            free = "\(name) \(number)"
            number += 1
        }
        return free
    }
}
