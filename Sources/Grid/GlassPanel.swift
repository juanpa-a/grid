import AppKit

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

    /// On screen, counting from the bottom.
    func present(in frame: CGRect) {
        setFrame(frame, display: true)
        alphaValue = 1
        orderFrontRegardless()
    }
}
