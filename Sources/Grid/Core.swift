import AppKit

/// The way into the half written in Blood, which decides everything and talks to macOS. This half only draws,
/// so what happens here is told there with `send`.
@MainActor
enum Core {
    /// The same numbers as in `Blood/exports.blood`.
    enum Event: UInt32 {
        case appsChanged, appQuit, away, screensChanged, iconsRead, sceneTaken, clickOutside, hover, click, typing, add,
             moveWorkspace, removeWorkspace, menuOpens, menuClosed, go, swipe, renameTile, closeOverview
    }

    enum AppEvent: UInt32 { case activated, hidden, shown }

    static let file = URL(fileURLWithPath: NSHomeDirectory()).appending(path: ".config/grid/config.json")

    private static var handle: UInt64 = 0

    static func start() {
        handle = bytes(file.path) { grid_new($0, $1) }
        ask { grid_start(handle) }
    }

    /// With `showingApps`, the ones of the other workspaces come back.
    static func stop(showingApps: Bool) { _ = grid_stop(handle, showingApps) }

    // MARK: - What happened

    static func send(_ event: Event, _ a: Int = 0, _ b: Int = 0) {
        ask { grid_event(handle, event.rawValue, Int64(a), Int64(b)) }
    }

    static func send(_ event: AppEvent, _ app: String) {
        ask { bytes(app) { grid_app_event(handle, event.rawValue, $0, $1) } }
    }

    /// Nothing means every workspace.
    static func assign(_ app: String, _ name: String, to index: Int?, following: Bool = false) {
        ask {
            bytes(app) { app, appLength in
                bytes(name) { grid_assign(handle, app, appLength, $0, $1, Int64(index ?? -1), following) }
            }
        }
    }

    static func rename(_ index: Int, to name: String) { ask { bytes(name) { grid_rename(handle, UInt64(index), $0, $1) } } }

    static func setIcon(_ index: Int, to icon: String) { ask { bytes(icon) { grid_set_icon(handle, UInt64(index), $0, $1) } } }

    /// Something that happens while Blood is calling this side waits for it to finish.
    private static func ask(_ tries: Int = 0, _ call: @escaping @MainActor () -> UInt8) {
        guard call() == 0 else { return }
        stopIfBroken()
        if tries > 1000 { fatalError("The core never answered") }
        onMain { ask(tries + 1, call) }
    }

    /// A mistake there undoes the call and says why. What it was changing is lost, so there is no going on.
    static func stopIfBroken() {
        if blood_last_trap_code() != 0 { fatalError(blood_last_trap_msg().map { String(cString: $0) } ?? "The core stopped") }
    }

    // MARK: - Questions

    static var info: grid_Info {
        var info = grid_Info()
        if grid_info(handle, &info) == 0 { stopIfBroken() }
        return info
    }

    static var config: Config {
        (try? JSONDecoder().decode(Config.self, from: Data(text(TextKind.config).utf8))) ?? Config(workspaces: [])
    }

    static var problem: String? { info.has_problem ? text(TextKind.problem) : nil }

    static func owner(of app: String) -> Int? {
        let index = bytes(app) { grid_owner(handle, $0, $1) }
        return index < 0 ? nil : Int(index)
    }

    private enum TextKind: UInt32 { case config, problem }

    private static func text(_ kind: TextKind) -> String {
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            let size = Int(grid_text(handle, kind.rawValue, 0, &buffer, buffer.count))
            if size <= buffer.count { return String(decoding: buffer.prefix(size), as: UTF8.self) }
            buffer = [UInt8](repeating: 0, count: size)
        }
    }

    // MARK: - For the end-to-end check

    #if DEBUG
    static func isHidden(_ app: String) -> Bool { bytes(app) { grid_visibility(handle, $0, $1) } == 1 }

    static func isShown(_ app: String) -> Bool { bytes(app) { grid_visibility(handle, $0, $1) } == 0 }

    static func neighbor(_ direction: Direction) -> Int? {
        let index = grid_neighbor(handle, direction.rawValue)
        return index < 0 ? nil : Int(index)
    }

    static func focus(_ window: CGWindowID, pid: pid_t) { ask { grid_focus(handle, window, pid) } }

    static var windows: [Window] {
        var rows = [grid_WindowRow](repeating: grid_WindowRow(), count: 200)
        let count = Int(grid_windows(handle, &rows, rows.count))
        return rows.prefix(count).map { row in
            let app = NSRunningApplication(processIdentifier: row.pid)?.bundleIdentifier ?? ""
            return Window(id: row.id, pid: row.pid, bundleID: app, frame: CGRect(row.frame))
        }
    }

    struct Window {
        let id: CGWindowID
        let pid: pid_t
        let bundleID: String
        let frame: CGRect
    }
    #endif
}

/// What `config.json` says. Blood checks it, changes it and writes it.
struct Config: Codable, Equatable {
    struct Workspace: Codable, Equatable {
        var name: String
        var icon: String
        /// Bundle ID → name.
        var apps: [String: String]
    }

    struct Shortcuts: Codable, Equatable {
        var windows, left, down, up, right: String
        var overview: [String]
    }

    var workspaces: [Workspace]
    var columns = 0
    var shortcuts = Shortcuts(windows: "", left: "", down: "", up: "", right: "", overview: [])
    var swipeFingers = 0
}

enum Direction: UInt32, CaseIterable {
    case left, right, up, down

    var opposite: Direction {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}

/// Where everything goes in a panel. Blood works it out.
struct PanelLayout {
    var tiles: [CGRect] = []
    var tray: CGRect?
    /// Room for the icons under each preview.
    var footer: CGFloat = 0

    func index(at point: CGPoint) -> Int? { tiles.firstIndex { $0.contains(point) } }
}

/// The icons of a workspace, in as many rows as they need.
struct IconRows {
    private var rows: grid_IconRows

    init(count: Int, width: CGFloat) { rows = grid_icon_rows(UInt64(count), width) }

    var perRow: Int { Int(rows.per_row) }

    func frame(of index: Int) -> CGRect { withUnsafePointer(to: rows) { CGRect(grid_icon_frame($0, UInt64(index))) } }

    func index(at point: CGPoint) -> Int? {
        let index = withUnsafePointer(to: rows) { grid_icon_at($0, grid_Point(x: point.x, y: point.y)) }
        return index < 0 ? nil : Int(index)
    }
}

/// The measures of a tile.
let metrics = grid_metrics()

extension CGRect {
    init(_ rect: grid_Rect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}

extension grid_Rect {
    init(_ rect: CGRect) { self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height) }
}

/// Lends the letters of a text, the way Blood takes them.
func bytes<T>(_ text: String, _ body: (UnsafePointer<UInt8>?, Int) -> T) -> T {
    var text = text
    return text.withUTF8 { body($0.baseAddress, $0.count) }
}
