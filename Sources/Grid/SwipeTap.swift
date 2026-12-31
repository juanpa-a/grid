import AppKit
import Core

/// Watches the fingers on the trackpad. macOS has no official way to do this for the whole system:
/// it listens to the raw gesture events, so a macOS update could break it.
@MainActor
final class SwipeTap {
    var onSwipe: ((Direction) -> Void)?
    /// The fingers are there, but they haven't gone anywhere yet.
    var onTouch: (() -> Void)?
    private var isTouching = false

    private var tracker = SwipeTracker(fingers: 0)
    private var port: CFMachPort?

    /// 0 turns it off.
    var fingers: Int {
        get { tracker.fingers }
        set {
            if newValue != tracker.fingers { tracker = SwipeTracker(fingers: newValue) }
            tracker.takesVertical = !Self.opensMissionControl(newValue)
            if let port { CGEvent.tapEnable(tap: port, enable: newValue > 0) }
        }
    }

    /// Whether swiping up with this many fingers already means something in System Settings.
    private static func opensMissionControl(_ fingers: Int) -> Bool {
        guard let name = [3: "TrackpadThreeFingerVertSwipeGesture", 4: "TrackpadFourFingerVertSwipeGesture"][fingers]
        else { return false }
        return ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].contains {
            UserDefaults(suiteName: $0)?.integer(forKey: name) ?? 0 > 0
        }
    }

    /// Fails until Accessibility is granted.
    func start() -> Bool {
        if let port {
            if fingers > 0, !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        }
        port = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: NSEvent.EventTypeMask.gesture.rawValue,
            callback: { _, type, event, context in
                if let context {
                    let tap = Unmanaged<SwipeTap>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { tap.handle(type, event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let port else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: fingers > 0)
        return true
    }

    func stop() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        self.port = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Only turn it back on. Turning it off sends this same event again, so doing it here never ends.
            if fingers > 0, let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        guard let gesture = NSEvent(cgEvent: event), gesture.type == .gesture else { return }
        let touches = gesture.allTouches().filter { touch in
            !touch.isResting && touch.phase != .ended && touch.phase != .cancelled
        }
        let isTouching = touches.count == fingers
        if isTouching, !self.isTouching { onTouch?() }
        self.isTouching = isTouching
        if let direction = tracker.update(touches.map(\.normalizedPosition), at: gesture.timestamp) {
            onSwipe?(direction)
        }
    }
}
