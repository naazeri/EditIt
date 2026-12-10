import AppKit
import Darwin

/// Launch timing for scripts/bench-launch.sh: with EDITIT_BENCH=<file>, appends the time from
/// process start to the first window on screen (milliseconds) to that file.
nonisolated enum Bench {
    private static let path = ProcessInfo.processInfo.environment["EDITIT_BENCH"]

    static func processStarted() { mark("main") }

    private static let trace = ProcessInfo.processInfo.environment["EDITIT_TRACE"] != nil
    /// With EDITIT_TRACE=1, prints milliseconds since process start at each launch step.
    static func mark(_ label: String) {
        guard trace else { return }
        let ms = (Date().timeIntervalSince1970 - processStartTime()) * 1000
        FileHandle.standardError.write(Data(String(format: "[trace] %7.1f ms  %@\n", ms, label).utf8))
    }

    @MainActor static func windowShown() {
        guard let path else { return }
        // Wait for the first frame to be committed, then measure.
        DispatchQueue.main.async {
            CATransaction.flush()
            mark("first frame")
            let ms = (Date().timeIntervalSince1970 - processStartTime()) * 1000
            let line = String(format: "%.1f\n", ms)
            if let handle = FileHandle(forWritingAtPath: path) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
            if ProcessInfo.processInfo.environment["EDITIT_BENCH_CLOSE"] == "1" {
                for window in NSApp.windows { window.close() }
            }
        }
    }

    /// When the kernel started this process.
    static func processStartTime() -> TimeInterval {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let start = info.kp_proc.p_starttime
        return TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000
    }
}
