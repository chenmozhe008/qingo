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
        let canQuitGracefully: Bool
        let guidance: String?
    }

    struct ResolvedProcess: Sendable {
        let groupKey: String
        let displayName: String
        let bundleID: String?
        let pid: pid_t
        let canQuitGracefully: Bool
        let guidance: String?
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
        let runningApps = NSWorkspace.shared.runningApplications
        return parseLsofGhostOutput(text) { pid, cmd in
            resolveLiveProcess(pid: pid, command: cmd, runningApps: runningApps)
        }
    }

    /// Extracts the outermost `.app` bundle URL from an executable path (so nested Helpers resolve to their host app).
    static func outermostAppURL(fromExecutablePath path: String) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let components = (path as NSString).pathComponents
        guard let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") && $0.count > 4 }) else {
            return nil
        }
        let appPath = NSString.path(withComponents: Array(components.prefix(appIndex + 1)))
        if appPath.hasPrefix("/System/Library/") || appPath.hasPrefix("/usr/") || appPath.hasPrefix("/sbin/") {
            return nil
        }
        return URL(fileURLWithPath: appPath)
    }

    /// Resolves a raw `lsof` process (including Chromium/Electron helpers or background daemons) to its host GUI app if any.
    static func resolveLiveProcess(pid: pid_t, command: String, runningApps: [NSRunningApplication]) -> ResolvedProcess {
        if pid > 0, let direct = runningApps.first(where: { $0.processIdentifier == pid && !$0.isTerminated }) {
            if direct.activationPolicy == .regular {
                let name = direct.localizedName ?? command
                return ResolvedProcess(
                    groupKey: direct.bundleIdentifier ?? "pid-\(pid)",
                    displayName: name,
                    bundleID: direct.bundleIdentifier,
                    pid: pid,
                    canQuitGracefully: true,
                    guidance: nil
                )
            }
        }

        // Walk parent PIDs up to a regular foreground host app (handles forked helpers and sub-processes).
        var cursor = pid
        for _ in 0..<8 {
            guard cursor > 1 else { break }
            var bsd = proc_bsdinfo()
            let expected = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(cursor, PROC_PIDTBSDINFO, 0, &bsd, expected) == expected else { break }
            let ppid = pid_t(bsd.pbi_ppid)
            guard ppid > 1, ppid != cursor else { break }
            if let parentApp = runningApps.first(where: { $0.processIdentifier == ppid && !$0.isTerminated && $0.activationPolicy == .regular }) {
                let name = parentApp.localizedName ?? command
                return ResolvedProcess(
                    groupKey: parentApp.bundleIdentifier ?? "pid-\(parentApp.processIdentifier)",
                    displayName: name,
                    bundleID: parentApp.bundleIdentifier,
                    pid: parentApp.processIdentifier,
                    canQuitGracefully: true,
                    guidance: nil
                )
            }
            cursor = ppid
        }

        // Inspect executable path to map nested Helper.app processes back to the outermost host .app bundle.
        if pid > 0 {
            var pathBuf = [CChar](repeating: 0, count: 4096)
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            if len > 0 {
                let execPath = String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if let outerAppURL = outermostAppURL(fromExecutablePath: execPath) {
                    let bundle = Bundle(url: outerAppURL)
                    let bid = bundle?.bundleIdentifier
                    let hostApp = bid.flatMap { id in
                        runningApps.first(where: { $0.bundleIdentifier == id && !$0.isTerminated && $0.activationPolicy == .regular })
                            ?? runningApps.first(where: { $0.bundleIdentifier == id && !$0.isTerminated })
                    }
                    if let hostApp {
                        let name = hostApp.localizedName
                            ?? FileManager.default.displayName(atPath: outerAppURL.path).replacingOccurrences(of: ".app", with: "")
                        return ResolvedProcess(
                            groupKey: bid ?? "pid-\(hostApp.processIdentifier)",
                            displayName: name,
                            bundleID: bid,
                            pid: hostApp.processIdentifier,
                            canQuitGracefully: true,
                            guidance: nil
                        )
                    }
                }
            }
        }

        if let direct = runningApps.first(where: { $0.processIdentifier == pid && !$0.isTerminated }) {
            let name = direct.localizedName ?? command
            return ResolvedProcess(
                groupKey: direct.bundleIdentifier ?? "pid-\(pid)",
                displayName: name,
                bundleID: direct.bundleIdentifier,
                pid: pid,
                canQuitGracefully: true,
                guidance: nil
            )
        }

        if let exact = runningApps.first(where: {
            !$0.isTerminated && ($0.localizedName?.caseInsensitiveCompare(command) == .orderedSame)
        }) {
            return ResolvedProcess(
                groupKey: exact.bundleIdentifier ?? "pid-\(exact.processIdentifier)",
                displayName: exact.localizedName ?? command,
                bundleID: exact.bundleIdentifier,
                pid: exact.processIdentifier,
                canQuitGracefully: true,
                guidance: nil
            )
        }

        let lower = command.lowercased()
        let guidance = lower.contains("diskimages")
            ? "请在访达边栏推出已挂载的 DMG 磁盘映像，或等待安装镜像校验完成后自动释放。"
            : "该进程为系统或后台服务，结束对应任务或重启 Mac 后会自动释放。"
        return ResolvedProcess(
            groupKey: "\(lower)-\(pid)",
            displayName: command,
            bundleID: nil,
            pid: pid,
            canQuitGracefully: false,
            guidance: guidance
        )
    }

    /// Parses `lsof +L1 -F pcns` output and aggregates unlinked open files by process (or resolved host app).
    static func parseLsofGhostOutput(
        _ text: String,
        minBytes: Int64 = ghostMinBytes,
        resolver: ((pid_t, String) -> ResolvedProcess)? = nil
    ) -> [GhostFileHolder] {
        var currentPID: pid_t = 0
        var currentCmd = ""
        var currentSize: Int64 = 0
        var perPID: [pid_t: (cmd: String, bytes: Int64, count: Int)] = [:]

        func flushFileIfNeeded() {
            guard currentPID > 0, !currentCmd.isEmpty, currentSize > 0 else {
                currentSize = 0
                return
            }
            var entry = perPID[currentPID] ?? (currentCmd, 0, 0)
            entry.bytes += currentSize
            entry.count += 1
            perPID[currentPID] = entry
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

        lazy var runningByName: [String: String] = Dictionary(
            NSWorkspace.shared.runningApplications.compactMap { app -> (String, String)? in
                guard let name = app.localizedName, let bid = app.bundleIdentifier else { return nil }
                return (name.lowercased(), bid)
            },
            uniquingKeysWith: { first, _ in first }
        )

        var grouped: [String: (resolved: ResolvedProcess, bytes: Int64, count: Int)] = [:]
        for (pid, record) in perPID {
            let resolved: ResolvedProcess
            if let resolver {
                resolved = resolver(pid, record.cmd)
            } else {
                let bid = runningByName[record.cmd.lowercased()]
                resolved = ResolvedProcess(
                    groupKey: bid ?? record.cmd.lowercased(),
                    displayName: record.cmd,
                    bundleID: bid,
                    pid: pid,
                    canQuitGracefully: bid != nil,
                    guidance: nil
                )
            }
            if var existing = grouped[resolved.groupKey] {
                existing.bytes += record.bytes
                existing.count += record.count
                grouped[resolved.groupKey] = existing
            } else {
                grouped[resolved.groupKey] = (resolved, record.bytes, record.count)
            }
        }

        return grouped.values.compactMap { entry in
            guard entry.bytes >= minBytes else { return nil }
            let resolved = entry.resolved
            return GhostFileHolder(
                id: resolved.bundleID ?? "\(resolved.displayName)-\(resolved.pid)",
                processName: resolved.displayName,
                bundleID: resolved.bundleID,
                pid: resolved.pid,
                bytes: entry.bytes,
                fileCount: entry.count,
                canQuitGracefully: resolved.canQuitGracefully,
                guidance: resolved.guidance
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
                .filter { !$0.isTerminated }
            let regular = matches.filter { $0.activationPolicy == .regular }
            let targets = regular.isEmpty ? matches : regular
            if !targets.isEmpty {
                return targets.allSatisfy { $0.terminate() }
            }
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            return app.terminate()
        }
        return false
    }
}
