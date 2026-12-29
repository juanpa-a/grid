import XCTest
@testable import Core

final class WorkspaceModelTests: XCTestCase {
    let workspaces = [
        Workspace(name: "Mail", apps: ["mail": "Mail"]),
        Workspace(name: "Web", apps: ["safari": "Safari", "messages": "Messages"]),
        Workspace(name: "Notes", apps: ["notes": "Notes"]),
        Workspace(name: "Code", apps: ["xcode": "Xcode", "terminal": "Terminal"]),
        Workspace(name: "Music", apps: ["music": "Music"]),
    ]
    let running: Set<String> = ["mail", "safari", "messages", "xcode", "terminal", "finder"]

    func model(at frontmost: String? = "safari") -> WorkspaceModel {
        WorkspaceModel(workspaces, frontmost: frontmost, running: running)
    }

    func testStartsWhereTheFrontmostAppLives() {
        XCTAssertEqual(model(at: "xcode").active.name, "Code")
        XCTAssertEqual(model(at: "finder").active.name, "Mail")
        XCTAssertEqual(WorkspaceModel(workspaces, frontmost: nil, running: ["music"]).active.name, "Music")
        XCTAssertEqual(WorkspaceModel(workspaces, frontmost: nil, running: []).active.name, "Mail")
    }

    func testInALineSkipsEmptyWorkspacesAndStopsAtTheEnds() {
        var model = model()
        func next(_ direction: Direction) -> Int? { model.neighbor(direction, columns: 0, running: running) }
        XCTAssertEqual(next(.right), 3)
        XCTAssertEqual(next(.left), 0)
        XCTAssertNil(next(.down))
        model.activate(3)
        XCTAssertNil(next(.right))
        model.activate(0)
        XCTAssertNil(next(.left))
    }

    /// Every direction from each place, as "left right up down". Starts from the first open one.
    func map(open apps: Set<String>) -> [String: String] {
        let spaces = ["Mail", "Web", "Notes", "Code", "Music", "Photos"].map { Workspace(name: $0, apps: [$0: $0]) }
        var model = WorkspaceModel(spaces, frontmost: nil, running: apps)
        var map: [String: String] = [:]
        var pending = [model.activeIndex]
        while let index = pending.popLast() {
            guard map[spaces[index].name] == nil else { continue }
            model.activate(index)
            let next = Direction.allCases.map { model.neighbor($0, columns: 3, running: apps) }
            map[spaces[index].name] = next.map { $0.map { spaces[$0].name } ?? "-" }.joined(separator: " ")
            pending += next.compactMap { $0 }
        }
        return map
    }

    func testTheGridShrinksToARectangle() {
        XCTAssertEqual(map(open: ["Mail", "Web", "Code"]), [
            "Mail": "- Web - Code", "Web": "Mail - - Music",
            "Code": "- Music Mail -", "Music": "Code - Web -",
        ])
        XCTAssertEqual(map(open: ["Mail", "Code"]), ["Mail": "- - - Code", "Code": "- - Mail -"])
        XCTAssertEqual(map(open: ["Mail", "Notes"]), ["Mail": "- Notes - -", "Notes": "Mail - - -"])
        XCTAssertEqual(map(open: ["Web"]), ["Web": "- - - -"])
        XCTAssertEqual(map(open: ["Mail", "Photos"]), [
            "Mail": "- Notes - Code", "Notes": "Mail - - Photos",
            "Code": "- Photos Mail -", "Photos": "Code - Notes -",
        ])
        XCTAssertEqual(map(open: ["Mail", "Web", "Notes", "Code", "Music", "Photos"]).count, 6)
    }

    func testAWorkspaceWithoutAppsCanBeReached() {
        let spaces = [Workspace(name: "Web"), Workspace(name: "New", apps: ["safari": "Safari"])]
        var model = WorkspaceModel(spaces, frontmost: "safari", running: ["safari"])
        XCTAssertEqual(model.neighbor(.left, columns: 3, running: ["safari"]), 0)
        model.activate(0)
        XCTAssertEqual(model.neighbor(.right, columns: 3, running: ["safari"]), 1)
    }

    func testIgnoresAWorkspaceThatDoesNotExist() {
        var model = model()
        model.activate(9)
        XCTAssertEqual(model.activeIndex, 1)
    }

    func testEveryOpenWorkspaceCanBeReached() {
        let names = ["Mail", "Web", "Notes", "Code", "Music", "Photos"]
        for mask in 1..<64 {
            let open = Set(names.indices.filter { mask & (1 << $0) != 0 }.map { names[$0] })
            let map = map(open: open)
            XCTAssertTrue(open.isSubset(of: map.keys), "\(open)")
            let spaces = names.map { Workspace(name: $0, apps: [$0: $0]) }
            let grid = WorkspaceModel(spaces, frontmost: nil, running: open).grid(columns: 3, running: open)
            XCTAssertEqual(Set(grid.map { names[$0] }), Set(map.keys), "what looks reachable is")
            XCTAssertEqual(grid.count, Set(grid.map { $0 / 3 }).count * Set(grid.map { $0 % 3 }).count, "a rectangle")
            for (name, next) in map {
                let next = next.split(separator: " ").map(String.init)
                // Coming back is always the opposite key.
                for (there, back) in zip(next, [1, 0, 3, 2]) where there != "-" && open.contains(name) && open.contains(there) {
                    XCTAssertEqual(map[there]?.split(separator: " ").map(String.init)[back], name)
                }
            }
        }
    }

    func testShowsMembersHidesTheRestAndLeavesUnassignedAppsAlone() {
        let model = model()
        XCTAssertEqual(model.visibility(of: "messages"), .shown)
        XCTAssertEqual(model.visibility(of: "xcode"), .hidden)
        XCTAssertEqual(model.visibility(of: "finder"), .untouched)
    }

    func testAnAppInTwoWorkspacesStaysInTheActiveOne() {
        var shared = workspaces
        shared[3].apps["safari"] = "Safari"
        var model = WorkspaceModel(shared, frontmost: "safari", running: running)
        XCTAssertEqual(model.active.name, "Web")
        model.activate(3)
        XCTAssertEqual(model.owner(of: "safari"), 3)
        XCTAssertEqual(model.visibility(of: "safari"), .shown)
        XCTAssertEqual(model.visibility(of: "messages"), .hidden)
    }

    func testAppsHiddenByHandStayHidden() {
        var model = model()
        model.didHide("messages")
        model.activate(3)
        model.didHide("safari") // the switch hid it, not the person
        model.activate(1)
        XCTAssertEqual(model.visibility(of: "messages"), .untouched)
        XCTAssertEqual(model.visibility(of: "safari"), .shown)
        model.didUnhide("messages")
        XCTAssertEqual(model.visibility(of: "messages"), .shown)
    }

    func testEditingKeepsTheSameWorkspaceActive() {
        var model = model()
        model.replace(Array(workspaces.reversed()))
        XCTAssertEqual(model.active.name, "Web")
        model.replace([workspaces[0]])
        XCTAssertEqual(model.active.name, "Mail")
    }

    func testRenamingKeepsTheSameWorkspaceActive() {
        var model = model()
        var renamed = workspaces
        renamed[1].name = "Browsing"
        model.replace(renamed)
        XCTAssertEqual(model.active.name, "Browsing")
    }
}

final class ConfigTests: XCTestCase {
    /// What the menu would say about this file.
    func problem(_ json: String) -> String? {
        do { _ = try Config(json: Data(json.utf8)) } catch { return Config.explain(error) }
        return nil
    }

    func problem(shortcuts: String) -> String? {
        problem(#"{"workspaces": [{"name": "A", "icon": "x", "apps": {}}], "shortcuts": {\#(shortcuts)}}"#)
    }

    func testSurvivesARoundTrip() throws {
        var config = Config(workspaces: [Workspace(name: "Web", icon: "globe", apps: ["safari": "Safari"])])
        config.columns = 2
        config.swipeFingers = 4
        config.shortcuts.left = Shortcut("opt+a")!
        XCTAssertEqual(try Config(json: config.json()), config)
        XCTAssertEqual(Direction.allCases.map { config.shortcuts[$0].text }, ["opt+a", "ctrl+l", "ctrl+k", "ctrl+j"])
    }

    func testMissingPartsUseDefaults() throws {
        let config = try Config(json: Data(#"{"workspaces": [{"name": "A", "icon": "bolt", "apps": {}}]}"#.utf8))
        XCTAssertEqual(config.shortcuts, Config.Shortcuts())
        XCTAssertEqual(config.swipeFingers, 0)
        XCTAssertEqual(config.columns, 3)
    }

    func testAssigningMovesTheApp() {
        var config = Config(workspaces: [Workspace(name: "Web", apps: ["safari": "Safari"]), Workspace(name: "Music")])
        config.assign("safari", name: "Safari", to: 1)
        XCTAssertEqual(config.workspaces.map(\.apps), [[:], ["safari": "Safari"]])
        config.assign("safari", name: "Safari", to: nil)
        XCTAssertEqual(config.workspaces.map(\.apps), [[:], [:]])
    }

    func testEditsWorkspaces() {
        var config = Config(workspaces: ["Mail", "Web", "Music"].map { Workspace(name: $0) })
        config.addWorkspace()
        config.addWorkspace()
        XCTAssertEqual(config.workspaces.map(\.name), ["Mail", "Web", "Music", "New Workspace", "New Workspace 2"])
        config.renameWorkspace(3, to: "Web")
        config.renameWorkspace(1, to: "Web")
        XCTAssertEqual(config.workspaces.map(\.name), ["Mail", "Web", "Music", "Web 2", "New Workspace 2"])
        config.moveWorkspace(0, to: 2)
        XCTAssertEqual(config.workspaces.map(\.name), ["Web", "Music", "Mail", "Web 2", "New Workspace 2"])
        config.moveWorkspace(4, to: 0)
        XCTAssertEqual(config.workspaces.map(\.name), ["New Workspace 2", "Web", "Music", "Mail", "Web 2"])
        for _ in 0..<9 { config.removeWorkspace(0) }
        XCTAssertEqual(config.workspaces.map(\.name), ["Web 2"])
    }

    func testExplainsMistakes() {
        XCTAssertEqual(problem("{"), "the JSON is not valid")
        XCTAssertEqual(problem("{}"), "missing \"workspaces\"")
        XCTAssertEqual(problem(#"{"workspaces": []}"#), "workspaces: at least one workspace is required")
        XCTAssertEqual(problem(#"{"workspaces": [{"name": "A", "icon": "x"}]}"#), "workspaces → 1: missing \"apps\"")
        let twins = #"{"workspaces": [{"name": "A", "icon": "x", "apps": {}}, {"name": "A", "icon": "y", "apps": {}}]}"#
        XCTAssertEqual(problem(twins), "workspaces: two workspaces have the same name")
        let word = #"{"workspaces": [{"name": "A", "icon": "x", "apps": {}}], "columns": "three"}"#
        XCTAssertEqual(problem(word), "columns: wrong type of value")
        XCTAssertEqual(problem(shortcuts: #""right": "ctrl+?""#), "shortcuts → right: unknown shortcut \"ctrl+?\"")
        XCTAssertEqual(problem(shortcuts: #""overview": "f1""#), "shortcuts → overview: wrong type of value")
    }

    func testRejectsShortcutsThatCannotWork() {
        XCTAssertNil(problem(shortcuts: #""windows": "opt+tab", "left": "f5", "overview": []"#))
        XCTAssertEqual(problem(shortcuts: #""windows": "shift+tab""#), "shortcuts → windows: needs cmd, opt or ctrl")
        XCTAssertEqual(problem(shortcuts: #""windows": "cmd+shift+tab""#), "shortcuts → windows: can't use shift, which goes backward")
        XCTAssertEqual(problem(shortcuts: #""left": "h""#), "shortcuts → left: \"h\" needs cmd, opt or ctrl")
        XCTAssertEqual(problem(shortcuts: #""overview": ["ctrl+j"]"#), "shortcuts → overview: \"ctrl+j\" is used twice")
    }

    func testEveryShortcutCanBeTurnedOff() throws {
        let off = #""windows": "none", "left": "none", "right": "none", "up": "none", "down": "none", "overview": ["none"]"#
        XCTAssertNil(problem(shortcuts: off))
        XCTAssertEqual(Shortcut("none")?.isOff, true)
        XCTAssertEqual(Shortcut("ctrl+l")?.isOff, false)
    }

    func testIgnoresEditsOutOfRange() {
        var config = Config(workspaces: [Workspace(name: "A"), Workspace(name: "B")])
        let before = config
        config.renameWorkspace(2, to: "C")
        config.moveWorkspace(0, to: 2)
        config.removeWorkspace(5)
        XCTAssertEqual(config, before)
    }

    func testShortcuts() {
        XCTAssertEqual(Shortcut("ctrl+l").map { [$0.key, $0.modifiers.rawValue] }, [37, Modifiers.control.rawValue])
        XCTAssertEqual(Shortcut("Cmd+Shift+Tab")?.modifiers, [.command, .shift])
        XCTAssertEqual(Shortcut("f1")?.modifiers, [])
        for name in ["opt", "option", "alt"] { XCTAssertEqual(Shortcut("\(name)+a")?.modifiers, .option) }
        XCTAssertEqual(Shortcut("control + l")?.key, 37)
        XCTAssertNil(Shortcut("hyper+l"))
        XCTAssertNil(Shortcut(""))
    }
}

final class SwipeTests: XCTestCase {
    /// Moves `fingers` fingers in small steps and returns what was recognized.
    func swipe(_ tracker: inout SwipeTracker, fingers: Int, x: CGFloat, y: CGFloat = 0, at start: TimeInterval = 0) -> [Direction] {
        (0...20).compactMap { step in
            let part = CGFloat(step) / 20
            let touches = (0..<fingers).map { CGPoint(x: 0.4 + CGFloat($0) * 0.1 + x * part, y: 0.5 + y * part) }
            return tracker.update(touches, at: start + Double(step) * 0.01)
        }
    }

    func testRecognizesBothDirectionsOncePerGesture() {
        var tracker = SwipeTracker(fingers: 3)
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: -0.5), [.left])
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0.5, at: 0.21), [])
        XCTAssertNil(tracker.update([], at: 0.5))
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0.5, at: 0.55), [.right])
    }

    func testGoesUpAndDownUnlessMacOSDoes() {
        var tracker = SwipeTracker(fingers: 3)
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0.1, y: 0.4), [.up])
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0, y: -0.4, at: 1), [.down])
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0.3, y: -0.3, at: 2), [], "neither one nor the other")
        tracker.takesVertical = false
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: 0, y: -0.4, at: 3), [])
    }

    func testLosingAFingerStartsOver() {
        var tracker = SwipeTracker(fingers: 3)
        func touches(_ x: CGFloat, _ count: Int = 3) -> [CGPoint] { Array(repeating: CGPoint(x: x, y: 0.5), count: count) }
        XCTAssertNil(tracker.update(touches(0.5), at: 0))
        XCTAssertNil(tracker.update(touches(0.4), at: 0.01))
        XCTAssertNil(tracker.update(touches(0.4, 2), at: 0.02))
        XCTAssertNil(tracker.update(touches(0.3), at: 0.03), "counts from here, not from the first touch")
        XCTAssertEqual(tracker.update(touches(0.1), at: 0.04), .left)
    }

    func testIgnoresOtherGestures() {
        var tracker = SwipeTracker(fingers: 3)
        XCTAssertEqual(swipe(&tracker, fingers: 2, x: -0.5), [])
        XCTAssertEqual(swipe(&tracker, fingers: 4, x: -0.5, at: 1), [])
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: -0.5, at: 1.21), [], "four fingers became three")
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: -0.1, at: 3), [])
        XCTAssertEqual(swipe(&tracker, fingers: 3, x: -0.3, y: 0.3, at: 5), [])
        var off = SwipeTracker(fingers: 0)
        XCTAssertEqual(swipe(&off, fingers: 0, x: -0.5), [])
    }
}

final class HotkeyTests: XCTestCase {
    typealias Key = HotkeyMachine.Key
    let tab = 48
    let commandTab = Shortcut("cmd+tab")!

    func testTapSwitchesOnRelease() {
        var machine = HotkeyMachine(shortcut: commandTab)
        let down = machine.keyDown(tab, .command, isRepeat: false)
        XCTAssertTrue(down.consume)
        XCTAssertEqual(down.action, .begin(backward: false))
        XCTAssertEqual(machine.modifiersChanged([]), .commit)
        XCTAssertNil(machine.modifiersChanged([]))
    }

    func testIgnoresOtherShortcuts() {
        var machine = HotkeyMachine(shortcut: commandTab)
        XCTAssertFalse(machine.keyDown(tab, .option, isRepeat: false).consume)
        XCTAssertFalse(machine.keyDown(tab, [], isRepeat: false).consume)
        XCTAssertFalse(machine.keyDown(tab, [.command, .control], isRepeat: false).consume)
        XCTAssertFalse(machine.keyDown(8, .command, isRepeat: false).consume)
    }

    func testShiftGoesBackAndReleasingItKeepsTheSession() {
        var machine = HotkeyMachine(shortcut: commandTab)
        XCTAssertEqual(machine.keyDown(tab, [.command, .shift], isRepeat: false).action, .begin(backward: true))
        XCTAssertNil(machine.modifiersChanged(.command))
        XCTAssertEqual(machine.keyDown(tab, [.command, .shift], isRepeat: false).action, .step(-1, wraps: true))
        XCTAssertEqual(machine.keyDown(tab, .command, isRepeat: true).action, .step(1, wraps: false))
    }

    func testEscapeCancelsAndOtherKeysAreSwallowed() {
        var machine = HotkeyMachine(shortcut: commandTab)
        _ = machine.keyDown(tab, .command, isRepeat: false)
        XCTAssertTrue(machine.keyDown(12, .command, isRepeat: false).consume)
        XCTAssertEqual(machine.keyDown(Key.escape, .command, isRepeat: false).action, .cancel)
        XCTAssertNil(machine.modifiersChanged([]))
    }

    func testArrowsAndReturn() {
        var machine = HotkeyMachine(shortcut: commandTab)
        _ = machine.keyDown(tab, .command, isRepeat: false)
        XCTAssertEqual(machine.keyDown(Key.right, .command, isRepeat: false).action, .step(1, wraps: true))
        XCTAssertEqual(machine.keyDown(Key.right, .command, isRepeat: true).action, .step(1, wraps: false))
        XCTAssertEqual(machine.keyDown(Key.backtick, .command, isRepeat: false).action, .step(-1, wraps: true))
        XCTAssertEqual(machine.keyDown(Key.down, .command, isRepeat: false).action, .row(1))
        XCTAssertNil(machine.modifiersChanged([.command, .option]), "one more modifier changes nothing")
        XCTAssertEqual(machine.keyDown(Key.enter, .command, isRepeat: false).action, .commit)
        XCTAssertNil(machine.modifiersChanged([]), "it was already chosen")
    }

    func testAKeyHeldTooLongDoesNotReachTheChosenWindow() {
        var machine = HotkeyMachine(shortcut: commandTab)
        _ = machine.keyDown(tab, .command, isRepeat: false)
        _ = machine.keyDown(Key.enter, .command, isRepeat: false)
        XCTAssertTrue(machine.keyDown(Key.enter, .command, isRepeat: true).consume)
        XCTAssertFalse(machine.keyDown(Key.enter, [], isRepeat: false).consume, "pressed again, it is for the app")
        XCTAssertFalse(machine.keyDown(Key.enter, [], isRepeat: true).consume)
    }

    func testSelection() {
        XCTAssertEqual(Selection.initial(count: 3, frontmostIsFirst: true, backward: false), 1)
        XCTAssertEqual(Selection.initial(count: 3, frontmostIsFirst: false, backward: false), 0)
        XCTAssertEqual(Selection.initial(count: 3, frontmostIsFirst: true, backward: true), 2)
        XCTAssertEqual(Selection.initial(count: 1, frontmostIsFirst: true, backward: false), 0)
        XCTAssertEqual(Selection.step(2, by: 1, count: 3, wraps: true), 0)
        XCTAssertEqual(Selection.step(0, by: -1, count: 3, wraps: true), 2)
        XCTAssertEqual(Selection.step(2, by: 1, count: 3, wraps: false), 2)
    }
}

final class LayoutTests: XCTestCase {
    let limit = CGSize(width: 1300, height: 760)

    func testAlwaysFitsAndNeverOverlaps() {
        for count in 1...40 {
            let shapes = (0..<count).map { (i: Int) -> CGSize in
                let width: Int = 600 + (i * 337) % 1400
                let height: Int = 500 + (i * 211) % 700
                return CGSize(width: width, height: height)
            }
            let layout = GridLayout(shapes: shapes, limit: limit)
            XCTAssertEqual(layout.tiles.count, count)
            XCTAssertLessThanOrEqual(layout.size.width, limit.width)
            XCTAssertLessThanOrEqual(layout.size.height, limit.height, "\(count) windows")
            let bounds = CGRect(origin: .zero, size: layout.size)
            for (i, tile) in layout.tiles.enumerated() {
                XCTAssertTrue(bounds.contains(tile))
                for other in layout.tiles[(i + 1)...] { XCTAssertFalse(tile.intersects(other)) }
            }
        }
    }

    func testLeavesRoomForAppsAndTray() {
        let limit = CGSize(width: 1300, height: 800)
        let screens = Array(repeating: CGSize(width: 1512, height: 982), count: 6)
        let plain = GridLayout(shapes: screens, limit: limit)
        let layout = GridLayout(shapes: screens, limit: limit, badges: 9, hasTray: true)
        XCTAssertNil(plain.tray)
        XCTAssertEqual(plain.footer, 0)
        XCTAssertEqual(layout.tiles[0].height, plain.tiles[0].height + layout.footer)
        XCTAssertEqual(layout.tiles[0].width, plain.tiles[0].width)
        let tray = layout.tray!
        XCTAssertTrue(layout.tiles.allSatisfy { $0.maxY < tray.minY })
        XCTAssertLessThan(tray.maxY, layout.size.height)
        XCTAssertLessThanOrEqual(layout.size.height, limit.height)
        XCTAssertEqual(tray.minX, layout.tiles[0].minX)
        XCTAssertEqual(tray.maxX, layout.tiles[2].maxX)

        let single = GridLayout(shapes: [screens[0]], limit: limit, badges: 1, hasTray: true)
        XCTAssertEqual(single.tiles[0].midX, single.size.width / 2, accuracy: 1)
    }

    func testIconRows() {
        let icons = IconRows(count: 9, width: 277)
        XCTAssertEqual(icons.height, 60)
        XCTAssertEqual(icons.frame(of: 7).maxX, 252)
        XCTAssertEqual(icons.frame(of: 8).origin, CGPoint(x: 0, y: 32))
        for index in 0..<9 {
            let frame = icons.frame(of: index)
            XCTAssertEqual(icons.index(at: CGPoint(x: frame.midX, y: frame.midY)), index)
        }
        XCTAssertNil(icons.index(at: CGPoint(x: 50, y: 45)))
        XCTAssertEqual(IconRows(count: 0, width: 277).height, 0)
    }

    func testRowsAreBalanced() {
        let six = GridLayout(shapes: Array(repeating: CGSize(width: 1512, height: 982), count: 6), limit: limit)
        XCTAssertEqual(six.rows.map(\.count), [3, 3])
        let three = GridLayout(shapes: Array(repeating: CGSize(width: 1512, height: 982), count: 3), limit: limit)
        XCTAssertEqual(three.rows.map(\.count), [3])
    }

    func testFixedColumnsLineUpAndFit() {
        for count in 1...12 {
            let screens = Array(repeating: CGSize(width: 1512, height: 982), count: count)
            let layout = GridLayout(shapes: screens, limit: limit, columns: 4, badges: 4, hasTray: true)
            XCTAssertLessThanOrEqual(layout.size.width, limit.width)
            XCTAssertLessThanOrEqual(layout.size.height, limit.height)
            for index in 0..<count {
                XCTAssertTrue(layout.rows[index / 4].contains(index))
                XCTAssertEqual(layout.tiles[index].minX, layout.tiles[index % 4].minX)
            }
        }
    }

    func testMovesIntoAShortRow() {
        let screens = Array(repeating: CGSize(width: 1512, height: 982), count: 5)
        let layout = GridLayout(shapes: screens, limit: limit, columns: 3)
        XCTAssertEqual(layout.moveRow(from: 2, by: 1), 4)
        XCTAssertEqual(layout.moveRow(from: 4, by: 1), 4)
        XCTAssertEqual(layout.moveRow(from: 9, by: 1), 9)
        XCTAssertNil(layout.index(at: .zero))
        XCTAssertTrue(GridLayout(shapes: [], limit: limit).tiles.isEmpty)
    }

    func testMovesBetweenRows() {
        let layout = GridLayout(shapes: Array(repeating: CGSize(width: 1600, height: 1000), count: 7), limit: limit)
        XCTAssertGreaterThan(layout.rows.count, 1)
        let below = layout.moveRow(from: 0, by: 1)
        XCTAssertTrue(layout.rows[1].contains(below))
        XCTAssertEqual(layout.moveRow(from: 0, by: -1), 0)
        XCTAssertEqual(layout.index(at: CGPoint(x: layout.tiles[3].midX, y: layout.tiles[3].midY)), 3)
    }
}

final class ArrivalTests: XCTestCase {
    let used: Int32 = 1, below: Int32 = 2

    func step(frontmost: Int32?, visible: [Int32], isRetry: Bool = false) -> Arrival.Step {
        Arrival.step(target: used, frontmost: frontmost, visible: visible, isRetry: isRetry)
    }

    func testTheOneBelowDoesNotKeepTheFocus() {
        XCTAssertEqual(step(frontmost: below, visible: [below, used]), .focus)
        XCTAssertEqual(step(frontmost: below, visible: [used, below]), .focus)
        XCTAssertEqual(step(frontmost: used, visible: [below, used]), .focus)
        XCTAssertEqual(step(frontmost: used, visible: [used, below]), .done)
    }

    func testWaitsOnceForASlowApp() {
        XCTAssertEqual(step(frontmost: below, visible: [below]), .wait)
        XCTAssertEqual(step(frontmost: below, visible: [below], isRetry: true), .giveUp)
        XCTAssertEqual(step(frontmost: below, visible: [below, used], isRetry: true), .focus)
    }

    func testTheAppInUseGoesFirst() {
        XCTAssertEqual(Arrival.order([2, 1, 3, 1]) { $0 == 1 }, [1, 2, 3, 1])
        XCTAssertEqual(Arrival.order([1, 2]) { $0 == 1 }, [1, 2])
        XCTAssertEqual(Arrival.order([2, 3]) { $0 == 1 }, [2, 3])
        XCTAssertEqual(Arrival.order([]) { $0 == 1 }, [Int]())
    }
}

final class WindowActionTests: XCTestCase {
    let area = CGRect(x: 0, y: 33, width: 1511, height: 949)
    let window = CGRect(x: 100, y: 100, width: 600, height: 400)

    func frame(_ action: WindowAction) -> CGRect { action.frame(for: window, in: area)! }

    func testPartsFillTheScreenWithoutGaps() {
        let rows: [[WindowAction]] = [
            [.leftHalf, .rightHalf], [.firstThird, .centerThird, .lastThird], [.firstTwoThirds, .lastThird],
            [.firstThird, .lastTwoThirds],
        ]
        for row in rows {
            XCTAssertEqual(frame(row[0]).minX, area.minX)
            XCTAssertEqual(frame(row.last!).maxX, area.maxX)
            for (left, right) in zip(row, row.dropFirst()) { XCTAssertEqual(frame(left).maxX, frame(right).minX) }
            for action in row { XCTAssertEqual(frame(action).height, area.height) }
        }
        XCTAssertEqual(frame(.topHalf).maxY, frame(.bottomHalf).minY)
        XCTAssertEqual(frame(.topLeft).union(frame(.bottomRight)), area)
        XCTAssertEqual(frame(.topRight).union(frame(.bottomLeft)), area)
        XCTAssertEqual(frame(.maximize), area)
    }

    func testEveryActionStaysOnScreen() {
        for action in WindowAction.allCases where action != .restore {
            XCTAssertTrue(area.contains(frame(action)), action.rawValue)
        }
        XCTAssertNil(WindowAction.restore.frame(for: window, in: area))
    }

    func testKeepsWhatItDoesNotChange() {
        XCTAssertEqual(frame(.center).size, window.size)
        XCTAssertEqual(frame(.maximizeHeight), CGRect(x: 100, y: 33, width: 600, height: 949))
        XCTAssertEqual(frame(.maximizeWidth), CGRect(x: 0, y: 100, width: 1511, height: 400))
    }

    func testReasonableSizeHasALimit() {
        XCTAssertEqual(frame(.reasonableSize), CGRect(x: 302, y: 223, width: 907, height: 569))
        let large = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        XCTAssertEqual(
            WindowAction.reasonableSize.frame(for: window, in: large), CGRect(x: 1408, y: 630, width: 1025, height: 900)
        )
    }

    func testAWindowTooBigForItsPlaceStaysInView() {
        let wide = CGRect(x: 1007, y: 33, width: 800, height: 949)
        XCTAssertEqual(WindowAction.keep(wide, in: area).maxX, area.maxX)
        let huge = CGRect(x: 500, y: 500, width: 3000, height: 3000)
        XCTAssertEqual(WindowAction.keep(huge, in: area).origin, area.origin)
    }

    func testUsesTheScreenWithMostOfTheWindow() {
        let right = CGRect(x: 1511, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(WindowAction.area(for: window, among: [area, right]), area)
        XCTAssertEqual(WindowAction.area(for: window.offsetBy(dx: 1300, dy: 0), among: [area, right]), right)
        XCTAssertEqual(WindowAction.area(for: window.offsetBy(dx: 9000, dy: 0), among: [area, right]), area)
        XCTAssertNil(WindowAction.area(for: window, among: []))
    }

    func testShortcutsInTheConfig() throws {
        func config(_ resize: String) throws -> Config {
            let json = #"{"shortcuts": {"resize": \#(resize)}, "workspaces": [{"name": "A", "icon": "globe", "apps": {}}]}"#
            return try Config(json: Data(json.utf8))
        }
        func problem(_ resize: String) -> String? {
            do { _ = try config(resize) } catch { return Config.explain(error) }
            return nil
        }
        XCTAssertTrue(Config(workspaces: []).shortcuts.resize.isEmpty)
        let good = try config(#"{"leftHalf": "ctrl+opt+left", "maximize": "none"}"#)
        XCTAssertEqual(good.shortcuts.resize[.leftHalf], Shortcut("ctrl+opt+left"))
        XCTAssertEqual(try Config(json: good.json()), good)
        XCTAssertTrue(String(decoding: try good.json(), as: UTF8.self).contains(#""leftHalf" : "ctrl+opt+left""#))

        XCTAssertTrue(problem(#"{"lefthalf": "ctrl+opt+left"}"#)!.contains("unknown action \"lefthalf\""))
        XCTAssertTrue(problem(#"{"leftHalf": "ctrl+h"}"#)!.contains("used twice"))
        XCTAssertTrue(problem(#"{"leftHalf": "ctrl+opt+1", "rightHalf": "opt+ctrl+1"}"#)!.contains("used twice"))
        XCTAssertTrue(problem(#"{"leftHalf": "shift+a"}"#)!.contains("needs cmd, opt or ctrl"))
    }
}
