import Core
import Foundation

/// Keeps `config.json` and what the app is using in step, in both directions.
@MainActor
final class ConfigStore {
    static let file = URL(fileURLWithPath: NSHomeDirectory()).appending(path: ".config/grid/config.json")

    private(set) var config: Config
    /// Set when the file has a mistake. Meanwhile the last good version stays in use.
    private(set) var problem: String?
    /// There was no file, so this is the first time the app opens.
    private(set) var isNew = false
    var onChange: (() -> Void)?

    /// The mistake is in the file itself, and not in reaching it.
    private(set) var isBroken = false
    private var watcher: DispatchSourceFileSystemObject?

    init() {
        config = Config(workspaces: [Workspace(name: "Main")])
        if FileManager.default.fileExists(atPath: Self.file.path) {
            load()
        } else {
            isNew = true
            write()
        }
        watch()
    }

    /// Leaves a file with mistakes alone: saving over it would lose what the person was writing.
    func save(_ changed: Config) {
        guard !isBroken, changed != config else { return }
        config = changed
        write()
        onChange?()
    }

    private func load() {
        do {
            let loaded = try Config(json: Data(contentsOf: Self.file))
            problem = nil
            isBroken = false
            guard loaded != config else { return }
            config = loaded
            onChange?()
        } catch {
            problem = Config.explain(error)
            // If it is gone there is nothing to lose, so the next change can write it again.
            isBroken = FileManager.default.fileExists(atPath: Self.file.path)
        }
    }

    private func write() {
        do {
            let folder = Self.file.deletingLastPathComponent()
            // It says which apps you use, so other accounts on this Mac have no business reading it.
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try config.json().write(to: Self.file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Editors often save by replacing the file, so each change starts watching again.
    private func watch() {
        watcher?.cancel()
        let descriptor = open(Self.file.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Gone for now: some programs delete the file and write another one.
            after(1) { [weak self] in
                self?.load()
                self?.watch()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.watcher?.cancel()
                after(0.1) {
                    self?.load()
                    self?.watch()
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }
}
