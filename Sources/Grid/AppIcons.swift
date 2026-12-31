import AppKit

/// App icons by bundle ID, whether the app is open or not. Reading one can take tens of milliseconds,
/// so it happens in the background before anybody needs it.
@MainActor
final class AppIcons {
    private var icons: [String: NSImage] = [:]
    private var requested: Set<String> = []
    private let queue = DispatchQueue(label: "grid.icons", qos: .userInitiated)

    /// Nothing if it is no longer installed.
    func icon(of app: String) -> NSImage? { icons[app] }

    func load(_ apps: some Sequence<String>, then done: @escaping @MainActor () -> Void) {
        let missing = Set(apps).subtracting(requested)
        guard !missing.isEmpty else { return }
        requested.formUnion(missing)
        queue.async { [weak self] in
            let read = missing.reduce(into: [:]) { $0[$1] = Self.read($1) }
            onMain {
                guard let self else { return }
                self.icons.merge(read) { $1 }
                // The rest are looked for again next time, in case they get installed.
                self.requested.subtract(missing.subtracting(read.keys))
                if !read.isEmpty { done() }
            }
        }
    }

    private nonisolated static func read(_ app: String) -> NSImage? {
        let workspace = NSWorkspace.shared
        let file = workspace.urlForApplication(withBundleIdentifier: app)?.path
        let installed = file.flatMap { FileManager.default.fileExists(atPath: $0) ? workspace.icon(forFile: $0) : nil }
        guard let icon = installed ?? NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.icon
        else { return nil }
        return icon.drawn() ?? icon
    }
}

extension NSImage {
    /// The same image as plain pixels, so drawing it later takes no time.
    func drawn() -> NSImage? {
        var rect = CGRect(x: 0, y: 0, width: 128, height: 128)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil).map { NSImage(cgImage: $0, size: rect.size) }
    }
}
