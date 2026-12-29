import AppKit
import ApplicationServices
import Core

/// Moves and resizes the window in use. It needs the Accessibility permission.
@MainActor
final class WindowResizer {
    /// Apps can take a while to answer, so this never runs on the main thread. One at a time, in order.
    private let queue = DispatchQueue(label: "grid.resize", qos: .userInteractive)
    private let history = History()

    func perform(_ action: WindowAction) {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app != .current else { return }
        let pid = app.processIdentifier, areas = Self.areas, history = history
        queue.async {
            guard let window = AX.focusedWindow(of: pid), !window.isFullScreen, let current = window.frame,
                  let area = WindowAction.area(for: current, among: areas) else { return }
            let target = action == .restore ? history.original(of: window.id, now: current) : action.frame(for: current, in: area)
            guard let target else { return }
            AX.withoutAnimation(in: pid) {
                window.move(to: target)
                // A window put back stays where the person had it, even if part of it is off the screen.
                guard action != .restore else { return history.forget(window.id) }
                guard let result = window.frame else { return }
                // Some apps choose another size, such as a whole number of lines of text.
                let final = action == .reasonableSize
                    ? WindowAction.center.frame(for: result, in: area) ?? result : WindowAction.keep(result, in: area)
                if final.origin != result.origin { window.move(to: final.origin) }
                history.record(window.id, from: current, to: window.frame ?? final)
            }
        }
    }

    /// The screens without the menu bar and the Dock, with the origin at the top left like Accessibility has it.
    private static var areas: [CGRect] {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { return [] }
        return screens.map {
            let area = $0.visibleFrame
            return CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)
        }
    }
}

/// Where each window was before the shortcuts moved it. Only used from the queue of the resizer.
private final class History: @unchecked Sendable {
    private var windows: [CGWindowID: (original: CGRect, placed: CGRect)] = [:]

    /// A window moved by hand since the last time starts over from where it is.
    func record(_ id: CGWindowID, from current: CGRect, to placed: CGRect) {
        let original = windows[id].flatMap { $0.placed == current ? $0.original : nil } ?? current
        windows[id] = (original, placed)
    }

    func original(of id: CGWindowID, now current: CGRect) -> CGRect? {
        windows[id].flatMap { $0.placed == current ? $0.original : nil }
    }

    func forget(_ id: CGWindowID) { windows[id] = nil }
}
