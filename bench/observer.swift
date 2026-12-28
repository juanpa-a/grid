// Watches the screen from outside while the benchmark build presses its own shortcuts.
// usage: observer <Grid.app> <folder>
// Launches Grid, then writes every change of the windows and of the app in front, and what Grid costs.
import AppKit
import Darwin

let app = CommandLine.arguments[1], folder = CommandLine.arguments[2]
let events = folder + "/events.txt"
try? FileManager.default.removeItem(atPath: events)

func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

func usage(_ pid: pid_t) -> rusage_info_v6? {
    var info = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
    }
    return status == 0 ? info : nil
}

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
func cpu(_ info: rusage_info_v6) -> UInt64 {
    (info.ri_user_time + info.ri_system_time) * UInt64(timebase.numer) / UInt64(timebase.denom)
}

// Through LaunchServices, so that macOS gives it the permissions of Grid and not the ones of the terminal.
let setup = NSWorkspace.OpenConfiguration()
setup.createsNewApplicationInstance = true
setup.activates = false
setup.environment = ["GRID_BENCH": events]
let launched = now()
var opened: NSRunningApplication?
NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: setup) { running, error in
    DispatchQueue.main.async {
        if let error { print(error) }
        opened = running
    }
}
while opened == nil, now() - launched < 10_000_000_000 { RunLoop.main.run(mode: .default, before: Date() + 0.005) }
guard let grid = opened else { fatalError("Grid did not open") }
let pid = grid.processIdentifier

var screen = "", cost = "", last = "", lastCost: UInt64 = 0
screen += "\(launched) launch\n"
var loops = 0
let limit = Date() + 600
while Date() < limit, !grid.isTerminated {
    RunLoop.main.run(mode: .default, before: Date())
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
    let time = now()
    var state = "front=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)"
    for window in list {
        let owner = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
        let layer = window[kCGWindowLayer as String] as? Int ?? 0
        guard layer == 0 || owner == pid else { continue }
        let alpha = window[kCGWindowAlpha as String] as? Double ?? 1
        guard alpha > 0.01 else { continue }
        state += " \(owner):\(layer):\(window[kCGWindowNumber as String] as? Int ?? 0)"
    }
    if state != last {
        screen += "\(time) \(state)\n"
        last = state
    }
    if time - lastCost > 20_000_000, let info = usage(pid) {
        cost += "\(time) \(cpu(info)) \(info.ri_energy_nj) \(info.ri_phys_footprint) \(info.ri_lifetime_max_phys_footprint)\n"
        lastCost = time
        loops += 1
        if loops % 10 == 0, let log = try? String(contentsOfFile: events, encoding: .utf8), log.contains(" end ") { break }
    }
    usleep(1000)
}
try screen.write(toFile: folder + "/screen.txt", atomically: true, encoding: .utf8)
try cost.write(toFile: folder + "/cost.txt", atomically: true, encoding: .utf8)
let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
try apps.map { "\($0.processIdentifier) \($0.bundleIdentifier ?? "")" }.joined(separator: "\n")
    .write(toFile: folder + "/apps.txt", atomically: true, encoding: .utf8)
grid.terminate()
