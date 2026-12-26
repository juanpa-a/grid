import AppKit

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.mainMenu = .editing
    withExtendedLifetime(delegate) { app.run() }
}

private extension NSMenu {
    /// Never seen, because the app has no menu bar of its own, but it is what makes ⌘C and ⌘V work while typing a name.
    static var editing: NSMenu {
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
        let menu = NSMenu()
        let item = NSMenuItem()
        item.submenu = edit
        menu.addItem(item)
        return menu
    }
}
