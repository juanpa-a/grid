import AppKit
import Carbon.HIToolbox
import Core

/// System-wide shortcuts. They need no permission and keep working while a password field is focused.
@MainActor
final class HotKeys {
    /// macOS reports every shortcut of the app in one place, so the actions live together too.
    private static var actions: [UInt32: () -> Void] = [:]
    private static var lastID: UInt32 = 0
    private static var handler: EventHandlerRef?

    private var registered: [UInt32: EventHotKeyRef] = [:]

    func add(_ shortcut: Shortcut, _ action: @escaping () -> Void) {
        guard !shortcut.isOff else { return }
        Self.listen()
        var modifiers = 0
        if shortcut.modifiers.contains(.command) { modifiers |= cmdKey }
        if shortcut.modifiers.contains(.option) { modifiers |= optionKey }
        if shortcut.modifiers.contains(.control) { modifiers |= controlKey }
        if shortcut.modifiers.contains(.shift) { modifiers |= shiftKey }

        Self.lastID += 1
        let id = Self.lastID
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.key), UInt32(modifiers), EventHotKeyID(signature: 0x4752_4944, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else {
            return NSLog("Grid: could not register %@ (%d)", shortcut.text, status)
        }
        registered[id] = reference
        Self.actions[id] = action
    }

    func removeAll() {
        for (id, reference) in registered {
            UnregisterEventHotKey(reference)
            Self.actions[id] = nil
        }
        registered = [:]
    }

    private static func listen() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey
            )
            let id = hotKey.id
            MainActor.assumeIsolated { HotKeys.actions[id]?() }
            return noErr
        }, 1, &pressed, nil, &handler)
    }
}
