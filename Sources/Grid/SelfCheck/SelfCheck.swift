#if DEBUG
import AppKit
import ApplicationServices

/// Presses the real shortcuts on this Mac and checks what happened. The "Grid e2e" scheme runs it.
/// The report has the names of your open apps and workspaces, and where the windows are.
@MainActor
final class SelfCheck {
    private let folder: URL
    private let keyGuard = KeyGuard()
    private var openedMenu: NSMenu?
    private var lines: [String] = []
    private var failures = 0
    private let previews = Host.shared.previews
    private let panel = Host.shared.workspaces
    private var config: Config { Core.config }
    private var workspaces: [Config.Workspace] { config.workspaces }
    private var activeIndex: Int { Int(Core.info.active) }
    private var active: Config.Workspace { workspaces[activeIndex] }
    private var isPanelOpen: Bool { Core.info.is_overview_open }

    init?() {
        guard let path = ProcessInfo.processInfo.environment["GRID_CHECK"] else { return nil }
        folder = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func run() async {
        note("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        note("Accessibility: \(AXIsProcessTrusted()), screen recording: \(CGPreflightScreenCaptureAccess())")
        if !AXIsProcessTrusted() {
            note("Waiting for Accessibility permission…")
            guard await wait(3600, every: 0.5, for: { AXIsProcessTrusted() }) != nil else { return finish("It never came") }
            await pause(1)
        }
        note("Starts after 3 seconds without any input")
        let anything = CGEventType(rawValue: ~0)!
        _ = await wait(3600, every: 0.5) { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anything) > 3 }
        let shortcuts = Direction.allCases.map { config.shortcuts[$0] } + [config.shortcuts.switcher] + config.shortcuts.panel
        guard !shortcuts.contains(where: \.isOff) else { return finish("The check needs every shortcut to be on") }
        keyGuard.start()
        Core.send(.closeOverview)
        // The checks edit the real file, and one that is cut short would leave it halfway.
        try? Data(contentsOf: Core.file).write(to: folder.appending(path: "config-before.json"))

        for workspace in workspaces {
            let open = apps(in: workspace).compactMap(\.localizedName)
            note("\(workspace.name): \(open.isEmpty ? "empty" : open.joined(separator: ", "))")
        }
        let start = activeIndex
        // Whatever was in front stays in front, even if it has no workspace.
        await settled("on launch", isArriving: false)

        await switching()
        await hosting()
        await following()
        await hidingByHand()
        await moving()
        await switchingWindows()
        await choosingFromOverview()
        await swiping()
        await picturing()
        await rearranging()
        await editing()

        Core.send(.go, start)
        await pause(0.6)
        if keyGuard.byHand > 0 { note("Warning: keys pressed by hand during the check: \(keyGuard.byHand)") }
        finish(failures == 0 ? "All good" : "Failures: \(failures)")
    }

    // MARK: - Checks

    /// Where the windows are in a picture, leaving out their shadows.
    private func box(of image: CGImage?, size: CGSize) -> CGRect? {
        guard let image else { return nil }
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // A row or a column counts when a good part of it is solid. That leaves the shadows out.
        let rows = (0..<height).filter { y in (0..<width).lazy.filter { pixels[y * width + $0] > 250 }.count > 150 }
        let columns = (0..<width).filter { x in (0..<height).lazy.filter { pixels[$0 * width + x] > 250 }.count > 150 }
        guard let top = rows.first, let bottom = rows.last, let left = columns.first, let right = columns.last else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// Walks around the map with the real shortcuts, bumping into every edge.
    private func switching() async {
        note("— Switching workspaces")
        var orders: [Int: [CGWindowID]] = [:]
        var inUse: [Int: pid_t] = [:]
        let walk: [Direction] = [.up, .right, .right, .right, .down, .down, .left, .left, .left, .up, .down, .right, .up, .left]
        for direction in walk {
            let from = activeIndex
            let expected = Core.neighbor(direction) ?? from
            orders[from] = mine().map(\.id)
            inUse[from] = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let shortcut = config.shortcuts[direction]

            let began = await tap(shortcut)
            guard expected != from else {
                await pause(0.3)
                check(activeIndex == from, "\(shortcut.text) at the edge stays in \(active.name)")
                continue
            }
            guard await wait(1, for: { [self] in activeIndex == expected }) != nil else {
                fail("\(shortcut.text) did not reach \(workspaces[expected].name); panel open: \(isPanelOpen)")
                continue
            }
            let left = Date()
            let slid = Core.info.is_sliding
            await settled("\(shortcut.text) → \(active.name)", since: began)
            check(slid, "   slides; leaves \(ms(left.timeIntervalSince(began))) after the key press")
            check(!Core.info.is_sliding, "   and goes away")
            if let pid = inUse[expected], Core.windows.contains(where: { $0.pid == pid }) {
                let front = NSWorkspace.shared.frontmostApplication
                check(
                    front?.processIdentifier == pid,
                    "   the app that was in use has the focus again (\(front?.localizedName ?? "none"))"
                )
            }
            if let before = orders[expected], Set(before) == Set(mine().map(\.id)), before != mine().map(\.id) {
                note("   window order changed: \(names(before)) → \(names(mine().map(\.id)))")
            }
        }

        note("— Three in a row without waiting")
        for shortcut in [config.shortcuts[.right], config.shortcuts[.down], config.shortcuts[.left]] {
            _ = await tap(shortcut, after: 0.02)
        }
        await settled("burst → \(active.name)")
    }

    /// An app without a workspace keeps the place it had in each one: in front here, behind there.
    private func hosting() async {
        note("— Apps that are in all workspaces")
        let here = activeIndex
        guard let guest = Core.windows.first(where: { Core.owner(of: $0.bundleID) == nil }),
              let there = Direction.allCases.first(where: { direction in
                  Core.neighbor(direction).map { isOpen(workspaces[$0]) } == true
              }) else { return note("   none has a window") }
        let name = NSRunningApplication(processIdentifier: guest.pid)?.localizedName ?? ""
        for isFront in [true, false] {
            if isFront {
                Core.focus(guest.id, pid: guest.pid)
            } else if let own = mine().first {
                Core.focus(own.id, pid: own.pid)
            }
            await pause(0.5)
            let before = Core.windows.map(\.id)
            _ = await tap(config.shortcuts[there])
            await pause(0.9)
            _ = await tap(config.shortcuts[there.opposite])
            await pause(0.9)
            let after = Core.windows.map(\.id)
            check(
                activeIndex == here && before.first == after.first,
                "\(name) \(isFront ? "in front" : "behind") in \(active.name) is unchanged on return"
            )
            if before != after { note("   order: \(names(before)) → \(names(after))") }
        }
    }

    private func following() async {
        note("— Opening an app from another workspace")
        for (index, workspace) in workspaces.enumerated() where index != activeIndex {
            guard let app = apps(in: workspace).first, let url = app.bundleURL else { continue }
            let began = Date()
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            guard await wait(2, for: { [self] in activeIndex == index }) != nil else {
                fail("opening \(app.localizedName ?? "") did not lead to \(workspace.name)")
                continue
            }
            await settled("\(app.localizedName ?? "") → \(workspace.name)", since: began)
        }
    }

    private func hidingByHand() async {
        note("— What you hide with ⌘H stays hidden")
        guard let index = workspaces.firstIndex(where: { apps(in: $0).count > 1 }),
              let other = workspaces.indices.first(where: {
                  $0 != index && isOpen(workspaces[$0])
              }) else { return note("   not enough apps to check this") }
        Core.send(.go, index)
        await pause(0.6)
        guard let app = apps(in: active).first(where: { !$0.isActive }) else { return }
        app.hide()
        await pause(0.4)
        Core.send(.go, other)
        await pause(0.6)
        Core.send(.go, index)
        await pause(0.6)
        check(app.isHidden, "\(app.localizedName ?? "") is still hidden on return")
        app.unhide()
        await pause(0.4)
        Core.send(.go, other)
        await pause(0.6)
        Core.send(.go, index)
        await pause(0.6)
        check(!app.isHidden, "\(app.localizedName ?? "") comes back after being shown")
    }

    /// The same calls as the menu: the app goes to another workspace and comes back, and so does the file.
    private func moving() async {
        note("— Moving the app in use to another workspace")
        guard let from = workspaces.indices.first(where: {
            apps(in: workspaces[$0]).count > 1
        }), let to = workspaces.indices.first(where: { $0 != from }) else {
            return note("   not enough apps to check this")
        }
        Core.send(.go, from)
        await pause(0.6)
        await bringOwn()
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              let name = app.localizedName, active.apps[id] != nil else { return fail("nothing in front") }
        guard let original = try? Data(contentsOf: Core.file) else { return fail("cannot read config.json") }
        Core.assign(id, name, to: to, following: true)
        await settled("\(name) → \(active.name)")
        check(activeIndex == to && app.isActive && !app.isHidden, "\(name) takes you along and stays in use")
        Core.assign(id, name, to: from)
        try? original.write(to: Core.file, options: .atomic)
        await pause(0.6)
        Core.send(.go, from)
        await settled("back in \(active.name)")
        check(!app.isHidden, "\(name) is back")
    }

    private func switchingWindows() async {
        note("— ⌘ Tab")
        for index in workspaces.indices where isOpen(workspaces[index]) {
            Core.send(.go, index)
            await pause(0.6)
            let before = Core.windows
            guard before.count > 1 else { continue }

            for turn in 1...2 {
                let expected = Core.windows[1]
                let released = await hold(config.shortcuts.switcher) {}
                let took = await wait(1, for: { Core.windows.first?.id == expected.id })
                check(took != nil, "quick tap \(turn) in \(active.name)", since: released)
                await pause(0.4)
            }
            _ = await hold(config.shortcuts.switcher) { [self] in
                await pause(0.4)
                press(Shortcut("escape")!)
                await pause(0.05)
            }
            await pause(0.2)
            check(Core.windows.first?.id == before.first?.id, "Esc does not change windows")
            return
        }
        note("   no workspace has two windows")
    }

    private func choosingFromOverview() async {
        note("— Workspaces panel")
        for shortcut in config.shortcuts.panel {
            guard await openOverview(with: shortcut) else { continue }
            press(shortcut)
            check(await wait(1, for: { [self] in !isPanelOpen }) != nil, "\(shortcut.text) closes it")
            await pause(0.3)
        }
        guard let shortcut = config.shortcuts.panel.first,
              let there = workspaces.indices.first(where: {
                  $0 != activeIndex && isOpen(workspaces[$0])
              }) else { return }
        let here = activeIndex
        let count = workspaces.count
        let steps = ((there - here) % count + count) % count

        await choose("\(there + 1)", with: shortcut, expecting: there, "number \(there + 1)") {}
        await choose("return", with: shortcut, expecting: here, "arrows and Return") { [self] in
            for _ in 0..<steps {
                press(Shortcut("left")!)
                await pause(0.05)
            }
        }
        await choose("escape", with: shortcut, expecting: here, "moving and Esc") { [self] in
            press(Shortcut("l")!)
            await pause(0.05)
        }
        await choose(nil, with: shortcut, expecting: there, "a click") { [self] in
            await drag(from: panel.grid.center(of: .tile(there)))
        }

        // The edge of a window is a place to click where nothing happens.
        await bringOwn()
        guard let window = mine().first, let edge = edge(of: window.id) else { return }
        guard await openOverview(with: shortcut) else { return }
        await drag(from: edge, on: Int(window.id))
        check(await wait(1, for: { [self] in !isPanelOpen }) != nil, "a click outside closes it")
        Core.send(.closeOverview)
    }

    /// Apps without a workspace may be in front, and some checks need one of this workspace.
    private func bringOwn() async {
        guard let own = mine().first else { return }
        Core.focus(own.id, pid: own.pid)
        await pause(0.4)
    }

    /// The middle of its left side, or of the right one if the left is off the screen.
    private func edge(of window: CGWindowID) -> CGPoint? {
        guard let screen = NSScreen.screens.first?.frame, let entry = entry(of: window),
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        let x = frame.minX >= 0 ? frame.minX + 1 : frame.maxX - 2
        return CGPoint(x: x, y: screen.maxY - frame.midY)
    }

    private func entry(of window: CGWindowID) -> [String: Any]? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]])?.first
    }

    /// Opens the panel, runs `moves` and presses `last`. Nothing is typed unless the panel is there to take it.
    private func choose(
        _ last: String?, with shortcut: Shortcut, expecting target: Int, _ what: String, _ moves: () async -> Void
    ) async {
        guard await openOverview(with: shortcut) else { return }
        await moves()
        guard isPanelOpen || last == nil else { return fail("\(what): the panel closed by itself") }
        var began = Date()
        if let last { began = press(Shortcut(last)!) }
        let took = await wait(1, for: { [self] in !isPanelOpen && activeIndex == target })
        if took == nil { fail("\(what) did not lead to \(workspaces[target].name)") }
        Core.send(.closeOverview)
        await settled("\(what) → \(active.name)", since: began)
    }

    private func openOverview(with shortcut: Shortcut) async -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        let began = press(shortcut)
        guard await wait(1, for: { [self] in isPanelOpen }) != nil else {
            fail("\(shortcut.text) does not open the panel")
            return false
        }
        note("✓ \(shortcut.text) opens it (\(ms(Date().timeIntervalSince(began))))")
        await pause(0.4)
        guard isPanelOpen else {
            fail("the panel closed by itself")
            return false
        }
        if NSWorkspace.shared.frontmostApplication != front { fail("the app in use lost its place") }
        return true
    }

    /// Presses the mouse in one place and lets go in another, or in the same one. Does nothing unless
    /// `window`, or the panel, is really what is there.
    private func drag(
        from start: CGPoint?, to end: CGPoint? = nil, clicks: Int64 = 1, isRight: Bool = false, on window: Int? = nil
    ) async {
        guard let start, let height = NSScreen.screens.first?.frame.maxY,
              NSWindow.windowNumber(at: start, belowWindowWithWindowNumber: 0) == window ?? panel.panel.glass.windowNumber
        else { return fail("cannot click where it should") }
        let mouse = NSEvent.mouseLocation
        var steps: [(CGEventType, CGPoint)] = [(.mouseMoved, start), (isRight ? .rightMouseDown : .leftMouseDown, start)]
        if let end {
            for step in 1...12 {
                let part = CGFloat(step) / 12
                let point = CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
                steps.append((.leftMouseDragged, point))
            }
        }
        steps += [(isRight ? .rightMouseUp : .leftMouseUp, end ?? start), (.mouseMoved, mouse)]
        for (type, point) in steps {
            let event = CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: point.x, y: height - point.y),
                mouseButton: isRight ? .right : .left
            )
            event?.setIntegerValueField(.mouseEventClickState, value: clicks)
            event?.post(tap: .cghidEventTap)
            await pause(0.025)
        }
    }

    /// Fingers can't be faked, so this only checks what happens after they are recognized.
    private func swiping() async {
        note("— Swipe")
        for direction in [Direction.right, .left, .up, .down, .right] {
            guard let expected = Core.neighbor(direction.opposite) else { continue }
            Core.send(.swipe, Int(direction.rawValue))
            let took = await wait(1, for: { [self] in activeIndex == expected })
            check(took != nil, "\(direction) → \(active.name)")
            await settled("swipe")
        }
    }

    /// Only whether there is a picture, never what is in it.
    private func picturing() async {
        guard CGPreflightScreenCaptureAccess() else { return note("— No permission for previews") }
        note("— Previews")
        for (index, workspace) in workspaces.enumerated() where isOpen(workspace) {
            Core.send(.go, index)
            let took = await wait(3, for: { [self] in previews.image(of: .workspace(workspace.name)) != nil })
            let ready = await wait(3, for: { [self] in
                Core.windows.allSatisfy { previews.image(of: .window($0.id)) != nil }
            })
            check(took != nil && ready != nil, "\(workspace.name), windows: \(Core.windows.count)")
            await checkPlace()
        }
        await pause(0.6)
    }

    /// The picture that slides has to be exactly over the windows, or everything jumps when it starts and ends.
    private func checkPlace() async {
        guard let size = NSScreen.main?.frame.size else { return }
        await pause(0.8)
        // The smaller ones don't leave a clear mark in the picture.
        let frames = Core.windows.map(\.frame).filter { $0.width > 200 && $0.height > 200 }
        guard let first = frames.first else { return }
        let real = frames.dropFirst().reduce(first) { $0.union($1) }
        let image = await withCheckedContinuation { next in
            previews.takeScene(size: size, within: 1) { next.resume(returning: $0) }
        }
        guard let seen = box(of: image, size: size) else { return fail("no picture of \(active.name)") }
        let isInPlace = abs(seen.minX - real.minX) < 4 && abs(seen.minY - real.minY) < 4
            && abs(seen.maxX - real.maxX) < 4 && abs(seen.maxY - real.maxY) < 4
        check(isInPlace, "   the picture is over the windows (\(seen) and \(real))")
    }

    /// Edits the real workspaces with the mouse and leaves the file as it was.
    private func rearranging() async {
        note("— Editing in the panel")
        guard let original = try? Data(contentsOf: Core.file) else { return fail("cannot read config.json") }
        let before = config
        await rearrange(from: before)
        Core.send(.closeOverview)
        try? original.write(to: Core.file, options: .atomic)
        check(await wait(2, for: { [self] in config == before }) != nil, "everything is back as it was")
        await pause(0.6)
    }

    private func rearrange(from before: Config) async {
        guard let shortcut = config.shortcuts.panel.first, await openOverview(with: shortcut) else { return }
        let grid = panel.grid
        let front = NSWorkspace.shared.frontmostApplication
        let last = before.workspaces.count

        await drag(from: grid.center(of: .add))
        guard await wait(1, for: { [self] in config.workspaces.count == last + 1 }) != nil else {
            return fail("+ does not create a workspace")
        }
        note("✓ + creates a workspace")
        guard await type("sample") else { return fail("the name does not get the keyboard") }
        check(await wait(1, for: { [self] in config.workspaces[last].name == "sample" }) != nil, "it can be named")
        check(await wait(1, for: { NSWorkspace.shared.frontmostApplication == front }) != nil, "the app in use gets the keyboard back")

        await drag(from: grid.center(of: .name(last)))
        await drag(from: grid.center(of: .name(last)), clicks: 2)
        if await type("double") {
            check(await wait(1, for: { [self] in config.workspaces[last].name == "double" }) != nil, "double-click renames it")
        } else {
            fail("double-click does not allow renaming")
        }
        guard isPanelOpen else { return fail("the panel closed by itself") }

        // "Rename" is the first item. Menus can't be found on screen to click them.
        let spot = grid.center(of: .tile(last))
        let watcher = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] note in MainActor.assumeIsolated { self?.openedMenu = note.object as? NSMenu } }
        await drag(from: spot, isRight: true)
        check(await wait(1, for: { [self] in openedMenu != nil }) != nil, "right-click opens the menu")
        NotificationCenter.default.removeObserver(watcher)
        if let openedMenu {
            openedMenu.cancelTracking()
            await pause(0.2)
            openedMenu.performActionForItem(at: 0)
            if await type("renamed") {
                check(await wait(1, for: { [self] in config.workspaces[last].name == "renamed" }) != nil, "rename from the menu")
            } else {
                fail("the menu does not allow renaming")
            }
        }

        // Closed apps first, so nothing moves on screen, and then one that is open here.
        let here = active.name
        let assigned = before.workspaces.flatMap { workspace in
            workspace.apps.sorted { $0.value < $1.value }.map { (id: $0.key, name: $0.value, isHere: workspace.name == here) }
        }
        for app in [assigned.first { !open.contains($0.id) }, assigned.first { $0.isHere && open.contains($0.id) }] {
            guard let app else { continue }
            let running = running.first { $0.bundleIdentifier == app.id }
            await drag(from: grid.center(of: .app(app.id)), to: grid.center(of: .tile(last)))
            check(
                await wait(1, for: { [self] in config.workspaces[last].apps[app.id] != nil && running?.isHidden != false }) != nil,
                "drag \(app.name) to another workspace"
            )
            await pause(0.3)
            await drag(from: grid.center(of: .app(app.id)), to: grid.center(of: .tray))
            check(
                await wait(1, for: { [self] in
                    config.workspaces.allSatisfy { $0.apps[app.id] == nil } && running?.isHidden != true
                }) != nil,
                "drop \(app.name) at the bottom to keep it in all workspaces"
            )
            await pause(0.3)
        }

        await drag(from: grid.center(of: .tile(last)), to: grid.center(of: .tile(0)))
        check(await wait(1, for: { [self] in config.workspaces[0].name == "renamed" }) != nil, "dragging a workspace changes the order")
        check(active.name == here, "and you stay in \(here)")
        await pause(0.3)
        Core.send(.removeWorkspace, 0)
        check(config.workspaces.map(\.name) == before.workspaces.map(\.name), "delete a workspace")
        check(isPanelOpen, "the panel is still open")
    }

    /// Types a name and Return, but only once the panel has the keyboard.
    private func type(_ text: String) async -> Bool {
        guard await wait(1, for: { [self] in panel.panel.glass.isKeyWindow && NSApplication.shared.isActive }) != nil else {
            return false
        }
        await pause(0.1)
        for letter in text {
            press(Shortcut(String(letter))!)
            await pause(0.05)
        }
        press(Shortcut("return")!)
        await pause(0.05)
        return true
    }

    /// Edits the real file and leaves it as it was.
    private func editing() async {
        note("— Editing config.json")
        guard let original = try? Data(contentsOf: Core.file) else { return fail("cannot read config.json") }
        let before = config
        var changed = config
        changed.swipeFingers = before.swipeFingers == 4 ? 3 : 4
        try? changed.json().write(to: Core.file, options: .atomic)
        check(await wait(2, for: { [self] in config == changed }) != nil, "a change applies on save")
        try? Data("{ \"workspaces\": [".utf8).write(to: Core.file, options: .atomic)
        let warned = await wait(2, for: { Core.problem != nil }) != nil
        check(warned && config == changed, "a mistake is reported and breaks nothing")
        try? original.write(to: Core.file, options: .atomic)
        check(await wait(2, for: { [self] in Core.problem == nil && config == before }) != nil, "fixing it leaves everything the same")
    }

    /// Waits for the screen to show the active workspace and nothing else.
    private func settled(_ what: String, since began: Date? = nil, isArriving: Bool = true) async {
        let index = activeIndex
        let hasWindows = { [self] in isArriving && !mine().isEmpty }
        let isClean = { [self] in !onScreen().contains { Core.isHidden($0) } }
        let isFront = { [self] in
            guard hasWindows() else { return true }
            return onScreen().first.map { !Core.isHidden($0) } ?? false
        }
        let didFront = await wait(1.5, for: isFront) != nil
        let front = didFront ? began.map { Date().timeIntervalSince($0) } : nil
        let didClean = await wait(1.5, for: isClean) != nil
        let clean = began.map { Date().timeIntervalSince($0) }
        // Late surprises count too: an app that comes back, or one that steals the focus.
        await pause(0.6)
        let stayed = activeIndex == index && isClean() && isFront()
        let shown = apps(in: workspaces[index]).allSatisfy { app in
            !Core.isShown(app.bundleIdentifier ?? "") || !app.isHidden
        }
        let focus = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let hasFocus = !hasWindows() || !Core.isHidden(focus)

        var detail = ""
        if let front, let clean { detail = " (in front \(ms(front)), clean \(ms(clean)))" }
        if didFront, didClean, stayed, shown, hasFocus {
            note("✓ \(what)\(detail)")
        } else {
            let screen = onScreen().map { id in NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName ?? id }
            fail("\(what)\(detail): in front \(didFront), clean \(didClean), stable \(stayed), complete \(shown), "
                + "focus \(hasFocus) [\(focus)]; on screen: \(screen.joined(separator: ", "))")
        }
    }

    // MARK: - Tools

    /// Bundle IDs of what is really on screen, front to back, without asking the apps themselves.
    private func onScreen() -> [String] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0, (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular
            else { return nil }
            return app.bundleIdentifier
        }
    }

    /// What counts as open: apps with a Dock icon.
    private var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    private var open: Set<String> { Set(running.compactMap(\.bundleIdentifier)) }

    private func isOpen(_ workspace: Config.Workspace) -> Bool { !apps(in: workspace).isEmpty }

    /// Open apps of a workspace, by name.
    private func apps(in workspace: Config.Workspace) -> [NSRunningApplication] {
        running.filter { workspace.apps[$0.bundleIdentifier ?? ""] != nil }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    /// Windows of the active workspace, front to back.
    private func mine() -> [Core.Window] {
        Core.windows.filter { active.apps[$0.bundleID] != nil }
    }

    private func names(_ ids: [CGWindowID]) -> String {
        let owners = Dictionary(Core.windows.map { ($0.id, $0.pid) }, uniquingKeysWith: { first, _ in first })
        return ids.map { id in
            owners[id].flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "?"
        }.joined(separator: ", ")
    }

    /// Returns when the key went down, which is when shortcuts fire.
    @discardableResult
    private func press(_ shortcut: Shortcut) -> Date {
        let began = Date()
        post(shortcut, isDown: true)
        after(0.02) { [self] in post(shortcut, isDown: false) }
        return began
    }

    /// ⌃ first and the letter `gap` seconds later, as fingers do. Returns when the letter went down.
    private func tap(_ shortcut: Shortcut, after gap: Double = 0.08) async -> Date {
        post(key: 59, isDown: true, .maskControl)
        await pause(gap)
        let began = press(shortcut)
        await pause(0.03)
        post(key: 59, isDown: false, [])
        return began
    }

    /// Keeps ⌘ down while `body` runs, as a person would. Returns when it was released.
    private func hold(_ shortcut: Shortcut, _ body: () async -> Void) async -> Date {
        post(key: 55, isDown: true, .maskCommand)
        await pause(0.02)
        press(shortcut)
        await pause(0.04)
        await body()
        post(key: 55, isDown: false, [])
        return Date()
    }

    /// Function and arrow keys always carry the fn flag, as they do on a real keyboard.
    private func post(_ shortcut: Shortcut, isDown: Bool) {
        let special = ["f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12", "left", "right", "down", "up"]
        let isSpecial = special.contains { Shortcut($0)?.key == shortcut.key }
        post(key: shortcut.key, isDown: isDown, flags(shortcut.modifiers).union(isSpecial ? .maskSecondaryFn : []))
    }

    private func post(key: Int, isDown: Bool, _ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: isDown)
        event?.flags = flags
        event?.setIntegerValueField(.eventSourceUserData, value: KeyGuard.mark)
        event?.post(tap: .cghidEventTap)
    }

    private func flags(_ modifiers: Modifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Seconds until `condition` holds, or nil if it never does.
    private func wait(_ limit: Double, every step: Double = 0.004, for condition: () -> Bool) async -> Double? {
        let start = Date()
        while !condition() {
            guard Date().timeIntervalSince(start) < limit else { return nil }
            await pause(step)
        }
        return Date().timeIntervalSince(start)
    }

    private func ms(_ seconds: Double) -> String { "\(Int(seconds * 1000)) ms" }

    private func check(_ isRight: Bool, _ what: String, since began: Date? = nil) {
        let time = began.map { " (\(ms(Date().timeIntervalSince($0))))" } ?? ""
        if isRight { note("✓ \(what)\(time)") } else { fail(what) }
    }

    private func fail(_ what: String) {
        failures += 1
        note("✗ \(what)")
    }

    private func note(_ line: String) {
        print(line)
        lines.append(line)
        try? lines.joined(separator: "\n").write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
    }

    /// The installed copy takes over: opening it quits this one.
    private func finish(_ result: String) {
        note("DONE: \(result)")
        let installed = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications/Grid.app")
        let setup = NSWorkspace.OpenConfiguration()
        setup.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: installed, configuration: setup)
    }
}

#endif
