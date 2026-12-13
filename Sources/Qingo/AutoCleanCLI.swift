import Foundation
import Darwin

/// Headless mode deliberately has a smaller scope than manual tools. Never infer user consent from a path
/// disappearing; worktrees, update staging, downloads, cloud contents and external pruners are not candidates.
enum AutoCleanCLI {
    static let argument = "--auto-clean-safe"

    enum Mode: String, Codable, Sendable {
        case quick
        case deep

        var label: String {
            switch self {
            case .quick: "浅度自动清理"
            case .deep: "深度自动清理"
            }
        }
    }

    struct CleanedItem: Codable, Equatable, Sendable {
        let name: String
        let path: String
        let kind: String // "cache" only for unattended operations
        let bytes: Int64
        let status: String // "cleaned" | "dry_run" | "skipped" | "partial" | "failed"
        let note: String?
    }

    struct Report: Codable, Equatable, Sendable {
        let mode: String
        let dryRun: Bool
        let freeBeforeBytes: Int64
        let freeAfterBytes: Int64
        let freedBytes: Int64
        let estimatedBytes: Int64
        let removedBytes: Int64
        let volumeDeltaMeasured: Bool
        let volumeDeltaBytes: Int64
        let trashBytes: Int64
        let cleanedItems: [CleanedItem]

        enum CodingKeys: String, CodingKey {
            case mode
            case dryRun = "dry_run"
            case freeBeforeBytes = "free_before_bytes"
            case freeAfterBytes = "free_after_bytes"
            case freedBytes = "freed_bytes"
            case estimatedBytes = "estimated_bytes"
            case removedBytes = "removed_bytes"
            case volumeDeltaMeasured = "volume_delta_measured"
            case volumeDeltaBytes = "volume_delta_bytes"
            case trashBytes = "trash_bytes"
            case cleanedItems = "cleaned_items"
        }
    }

    /// Strict L1 quick allowlist of pure rebuildable cache directories relative to `home`.
    static let allowlistedCachePaths: [(name: String, relativePath: String)] = [
        ("Notion 浏览器缓存", "Library/Application Support/Notion/Partitions/notion/Cache"),
        ("Notion 代码缓存", "Library/Application Support/Notion/Partitions/notion/Code Cache"),
        ("Codex 界面缓存", "Library/Application Support/Codex/Cache"),
        ("Codex 代码缓存", "Library/Application Support/Codex/Code Cache"),
        ("Codex GPU 缓存", "Library/Application Support/Codex/GPUCache"),
        ("Discord 缓存", "Library/Application Support/discord/Cache"),
        ("Discord 代码缓存", "Library/Application Support/discord/Code Cache"),
        ("Slack 缓存", "Library/Application Support/Slack/Cache"),
        ("Slack 代码缓存", "Library/Application Support/Slack/Code Cache"),
    ]

    /// Explicit package/media cache leaves only; not projects, download stores, runtimes or user data.
    static let deepAllowlistedCachePaths: [(name: String, relativePath: String)] = [
        ("Adobe 媒体缓存文件", "Library/Application Support/Adobe/Common/Media Cache Files"),
        ("Adobe 媒体缓存索引", "Library/Application Support/Adobe/Common/Media Cache"),
        ("Adobe 音频波形缓存", "Library/Application Support/Adobe/Common/Peak Files"),
        ("pip 下载缓存", "Library/Caches/pip/http-v2"),
        ("pip 下载缓存", ".cache/pip/http-v2"),
        ("npm 包缓存", ".npm/_cacache/content-v2")
    ]

    static func requestedMode(_ arguments: [String], dryRun: Bool) -> Mode? {
        // Reject unknown flags rather than turning a misspelled --dry-run into an actual cleanup.
        let allowed = Set([Self.argument, "--dry-run", "--json", "--from-mcp"])
        var seen = Set<String>()
        var skipValue = false
        for token in arguments {
            if skipValue { skipValue = false; continue }
            guard seen.insert(token).inserted else { return nil }
            if token == "--mode" { skipValue = true; continue }
            guard allowed.contains(token) else { return nil }
        }
        guard dryRun || !seen.contains("--dry-run") else { return nil }
        let indices = arguments.indices.filter { arguments[$0] == "--mode" }
        if indices.isEmpty { return dryRun ? .quick : nil }
        guard indices.count == 1, let index = indices.first, index + 1 < arguments.count else { return nil }
        return Mode(rawValue: arguments[index + 1])
    }

    /// Legacy consumers read freed_bytes. Never attribute a free-space change to an empty run,
    /// a preview, a trash move, another volume or more than the files actually unlinked.
    static func report(mode: Mode, dryRun: Bool, before: VolumeSpaceReading?, after: VolumeSpaceReading?,
                       trashBytes: Int64, items: [CleanedItem]) -> Report {
        let change = before.flatMap { prior in after?.change(since: prior) }
        func sum(_ status: String) -> Int64 {
            items.filter { $0.status == status }.reduce(Int64(0)) { total, item in
                let (n, overflow) = total.addingReportingOverflow(item.bytes)
                return overflow ? Int64.max : n
            }
        }
        let (amount, overflow) = sum("cleaned").addingReportingOverflow(sum("partial"))
        let removed = dryRun ? 0 : (overflow ? Int64.max : amount)
        return Report(mode: mode.rawValue, dryRun: dryRun,
                      freeBeforeBytes: before?.available ?? 0, freeAfterBytes: after?.available ?? 0,
                      freedBytes: min(removed, max(0, change ?? 0)),
                      estimatedBytes: dryRun ? sum("dry_run") : 0, removedBytes: removed,
                      volumeDeltaMeasured: change != nil, volumeDeltaBytes: change ?? 0, trashBytes: trashBytes,
                      cleanedItems: items.sorted { $0.bytes > $1.bytes })
    }

    static func run(
        mode: Mode,
        dryRun: Bool = true,
        jsonOutput: Bool = true,
        home: URL = AppHome.url,
        recordLog: Bool = true
    ) -> Int32 {
        let saved = UserDefaults.standard.object(forKey: "ignoredPaths")
        guard saved == nil || saved is [String] else { return 2 }
        let report = execute(home: home, mode: mode, dryRun: dryRun, recordLog: recordLog,
                             excluded: (saved as? [String] ?? []).map { URL(fileURLWithPath: $0) })
        if jsonOutput {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            let bytes = ByteCountFormatter.string(fromByteCount: dryRun ? report.estimatedBytes : report.removedBytes, countStyle: .file)
            let delta = report.volumeDeltaMeasured
                ? ByteCountFormatter.string(fromByteCount: report.volumeDeltaBytes, countStyle: .file) : "未知"
            print(dryRun ? "试跑：候选缓存 \(bytes)，未删除文件。" : "\(mode.label)：已移除缓存 \(bytes)，磁盘可用空间净变化 \(delta)。")
        }
        return 0
    }

    static func execute(
        home: URL = AppHome.url,
        mode: Mode = .quick,
        dryRun: Bool = true,
        recordLog: Bool = false,
        excluded: [URL] = []
    ) -> Report {
        let fm = FileManager.default
        let root = CanonicalPath.url(home)
        let policy = SafetyPolicy(home: root, extraProtected: excluded)
        let before = VolumeSpaceReading.read(at: root)
        let device = TrashService.currentIdentity(root)?.device
        var items: [CleanedItem] = []
        var moved: [(url: URL, bytes: Int64)] = []
        let targets = allowlistedCachePaths + (mode == .deep ? deepAllowlistedCachePaths : [])
        let start = Date()
        for (name, path) in targets {
            let url = root.appending(path: path)
            guard fm.fileExists(atPath: url.path) else { continue }
            func record(_ status: String, _ bytes: Int64 = 0, _ note: String? = nil) {
                items.append(CleanedItem(name: name, path: url.path, kind: "cache", bytes: bytes, status: status, note: note))
            }
            guard let device, before != nil,
                  Date().timeIntervalSince(start) < 120,
                  let files = inventory(url, device: device, policy: policy) else {
                record("skipped", 0, "受保护、扫描未完成或无法确认状态")
                continue
            }
            let bytes = files.reduce(Int64(0)) { $0 + $1.bytes }
            guard bytes >= 1_048_576 else { continue }
            do { try TrashService.ensureUnused(url) } catch {
                record("skipped", 0, "文件正在使用或无法确认占用状态")
                continue
            }
            if dryRun {
                record("dry_run", bytes)
                continue
            }
            guard let current = inventory(url, device: device, policy: policy), current == files,
                  VolumeSpaceReading.read(at: root)?.uuid == before?.uuid else {
                record("skipped", 0, "检查期间缓存或磁盘已变化")
                continue
            }
            // Never recursively remove a directory: late arrivals and changed entries are not on this plan.
            var removed: Int64 = 0
            var failed = false
            for file in files {
                guard Date().timeIntervalSince(start) < 120, CanonicalPath.isDirect(file.url),
                      FileStamp(file.url, device: device) == file,
                      unlink(file.url.path) == 0 else { failed = true; break }
                removed += file.bytes
            }
            if removed > 0 { moved.append((url, removed)) }
            record(failed ? (removed > 0 ? "partial" : "failed") : "cleaned", removed, failed ? "缓存已变化或无法移除" : nil)
        }
        let trash = root.appending(path: ".Trash")
        let summary = report(mode: mode, dryRun: dryRun, before: before, after: VolumeSpaceReading.read(at: root),
                             trashBytes: CanonicalPath.isDirect(trash) ? directorySize(at: trash) : 0, items: items)
        if recordLog && !dryRun && !moved.isEmpty {
            CleanupLog.record("AI \(mode.label)", moved: moved,
                              failedCount: items.filter { ["failed", "partial"].contains($0.status) }.count,
                              summaryCount: moved.count, summaryBytes: summary.removedBytes)
        }
        return summary
    }

    private struct FileStamp: Equatable {
        let url: URL
        let inode: UInt64
        let logicalSize: Int64
        let birthSeconds: Int
        let birthNanos: Int
        let seconds: Int
        let nanos: Int
        let bytes: Int64
        init?(_ url: URL, device: UInt64) {
            var info = stat()
            guard lstat(url.path, &info) == 0, UInt64(info.st_dev) == device,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_nlink == 1,
                  info.st_uid == getuid(), info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
            self.url = url
            inode = info.st_ino
            logicalSize = info.st_size
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanos = info.st_birthtimespec.tv_nsec
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
            bytes = info.st_blocks * 512
        }
    }

    // Never automate a mixed cache. Check package directories as well as files, before descending.
    private static let protectedPayloads: Set<String> = [
        "part", "download", "crdownload", "aria2", "partial", "lock",
        "docc", "doccarchive", "xcarchive", "xcresult", "pages", "numbers", "key", "photoslibrary"
    ]

    private static func inventory(_ url: URL, device: UInt64, policy: SafetyPolicy) -> [FileStamp]? {
        guard CanonicalPath.isDirect(url), TrashService.currentIdentity(url)?.device == device,
              !policy.isProtected(url), !policy.hasProtectedDescendant(url),
              AppUpdateStaging(home: policy.home).root(containing: url.path) == nil else { return nil }
        var failed = false
        guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                        errorHandler: { _, _ in failed = true; return false }) else { return nil }
        var files: [FileStamp] = []
        for case let file as URL in entries {
            var info = stat()
            guard lstat(file.path, &info) == 0, UInt64(info.st_dev) == device, info.st_uid == getuid(),
                  info.st_flags & UInt32(SF_DATALESS) == 0, !policy.isProject(file),
                  !protectedPayloads.contains(file.pathExtension.lowercased()),
                  !protectedPayloads.contains(String(file.lastPathComponent.lowercased().drop(while: { $0 == "." })))
            else { return nil }
            if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) { continue }
            guard let stamp = FileStamp(file, device: device) else { return nil }
            files.append(stamp)
        }
        return failed ? nil : files.sorted { $0.url.path < $1.url.path }
    }

    private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }


}
