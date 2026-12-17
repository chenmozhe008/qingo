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
        ("GoogleUpdater 插件缓存", "Library/Application Support/Google/GoogleUpdater/crx_cache"),
        ("剪映系统缓存", "Library/Caches/com.lemon.lvpro"),
        ("CapCut 系统缓存", "Library/Caches/com.lemon.lvoverseas"),
        ("微信临时缓存", "Library/Caches/com.tencent.xinWeChat"),
        ("飞书临时缓存", "Library/Caches/LarkShell"),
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
        ("剪映预览缓存", "Movies/JianyingPro/User Data/Cache"),
        ("剪映内核缓存", "Movies/JianyingPro/User Data/CEF/Cache"),
        ("剪映着色器缓存", "Movies/JianyingPro/User Data/CEF/GrShaderCache"),
        ("CapCut 预览缓存", "Movies/CapCut/User Data/Cache"),
        ("达芬奇系统缓存", "Library/Caches/Blackmagic Design"),
        ("Xcode 模拟器下载缓存", "Library/Developer/CoreSimulator/Caches"),
        ("SwiftPM 依赖缓存", "Library/Caches/org.swift.swiftpm"),
        ("CocoaPods 包缓存", "Library/Caches/CocoaPods"),
        ("Yarn 包缓存", "Library/Caches/Yarn"),
        ("Bun 包缓存", ".bun/install/cache"),
        ("Gradle 构建缓存", ".gradle/caches"),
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
        let fromMCP = CommandLine.arguments.contains("--from-mcp")
        let report = execute(home: home, mode: mode, dryRun: dryRun, recordLog: recordLog,
                             excluded: (saved as? [String] ?? []).map { URL(fileURLWithPath: $0) },
                             stillAuthorized: {
            guard fromMCP else { return true }
            guard !AppHome.isDemo, let flag = UserDefaults.standard.object(forKey: "mcpAutoCleanEnabled") as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
            return flag.boolValue
        })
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
        excluded: [URL] = [],
        logTitle: String? = nil,
        stillAuthorized: () -> Bool = { true }
    ) -> Report {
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
            func record(_ status: String, _ bytes: Int64 = 0, _ note: String? = nil) {
                items.append(CleanedItem(name: name, path: url.path, kind: "cache", bytes: bytes, status: status, note: note))
            }
            var target = stat()
            guard lstat(url.path, &target) == 0 else {
                if errno != ENOENT { record("skipped", 0, "没有访问权限或目录不可用") }
                continue
            }
            guard dryRun || stillAuthorized() else {
                record("skipped", 0, "清理授权已失效，后续操作已停止")
                break
            }
            guard let device, before != nil, Date().timeIntervalSince(start) < 120 else {
                record("skipped", 0, "无法确认磁盘状态或检查已超时")
                continue
            }
            let files: [FileStamp]
            do { files = try inventory(url, device: device, policy: policy) }
            catch { record("skipped", 0, error.localizedDescription); continue }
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
            guard let current = try? inventory(url, device: device, policy: policy), current == files,
                  VolumeSpaceReading.read(at: root)?.uuid == before?.uuid else {
                record("skipped", 0, "检查期间缓存或磁盘已变化")
                continue
            }
            // A single mixed/locked group must not block independent eligible groups. Revocation must.
            var removed: Int64 = 0
            var interruption: String?
            var revoked = false
            for file in files {
                guard stillAuthorized() else {
                    revoked = true
                    interruption = "清理授权已失效，后续操作已停止"
                    break
                }
                guard Date().timeIntervalSince(start) < 120, CanonicalPath.isDirect(file.url),
                      FileStamp(file.url, device: device) == file else {
                    interruption = "缓存已变化或检查超时"
                    break
                }
                guard unlink(file.url.path) == 0 else {
                    interruption = errno == EACCES || errno == EPERM ? "没有移除权限" : "无法移除，已保留剩余文件"
                    break
                }
                removed += file.bytes
            }
            if removed > 0 { moved.append((url, removed)) }
            record(interruption == nil ? "cleaned" : (removed > 0 ? "partial" : "skipped"), removed, interruption)
            if revoked { break }
        }

        // Generic desktop app stale update packages (`~/Library/Application Support/<App>/updates/packages`)
        let appSupportRoot = root.appending(path: "Library/Application Support")
        if let device, before != nil, CanonicalPath.isDirect(appSupportRoot),
           let appDirs = try? FileManager.default.contentsOfDirectory(
               at: appSupportRoot,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            let now = Date()
            for appDir in appDirs {
                guard CanonicalPath.isDirect(appDir), !policy.isProtected(appDir) else { continue }
                let packagesDir = appDir.appending(path: "updates/packages")
                var st = stat()
                guard lstat(packagesDir.path, &st) == 0,
                      (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
                      CanonicalPath.isDirect(packagesDir),
                      !policy.isProtected(packagesDir),
                      !policy.hasProtectedDescendant(packagesDir) else { continue }
                guard dryRun || stillAuthorized() else { break }
                guard Date().timeIntervalSince(start) < 120,
                      VolumeSpaceReading.read(at: root)?.uuid == before?.uuid else { continue }
                guard let stale = staleUpdatePackages(in: packagesDir, device: device, now: now) else { continue }
                let candidateBytes = stale.reduce(Int64(0)) { $0 + $1.bytes }
                guard candidateBytes >= 1_048_576 else { continue }
                let name = "\(appDir.lastPathComponent) 历史更新包"
                do { try TrashService.ensureUnused(packagesDir) } catch {
                    items.append(CleanedItem(name: name, path: packagesDir.path, kind: "cache", bytes: 0, status: "skipped", note: "更新包正在使用或无法确认占用状态"))
                    continue
                }
                if dryRun {
                    items.append(CleanedItem(name: name, path: packagesDir.path, kind: "cache", bytes: candidateBytes, status: "dry_run", note: "可安全清理的历史软件更新安装包"))
                    continue
                }
                guard let current = staleUpdatePackages(in: packagesDir, device: device, now: now),
                      current == stale,
                      VolumeSpaceReading.read(at: root)?.uuid == before?.uuid else {
                    items.append(CleanedItem(name: name, path: packagesDir.path, kind: "cache", bytes: 0, status: "skipped", note: "检查期间更新包或磁盘已变化"))
                    continue
                }
                var removed: Int64 = 0
                var interruption: String?
                var revoked = false
                for file in stale {
                    guard stillAuthorized() else {
                        revoked = true
                        interruption = "清理授权已失效，后续操作已停止"
                        break
                    }
                    guard Date().timeIntervalSince(start) < 120, CanonicalPath.isDirect(file.url),
                          FileStamp(file.url, device: device) == file else {
                        interruption = "更新包已变化或检查超时"
                        break
                    }
                    guard unlink(file.url.path) == 0 else {
                        interruption = "无法移除，已保留剩余文件"
                        break
                    }
                    removed += file.bytes
                }
                if removed > 0 { moved.append((packagesDir, removed)) }
                items.append(CleanedItem(name: name, path: packagesDir.path, kind: "cache", bytes: removed,
                                         status: interruption == nil ? "cleaned" : (removed > 0 ? "partial" : "skipped"),
                                         note: interruption))
                if revoked { break }
            }
        }

        let trash = root.appending(path: ".Trash")
        let summary = report(mode: mode, dryRun: dryRun, before: before, after: VolumeSpaceReading.read(at: root),
                             trashBytes: CanonicalPath.isDirect(trash) ? directorySize(at: trash) : 0, items: items)
        if recordLog && !dryRun && !moved.isEmpty {
            CleanupLog.record(logTitle ?? "AI \(mode.label)", moved: moved,
                              failedCount: items.filter { ["failed", "partial"].contains($0.status) }.count,
                              disposition: .purged, summaryCount: moved.count, summaryBytes: summary.removedBytes)
        }
        return summary
    }

    private static let updatePackageExtensions: Set<String> = ["zip", "dmg", "pkg", "tar", "gz", "tgz", "xz", "7z"]

    /// Returns `nil` if the folder contains in-progress downloads or lock files so active updates are never disturbed.
    private static func staleUpdatePackages(in dir: URL, device: UInt64, now: Date) -> [FileStamp]? {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return nil }
        let cutoff = now.addingTimeInterval(-86_400)
        var candidates: [(stamp: FileStamp, modified: Date)] = []
        for child in children {
            let ext = child.pathExtension.lowercased()
            let base = String(child.lastPathComponent.lowercased().drop(while: { $0 == "." }))
            if incompletePayloads.contains(ext) || incompletePayloads.contains(base) {
                return nil
            }
            guard updatePackageExtensions.contains(ext),
                  let stamp = FileStamp(child, device: device) else { continue }
            let mod = (try? child.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            candidates.append((stamp, mod))
        }
        let sorted = candidates.sorted { $0.modified > $1.modified }
        return sorted.enumerated().compactMap { idx, entry in
            (idx == 0 && entry.modified >= cutoff) ? nil : entry.stamp
        }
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
    private static let incompletePayloads: Set<String> = ["part", "download", "crdownload", "aria2", "partial", "lock"]
    private static let protectedPayloads: Set<String> = [
        "docc", "doccarchive", "xcarchive", "xcresult", "pages", "numbers", "key", "photoslibrary"
    ]

    private enum InventoryIssue: String, LocalizedError {
        case unsafe = "受保护、链接或磁盘不一致"
        case asset = "含工程、归档或个人资料"
        case busy = "含锁文件或未完成的下载"
        case access = "没有读写权限或目录不可用"
        case changed = "文件状态已变化或无法核对"
        var errorDescription: String? { rawValue }
    }

    private static func inventory(_ url: URL, device: UInt64, policy: SafetyPolicy) throws -> [FileStamp] {
        guard CanonicalPath.isDirect(url), TrashService.currentIdentity(url)?.device == device,
              !policy.isProtected(url), !policy.hasProtectedDescendant(url),
              AppUpdateStaging(home: policy.home).root(containing: url.path) == nil else { throw InventoryIssue.unsafe }
        guard access(url.path, R_OK | W_OK | X_OK) == 0 else { throw InventoryIssue.access }
        var failed = false
        guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                        errorHandler: { _, _ in failed = true; return false }) else { throw InventoryIssue.access }
        var files: [FileStamp] = []
        for case let file as URL in entries {
            var info = stat()
            guard lstat(file.path, &info) == 0 else { throw InventoryIssue.changed }
            guard UInt64(info.st_dev) == device, info.st_uid == getuid(),
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { throw InventoryIssue.unsafe }
            let ext = file.pathExtension.lowercased()
            let name = String(file.lastPathComponent.lowercased().drop(while: { $0 == "." }))
            guard !incompletePayloads.contains(ext), !incompletePayloads.contains(name) else { throw InventoryIssue.busy }
            guard !policy.isProject(file), !protectedPayloads.contains(ext),
                  !protectedPayloads.contains(name) else { throw InventoryIssue.asset }
            if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) {
                guard access(file.path, R_OK | W_OK | X_OK) == 0 else { throw InventoryIssue.access }
                continue
            }
            guard let stamp = FileStamp(file, device: device) else { throw InventoryIssue.unsafe }
            files.append(stamp)
        }
        if failed { throw InventoryIssue.access }
        return files.sorted { $0.url.path < $1.url.path }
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
