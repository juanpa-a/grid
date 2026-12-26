#if DEBUG
import AppKit

/// Keeps the keys of the end-to-end check from reaching other apps when no shortcut takes them, and
/// counts the ones pressed by hand, which can ruin the check. It never looks at which ones they are.
@MainActor
final class KeyGuard {
    /// Written on every key the check presses.
    nonisolated static let mark: Int64 = 0x4752_4944
    private static var byHand = 0

    var byHand: Int { Self.byHand }

    func start() {
        Self.byHand = 0
        tap(.cgSessionEventTap, .listenOnly, [.keyDown]) { _, _, event, _ in
            if event.getIntegerValueField(.eventSourceUserData) != KeyGuard.mark {
                MainActor.assumeIsolated { KeyGuard.byHand += 1 }
            }
            return Unmanaged.passUnretained(event)
        }
        tap(.cgAnnotatedSessionEventTap, .defaultTap, [.keyDown, .keyUp]) { _, _, event, _ in
            let isOurs = event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(getpid())
            let isTest = event.getIntegerValueField(.eventSourceUserData) == KeyGuard.mark
            return isTest && !isOurs ? nil : Unmanaged.passUnretained(event)
        }
    }

    private func tap(
        _ place: CGEventTapLocation, _ options: CGEventTapOptions, _ types: [CGEventType], _ callback: @escaping CGEventTapCallBack
    ) {
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let port = CGEvent.tapCreate(
            tap: place, place: .headInsertEventTap, options: options, eventsOfInterest: mask, callback: callback, userInfo: nil
        ) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }
}
#endif
