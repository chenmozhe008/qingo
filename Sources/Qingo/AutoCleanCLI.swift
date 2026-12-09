import Foundation

/// Headless L1 safe auto-clean entry point for automation & universal MCP Agents
/// (Claude Code, Codex, Cursor, Antigravity, Agent Autoloop, etc.).
///
/// Design boundaries (L3 Hard Guardrails):
/// - Reuses `SafetyPolicy` as the single source of truth so protected paths
///   (`RecordingInbox`, `ms-playwright` active versions, WeChat/WeCom/Feishu chats,
///   video project libraries, code repos, `.Trash`, etc.) are never touched.
/// - Never empties `~/.Trash`.
/// - Never deletes personal chat history (`staleSessionOrMedia`) or local LLM weights (`localModel`).
/// - Supports `quick` (pure app/browser/Electron caches + stale >7d updaters) and `deep`
///   (adds developer package caches, Xcode DeviceSupport/Simulator caches, Adobe/Jianying/DaVinci/FCP
///   render caches, orphan project logs, Playwright old browsers, and safe official CLI pruners).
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
        let kind: String // "cache" | "cli" | "deep_safe"
        let bytes: Int64
        let status: String // "cleaned" | "dry_run" | "skipped" | "failed"
        let note: String?
    }

    struct Report: Codable, Equatable, Sendable {
        let mode: String
        let dryRun: Bool
        let freeBeforeBytes: Int64
        let freeAfterBytes: Int64
        let freedBytes: Int64
        let volumeDeltaBytes: Int64
        let trashBytes: Int64
        let cleanedItems: [CleanedItem]

        enum CodingKeys: String, CodingKey {
            case mode
            case dryRun = "dry_run"
            case freeBeforeBytes = "free_before_bytes"
            case freeAfterBytes = "free_after_bytes"
            case freedBytes = "freed_bytes"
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
        ("Edge 浏览器缓存", "Library/Caches/Microsoft Edge"),
        ("Google 系缓存", "Library/Caches/Google"),
        ("pip 缓存", "Library/Caches/pip"),
        ("pip 用户缓存", ".cache/pip"),
        ("node-gyp 缓存", "Library/Caches/node-gyp"),
        ("npm 包缓存", ".npm/_cacache"),
        ("Notion 更新包缓存", "Library/Caches/notion.id.ShipIt"),
        ("Discord 缓存", "Library/Application Support/discord/Cache"),
        ("Discord 代码缓存", "Library/Application Support/discord/Code Cache"),
        ("Slack 缓存", "Library/Application Support/Slack/Cache"),
        ("Slack 代码缓存", "Library/Application Support/Slack/Code Cache"),
        ("Microsoft Teams 缓存", "Library/Caches/com.microsoft.teams2"),
    ]

    /// Additional strictly-safe rebuildable L1 deep cache directories (video render/media, Xcode, package caches).
    static let deepAllowlistedCachePaths: [(name: String, relativePath: String)] = [
        ("Adobe 媒体缓存文件", "Library/Application Support/Adobe/Common/Media Cache Files"),
        ("Adobe 媒体缓存索引", "Library/Application Support/Adobe/Common/Media Cache"),
        ("Adobe 音频波形缓存", "Library/Application Support/Adobe/Common/Peak Files"),
        ("Adobe 团队项目缓存", "Library/Application Support/Adobe/Common/Team Projects Cache"),
        ("After Effects 磁盘缓存", "Library/Caches/Adobe/After Effects"),
        ("达芬奇系统缓存", "Library/Caches/Blackmagic Design"),
        ("剪映预览缓存", "Movies/JianyingPro/User Data/Cache"),
        ("剪映内核缓存", "Movies/JianyingPro/User Data/CEF/Cache"),
        ("剪映着色器缓存", "Movies/JianyingPro/User Data/CEF/GrShaderCache"),
        ("剪映运行日志", "Movies/JianyingPro/User Data/Log"),
        ("剪映临时下载", "Movies/JianyingPro/User Data/Download"),
        ("CapCut 预览缓存", "Movies/CapCut/User Data/Cache"),
        ("CapCut 运行日志", "Movies/CapCut/User Data/Log"),
        ("Xcode iOS 调试符号", "Library/Developer/Xcode/iOS DeviceSupport"),
        ("Xcode watchOS 调试符号", "Library/Developer/Xcode/watchOS DeviceSupport"),
        ("Xcode 模拟器下载缓存", "Library/Developer/CoreSimulator/Caches"),
        ("Xcode 模拟器日志", "Library/Developer/CoreSimulator/Logs"),
        ("SwiftPM 依赖缓存", "Library/Caches/org.swift.swiftpm"),
        ("CocoaPods 包缓存", "Library/Caches/CocoaPods"),
        ("Yarn 包缓存", "Library/Caches/Yarn"),
        ("Bun 包缓存", ".bun/install/cache"),
        ("Go 模块缓存", "go/pkg/mod/cache"),
        ("Miniconda 包缓存", "miniconda3/pkgs"),
        ("Anaconda 包缓存", "anaconda3/pkgs"),
        ("Miniforge 包缓存", "miniforge3/pkgs"),
        ("Conda 包缓存", ".conda/pkgs"),
        ("Gradle 构建缓存", ".gradle/caches"),
    ]

    /// Electron/Chromium leaf cache folder names that are 100% rebuildable (never Local Storage/Cookies/IndexedDB).
    private static let electronLeafSubpaths: [String] = [
        "Cache",
        "Cache/Cache_Data",
        "Code Cache",
        "GPUCache",
        "GrShaderCache",
        "DawnCache",
        "DawnGraphiteCache",
        "Service Worker/CacheStorage",
    ]

    /// Safe official CLI pruners (excludes Docker by policy).
    static let allowlistedCLIAdapters: [CLICleanerAdapters.AdapterID] = [
        .homebrew,
        .pnpm,
        .uv,
        .quickLook,
    ]

    static func run(
        mode: Mode = .deep,
        dryRun: Bool = false,
        jsonOutput: Bool = true,
        home: URL = AppHome.url,
        includeCLI: Bool = true,
        recordLog: Bool = true
    ) -> Int32 {
        let report = execute(home: home, mode: mode, dryRun: dryRun, includeCLI: includeCLI, recordLog: recordLog)
        if jsonOutput {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            let freed = ByteCountFormatter.string(fromByteCount: report.freedBytes, countStyle: .file)
            let after = ByteCountFormatter.string(fromByteCount: report.freeAfterBytes, countStyle: .file)
            let trash = ByteCountFormatter.string(fromByteCount: report.trashBytes, countStyle: .file)
            let prefix = dryRun ? "[试跑] " : ""
            print("\(prefix)\(mode.label)完成：释放约 \(freed)，当前可用 \(after)（废纸篓占用 \(trash)）。")
        }
        return 0
    }

    static func execute(
        home: URL = AppHome.url,
        mode: Mode = .deep,
        dryRun: Bool = false,
        includeCLI: Bool = true,
        recordLog: Bool = false
    ) -> Report {
        let fm = FileManager.default
        let canonicalHome = CanonicalPath.url(home)
        let policy = SafetyPolicy(home: canonicalHome)
        let freeBefore = volumeAvailableBytes(at: canonicalHome)
        var items: [CleanedItem] = []
        var totalFreed: Int64 = 0
        var seenPaths = Set<String>()

        func appendTarget(_ name: String, _ url: URL, into list: inout [(name: String, url: URL)]) {
            let key = CanonicalPath.url(url).path
            guard seenPaths.insert(key).inserted else { return }
            list.append((name, url))
        }

        // 1. Collect allowlisted leaf cache directories + dynamic Electron/Chromium pure leaf caches.
        var targets: [(name: String, url: URL)] = []
        for entry in allowlistedCachePaths {
            appendTarget(entry.name, canonicalHome.appending(path: entry.relativePath), into: &targets)
        }
        if mode == .deep {
            for entry in deepAllowlistedCachePaths {
                appendTarget(entry.name, canonicalHome.appending(path: entry.relativePath), into: &targets)
            }
        }

        // Dynamic Electron/Chromium leaf caches under ~/Library/Application Support/<App>/
        let appSupportRoot = canonicalHome.appending(path: "Library/Application Support")
        if let appDirs = try? fm.contentsOfDirectory(
            at: appSupportRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for appDir in appDirs {
                guard !isSymlink(appDir), !policy.isProtected(appDir) else { continue }
                let appName = appDir.lastPathComponent
                for leaf in electronLeafSubpaths {
                    let candidate = appDir.appending(path: leaf)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    appendTarget("\(appName) 缓存 (\(leaf))", candidate, into: &targets)
                }
            }
        }

        // `*-updater` folders under Application Support/Caches
        let appSupportCaches = canonicalHome.appending(path: "Library/Application Support/Caches")
        if let children = try? fm.contentsOfDirectory(
            at: appSupportCaches,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children where child.lastPathComponent.hasSuffix("-updater") {
                appendTarget("应用更新器缓存 (\(child.lastPathComponent))", child, into: &targets)
            }
        }

        // 2. Clean each allowlisted cache directory after double-checking SafetyPolicy & symlink rules.
        var logMoved: [(url: URL, bytes: Int64)] = []
        var failedCount = 0

        for target in targets {
            let url = target.url
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard !isSymlink(url), !policy.isProtected(url), !policy.hasProtectedDescendant(url) else {
                items.append(CleanedItem(
                    name: target.name,
                    path: url.path,
                    kind: "cache",
                    bytes: 0,
                    status: "skipped",
                    note: "受保护路径或符号链接，已跳过"
                ))
                continue
            }

            let sizeBefore = directorySize(at: url)
            guard sizeBefore >= 1_048_576 else { continue } // Skip negligible (< 1 MB) dirs

            if dryRun {
                items.append(CleanedItem(
                    name: target.name,
                    path: url.path,
                    kind: "cache",
                    bytes: sizeBefore,
                    status: "dry_run",
                    note: nil
                ))
                totalFreed += sizeBefore
                continue
            }

            let (removedBytes, hadFailure) = clearDirectoryContents(at: url, policy: policy)
            let status = removedBytes > 0 ? "cleaned" : (hadFailure ? "failed" : "skipped")
            if status == "failed" { failedCount += 1 }
            if removedBytes > 0 { logMoved.append((url, removedBytes)) }
            items.append(CleanedItem(
                name: target.name,
                path: url.path,
                kind: "cache",
                bytes: removedBytes,
                status: status,
                note: hadFailure ? "部分文件正被占用已跳过" : nil
            ))
            totalFreed += removedBytes
        }

        // 3. Deep L1 strictly-safe AIHiddenSpaceScanner findings (orphan logs, video render caches, stale >7d updaters, old Playwright)
        // NEVER touches personal chat history (.staleSessionOrMedia) or local LLM weights (.localModel).
        if mode == .deep {
            let hiddenScanner = AIHiddenSpaceScanner(home: canonicalHome)
            let hiddenReport = hiddenScanner.scan()
            let safeDeepFindings = hiddenReport.findings.filter { f in
                switch f.tier {
                case .orphanProjectLog, .videoRenderCache, .staleUpdaterOrCloud:
                    return true
                case .localModel:
                    return f.toolID == "playwright"
                case .staleSessionOrMedia:
                    return false
                }
            }
            if !safeDeepFindings.isEmpty {
                if dryRun {
                    for f in safeDeepFindings {
                        items.append(CleanedItem(
                            name: "\(f.toolName) · \(f.title)",
                            path: f.url.path,
                            kind: "deep_safe",
                            bytes: f.bytes,
                            status: "dry_run",
                            note: "将移至废纸篓（可恢复）"
                        ))
                        totalFreed += f.bytes
                    }
                } else {
                    let outcome = hiddenScanner.trashFindings(safeDeepFindings)
                    failedCount += outcome.failedCount
                    for f in safeDeepFindings {
                        let moved = !fm.fileExists(atPath: f.url.path)
                        if moved { logMoved.append((f.url, f.bytes)) }
                        items.append(CleanedItem(
                            name: "\(f.toolName) · \(f.title)",
                            path: f.url.path,
                            kind: "deep_safe",
                            bytes: moved ? f.bytes : 0,
                            status: moved ? "cleaned" : "skipped",
                            note: moved ? "已移至废纸篓（可恢复）" : "未移动"
                        ))
                    }
                    totalFreed += outcome.movedBytes
                }
            }

            // 3b. AI coding finished/idle worktree hygiene (4-tier fail-closed, reversible via Trash)
            let wtHygiene = GitWorktreeHygiene(home: canonicalHome)
            let wtRoots = wtHygiene.defaultRoots(codeRoot: canonicalHome.appending(path: "Coding"))
            let wtReport = wtHygiene.scan(roots: wtRoots)
            for entry in wtReport.entries where entry.tier == .safeAuto || entry.tier == .slimmable {
                guard entry.reclaimableBytes > 0 else { continue }
                if dryRun {
                    items.append(CleanedItem(
                        name: entry.tier == .safeAuto ? "AI 编程已完成副本 · \(entry.name)" : "AI 编程闲置缓存 · \(entry.name)",
                        path: entry.id.path,
                        kind: "deep_safe",
                        bytes: entry.reclaimableBytes,
                        status: "dry_run",
                        note: "将移至废纸篓（可恢复）"
                    ))
                    totalFreed += entry.reclaimableBytes
                } else if entry.tier == .safeAuto {
                    if let freed = try? wtHygiene.trashSafeWorktree(entry), freed > 0 {
                        logMoved.append((entry.id, freed))
                        totalFreed += freed
                        items.append(CleanedItem(
                            name: "AI 编程已完成副本 · \(entry.name)",
                            path: entry.id.path,
                            kind: "deep_safe",
                            bytes: freed,
                            status: "cleaned",
                            note: "已移至废纸篓（可恢复）"
                        ))
                    }
                } else {
                    let outcome = wtHygiene.slimWorktreeCaches(entry)
                    let freed = outcome.moved.reduce(Int64(0)) { $0 + $1.bytes }
                    failedCount += outcome.failed
                    if freed > 0 {
                        logMoved.append(contentsOf: outcome.moved)
                        totalFreed += freed
                    }
                    items.append(CleanedItem(
                        name: "AI 编程闲置缓存 · \(entry.name)",
                        path: entry.id.path,
                        kind: "deep_safe",
                        bytes: freed,
                        status: freed > 0 ? "cleaned" : "skipped",
                        note: freed > 0 ? "已移至废纸篓（保留代码）" : "未移动"
                    ))
                }
            }
        }

        // 4. Run safe official CLI package cache pruners in deep mode (e.g. brew, pnpm, uv, QuickLook).
        if includeCLI && mode == .deep && !AppHome.isDemo {
            let adapters = CLICleanerAdapters()
            for adapterID in allowlistedCLIAdapters {
                let probe = adapters.probe(adapterID)
                guard probe.available else { continue }
                if dryRun {
                    items.append(CleanedItem(
                        name: adapterID.title,
                        path: probe.executablePath ?? adapterID.rawValue,
                        kind: "cli",
                        bytes: probe.estimatedBytes ?? 0,
                        status: "dry_run",
                        note: probe.summary
                    ))
                    continue
                }
                let beforeCLI = volumeAvailableBytes(at: canonicalHome)
                let result = adapters.execute(adapterID)
                let afterCLI = volumeAvailableBytes(at: canonicalHome)
                let delta = max(0, afterCLI - beforeCLI)
                if !result.succeeded { failedCount += 1 }
                items.append(CleanedItem(
                    name: adapterID.title,
                    path: probe.executablePath ?? adapterID.rawValue,
                    kind: "cli",
                    bytes: delta,
                    status: result.succeeded ? "cleaned" : "failed",
                    note: result.message
                ))
                totalFreed += delta
            }
        }

        let freeAfter = volumeAvailableBytes(at: canonicalHome)
        let volumeDelta = max(0, freeAfter - freeBefore)
        let trashURL = canonicalHome.appending(path: ".Trash")
        let trashBytes = directorySize(at: trashURL)
        let effectiveFreed = max(totalFreed, volumeDelta)

        if recordLog && !dryRun && (effectiveFreed > 0 || !logMoved.isEmpty) {
            CleanupLog.record(
                "AI \(mode.label)",
                moved: logMoved,
                failedCount: failedCount,
                summaryCount: items.filter { $0.status == "cleaned" }.count,
                summaryBytes: effectiveFreed
            )
        }

        return Report(
            mode: mode.rawValue,
            dryRun: dryRun,
            freeBeforeBytes: freeBefore,
            freeAfterBytes: freeAfter,
            freedBytes: effectiveFreed,
            volumeDeltaBytes: volumeDelta,
            trashBytes: trashBytes,
            cleanedItems: items.sorted { $0.bytes > $1.bytes }
        )
    }

    private static func volumeAvailableBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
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

    private static func clearDirectoryContents(at dir: URL, policy: SafetyPolicy) -> (removedBytes: Int64, hadFailure: Bool) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else { return (0, true) }

        var removed: Int64 = 0
        var hadFailure = false
        for child in children {
            guard !isSymlink(child), !policy.isProtected(child) else { continue }
            let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey])
            let entrySize: Int64 = (vals?.isDirectory == true)
                ? directorySize(at: child)
                : Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
            do {
                try fm.removeItem(at: child)
                removed += entrySize
            } catch {
                hadFailure = true
            }
        }
        return (removed, hadFailure)
    }
}
