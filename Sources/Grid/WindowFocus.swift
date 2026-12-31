import AppKit
import ApplicationServices
import os

/// Private calls that every window switcher relies on, looked up at runtime.
/// If Apple removes one, focusing falls back to public API.
private enum SkyLight {
    typealias GetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus
    typealias SetFront = @convention(c) (UnsafeMutableRawPointer, CGWindowID, UInt32) -> Int32
    typealias PostRecord = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> Int32
    typealias GetWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32

    static let getPSN: GetPSN? = load("GetProcessForPID")
    static let setFront: SetFront? = load("_SLPSSetFrontProcessWithOptions")
    static let postRecord: PostRecord? = load("SLPSPostEventRecordTo")
    static let getWindowID: GetWindowID? = load("_AXUIElementGetWindow")

    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func load<T>(_ name: String) -> T? {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(library, name) ?? dlsym(everywhere, name) else {
            NSLog("Grid: missing symbol %@", name)
            return nil
        }
        return unsafeBitCast(symbol, to: T.self)
    }
}

enum AX {
    static func windows(of pid: pid_t) -> [(id: CGWindowID, element: AXUIElement)]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let elements = copy(app, "AXWindows") as? [AXUIElement], let getWindowID = SkyLight.getWindowID else {
            return nil
        }
        return elements.compactMap { element in
            var id: CGWindowID = 0
            return getWindowID(element, &id) == 0 ? (id, element) : nil
        }
    }

    /// The window that has the keyboard.
    static func focusedWindow(of pid: pid_t) -> Window? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var id: CGWindowID = 0
        guard let value = copy(app, "AXFocusedWindow"), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        guard let getWindowID = SkyLight.getWindowID, getWindowID(element, &id) == 0 else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.25)
        return Window(id: id, element: element)
    }

    /// Apps with this on, like Electron ones, animate each change of size, and lose a move that comes meanwhile.
    static func withoutAnimation(in pid: pid_t, _ body: () -> Void) {
        let app = AXUIElementCreateApplication(pid), attribute = "AXEnhancedUserInterface"
        AXUIElementSetMessagingTimeout(app, 0.25)
        let isAnimated = copy(app, attribute) as? Bool ?? false
        if isAnimated { AXUIElementSetAttributeValue(app, attribute as CFString, kCFBooleanFalse) }
        body()
        if isAnimated { AXUIElementSetAttributeValue(app, attribute as CFString, kCFBooleanTrue) }
    }

    /// Positions have their origin at the top left of the main screen.
    struct Window {
        let id: CGWindowID
        let element: AXUIElement

        var isFullScreen: Bool { copy(element, "AXFullScreen") as? Bool ?? false }

        var frame: CGRect? {
            var origin = CGPoint.zero, size = CGSize.zero
            guard read("AXPosition", .cgPoint, &origin), read("AXSize", .cgSize, &size) else { return nil }
            return CGRect(origin: origin, size: size)
        }

        func move(to frame: CGRect) {
            // macOS trims a size that doesn't fit where the window is, so it is set again once it has moved.
            resize(to: frame.size)
            move(to: frame.origin)
            resize(to: frame.size)
        }

        func move(to origin: CGPoint) {
            var origin = origin
            write("AXPosition", AXValueCreate(.cgPoint, &origin))
        }

        private func resize(to size: CGSize) {
            var size = size
            write("AXSize", AXValueCreate(.cgSize, &size))
        }

        private func read<T: BitwiseCopyable>(_ attribute: String, _ type: AXValueType, _ result: inout T) -> Bool {
            guard let value = copy(element, attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
            return AXValueGetValue(value as! AXValue, type, &result)
        }

        private func write(_ attribute: String, _ value: AXValue?) {
            if let value { AXUIElementSetAttributeValue(element, attribute as CFString, value) }
        }
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}

enum WindowFocus {
    private static let queue = DispatchQueue(label: "grid.focus", qos: .userInteractive)
    private static let latest = OSAllocatedUnfairLock(initialState: 0)

    /// Brings forward only this window, leaving the app's other windows where they are.
    /// The number it returns tells later whether this was the last request.
    @discardableResult
    static func focus(_ id: CGWindowID, pid: pid_t) -> Int {
        let turn = latest.withLock { turn -> Int in
            turn += 1
            return turn
        }
        bringToFront(pid, window: id)
        // Apps can take a while to answer. Raising a window late could even bring back a hidden app.
        queue.async {
            guard let element = AX.windows(of: pid)?.first(where: { $0.id == id })?.element,
                  latest.withLock({ $0 == turn }) else { return }
            AXUIElementPerformAction(element, "AXRaise" as CFString)
        }
        return turn
    }

    static func isLatest(_ turn: Int) -> Bool { latest.withLock { $0 == turn } }

    /// Brings forward an app with all its windows.
    static func focus(app pid: pid_t) {
        latest.withLock { $0 += 1 }
        bringToFront(pid, window: nil)
    }

    private static func bringToFront(_ pid: pid_t, window: CGWindowID?) {
        guard !setFront(pid, window: window) else { return }
        NSRunningApplication(processIdentifier: pid)?.activate(options: window == nil ? .activateAllWindows : [])
    }

    private static func setFront(_ pid: pid_t, window: CGWindowID?) -> Bool {
        guard let getPSN = SkyLight.getPSN, let setFront = SkyLight.setFront, let postRecord = SkyLight.postRecord
        else { return false }

        var psn: UInt64 = 0
        guard getPSN(pid, &psn) == 0 else { return false }
        let allWindows: UInt32 = 0x100, userGenerated: UInt32 = 0x200
        guard let window else { return setFront(&psn, 0, allWindows | userGenerated) == 0 }
        guard setFront(&psn, window, userGenerated) == 0 else { return false }

        // A click sent straight to the app, too far away to touch anything, makes the window key.
        // The layout of the event comes from yabai (see THIRD-PARTY.md).
        var event = [UInt8](repeating: 0, count: 0x100)
        event[0x04] = 0xF8 // length
        event[0x3A] = 0x10
        event.withUnsafeMutableBytes { bytes in
            for offset in stride(from: 0x10, to: 0x30, by: 8) { // the location, on screen and in the window
                bytes.storeBytes(of: -1_000_000, toByteOffset: offset, as: Double.self)
            }
            bytes.storeBytes(of: window, toByteOffset: 0x3C, as: CGWindowID.self)
        }
        let mouseDown: UInt8 = 1, mouseUp: UInt8 = 2
        event[0x08] = mouseDown
        _ = postRecord(&psn, &event)
        event[0x08] = mouseUp
        _ = postRecord(&psn, &event)
        return true
    }
}
