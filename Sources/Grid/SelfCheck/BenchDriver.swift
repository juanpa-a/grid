#if BENCH
import AppKit

/// Presses the real shortcuts for `bench/run.sh`, always in the same order and with the same pauses. Only in
/// builds made for the benchmark. It measures nothing: `bench/observer.swift` watches from another process.
final class BenchDriver {
    private static let mark: Int64 = 0x4752_4944
    private nonisolated(unsafe) static var byHand = 0
    private let log: FileHandle

    static func start() {
        guard let path = ProcessInfo.processInfo.environment["GRID_BENCH"] else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let log = FileHandle(forWritingAtPath: path) else { return }
        watchHands()
        log.write(Data("\(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) ready\n".utf8))
        let driver = BenchDriver(log: log)
        let thread = Thread { driver.run() }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private init(log: FileHandle) { self.log = log }

    /// Anything typed or clicked by a person ruins the numbers, so the run stops there.
    private static func watchHands() {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, _, event, _ in
                if event.getIntegerValueField(.eventSourceUserData) != BenchDriver.mark { BenchDriver.byHand += 1 }
                return Unmanaged.passUnretained(event)
            }, userInfo: nil
        ) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    }

    private func run() {
        guard AXIsProcessTrusted() else { return finish("no-accessibility") }
        let anything = CGEventType(rawValue: ~0)!
        while CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anything) < 5 { pause(0.25) }
        Self.byHand = 0
        pause(2)
        write("idle-begin")
        pause(6)
        write("idle-end")
        // Wherever it starts, two to the left is the first workspace of the row.
        for key in [4, 4, 37, 4] { tap(key, control: true); pause(1.25) }
        for turn in 0..<24 where Self.byHand == 0 {
            write("switch")
            tap(turn % 2 == 0 ? 37 : 4, control: true, name: "key")
            pause(1.25)
        }
        tap(37, control: true)
        pause(1.25)
        for _ in 0..<10 where Self.byHand == 0 {
            post(55, true, .maskCommand); pause(0.02)
            post(48, true, .maskCommand); pause(0.02)
            post(48, false, .maskCommand); pause(0.02)
            post(55, false, [])
            write("tab")
            pause(0.7)
        }
        for _ in 0..<8 where Self.byHand == 0 {
            tap(41, control: true, name: "panel-open")
            pause(0.6)
            tap(41, control: true, name: "panel-close")
            pause(0.5)
        }
        finish(Self.byHand == 0 ? "done" : "interrupted")
    }

    /// ⌃ goes down 80 ms before the letter, as fingers do.
    private func tap(_ key: Int, control: Bool, name: String? = nil) {
        post(59, true, .maskControl)
        pause(0.08)
        if let name { write(name) }
        post(key, true, .maskControl)
        pause(0.03)
        post(key, false, .maskControl)
        post(59, false, [])
    }

    private func post(_ key: Int, _ isDown: Bool, _ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: isDown)
        event?.flags = flags
        event?.setIntegerValueField(.eventSourceUserData, value: Self.mark)
        event?.post(tap: .cghidEventTap)
    }

    private func write(_ what: String) {
        log.write(Data("\(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) \(what)\n".utf8))
    }

    private func finish(_ how: String) { write("end \(how)") }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
#endif
