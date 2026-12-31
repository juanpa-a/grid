import AppKit
import Core

/// One thing to choose in a panel: a window or a workspace.
struct Tile {
    var id: Previews.Subject
    var title: String
    var icon: NSImage?
    /// Drawn at the end of the title.
    var hint = ""
    var size: CGSize
    var preview: CGImage?
    var badges: [Badge] = []
    var isDimmed = false
}

/// An app of a workspace, open or not.
struct Badge {
    var id: String
    var name: String
    var icon: NSImage?
    var isOpen: Bool
}

@MainActor
final class TileView: NSView {
    private(set) var tile: Tile?
    let badges = BadgesView()

    private let preview = CALayer()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private var footer: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        preview.contentsGravity = .resizeAspect
        preview.minificationFilter = .trilinear
        preview.cornerRadius = 10
        preview.cornerCurve = .continuous
        preview.masksToBounds = true
        layer?.addSublayer(preview)

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .labelColor
        addSubview(icon)

        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        addSubview(title)

        hint.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .right
        addSubview(hint)
        addSubview(badges)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func show(_ tile: Tile?, footer: CGFloat) {
        self.tile = tile
        self.footer = footer
        preview.contents = tile?.preview
        icon.image = tile?.icon
        title.stringValue = tile?.title ?? ""
        hint.stringValue = tile?.hint ?? ""
        for view in [icon, title, hint] { view.alphaValue = tile?.isDimmed == true ? 0.45 : 1 }
        if tile != nil { place() }
        badges.show(tile?.badges ?? [])
    }

    func setPreview(_ image: CGImage) {
        tile?.preview = image
        preview.contents = image
        place()
    }

    /// While it is being edited, whoever edits it draws it.
    var isNameHidden: Bool {
        get { title.isHidden }
        set { title.isHidden = newValue }
    }

    /// Only the letters, not the empty space after them.
    var nameFrame: CGRect {
        var frame = title.frame
        frame.size.width = min(frame.width, title.intrinsicContentSize.width)
        return frame
    }

    /// Without a picture yet, the icon takes its place.
    private func place() {
        let inset = GridLayout.inset
        let width = bounds.width - inset * 2
        let body = CGRect(
            x: inset, y: inset + GridLayout.header,
            width: width, height: bounds.height - inset * 2 - GridLayout.header - footer
        )
        preview.frame = body
        effectiveAppearance.performAsCurrentDrawingAppearance {
            preview.backgroundColor = tile?.preview == nil ? NSColor.labelColor.withAlphaComponent(0.07).cgColor : nil
        }
        badges.frame = CGRect(x: inset, y: body.maxY + inset, width: width, height: max(0, footer - inset))

        let hintWidth: CGFloat = hint.stringValue.isEmpty ? 0 : 20
        hint.frame = CGRect(x: bounds.width - inset - 2 - hintWidth, y: inset + 2, width: hintWidth, height: 17)
        if tile?.preview != nil {
            icon.frame = CGRect(x: inset + 2, y: inset, width: 20, height: 20)
            title.frame = CGRect(x: inset + 27, y: inset + 2, width: width - 29 - hintWidth, height: 17)
        } else {
            let side = min(64, body.height * 0.6)
            icon.frame = CGRect(x: body.midX - side / 2, y: body.midY - side / 2, width: side, height: side)
            title.frame = CGRect(x: inset + 2, y: inset + 2, width: width - 4 - hintWidth, height: 17)
        }
    }
}

/// The icons of a few apps. The ones that are closed look faded.
@MainActor
final class BadgesView: NSView {
    private var badges: [Badge] = []
    private var icons: [NSImageView] = []
    private var rows = IconRows(count: 0, width: 0)

    override var isFlipped: Bool { true }

    func show(_ badges: [Badge]) {
        self.badges = badges
        rows = IconRows(count: badges.count, width: bounds.width)
        while icons.count < badges.count {
            let icon = NSImageView()
            icon.imageScaling = .scaleProportionallyUpOrDown
            icons.append(icon)
            addSubview(icon)
        }
        for (index, icon) in icons.enumerated() {
            icon.isHidden = index >= badges.count
            guard index < badges.count else { continue }
            icon.image = badges[index].icon
            icon.alphaValue = badges[index].isOpen ? 1 : 0.4
            icon.frame = rows.frame(of: index)
        }
    }

    /// Takes a point of the view that contains this one.
    func badge(at point: CGPoint) -> Badge? {
        rows.index(at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)).map { badges[$0] }
    }

    /// Leaves its place empty while the icon is being dragged.
    func lift(_ badge: Badge) {
        if let index = badges.firstIndex(where: { $0.id == badge.id }) { icons[index].isHidden = true }
    }

    func settle() { icons.prefix(badges.count).forEach { $0.isHidden = false } }

    #if DEBUG
    func center(of app: String) -> CGPoint? {
        badges.firstIndex { $0.id == app }.map { index in
            CGPoint(x: frame.minX + rows.frame(of: index).midX, y: frame.minY + rows.frame(of: index).midY)
        }
    }
    #endif
}
