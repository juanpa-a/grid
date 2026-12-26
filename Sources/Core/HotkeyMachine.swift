/// Turns raw key events into window switcher actions. It runs on the event tap thread and decides,
/// without touching the main thread, whether each key is swallowed.
public struct HotkeyMachine {
    public enum Action: Equatable, Sendable {
        case begin(backward: Bool)
        case step(Int, wraps: Bool)
        case row(Int)
        case commit
        case cancel
    }

    enum Key {
        static let escape = 53, enter = 36, backtick = 50
        static let left = 123, right = 124, down = 125, up = 126
    }

    public let shortcut: Shortcut
    private var isActive = false
    /// The last key taken from the app in use. Held a bit too long, its repeats would reach the window just chosen.
    private var held: Int?

    /// The shortcut needs a modifier: letting go of it is what confirms the choice.
    public init(shortcut: Shortcut) { self.shortcut = shortcut }

    public mutating func reset() { isActive = false }

    public mutating func keyDown(_ key: Int, _ modifiers: Modifiers, isRepeat: Bool) -> (consume: Bool, action: Action?) {
        if !isActive, isRepeat, key == held { return (true, nil) }
        let result = handle(key, modifiers, isRepeat: isRepeat)
        held = result.consume ? key : nil
        return result
    }

    private mutating func handle(_ key: Int, _ modifiers: Modifiers, isRepeat: Bool) -> (consume: Bool, action: Action?) {
        let backward = modifiers.contains(.shift)

        guard isActive else {
            guard key == shortcut.key, modifiers.subtracting(.shift) == shortcut.modifiers else { return (false, nil) }
            isActive = true
            return (true, .begin(backward: backward))
        }

        switch key {
        case shortcut.key: return (true, .step(backward ? -1 : 1, wraps: !isRepeat))
        case Key.right: return (true, .step(1, wraps: !isRepeat))
        case Key.left, Key.backtick: return (true, .step(-1, wraps: !isRepeat))
        case Key.down: return (true, .row(1))
        case Key.up: return (true, .row(-1))
        case Key.enter:
            isActive = false
            return (true, .commit)
        case Key.escape:
            isActive = false
            return (true, .cancel)
        default: return (true, nil)
        }
    }

    public mutating func modifiersChanged(_ modifiers: Modifiers) -> Action? {
        guard isActive, !modifiers.isSuperset(of: shortcut.modifiers) else { return nil }
        isActive = false
        return .commit
    }
}
