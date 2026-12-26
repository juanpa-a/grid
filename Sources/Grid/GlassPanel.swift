import AppKit
import Core

/// The Liquid Glass panel both switchers share. It leaves the focus to the app in use.
@MainActor
final class GlassPanel: NSPanel {
    /// Only while a name is being typed.
    var takesKeys = false

    private let grid: GridView
    private static let radius: CGFloat = 32

    init(grid: GridView) {
        self.grid = grid
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = Self.radius
        glass.contentView = grid
        // Clipping to the glass shape hides the square corners macOS can leave around it.
        glass.wantsLayer = true
        glass.layer?.masksToBounds = true
        glass.layer?.cornerCurve = .continuous
        glass.layer?.cornerRadius = Self.radius
        contentView = glass
    }

    override var canBecomeKey: Bool { takesKeys }

    /// Draws once, invisible, so the first real opening is as quick as the rest.
    func warmUp() {
        alphaValue = 0
        orderFrontRegardless()
        after(0.2) { [self] in
            if alphaValue == 0 { orderOut(nil) }
        }
    }

    func present(_ tiles: [Tile], selected: Int, columns: Int = 0, hasTray: Bool = false) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let layout = GridLayout(
            shapes: tiles.map(\.size), limit: CGSize(width: area.width * 0.86, height: area.height * 0.86),
            columns: columns, badges: tiles.map(\.badges.count).max() ?? 0, hasTray: hasTray
        )
        grid.show(tiles, layout: layout)
        grid.select(selected, animated: false)

        let origin = CGPoint(
            x: (area.midX - layout.size.width / 2).rounded(), y: (area.midY - layout.size.height / 2).rounded()
        )
        setFrame(CGRect(origin: origin, size: layout.size), display: true)
        alphaValue = 1
        orderFrontRegardless()
    }
}
