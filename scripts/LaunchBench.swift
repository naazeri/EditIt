// Launch-time benchmark: time from `open` to the app's first window on screen.
// Usage: swift scripts/LaunchBench.swift <runs> <file> <App.app> [<App.app> ...]
// Each run force-quits the app first (only processes this script started), like a cold start
// after a force quit. Reads window lists only, so no Screen Recording permission is needed.
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 4, let runs = Int(args[1]) else {
    print("usage: LaunchBench.swift <runs> <file> <App.app>...")
    exit(1)
}
let file = args[2]
let apps = Array(args[3...])

func bundleID(_ path: String) -> String? { Bundle(path: path)?.bundleIdentifier }

func pids(of bundle: String) -> [pid_t] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map(\.processIdentifier)
}

func hasWindow(_ pid: pid_t) -> Bool {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
    return list.contains { info in
        guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
              (info[kCGWindowLayer as String] as? Int) == 0,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
              (bounds["Height"] ?? 0) > 150 else { return false }
        return ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0
    }
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

print("| App | runs | min (ms) | median (ms) | p90 (ms) |")
print("|---|---|---|---|---|")
for app in apps {
    guard let bundle = bundleID(app) else { print("| \(app) | not found | | | |"); continue }
    if !pids(of: bundle).isEmpty {
        print("| \((app as NSString).lastPathComponent) | skipped: already running (quit it first) | | | |")
        continue
    }
    var times: [Double] = []
    for _ in 0..<runs {
        let start = Date()
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", app, file]
        try! open.run()
        var pid: pid_t = 0
        var shown = false
        while Date().timeIntervalSince(start) < 10 {
            if pid == 0 { pid = pids(of: bundle).first ?? 0 }
            if pid != 0, hasWindow(pid) { shown = true; break }
            usleep(1000)
        }
        if shown { times.append(Date().timeIntervalSince(start) * 1000) }
        usleep(300_000)
        for p in pids(of: bundle) { kill(p, SIGKILL) }
        usleep(1_000_000)
    }
    let sorted = times.sorted()
    let p90 = sorted.isEmpty ? 0 : sorted[min(Int(Double(sorted.count) * 0.9), sorted.count - 1)]
    print(String(format: "| %@ | %d | %.0f | %.0f | %.0f |", (app as NSString).lastPathComponent, times.count,
                 sorted.first ?? 0, median(times), p90))
}
