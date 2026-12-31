import AppKit
import Core

/// Makes the workspaces feel like places on a map: the windows of one leave as the next ones come in
/// from the side you go to. It only moves pictures, over the real switch, which happens right away.
@MainActor
final class Slide {
    private static let duration = 0.22
    /// Past this, a picture that isn't ready costs more than the slide gives.
    private static let patience = 0.12
    /// A picture this old can still start a slide.
    private static let freshness = 0.3
    /// How long to wait for slow apps, before moving aside and before the pictures leave.
    private static let uncoverLimit = 0.15, landLimit = 0.4

    private(set) var isShowing = false
    var onEnd: (() -> Void)?

    private let map = MapPanel()
    private let previews: Previews
    private let workspaces: Workspaces
    private var isStarting = false
    /// The workspace whose picture is being taken ahead of time.
    private var preparing: String?
    /// The windows of the workspace on screen, taken before anybody asked to leave it.
    private var ready: (scene: CGImage, name: String, date: Date)?
    /// Asked to leave while that picture was on its way.
    private var onReady: ((CGImage?) -> Void)?
    /// Pressed while the first picture was being taken.
    private var waiting: [Direction] = []
    private var ending: DispatchWorkItem?

    init(previews: Previews, workspaces: Workspaces) {
        self.previews = previews
        self.workspaces = workspaces
    }

    /// The picture is what takes the longest, so it is taken as soon as there is a hint that you are leaving.
    func prepare() {
        guard !isShowing, !isStarting, preparing == nil, workspaces.isSettled, Self.isWelcome,
              let screen = NSScreen.main else { return }
        workspaces.prepare()
        let name = workspaces.model.active.name
        preparing = name
        previews.takeScene(size: screen.frame.size, within: 0.5) { [weak self] scene in
            guard let self else { return }
            preparing = nil
            ready = scene.map { ($0, name, Date()) }
            onReady?(scene)
            onReady = nil
        }
    }

    /// Nothing of what was on screen stays in memory.
    func forget() { ready = nil }

    /// The one that is ready, the one on its way or a new one.
    private func scene(of name: String, on screen: NSScreen, then done: @escaping @MainActor (CGImage?) -> Void) {
        let ready = ready
        self.ready = nil
        if let ready, ready.name == name, ready.date > Date() - Self.freshness { return done(ready.scene) }
        guard preparing == name else {
            return previews.takeScene(size: screen.frame.size, within: Self.patience, then: done)
        }
        var isDone = false
        let finish: @MainActor (CGImage?) -> Void = { [weak self] scene in
            guard !isDone else { return }
            isDone = true
            self?.ready = nil
            done(scene)
        }
        onReady = finish
        after(Self.patience) { finish(nil) }
    }

    func move(_ direction: Direction) {
        guard !isStarting else { return waiting.append(direction) }
        guard let target = workspaces.neighbor(direction) else { return }
        if isShowing { return travel(direction, to: target) }
        guard let screen = NSScreen.main, let desktop = previews.image(of: .desktop),
              workspaces.isSettled, Self.isWelcome else {
            return workspaces.go(to: target)
        }
        isStarting = true
        let here = workspaces.model.active.name
        scene(of: here, on: screen) { [weak self] scene in
            guard let self else { return }
            isStarting = false
            // The workspaces can be edited, or changed by another route, while the picture is taken.
            guard workspaces.model.active.name == here, let target = workspaces.neighbor(direction) else { return goOn() }
            if let scene {
                isShowing = true
                map.open(on: screen, desktop: desktop, at: here, scene)
                travel(direction, to: target)
            } else {
                workspaces.go(to: target)
            }
            if !isStarting { goOn() }
        }
    }

    private func travel(_ direction: Direction, to target: Int) {
        let name = workspaces.model.workspaces[target].name
        ending?.cancel()
        guard let scene = previews.image(of: .scene(name)), let date = previews.date(of: .scene(name)),
              workspaces.isFaithful(target, from: date) else {
            workspaces.go(to: target)
            isStarting = true
            return uncover(direction, name, before: Date() + Self.uncoverLimit)
        }
        map.travel(direction, to: name, scene, duration: Self.duration)
        workspaces.go(to: target)
        ending = after(Self.duration) { [weak self] in self?.land(before: Date() + Self.landLimit) }
    }

    /// Without a faithful picture of where you go, the windows you leave wait for the real ones to be
    /// underneath, and then move aside.
    private func uncover(_ direction: Direction, _ name: String, before limit: Date) {
        guard workspaces.isUncovered || Date() > limit else {
            ending = after(0.008) { [weak self] in self?.uncover(direction, name, before: limit) }
            return
        }
        map.travel(direction, to: name, nil, duration: Self.duration)
        ending = after(Self.duration) { [weak self] in self?.land(before: Date() + Self.landLimit) }
        isStarting = false
        goOn()
    }

    private func goOn() {
        let next = waiting
        waiting = []
        next.forEach { move($0) }
    }

    /// Slow apps are still on their way, so the pictures cover for them.
    private func land(before limit: Date) {
        guard workspaces.hasArrived || Date() > limit else {
            ending = after(0.016) { [weak self] in self?.land(before: limit) }
            return
        }
        // The picture can be a bit older than the windows. Fading hides the difference.
        map.fade(0.08)
        ending = after(0.08) { [weak self] in
            self?.map.dismiss()
            self?.isShowing = false
            self?.onEnd?()
        }
    }

    /// Full screen apps come with their own animation, and some people turn all of them off. With several
    /// displays the apps change in all of them, and moving only one looks worse than moving none.
    private static var isWelcome: Bool {
        NSScreen.screens.count == 1
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !NSApplication.shared.currentSystemPresentationOptions.contains(.fullScreen)
    }
}
