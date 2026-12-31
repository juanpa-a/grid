/// Keeps the focus where it was in the workspace you come back to. While apps show and hide, macOS can
/// give it to another app of the same workspace, and that one looks as good as any if nobody remembers.
public enum Arrival {
    public enum Step: Equatable, Sendable { case done, focus, wait, giveUp }

    /// What to do about the app that should have the focus. `visible` has the app of each window, front to back.
    public static func step(target: Int32, frontmost: Int32?, visible: [Int32], isRetry: Bool) -> Step {
        // It may be slow to show, or on its way to its own full screen space.
        guard visible.contains(target) else { return isRetry ? .giveUp : .wait }
        return frontmost == target && visible.first == target ? .done : .focus
    }

    /// The windows with the first one of the app in use at the front. An app that reappears can cover it
    /// without taking the focus, so what is on top is not always what was in use.
    public static func order<Window>(_ windows: [Window], inUse: (Window) -> Bool) -> [Window] {
        guard let index = windows.firstIndex(where: inUse), index > 0 else { return windows }
        var windows = windows
        windows.insert(windows.remove(at: index), at: 0)
        return windows
    }
}
