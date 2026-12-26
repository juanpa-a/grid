import AppKit
import Core

/// The workspaces, rearranged right where they are: drag an app to another one, drag a workspace to
/// another place, double-click a name to change it.
@MainActor
final class WorkspaceGrid: GridView, NSTextFieldDelegate {
    enum Place: Equatable {
        case tile(Int)
        /// Apps without a workspace, which show in all of them.
        case tray
    }

    var onMoveApp: ((Badge, Place) -> Void)?
    var onMoveWorkspace: ((_ index: Int, _ destination: Int) -> Void)?
    var onRename: ((Int, String) -> Void)?
    var onAdd: (() -> Void)?
    var onMenu: ((Int, CGPoint) -> Void)?
    /// Typing needs the keyboard, which the panel otherwise leaves to the app in use.
    var onTyping: ((Bool) -> Void)?

    private enum Target {
        case app(Badge, Place)
        case name(Int)
        case workspace(Int)
        case add
    }

    private struct Press {
        let target: Target
        let origin: CGPoint
        var isDragging = false
        /// Where it would land.
        var place: Place?
    }

    private let tray = TrayView()
    private let field = NSTextField()
    private let fieldBackground = CALayer()
    private let ghost = CALayer()
    private var press: Press?
    private var renaming: Int?
    private var firstClick: DispatchWorkItem?

    override init() {
        super.init()
        addSubview(tray)

        fieldBackground.cornerRadius = 7
        fieldBackground.cornerCurve = .continuous
        fieldBackground.zPosition = 1
        fieldBackground.isHidden = true
        layer?.addSublayer(fieldBackground)

        field.font = .systemFont(ofSize: 12, weight: .medium)
        field.textColor = .labelColor
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.wantsLayer = true
        field.layer?.zPosition = 2
        field.delegate = self
        field.isHidden = true
        addSubview(field)

        ghost.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        ghost.contentsGravity = .resizeAspect
        ghost.zPosition = 2
        ghost.shadowOpacity = 0.3
        ghost.shadowRadius = 8
        ghost.shadowOffset = CGSize(width: 0, height: 4)
        ghost.isHidden = true
        layer?.addSublayer(ghost)
    }

    required init?(coder: NSCoder) { nil }

    func show(tray label: String, _ badges: [Badge]) {
        guard let frame = gridLayout.tray else { return }
        tray.frame = frame
        tray.show(label, badges)
    }

    /// Forgets anything half done, except a name, which is kept.
    func finish() {
        firstClick?.cancel()
        endTyping(saving: true)
        press = nil
        ghost.isHidden = true
        tiles.forEach { $0.layer?.zPosition = 0 }
    }

    // MARK: - Mouse

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        tray.isAddHovered = isOverAdd(point(of: event))
    }

    override func mouseDown(with event: NSEvent) {
        firstClick?.cancel()
        guard renaming == nil else { return endTyping(saving: true) }
        let point = point(of: event)
        press = target(at: point).map { Press(target: $0, origin: point) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var press else { return }
        let point = point(of: event)
        if !press.isDragging {
            guard hypot(point.x - press.origin.x, point.y - press.origin.y) > 4 else { return }
            press.isDragging = true
            lift(press.target)
        }
        switch press.target {
        case .app(_, let home):
            withoutAnimation { ghost.position = point }
            press.place = place(at: point)
            moveHighlight(to: frame(of: press.place ?? home))
        case .name(let index), .workspace(let index):
            if let slot = gridLayout.index(at: point), press.place != .tile(slot) {
                press.place = .tile(slot)
                makeRoom(for: index, at: slot)
            }
            let home = gridLayout.tiles[index].origin
            withoutAnimation {
                tiles[index].setFrameOrigin(
                    CGPoint(x: home.x + point.x - press.origin.x, y: home.y + point.y - press.origin.y)
                )
            }
        case .add: break
        }
        self.press = press
    }

    override func mouseUp(with event: NSEvent) {
        guard let press else { return }
        self.press = nil
        if press.isDragging { return drop(press) }
        switch press.target {
        case .app(_, .tile(let index)), .workspace(let index): onClick?(index)
        case .app(_, .tray): break
        case .add: onAdd?()
        case .name(let index):
            // A click goes to the workspace and two change its name, so the first one has to wait.
            if event.clickCount > 1 {
                rename(index)
            } else {
                firstClick = after(NSEvent.doubleClickInterval) { [weak self] in self?.onClick?(index) }
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        firstClick?.cancel()
        endTyping(saving: true)
        let point = point(of: event)
        if let index = gridLayout.index(at: point) { onMenu?(index, point) }
    }

    /// While a name is being typed, clicks on it move the cursor.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        return renaming != nil && field.frame.contains(inside) ? field.hitTest(inside) : super.hitTest(point)
    }

    private func target(at point: CGPoint) -> Target? {
        if isOverAdd(point) { return .add }
        guard let place = place(at: point) else { return nil }
        switch place {
        case .tray:
            return tray.badges.badge(at: inside(tray, point)).map { .app($0, .tray) }
        case .tile(let index):
            let tile = tiles[index]
            let spot = inside(tile, point)
            if let badge = tile.badges.badge(at: spot) { return .app(badge, place) }
            return tile.nameFrame.insetBy(dx: -4, dy: -4).contains(spot) ? .name(index) : .workspace(index)
        }
    }

    private func place(at point: CGPoint) -> Place? {
        gridLayout.index(at: point).map { .tile($0) } ?? (tray.frame.contains(point) ? .tray : nil)
    }

    private func frame(of place: Place) -> CGRect {
        switch place {
        case .tile(let index): gridLayout.tiles[index]
        case .tray: tray.frame
        }
    }

    private func badges(in place: Place) -> BadgesView {
        switch place {
        case .tile(let index): tiles[index].badges
        case .tray: tray.badges
        }
    }

    private func isOverAdd(_ point: CGPoint) -> Bool { tray.addFrame.contains(inside(tray, point)) }

    private func inside(_ view: NSView, _ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - view.frame.minX, y: point.y - view.frame.minY)
    }

    // MARK: - Dragging

    private func lift(_ target: Target) {
        switch target {
        case .app(let badge, let home):
            badges(in: home).lift(badge)
            ghost.contents = badge.icon
            ghost.isHidden = false
        case .name(let index), .workspace(let index):
            tiles[index].layer?.zPosition = 1
        case .add: break
        }
    }

    /// The others move aside to show how it would end up.
    private func makeRoom(for index: Int, at slot: Int) {
        var order = Array(gridLayout.tiles.indices)
        order.insert(order.remove(at: index), at: slot)
        for (position, other) in order.enumerated() where other != index { slide(other, to: position) }
        moveHighlight(to: gridLayout.tiles[slot])
    }

    private func slide(_ index: Int, to slot: Int) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            tiles[index].animator().frame = gridLayout.tiles[slot]
        }
    }

    private func drop(_ press: Press) {
        switch press.target {
        case .app(let badge, let home):
            ghost.isHidden = true
            if let place = press.place, place != home { onMoveApp?(badge, place) } else { badges(in: home).settle() }
        case .name(let index), .workspace(let index):
            var slot = index
            if case .tile(let place)? = press.place { slot = place }
            slide(index, to: slot)
            after(0.18) { [weak self] in
                self?.tiles[index].layer?.zPosition = 0
                if slot != index { self?.onMoveWorkspace?(index, slot) }
            }
        case .add: break
        }
    }

    // MARK: - Naming

    func rename(_ index: Int) {
        guard gridLayout.tiles.indices.contains(index), let tile = tiles[index].tile else { return }
        renaming = index
        tiles[index].isNameHidden = true
        let name = tiles[index].nameFrame
        let slot = gridLayout.tiles[index]
        field.stringValue = tile.title
        // Exactly over the name, so the letters stay where they were.
        field.frame = CGRect(
            x: slot.minX + name.minX, y: slot.minY + name.minY, width: slot.width - name.minX - 40, height: name.height
        )
        field.isHidden = false
        withoutAnimation {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                fieldBackground.backgroundColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
            }
            fieldBackground.frame = field.frame.insetBy(dx: -5, dy: -3)
            fieldBackground.isHidden = false
        }
        onTyping?(true)
        field.selectText(nil)
    }

    private func endTyping(saving: Bool) {
        guard let index = renaming else { return }
        renaming = nil
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        field.isHidden = true
        withoutAnimation { fieldBackground.isHidden = true }
        tiles[index].isNameHidden = false
        window?.makeFirstResponder(nil)
        onTyping?(false)
        if saving, !name.isEmpty, name != tiles[index].tile?.title { onRename?(index, name) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): endTyping(saving: true)
        case #selector(NSResponder.cancelOperation(_:)): endTyping(saving: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) { endTyping(saving: true) }

    // MARK: - For the end-to-end check

    #if DEBUG
    enum Spot { case tile(Int), name(Int), app(String), tray, add }

    /// In screen coordinates.
    func center(of spot: Spot) -> CGPoint? {
        let point: CGPoint? = switch spot {
        case .tile(let index): CGPoint(x: gridLayout.tiles[index].midX, y: gridLayout.tiles[index].midY)
        case .name(let index): outside(tiles[index], CGPoint(x: tiles[index].nameFrame.midX, y: tiles[index].nameFrame.midY))
        case .tray: CGPoint(x: tray.frame.midX, y: tray.frame.midY)
        case .add: outside(tray, CGPoint(x: tray.addFrame.midX, y: tray.addFrame.midY))
        case .app(let id):
            tray.badges.center(of: id).map { outside(tray, $0) }
                ?? tiles.lazy.compactMap { tile in tile.badges.center(of: id).map { self.outside(tile, $0) } }.first
        }
        guard let point, let window else { return nil }
        return window.convertPoint(toScreen: convert(point, to: nil))
    }

    private func outside(_ view: NSView, _ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + view.frame.minX, y: point.y + view.frame.minY)
    }
    #endif
}

/// The strip under the workspaces: the apps that show in all of them and the button to create one.
@MainActor
private final class TrayView: NSView {
    let badges = BadgesView()
    private(set) var addFrame = CGRect.zero
    var isAddHovered = false {
        didSet { if isAddHovered != oldValue { paint() } }
    }

    private let label = NSTextField(labelWithString: "")
    private let add = NSImageView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous

        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(label)
        addSubview(badges)

        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New workspace")
        add.contentTintColor = .labelColor
        add.wantsLayer = true
        add.layer?.cornerRadius = IconRows.side / 2
        addSubview(add)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func show(_ text: String, _ apps: [Badge]) {
        let side = IconRows.side
        let y = ((bounds.height - side) / 2).rounded()
        addFrame = CGRect(x: bounds.width - y - side, y: y, width: side, height: side)
        add.frame = addFrame
        label.stringValue = text
        // A label needs a bit more than its letters, or it cuts the last ones.
        let width = min(label.intrinsicContentSize.width + 6, bounds.width * 0.5).rounded(.up)
        label.frame = CGRect(x: 14, y: ((bounds.height - 17) / 2).rounded(), width: width, height: 17)
        badges.frame = CGRect(x: label.frame.maxX + 12, y: y, width: addFrame.minX - label.frame.maxX - 24, height: side)
        // Only one row fits. An app left out can still be moved from the menu bar while it is in front.
        badges.show(Array(apps.prefix(IconRows(count: apps.count, width: badges.frame.width).perRow)))
        paint()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
            add.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isAddHovered ? 0.2 : 0.08).cgColor
        }
    }
}
