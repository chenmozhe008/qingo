import AppKit
import Darwin
import Foundation

/// Zero-root, millisecond-fast diagnostics for macOS runtime disk consumption that traditional file cleaners cannot delete:
/// 1) Kernel-locked Swap (`vm.swapusage`) + continuous uptime (`kern.boottime`) -> recommends graceful Mac restart
/// 2) Three-tier disk breakdown: Real Available vs APFS Purgeable vs Runtime (Swap + sleepimage)
/// 3) Unlinked open files ("ghost files" via `lsof +L1`) -> recommends restarting the holding app
/// 4) Top memory-consuming running apps (RSS via `proc_pidinfo`) -> explains what is inflating Swap
struct RuntimeSpaceDiagnostics: Sendable {
    struct MemoryHogApp: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let bundleID: String?
        let pid: pid_t
        let rssBytes: Int64
    }

    struct GhostFileHolder: Identifiable, Equatable, Sendable {
        let id: String
        let processName: String
        let bundleID: String?
        let pid: pid_t
        let bytes: Int64
        let fileCount: Int
    }

    struct Snapshot: Equatable, Sendable {
        let measuredAt: Date
        let swapUsedBytes: Int64
        let swapTotalBytes: Int64
        let sleepImageBytes: Int64
        let uptimeSeconds: TimeInterval
        let realAvailableBytes: Int64
        let importantAvailableBytes: Int64
        let topMemoryApps: [MemoryHogApp]
        var ghostHolders: [GhostFileHolder]

        var uptimeDays: Double { max(0, uptimeSeconds / 86_400) }
        var wholeUptimeDays: Int { Int(uptimeDays.rounded(.down)) }
        var purgeableBytes: Int64 { max(0, importantAvailableBytes - realAvailableBytes) }
        var runtimeOccupiedBytes: Int64 { swapUsedBytes + sleepImageBytes }
        var totalGhostBytes: Int64 { ghostHolders.reduce(0) { $0 + $1.bytes } }

        /// Recommends restarting Mac only when the payoff is genuinely meaningful, avoiding alert fatigue.
        func shouldRecommendRestart(freeBytes: Int64) -> Bool {
            if swapUsedBytes >= 4_000_000_000 && uptimeDays >= 3.0 { return true }
            if freeBytes > 0 && freeBytes < 30_000_000_000 && swapUsedBytes >= 2_500_000_000 { return true }
            if freeBytes > 0 && freeBytes < 20_000_000_000 && swapUsedBytes >= 2_000_000_000 { return true }
            return false
        }

        var uptimeDescription: String {
            if uptimeDays >= 1.0 {
                return "已连续 \(max(1, Int(uptimeDays.rounded()))) 天未重启"
            }
            let hours = max(1, Int((uptimeSeconds / 3600).rounded()))
            return "已连续运行 \(hours) 小时"
        }
    }

    static let swapFourGB: Int64 = 4_000_000_000
    static let ghostMinBytes: Int64 = 200_000_000

    /// Fast synchronous-safe snapshot (microseconds via Darwin sysctl + stat; no subprocess).
    static func captureFast(volumeURL: URL = AppHome.url) -> Snapshot {
        let (swapUsed, swapTotal) = readSwapUsage()
        let sleepBytes = readSleepImageBytes()
        let uptime = readUptimeSeconds()
        let (realFree, importantFree) = readThreeTierAvailability(at: volumeURL)
        let hogs = readTopMemoryApps(limit: 3)
        return Snapshot(
            measuredAt: Date(),
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            sleepImageBytes: sleepBytes,
            uptimeSeconds: uptime,
            realAvailableBytes: realFree,
            importantAvailableBytes: importantFree,
            topMemoryApps: hogs,
            ghostHolders: []
        )
    }

    /// Reads kernel `vm.swapusage` directly via `sysctlbyname` (no root, no shell).
    static func readSwapUsage() -> (used: Int64, total: Int64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        let used = Int64(min(usage.xsu_used, UInt64(Int64.max)))
        let total = Int64(min(usage.xsu_total, UInt64(Int64.max)))
        return (used, total)
    }

    /// Parses `sysctl vm.swapusage` text output (useful for tests and diagnostics).
    static func parseSwapUsageText(_ text: String) -> (used: Int64, total: Int64) {
        func extract(_ key: String) -> Int64 {
            guard let range = text.range(of: "\(key) = ") else { return 0 }
            let tail = text[range.upperBound...]
            let token = tail.prefix { !$0.isWhitespace }
            guard let unit = token.last else { return 0 }
            let numStr = String(token.dropLast())
            guard let value = Double(numStr), value >= 0 else { return 0 }
            let multiplier: Double = switch unit {
            case "G", "g": 1_073_741_824
            case "M", "m": 1_048_576
            case "K", "k": 1_024
            default: 1
            }
            return Int64(value * multiplier)
        }
        return (extract("used"), extract("total"))
    }

    static func readSleepImageBytes() -> Int64 {
        var st = stat()
        guard stat("/private/var/vm/sleepimage", &st) == 0 else { return 0 }
        return max(0, Int64(st.st_blocks) * 512)
    }

    static func readUptimeSeconds(now: Date = Date()) -> TimeInterval {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else {
            return ProcessInfo.processInfo.systemUptime
        }
        let bootDate = Date(timeIntervalSince1970: TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000)
        return max(0, now.timeIntervalSince(bootDate))
    }

    static func readThreeTierAvailability(at url: URL) -> (real: Int64, important: Int64) {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        let values = try? url.resourceValues(forKeys: keys)
        let real = Int64(values?.volumeAvailableCapacity ?? 0)
        let important = values?.volumeAvailableCapacityForImportantUsage ?? real
        return (max(0, real), max(real, important))
    }

    /// Reads top user-facing apps by physical resident memory (RSS), aggregating helper processes by bundle/name.
    static func readTopMemoryApps(limit: Int = 3) -> [MemoryHogApp] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
        var results: [MemoryHogApp] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            var info = proc_taskinfo()
            let expected = Int32(MemoryLayout<proc_taskinfo>.size)
            let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, expected)
            guard got == expected else { continue }
            let rss = Int64(min(info.pti_resident_size, UInt64(Int64.max)))
            guard rss >= 150_000_000 else { continue }
            let name = app.localizedName ?? app.bundleIdentifier ?? "应用"
            results.append(MemoryHogApp(
                id: app.bundleIdentifier ?? "pid-\(pid)",
                name: name,
                bundleID: app.bundleIdentifier,
                pid: pid,
                rssBytes: rss
            ))
        }
        return Array(results.sorted { $0.rssBytes > $1.rssBytes }.prefix(limit))
    }

    /// Runs a bounded `lsof +L1` off the main actor to detect unlinked open files >= 200 MB.
    static func scanGhostHolders(timeout: TimeInterval = 6) -> [GhostFileHolder] {
        guard !AppHome.isDemo else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["+L1", "-F", "pcns", "-n", "-P"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }

        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var storage = Data()
            func set(_ data: Data) { lock.lock(); storage = data; lock.unlock() }
            func get() -> Data { lock.lock(); defer { lock.unlock() }; return storage }
        }
        let box = DataBox()
        let deadline = Date().addingTimeInterval(timeout)
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            box.set(outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning { proc.terminate() }
        _ = group.wait(timeout: .now() + 1)

        let text = String(decoding: box.get(), as: UTF8.self)
        return parseLsofGhostOutput(text)
    }

    /// Parses `lsof +L1 -F pcns` output and aggregates unlinked open files by process.
    static func parseLsofGhostOutput(_ text: String, minBytes: Int64 = ghostMinBytes) -> [GhostFileHolder] {
        var currentPID: pid_t = 0
        var currentCmd = ""
        var currentSize: Int64 = 0
        var perProcess: [String: (pid: pid_t, bytes: Int64, count: Int)] = [:]

        func flushFileIfNeeded() {
            guard currentPID > 0, !currentCmd.isEmpty, currentSize > 0 else {
                currentSize = 0
                return
            }
            var entry = perProcess[currentCmd] ?? (currentPID, 0, 0)
            entry.bytes += currentSize
            entry.count += 1
            perProcess[currentCmd] = entry
            currentSize = 0
        }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            guard let tag = rawLine.first else { continue }
            let val = String(rawLine.dropFirst())
            switch tag {
            case "p":
                flushFileIfNeeded()
                currentPID = pid_t(val) ?? 0
                currentCmd = ""
            case "c":
                currentCmd = val
            case "s":
                flushFileIfNeeded()
                currentSize = Int64(val) ?? 0
            case "n":
                // Skip non-regular sockets/pipes or tiny system paths
                if val.hasPrefix("/dev/") || val.hasPrefix("/System/") {
                    currentSize = 0
                }
            default:
                break
            }
        }
        flushFileIfNeeded()

        let runningByName = Dictionary(
            NSWorkspace.shared.runningApplications.compactMap { app -> (String, String)? in
                guard let name = app.localizedName, let bid = app.bundleIdentifier else { return nil }
                return (name.lowercased(), bid)
            },
            uniquingKeysWith: { first, _ in first }
        )

        return perProcess.compactMap { name, info in
            guard info.bytes >= minBytes else { return nil }
            let bid = runningByName[name.lowercased()]
            return GhostFileHolder(
                id: bid ?? "\(name)-\(info.pid)",
                processName: name,
                bundleID: bid,
                pid: info.pid,
                bytes: info.bytes,
                fileCount: info.count
            )
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// Triggers macOS native graceful restart via System Events (apps prompt to save unsaved work; never force-kills).
    @discardableResult
    static func requestGracefulMacRestart() -> Bool {
        guard !AppHome.isDemo else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", "tell application \"System Events\" to restart"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            return true
        } catch {
            return false
        }
    }

    /// Sends a graceful terminate request to a running app (never force-kills unsaved documents).
    @MainActor
    @discardableResult
    static func terminateAppGracefully(bundleID: String?, pid: pid_t) -> Bool {
        if let bundleID {
            let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if !matches.isEmpty {
                return matches.allSatisfy { $0.terminate() }
            }
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
            return app.terminate()
        }
        return false
    }
}
