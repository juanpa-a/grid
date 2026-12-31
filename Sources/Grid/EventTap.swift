import AppKit
import ApplicationServices
import Core

/// Listens for the window shortcut on its own thread, so typing never waits for this app.
/// Unlike `HotKeys`, it also notices when the keys are released.
final class EventTap {
    private let onAction: (HotkeyMachine.Action) -> Void
    private let lock = NSLock()
    private var machine: HotkeyMachine
    private var port: CFMachPort?
    /// Which modifiers are down, each time that changes. Comes from the thread of the keys. Set it before starting.
    var onModifiers: ((Modifiers) -> Void)?

    init(shortcut: Shortcut, onAction: @escaping (HotkeyMachine.Action) -> Void) {
        machine = HotkeyMachine(shortcut: shortcut)
        self.onAction = onAction
    }

    var shortcut: Shortcut {
        get { lock.withLock { machine.shortcut } }
        set {
            lock.withLock {
                if newValue != machine.shortcut { machine = HotkeyMachine(shortcut: newValue) }
            }
        }
    }

    /// The real state of the keyboard, for when a key release never reached us.
    var isHeld: Bool { Self.held.isSuperset(of: shortcut.modifiers) }

    static var held: Modifiers { modifiers(CGEventSource.flagsState(.combinedSessionState)) }

    func reset() { lock.withLock { machine.reset() } }

    /// Without the permission, macOS would keep every key waiting for an answer that never comes.
    func stop() {
        lock.withLock {
            machine.reset()
            guard let port else { return }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            self.port = nil
        }
    }

    /// Fails until Accessibility is granted.
    func start() -> Bool {
        let isRunning = lock.withLock { () -> Bool in
            guard let port else { return false }
            if !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        }
        if isRunning { return true }
        let types: [CGEventType] = [.keyDown, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
                return tap.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        lock.withLock { self.port = port }

        let thread = Thread {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "grid.keys"
        thread.start()
        return true
    }

    /// Returns whether to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if AXIsProcessTrusted() { lock.withLock { if let port { CGEvent.tapEnable(tap: port, enable: true) } } }
            return false
        case .flagsChanged:
            let modifiers = Self.modifiers(event.flags)
            if let action = lock.withLock({ machine.modifiersChanged(modifiers) }) { onAction(action) }
            onModifiers?(modifiers)
            return false
        case .keyDown:
            let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let result = lock.withLock { machine.keyDown(key, Self.modifiers(event.flags), isRepeat: isRepeat) }
            if let action = result.action { onAction(action) }
            return result.consume
        default:
            return false
        }
    }

    private static func modifiers(_ flags: CGEventFlags) -> Modifiers {
        var result: Modifiers = []
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        return result
    }
}
