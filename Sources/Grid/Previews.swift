import AppKit
import ScreenCaptureKit

/// Keeps the last picture of each window and workspace, so panels open with previews already there
/// and refresh them afterwards. macOS handles captures one at a time, hence the short queue.
@MainActor
final class Previews {
    enum Subject: Hashable {
        case window(CGWindowID)
        /// The whole screen, taken while this workspace is the active one.
        case workspace(String)
        /// Only its windows, with nothing behind them and at full size.
        case scene(String)
        /// What is behind the windows, also at full size.
        case desktop

        fileprivate var isWorkspace: Bool {
            if case .workspace = self { true } else { false }
        }

        fileprivate var isScene: Bool {
            if case .scene = self { true } else { false }
        }

        fileprivate var isWindow: Bool {
            if case .window = self { true } else { false }
        }

        fileprivate var isFullSize: Bool { isScene || self == .desktop }
    }

    struct Request {
        let subject: Subject
        let size: CGSize
    }

    var onUpdate: ((Subject, CGImage) -> Void)?

    /// The one on screen. When it changes, captures still under way are dropped: they would show
    /// one workspace under the name of another.
    var workspace: String? {
        didSet {
            guard workspace != oldValue else { return }
            pending.removeAll { $0.subject.isWorkspace }
            inFlight = inFlight.filter { !$0.key.isWorkspace }
        }
    }

    private struct Shot {
        let image: CGImage
        let date: Date
    }

    private var shots: [Subject: Shot] = [:]
    private var pending: [Request] = []
    private var inFlight: [Subject: UUID] = [:]
    private var sources: [CGWindowID: SCWindow] = [:]
    private var displays: [CGDirectDisplayID: SCDisplay] = [:]
    private var ownApp: [SCRunningApplication] = []
    /// The wallpaper, its icons and its widgets.
    private var desktop: [SCWindow] = []
    /// What stays put when the workspace changes: the desktop, the Dock and the menu bar.
    private var fixed: [SCWindow] = []
    private var lookup: UUID?
    /// Changes when everything on its way is no longer wanted.
    private var round = 0

    private let maxInFlight = 2
    private let maxShots = 60
    /// Each one is a full screen of pixels, which on a large display is tens of megabytes.
    private let maxScenes = 9
    private let maxPixels = CGSize(width: 760, height: 480)

    func image(of subject: Subject) -> CGImage? { shots[subject]?.image }

    /// When it was taken, in seconds of the clock that stops while the Mac sleeps.
    func time(of subject: Subject) -> Double? {
        shots[subject].map { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 + $0.date.timeIntervalSinceNow }
    }

    /// A workspace keeps its picture when its name changes.
    func rename(_ workspace: String, to name: String) {
        shots[.workspace(name)] = shots.removeValue(forKey: .workspace(workspace))
        shots[.scene(name)] = shots.removeValue(forKey: .scene(workspace))
    }

    /// Drops the pictures of a workspace that is gone.
    func forget(_ workspace: String) {
        shots[.workspace(workspace)] = nil
        shots[.scene(workspace)] = nil
    }

    /// Another display, or another size: the pictures of the whole screen no longer fit.
    func forgetScreens() {
        shots = shots.filter { $0.key.isWindow }
        inFlight = inFlight.filter { $0.key.isWindow }
        displays = [:]
        round += 1
    }

    /// Leaves no picture in memory, not even the ones on their way.
    func forget() {
        shots = [:]
        pending = []
        inFlight = [:]
        round += 1
    }

    /// Captures in the given order, skipping pictures newer than `maxAge` seconds.
    func refresh(_ requests: [Request], maxAge: TimeInterval) {
        guard CGPreflightScreenCaptureAccess() else { return }
        let now = Date()
        pending = requests.filter { request in
            guard inFlight[request.subject] == nil else { return false }
            guard let shot = shots[request.subject] else { return true }
            // The desktop hardly ever changes.
            return now.timeIntervalSince(shot.date) > (request.subject == .desktop ? 60 : maxAge)
        }
        pump()
    }

    /// Takes the scene of the workspace on screen right now, ahead of everything else.
    /// Gives nothing if macOS needs more than `limit` seconds.
    func takeScene(size: CGSize, within limit: TimeInterval, then done: @escaping @MainActor (CGImage?) -> Void) {
        pending.removeAll()
        guard CGPreflightScreenCaptureAccess(), let workspace, let filter = filter(for: .scene(workspace)) else {
            return done(nil)
        }
        var isDone = false
        let round = round
        let finish: @MainActor (CGImage?) -> Void = { [weak self] image in
            guard !isDone else { return }
            isDone = true
            guard let self, let image, self.round == round, self.workspace == workspace else { return done(nil) }
            shots[.scene(workspace)] = Shot(image: image, date: Date())
            trim()
            done(image)
        }
        photograph(.init(subject: .scene(workspace), size: size), filter, then: finish)
        after(limit) { finish(nil) }
    }

    private func pump() {
        if lookup == nil, pending.contains(where: { filter(for: $0.subject) == nil }) { findSources() }
        for (request, filter) in pending.compactMap({ request in filter(for: request.subject).map { (request, $0) } })
            .prefix(max(0, maxInFlight - inFlight.count)) {
            pending.removeAll { $0.subject == request.subject }
            capture(request, filter)
        }
    }

    private func filter(for subject: Subject) -> SCContentFilter? {
        switch subject {
        case .window(let id):
            return sources[id].map { SCContentFilter(desktopIndependentWindow: $0) }
        case .workspace, .scene, .desktop:
            guard let display = NSScreen.main?.displayID.flatMap({ displays[$0] }) else { return nil }
            if case .scene = subject { return SCContentFilter(display: display, excludingWindows: fixed) }
            if subject == .desktop {
                return desktop.isEmpty ? nil : SCContentFilter(display: display, including: desktop)
            }
            return SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        }
    }

    private func findSources() {
        let token = UUID()
        lookup = token
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, _ in
            onMain { self?.foundSources(content, token) }
        }
        after(3) { [weak self] in self?.foundSources(nil, token) }
    }

    private func foundSources(_ content: SCShareableContent?, _ token: UUID) {
        guard lookup == token else { return }
        lookup = nil
        if let windows = content?.windows {
            // The windows of other workspaces are not on screen, so they are not in the list, but they will be back.
            let found = Dictionary(windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            sources = sources.filter { shots[.window($0.key)] != nil }.merging(found) { $1 }
            desktop = windows.filter { $0.windowLayer < 0 }
            fixed = desktop + windows.filter { $0.windowLayer >= Int(CGWindowLevelForKey(.dockWindow)) }
        }
        for display in content?.displays ?? [] { displays[display.displayID] = display }
        // It is only in the list while it has something on screen.
        if let own = content?.applications.filter({ $0.processID == getpid() }), !own.isEmpty { ownApp = own }
        pending.removeAll { filter(for: $0.subject) == nil }
        pump()
    }

    private func capture(_ request: Request, _ filter: SCContentFilter) {
        let subject = request.subject
        let token = UUID()
        inFlight[subject] = token
        photograph(request, filter) { [weak self] in self?.captured(subject, $0, token) }
        after(3) { [weak self] in self?.captured(subject, nil, token) }
    }

    private func photograph(
        _ request: Request, _ filter: SCContentFilter, then done: @escaping @MainActor (CGImage?) -> Void
    ) {
        let backing = NSScreen.main?.backingScaleFactor ?? 2
        let small = min(maxPixels.width / request.size.width, maxPixels.height / request.size.height, backing)
        let fit = request.subject.isFullSize ? backing : small
        let config = SCScreenshotConfiguration()
        config.width = max(1, Int(request.size.width * fit))
        config.height = max(1, Int(request.size.height * fit))
        config.showsCursor = false
        config.dynamicRange = .sdr
        // Without this, a picture with no desktop starts at the first window instead of at the corner of the screen.
        if request.subject.isFullSize { config.sourceRect = CGRect(origin: .zero, size: request.size) }

        SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { output, _ in
            let image = output?.sdrImage
            onMain { done(image) }
        }
    }

    private func captured(_ subject: Subject, _ image: CGImage?, _ token: UUID) {
        guard inFlight[subject] == token else { return }
        inFlight[subject] = nil
        if let image {
            shots[subject] = Shot(image: image, date: Date())
            trim()
            onUpdate?(subject, image)
        } else if case .window(let id) = subject {
            sources[id] = nil
        } else {
            displays.removeAll()
        }
        pump()
    }

    private func trim() {
        let scenes = shots.filter { $0.key.isScene }.sorted { $0.value.date > $1.value.date }
        for scene in scenes.dropFirst(maxScenes) { shots[scene.key] = nil }
        guard shots.count > maxShots, let oldest = shots.min(by: { $0.value.date < $1.value.date })?.key else { return }
        shots[oldest] = nil
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
