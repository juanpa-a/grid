import AppKit

/// What Blood can ask for, one function each. They are declared in `Blood/host.blood`.
/// None of them can wait for the person: Blood is in the middle of something until they return.
@MainActor
final class Host {
    static let shared = Host()

    let previews = Previews()
    let icons = AppIcons()
    let map = MapPanel()
    let windows = Panel(grid: GridView())
    let workspaces = WorkspacesPanel()
    let menu = StatusMenu()

    private init() {
        previews.onUpdate = { [unowned self] subject, image in
            for panel in [windows, workspaces.panel] where panel.isOpen { panel.grid.update(subject, image) }
        }
        windows.grid.onHover = { Core.send(.hover, 0, $0) }
        windows.grid.onClick = { Core.send(.click, 0, $0) }
    }

    fileprivate func panel(_ kind: UInt32) -> Panel { kind == 0 ? windows : workspaces.panel }
}

/// A glass panel and what is being told about it, tile by tile, until `show`.
@MainActor
final class Panel {
    let grid: GridView
    let glass: GlassPanel
    private(set) var isOpen = false
    var tiles: [Tile] = []
    var frames: [CGRect] = []
    var tray: [Badge] = []

    init(grid: GridView) {
        self.grid = grid
        glass = GlassPanel(grid: grid)
        glass.warmUp()
    }

    func begin() {
        tiles = []
        frames = []
        tray = []
    }

    func show(_ panel: grid_Panel, _ label: String) {
        let layout = PanelLayout(
            tiles: frames, tray: panel.tray.width > 0 ? CGRect(panel.tray) : nil, footer: panel.footer
        )
        grid.show(tiles, layout: layout)
        grid.select(Int(panel.selected), animated: false)
        (grid as? WorkspaceGrid)?.show(tray: label, tray)
        glass.present(in: CGRect(panel.frame))
        isOpen = true
        // The pictures stay only in the views and in `Previews`.
        begin()
    }

    func hide() {
        isOpen = false
        (grid as? WorkspaceGrid)?.finish()
        glass.orderOut(nil)
    }
}

private func text(_ start: UnsafePointer<UInt8>?, _ count: Int) -> String {
    String(decoding: UnsafeBufferPointer(start: start, count: count), as: UTF8.self)
}

typealias Letters = UnsafePointer<UInt8>?

@MainActor private var host: Host { .shared }
@MainActor private var mainScreen: NSScreen? { NSScreen.main ?? NSScreen.screens.first }

@MainActor @_cdecl("host_screen")
func hostScreen(_ out: UnsafeMutablePointer<grid_Screen>) {
    guard let screen = mainScreen else { return }
    let size = screen.frame.size
    out.pointee = grid_Screen(
        size: grid_Size(width: size.width, height: size.height), area: grid_Rect(screen.visibleFrame),
        displays: UInt64(NSScreen.screens.count),
        is_full_screen: NSApplication.shared.currentSystemPresentationOptions.contains(.fullScreen),
        reduces_motion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        is_modal: NSApplication.shared.modalWindow != nil
    )
}

// MARK: - Pictures

private func subject(_ kind: UInt32, _ window: UInt32, _ workspace: String) -> Previews.Subject {
    switch kind {
    case 0: .window(window)
    case 1: .workspace(workspace)
    case 2: .scene(workspace)
    default: .desktop
    }
}

/// In the clock of Blood, which stops while the Mac sleeps.
@MainActor @_cdecl("host_shot_time")
func hostShotTime(_ kind: UInt32, _ window: UInt32, _ name: Letters, _ count: Int) -> Double {
    host.previews.time(of: subject(kind, window, text(name, count))) ?? -1
}

@MainActor @_cdecl("host_refresh")
func hostRefresh(_ requests: UnsafePointer<grid_ShotRequest>?, _ count: Int, _ maxAge: Double) {
    let name = host.previews.workspace ?? ""
    host.previews.refresh(UnsafeBufferPointer(start: requests, count: count).map {
        .init(subject: subject($0.kind, $0.window, name), size: CGSize(width: $0.size.width, height: $0.size.height))
    }, maxAge: maxAge)
}

@MainActor @_cdecl("host_take_scene")
func hostTakeScene(_ number: UInt64, _ limit: Double) {
    host.previews.takeScene(size: mainScreen?.frame.size ?? .zero, within: limit) {
        Core.send(.sceneTaken, Int(number), $0 == nil ? 0 : 1)
    }
}

@MainActor @_cdecl("host_set_workspace")
func hostSetWorkspace(_ name: Letters, _ count: Int) { host.previews.workspace = text(name, count) }

@MainActor @_cdecl("host_rename_shots")
func hostRenameShots(_ old: Letters, _ oldCount: Int, _ new: Letters, _ newCount: Int) {
    host.previews.rename(text(old, oldCount), to: text(new, newCount))
}

@MainActor @_cdecl("host_forget_workspace")
func hostForgetWorkspace(_ name: Letters, _ count: Int) { host.previews.forget(text(name, count)) }

@MainActor @_cdecl("host_forget_screens")
func hostForgetScreens() { host.previews.forgetScreens() }

@MainActor @_cdecl("host_forget_shots")
func hostForgetShots() { host.previews.forget() }

// MARK: - The map

@MainActor @_cdecl("host_map_open")
func hostMapOpen(_ workspace: Letters, _ count: Int) {
    guard let screen = mainScreen else { return }
    let name = text(workspace, count)
    host.map.open(
        on: screen, desktop: host.previews.image(of: .desktop), at: name, host.previews.image(of: .scene(name))
    )
}

@MainActor @_cdecl("host_map_travel")
func hostMapTravel(_ direction: UInt32, _ workspace: Letters, _ count: Int, _ hasPicture: Bool, _ duration: Double) {
    let name = text(workspace, count)
    let scene = hasPicture ? host.previews.image(of: .scene(name)) : nil
    host.map.travel(Direction(rawValue: direction) ?? .left, to: name, scene, duration: duration)
}

@MainActor @_cdecl("host_map_fade")
func hostMapFade(_ duration: Double) { host.map.fade(duration) }

@MainActor @_cdecl("host_map_close")
func hostMapClose() { host.map.dismiss() }

// MARK: - The panels

@MainActor @_cdecl("host_panel_begin")
func hostPanelBegin(_ panel: UInt32) {
    building = panel
    host.panel(panel).begin()
}

/// The panel that tiles and badges are for.
@MainActor private var building: UInt32 = 0

@MainActor @_cdecl("host_panel_tile")
func hostPanelTile(
    _ tile: UnsafePointer<grid_Tile>, _ title: Letters, _ titleCount: Int, _ symbol: Letters, _ symbolCount: Int
) {
    let tile = tile.pointee
    let title = text(title, titleCount)
    let id: Previews.Subject = building == 0 ? .window(tile.window) : .workspace(title)
    let icon = building == 0
        ? host.icons.icon(of: tile.pid)
        : NSImage(systemSymbolName: text(symbol, symbolCount), accessibilityDescription: nil)
    let panel = host.panel(building)
    panel.frames.append(CGRect(tile.frame))
    panel.tiles.append(Tile(
        id: id, title: title, icon: icon, hint: tile.number > 0 ? "\(tile.number)" : "",
        preview: tile.has_preview ? host.previews.image(of: id) : nil, isDimmed: tile.is_dimmed
    ))
}

@MainActor @_cdecl("host_panel_badge")
func hostPanelBadge(_ app: Letters, _ appCount: Int, _ name: Letters, _ nameCount: Int, _ isOpen: Bool, _ inTray: Bool) {
    let app = text(app, appCount)
    let badge = Badge(id: app, name: text(name, nameCount), icon: host.icons.icon(of: app), isOpen: isOpen)
    let panel = host.panel(building)
    if inTray { panel.tray.append(badge) } else { panel.tiles[panel.tiles.count - 1].badges.append(badge) }
}

@MainActor @_cdecl("host_panel_show")
func hostPanelShow(_ panel: UnsafePointer<grid_Panel>, _ label: Letters, _ count: Int) {
    host.panel(building).show(panel.pointee, text(label, count))
}

@MainActor @_cdecl("host_panel_select")
func hostPanelSelect(_ panel: UInt32, _ index: UInt64) { host.panel(panel).grid.select(Int(index)) }

@MainActor @_cdecl("host_panel_hide")
func hostPanelHide(_ panel: UInt32) { host.panel(panel).hide() }

/// Keeps no picture in the panel.
@MainActor @_cdecl("host_panel_forget")
func hostPanelForget(_ panel: UInt32) { host.panel(panel).grid.forget() }

/// Later, because it asks for the keyboard and Blood is busy asking for this.
@MainActor @_cdecl("host_rename_tile")
func hostRenameTile(_ index: UInt64) { onMain { host.workspaces.rename(Int(index)) } }

@MainActor @_cdecl("host_take_keyboard")
func hostTakeKeyboard(_ isOn: Bool) { host.workspaces.takeKeyboard(isOn) }

@MainActor @_cdecl("host_watch_clicks")
func hostWatchClicks(_ isOn: Bool) { host.workspaces.watchClicks(isOn) }

// MARK: - Icons

@MainActor @_cdecl("host_learn_icon")
func hostLearnIcon(_ pid: Int32) { host.icons.learn(pid) }

@MainActor @_cdecl("host_want_icon")
func hostWantIcon(_ app: Letters, _ count: Int) { host.icons.wanted.insert(text(app, count)) }

@MainActor @_cdecl("host_read_icons")
func hostReadIcons() { host.icons.read { Core.send(.iconsRead) } }

@MainActor @_cdecl("host_has_icon")
func hostHasIcon(_ app: Letters, _ count: Int) -> Bool { host.icons.icon(of: text(app, count)) != nil }

// MARK: - The app

@MainActor @_cdecl("host_activate_self")
func hostActivateSelf() { NSApplication.shared.activate(ignoringOtherApps: true) }

@MainActor @_cdecl("host_show_in_menu_bar")
func hostShowInMenuBar(_ name: Letters, _ nameCount: Int, _ icon: Letters, _ iconCount: Int) {
    host.menu.show(text(name, nameCount), icon: text(icon, iconCount))
}

@MainActor @_cdecl("host_was_busy")
func hostWasBusy() { Core.stopIfBroken() }
