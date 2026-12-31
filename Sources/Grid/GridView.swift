import AppKit
import Core

/// The tiles of a panel and the highlight that marks the chosen one.
@MainActor
class GridView: NSView {
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private(set) var gridLayout = GridLayout(shapes: [], limit: .zero)
    private(set) var tiles: [TileView] = []
    private let highlight = CALayer()
    private var mouseOrigin: CGPoint?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        highlight.cornerRadius = 18
        highlight.cornerCurve = .continuous
        highlight.borderWidth = 1
        highlight.zPosition = -1
        layer?.addSublayer(highlight)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ contents: [Tile], layout: GridLayout) {
        gridLayout = layout
        mouseOrigin = NSEvent.mouseLocation
        while tiles.count < contents.count {
            let tile = TileView()
            tiles.append(tile)
            addSubview(tile)
        }
        withoutAnimation {
            for (index, tile) in tiles.enumerated() {
                tile.isHidden = index >= contents.count
                guard index < contents.count else {
                    tile.show(nil, footer: 0)
                    continue
                }
                tile.frame = layout.tiles[index]
                tile.show(contents[index], footer: layout.footer)
            }
        }
    }

    func update(_ id: Previews.Subject, _ image: CGImage) {
        withoutAnimation { tiles.first { $0.tile?.id == id }?.setPreview(image) }
    }

    func select(_ index: Int, animated: Bool = true) {
        guard gridLayout.tiles.indices.contains(index) else { return }
        moveHighlight(to: gridLayout.tiles[index], animated: animated)
    }

    func moveHighlight(to frame: CGRect, animated: Bool = true) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.1)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            highlight.borderColor = NSColor.labelColor.withAlphaComponent(0.28).cgColor
        }
        highlight.frame = frame
        CATransaction.commit()
    }

    /// The tile above or below.
    func row(from index: Int, by delta: Int) -> Int { gridLayout.moveRow(from: index, by: delta) }

    /// Ignores a pointer that happens to rest where the panel opens.
    override func mouseMoved(with event: NSEvent) {
        let location = NSEvent.mouseLocation
        if let origin = mouseOrigin {
            guard hypot(location.x - origin.x, location.y - origin.y) > 4 else { return }
            mouseOrigin = nil
        }
        if let index = gridLayout.index(at: point(of: event)) { onHover?(index) }
    }

    override func mouseDown(with event: NSEvent) {
        if let index = gridLayout.index(at: point(of: event)) { onClick?(index) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    func point(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Keeps no picture while the panel is closed.
    func forget() { tiles.forEach { $0.show(nil, footer: 0) } }
}
