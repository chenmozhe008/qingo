import Foundation

/// Scans hidden dot-directories used by AI coding & local model tools (`~/.claude`, `~/.codex`, `~/.gemini`,
/// `~/.cache/huggingface`, `~/.lmstudio`) and categorizes reclaimable space safely:
/// - Never touches active project memory, rules, configs, auth tokens, or skills.
/// - Identifies orphan Claude Code project logs whose original workspace folder no longer exists on disk.
/// - Lists stale Codex monthly session logs & Antigravity large temporary media/sandbox caches.
/// - Lists Hugging Face & LM Studio models individually (per-model granularity) with last-used date.
/// - All removals strictly use `FileManager.default.trashItem` (reversible via Finder Trash).
struct AIHiddenSpaceScanner: Sendable {
    enum Tier: String, CaseIterable, Identifiable, Sendable {
        case orphanProjectLog
        case staleSessionOrMedia
        case localModel
        case videoRenderCache
        case staleUpdaterOrCloud

        var id: String { rawValue }

        var title: String {
            switch self {
            case .orphanProjectLog: "未找到原项目的日志与工作区"
            case .staleSessionOrMedia: "AI 陈旧对话日志与临时媒体"
            case .localModel: "本地大模型（按单个模型）"
            case .videoRenderCache: "影视软件渲染与代理缓存"
            case .staleUpdaterOrCloud: "过期更新包、旧浏览器与云端媒体缓存"
            }
        }

        var badge: String {
            switch self {
            case .orphanProjectLog: "原项目待核对 · 仅查看"
            case .staleSessionOrMedia: "陈旧记录 · 按需勾选"
            case .localModel: "模型文件 · 删后可重下"
            case .videoRenderCache: "仅显示占用 · 请在原应用中处理"
            case .staleUpdaterOrCloud: "更新或同步状态待核对"
            }
        }
    }

    struct Finding: Identifiable, Equatable, Sendable {
        let id: URL
        let url: URL
        let toolID: String
        let toolName: String
        let title: String
        let detail: String
        let tier: Tier
        let bytes: Int64
        let modified: Date?

        var reviewOnly: Bool {
            tier == .videoRenderCache || tier == .orphanProjectLog || tier == .staleUpdaterOrCloud
        }

        var daysSinceModified: Int? {
            guard let modified else { return nil }
            return max(0, Int(Date().timeIntervalSince(modified) / 86_400))
        }
    }

    struct Report: Equatable, Sendable {
        let scannedAt: Date
        let findings: [Finding]
        let protectedNote: String

        var totalBytes: Int64 { findings.reduce(0) { $0 + $1.bytes } }
        var orphanBytes: Int64 { findings.filter { $0.tier == .orphanProjectLog }.reduce(0) { $0 + $1.bytes } }
        var staleBytes: Int64 { findings.filter { $0.tier == .staleSessionOrMedia }.reduce(0) { $0 + $1.bytes } }
        var modelBytes: Int64 { findings.filter { $0.tier == .localModel }.reduce(0) { $0 + $1.bytes } }
        var videoRenderBytes: Int64 { findings.filter { $0.tier == .videoRenderCache }.reduce(0) { $0 + $1.bytes } }
        var staleUpdaterOrCloudBytes: Int64 { findings.filter { $0.tier == .staleUpdaterOrCloud }.reduce(0) { $0 + $1.bytes } }
    }

    let home: URL
    let minItemBytes: Int64
    let finalCutLibraries: [URL]
    let staleDays: Int

    init(home: URL = AppHome.url, minItemBytes: Int64 = 5_000_000, staleDays: Int = 30, finalCutLibraries: [URL] = []) {
        self.home = CanonicalPath.url(home)
        self.minItemBytes = minItemBytes
        self.staleDays = staleDays
        self.finalCutLibraries = finalCutLibraries
    }

    func scan(now: Date = Date()) -> Report {
        var findings: [Finding] = []
        findings.append(contentsOf: scanClaudeOrphanProjects(now: now))
        findings.append(contentsOf: scanCodexStaleSessions(now: now))
        findings.append(contentsOf: scanGeminiAntigravityStale(now: now))
        findings.append(contentsOf: scanEditorOrphanWorkspaces())
        findings.append(contentsOf: scanHuggingFaceModels())
        findings.append(contentsOf: scanLMStudioModels())
        findings.append(contentsOf: scanVideoRenderCaches())
        findings.append(contentsOf: scanPlaywrightOldBrowsers())
        findings.append(contentsOf: scanStaleUpdatersAndCloudCaches(now: now))
        findings.sort { $0.bytes > $1.bytes }
        return Report(
            scannedAt: now,
            findings: findings,
            protectedNote: "已自动保护进行中项目的 memory、规则配置、草稿工程、原始素材与最近活跃对话。"
        )
    }

    // MARK: 1. Claude Code Orphan Project Logs (~/.claude/projects/*)

    private func scanClaudeOrphanProjects(now: Date) -> [Finding] {
        let root = home.appending(path: ".claude/projects")
        guard CanonicalPath.isDirect(root),
              let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }

        var out: [Finding] = []
        let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
        for dir in children {
            guard CanonicalPath.isDirect(dir), isDirectory(dir) else { continue }
            let bytes = FastSizeCalculator.allocatedBytes(of: dir)
            guard bytes >= minItemBytes else { continue }
            let mod = modificationDate(of: dir)
            let decodedPath = Self.resolveClaudeProjectPath(for: dir)

            if let decodedPath, !FileManager.default.fileExists(atPath: decodedPath) {
                // The workspace may be on a disconnected drive or temporarily inaccessible.
                let projectName = URL(fileURLWithPath: decodedPath).lastPathComponent
                out.append(Finding(
                    id: dir,
                    url: dir,
                    toolID: "claude-code",
                    toolName: "Claude Code",
                    title: "未找到项目 · \(projectName)",
                    detail: "未找到原项目（\(shortHomePath(decodedPath))）。请检查权限和移动硬盘，保留历史记录与记忆。",
                    tier: .orphanProjectLog,
                    bytes: bytes,
                    modified: mod
                ))
            } else if let mod, mod < cutoff, bytes >= max(minItemBytes, 100_000_000) {
                // Active/existing project: never delete folder if it contains memory/; only flag bloated non-memory jsonl logs > 100 MB
                let memoryDir = dir.appending(path: "memory")
                if FileManager.default.fileExists(atPath: memoryDir.path) {
                    // Protect memory/ strictly: only surface individual oversized old .jsonl files
                    if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                        for file in files where file.pathExtension == "jsonl" && CanonicalPath.isDirect(file) {
                            let fBytes = FastSizeCalculator.allocatedBytes(of: file)
                            let fMod = modificationDate(of: file)
                            if fBytes >= max(minItemBytes, 50_000_000), let fMod, fMod < cutoff {
                                out.append(Finding(
                                    id: file,
                                    url: file,
                                    toolID: "claude-code",
                                    toolName: "Claude Code",
                                    title: "旧会话 · \(file.lastPathComponent)",
                                    detail: "超过 \(staleDays) 天未修改的大体积历史会话（已自动保留项目 memory）。",
                                    tier: .staleSessionOrMedia,
                                    bytes: fBytes,
                                    modified: fMod
                                ))
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    /// Resolves the original workspace path represented by a `~/.claude/projects/<encoded>` directory.
    /// Prefers reading `cwd` from a `.jsonl` session entry; falls back to decoding `-Users-...` format.
    static func resolveClaudeProjectPath(for projectDir: URL) -> String? {
        if let files = try? FileManager.default.contentsOfDirectory(at: projectDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for file in files where file.pathExtension == "jsonl" {
                if let cwd = readCwdFromJSONL(file) {
                    return cwd
                }
            }
        }
        let name = projectDir.lastPathComponent
        guard name.hasPrefix("-Users-") || name.hasPrefix("-Volumes-") else { return nil }
        return "/" + name.dropFirst().replacingOccurrences(of: "-", with: "/")
    }

    private static func readCwdFromJSONL(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { handle.closeFile() }
        let chunk = (try? handle.read(upToCount: 16_384)) ?? Data()
        guard let text = String(data: chunk, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline).prefix(10) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cwd = obj["cwd"] as? String,
                  cwd.hasPrefix("/") else { continue }
            return cwd
        }
        return nil
    }

    // MARK: 2. Codex Stale Monthly Sessions & Temp Media (~/.codex/sessions/YYYY/MM)

    private func scanCodexStaleSessions(now: Date) -> [Finding] {
        var out: [Finding] = []
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: now)
        let currentMonth = calendar.component(.month, from: now)
        let currentYM = currentYear * 12 + currentMonth

        let sessionsRoot = home.appending(path: ".codex/sessions")
        if CanonicalPath.isDirect(sessionsRoot),
           let years = try? FileManager.default.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for yearDir in years {
                guard let y = Int(yearDir.lastPathComponent), CanonicalPath.isDirect(yearDir), isDirectory(yearDir) else { continue }
                guard let months = try? FileManager.default.contentsOfDirectory(at: yearDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for monthDir in months {
                    guard let m = Int(monthDir.lastPathComponent), (1...12).contains(m), CanonicalPath.isDirect(monthDir), isDirectory(monthDir) else { continue }
                    // Always keep current month and previous month active
                    guard currentYM - (y * 12 + m) >= 2 else { continue }
                    let bytes = FastSizeCalculator.allocatedBytes(of: monthDir)
                    guard bytes >= minItemBytes else { continue }
                    out.append(Finding(
                        id: monthDir,
                        url: monthDir,
                        toolID: "codex",
                        toolName: "Codex",
                        title: "历史对话日志（\(y)年\(m)月）",
                        detail: "两个月前的历史会话记录，常含大量命令输出与截图；不影响当前配置与 Skills。",
                        tier: .staleSessionOrMedia,
                        bytes: bytes,
                        modified: modificationDate(of: monthDir)
                    ))
                }
            }
        }

        // Codex archived_sessions / tmp / images / log
        for sub in ["archived_sessions", "tmp", "images", "log"] {
            let dir = home.appending(path: ".codex/\(sub)")
            guard CanonicalPath.isDirect(dir), isDirectory(dir) else { continue }
            let bytes = FastSizeCalculator.allocatedBytes(of: dir)
            guard bytes >= minItemBytes else { continue }
            out.append(Finding(
                id: dir,
                url: dir,
                toolID: "codex",
                toolName: "Codex",
                title: sub == "archived_sessions" ? "已归档会话" : (sub == "log" ? "运行日志" : "临时生成文件（\(sub)）"),
                detail: "历史归档或临时生成媒体缓存，移至废纸篓不影响 Codex 配置与运行。",
                tier: .staleSessionOrMedia,
                bytes: bytes,
                modified: modificationDate(of: dir)
            ))
        }
        return out
    }

    // MARK: 3. Gemini / Antigravity Old Brain & Browser Sandbox (~/.gemini/antigravity)

    private func scanGeminiAntigravityStale(now: Date) -> [Finding] {
        var out: [Finding] = []
        let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
        let brainRoot = home.appending(path: ".gemini/antigravity/brain")
        if CanonicalPath.isDirect(brainRoot),
           let convs = try? FileManager.default.contentsOfDirectory(at: brainRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for convDir in convs {
                guard CanonicalPath.isDirect(convDir), isDirectory(convDir) else { continue }
                let mod = modificationDate(of: convDir)
                let bytes = FastSizeCalculator.allocatedBytes(of: convDir)
                if let mod, mod < cutoff, bytes >= max(minItemBytes, 20_000_000) {
                    out.append(Finding(
                        id: convDir,
                        url: convDir,
                        toolID: "gemini-cli",
                        toolName: "Gemini / Antigravity",
                        title: "旧会话产物（\(convDir.lastPathComponent.prefix(8))）",
                        detail: "超过 \(staleDays) 天未访问的历史会话日志、截图与中间产物。",
                        tier: .staleSessionOrMedia,
                        bytes: bytes,
                        modified: mod
                    ))
                } else {
                    let sandbox = convDir.appending(path: "browser_sandbox")
                    if CanonicalPath.isDirect(sandbox), isDirectory(sandbox) {
                        let sBytes = FastSizeCalculator.allocatedBytes(of: sandbox)
                        if sBytes >= max(minItemBytes, 20_000_000), let sMod = modificationDate(of: sandbox), sMod < now.addingTimeInterval(-7 * 86_400) {
                            out.append(Finding(
                                id: sandbox,
                                url: sandbox,
                                toolID: "gemini-cli",
                                toolName: "Gemini / Antigravity",
                                title: "浏览器临时截图缓存",
                                detail: "7 天前的浏览器自动化沙箱缓存，不影响对话记录与产物。",
                                tier: .staleSessionOrMedia,
                                bytes: sBytes,
                                modified: sMod
                            ))
                        }
                    }
                }
            }
        }
        return out
    }

    // MARK: 4. VS Code / Cursor / Windsurf / Trae Orphan workspaceStorage

    private func scanEditorOrphanWorkspaces() -> [Finding] {
        let editors: [(toolID: String, name: String, supportFolder: String)] = [
            ("cursor", "Cursor", "Cursor"),
            ("windsurf", "Windsurf", "Windsurf"),
            ("trae", "Trae", "Trae"),
            ("trae", "Trae", "Trae CN"),
            ("qoder", "Qoder", "Qoder"),
            ("kiro", "Kiro", "Kiro"),
            ("vscode", "VS Code", "Code")
        ]
        var out: [Finding] = []
        let fm = FileManager.default
        for ed in editors {
            let wsRoot = home.appending(path: "Library/Application Support/\(ed.supportFolder)/User/workspaceStorage")
            guard CanonicalPath.isDirect(wsRoot),
                  let dirs = try? fm.contentsOfDirectory(at: wsRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for dir in dirs where CanonicalPath.isDirect(dir) && isDirectory(dir) {
                let wsFile = dir.appending(path: "workspace.json")
                guard let data = try? Data(contentsOf: wsFile),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawFolder = json["folder"] as? String,
                      let folderURL = URL(string: rawFolder),
                      folderURL.isFileURL else { continue }
                let folderPath = folderURL.path
                // Only flag as orphan when the original workspace folder is genuinely gone on disk (skip unmounted /Volumes/)
                guard !folderPath.hasPrefix("/Volumes/"), !fm.fileExists(atPath: folderPath) else { continue }
                let bytes = FastSizeCalculator.allocatedBytes(of: dir)
                guard bytes >= minItemBytes else { continue }
                out.append(Finding(
                    id: dir,
                    url: dir,
                    toolID: ed.toolID,
                    toolName: ed.name,
                    title: "未找到工作区 · \(folderURL.lastPathComponent)",
                    detail: "未找到原项目（\(shortHomePath(folderPath))）。请在 \(ed.name) 中核对工作区。",
                    tier: .orphanProjectLog,
                    bytes: bytes,
                    modified: modificationDate(of: dir)
                ))
            }
        }
        return out
    }

    // MARK: 5. Per-Model Hugging Face & LM Studio Models

    private func scanHuggingFaceModels() -> [Finding] {
        let hub = home.appending(path: ".cache/huggingface/hub")
        guard CanonicalPath.isDirect(hub),
              let children = try? FileManager.default.contentsOfDirectory(at: hub, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var out: [Finding] = []
        for dir in children {
            let name = dir.lastPathComponent
            guard name.hasPrefix("models--"), CanonicalPath.isDirect(dir), isDirectory(dir) else { continue }
            let bytes = FastSizeCalculator.allocatedBytes(of: dir)
            guard bytes >= minItemBytes else { continue }
            let display = name.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            out.append(Finding(
                id: dir,
                url: dir,
                toolID: "huggingface",
                toolName: "Hugging Face",
                title: String(display),
                detail: "本地缓存的模型权重，不再使用时可移至废纸篓，需要时可重新下载。",
                tier: .localModel,
                bytes: bytes,
                modified: modificationDate(of: dir)
            ))
        }
        return out
    }

    private func scanLMStudioModels() -> [Finding] {
        let root = home.appending(path: ".lmstudio/models")
        guard CanonicalPath.isDirect(root),
              let publishers = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var out: [Finding] = []
        for pub in publishers where CanonicalPath.isDirect(pub) && isDirectory(pub) {
            guard let models = try? FileManager.default.contentsOfDirectory(at: pub, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for modelDir in models where CanonicalPath.isDirect(modelDir) && isDirectory(modelDir) {
                let bytes = FastSizeCalculator.allocatedBytes(of: modelDir)
                guard bytes >= minItemBytes else { continue }
                out.append(Finding(
                    id: modelDir,
                    url: modelDir,
                    toolID: "lmstudio",
                    toolName: "LM Studio",
                    title: "\(pub.lastPathComponent)/\(modelDir.lastPathComponent)",
                    detail: "LM Studio 本地模型权重，移至废纸篓可立即腾出大空间，需要时可重新下载。",
                    tier: .localModel,
                    bytes: bytes,
                    modified: modificationDate(of: modelDir)
                ))
            }
        }
        return out
    }

    // MARK: 6. Video Editing Render Caches (Final Cut Pro Render Files & DaVinci Resolve CacheClip)

    private func scanVideoRenderCaches() -> [Finding] {
        var out: [Finding] = []
        let fm = FileManager.default
        let movies = home.appending(path: "Movies")
        // Extra libraries come from the disk or folder the user has already chosen to scan.
        let defaults = CanonicalPath.isDirect(movies)
            ? (try? fm.contentsOfDirectory(at: movies, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            : []
        let libraries = Set((defaults + finalCutLibraries).filter {
            $0.pathExtension.lowercased() == "fcpbundle" && CanonicalPath.isDirect($0) && isDirectory($0)
        }.map { CanonicalPath.url($0) })
        for lib in libraries {
            if let events = try? fm.contentsOfDirectory(at: lib, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for event in events where CanonicalPath.isDirect(event) && isDirectory(event) {
                    let renderDir = event.appending(path: "Render Files")
                    guard CanonicalPath.isDirect(renderDir), isDirectory(renderDir) else { continue }
                    let bytes = FastSizeCalculator.allocatedBytes(of: renderDir)
                    guard bytes >= minItemBytes else { continue }
                    out.append(Finding(
                        id: renderDir,
                        url: renderDir,
                        toolID: "fcp",
                        toolName: "Final Cut Pro",
                        title: "渲染文件 · \(lib.deletingPathExtension().lastPathComponent) / \(event.lastPathComponent)",
                        detail: "仅显示占用，请在 Final Cut Pro 中处理。",
                        tier: .videoRenderCache,
                        bytes: bytes,
                        modified: modificationDate(of: renderDir)
                    ))
                }
            }
        }

        // DaVinci Resolve default CacheClip / OptimizedMedia / ProxyMedia under ~/Movies
        for folderName in ["CacheClip", "OptimizedMedia", "ProxyMedia"] {
            let dir = movies.appending(path: folderName)
            guard CanonicalPath.isDirect(dir), isDirectory(dir) else { continue }
            let bytes = FastSizeCalculator.allocatedBytes(of: dir)
            guard bytes >= minItemBytes else { continue }
            out.append(Finding(
                id: dir,
                url: dir,
                toolID: "resolve",
                toolName: "DaVinci Resolve",
                title: "达芬奇 \(folderName)",
                detail: "仅显示占用，请在达芬奇中处理。",
                tier: .videoRenderCache,
                bytes: bytes,
                modified: modificationDate(of: dir)
            ))
        }
        return out
    }

    // MARK: 7. Playwright Old Browser Versions (Keep Newest per Engine)

    private func scanPlaywrightOldBrowsers() -> [Finding] {
        let root = home.appending(path: "Library/Caches/ms-playwright")
        guard CanonicalPath.isDirect(root),
              let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var grouped: [String: [(version: Int, url: URL)]] = [:]
        for dir in dirs where CanonicalPath.isDirect(dir) && isDirectory(dir) {
            let name = dir.lastPathComponent
            guard let dash = name.lastIndex(of: "-"),
                  let ver = Int(name[name.index(after: dash)...]) else { continue }
            let engine = String(name[..<dash])
            grouped[engine, default: []].append((ver, dir))
        }
        var out: [Finding] = []
        for (engine, versions) in grouped where versions.count > 1 {
            let sorted = versions.sorted { $0.version > $1.version }
            // Keep the newest version; surface older ones
            for old in sorted.dropFirst() {
                let bytes = FastSizeCalculator.allocatedBytes(of: old.url)
                guard bytes >= minItemBytes else { continue }
                out.append(Finding(
                    id: old.url,
                    url: old.url,
                    toolID: "playwright",
                    toolName: "Playwright",
                    title: "旧版测试浏览器 · \(old.url.lastPathComponent)",
                    detail: "已保留最新 \(engine) 版本，此旧版浏览器内核可放心移至废纸篓。",
                    tier: .staleUpdaterOrCloud,
                    bytes: bytes,
                    modified: modificationDate(of: old.url)
                ))
            }
        }
        return out
    }

    // MARK: 8. Stale App Updaters (> 7 days) + Telegram Cloud Media + Google Drive Cache

    private func scanStaleUpdatersAndCloudCaches(now: Date) -> [Finding] {
        var out: [Finding] = []
        let fm = FileManager.default
        let updaterCutoff = now.addingTimeInterval(-7 * 86_400)

        // 8a) Stale Sparkle / Electron updaters (> 7 days old)
        let cachesRoot = home.appending(path: "Library/Caches")
        if CanonicalPath.isDirect(cachesRoot),
           let children = try? fm.contentsOfDirectory(at: cachesRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for dir in children where CanonicalPath.isDirect(dir) && isDirectory(dir) {
                let name = dir.lastPathComponent
                if name.hasSuffix("-updater") || name.hasSuffix(".ShipIt") {
                    if let mod = modificationDate(of: dir), mod < updaterCutoff {
                        let bytes = FastSizeCalculator.allocatedBytes(of: dir)
                        if bytes >= minItemBytes {
                            out.append(Finding(
                                id: dir,
                                url: dir,
                                toolID: "updater",
                                toolName: "软件更新包",
                                title: "过期更新包 · \(name)",
                                detail: "超过 7 天未变动的软件更新暂存包，仅显示占用，请在原应用中核对。",
                                tier: .staleUpdaterOrCloud,
                                bytes: bytes,
                                modified: mod
                            ))
                        }
                    }
                } else {
                    let sparkle = dir.appending(path: "org.sparkle-project.Sparkle")
                    if CanonicalPath.isDirect(sparkle), isDirectory(sparkle),
                       let mod = modificationDate(of: sparkle), mod < updaterCutoff {
                        let bytes = FastSizeCalculator.allocatedBytes(of: sparkle)
                        if bytes >= minItemBytes {
                            out.append(Finding(
                                id: sparkle,
                                url: sparkle,
                                toolID: "updater",
                                toolName: "软件更新包",
                                title: "过期 Sparkle 更新包 · \(name)",
                                detail: "超过 7 天的 Sparkle 更新暂存包，仅显示占用，请在原应用中核对。",
                                tier: .staleUpdaterOrCloud,
                                bytes: bytes,
                                modified: mod
                            ))
                        }
                    }
                }
            }
        }

        // 8b) Telegram cloud media cache (re-downloads from Telegram servers on demand)
        let tgRoot = home.appending(path: "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram")
        if CanonicalPath.isDirect(tgRoot),
           let accounts = try? fm.contentsOfDirectory(at: tgRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for acc in accounts where acc.lastPathComponent.hasPrefix("account-") && CanonicalPath.isDirect(acc) {
                let media = acc.appending(path: "postbox/media")
                guard CanonicalPath.isDirect(media), isDirectory(media) else { continue }
                let bytes = FastSizeCalculator.allocatedBytes(of: media)
                guard bytes >= minItemBytes else { continue }
                out.append(Finding(
                    id: media,
                    url: media,
                    toolID: "telegram",
                    toolName: "Telegram",
                    title: "Telegram 云端媒体缓存",
                    detail: "无法确认媒体是否仍可下载，请在 Telegram 中管理缓存。",
                    tier: .staleUpdaterOrCloud,
                    bytes: bytes,
                    modified: modificationDate(of: media)
                ))
            }
        }

        // 8c) Google Drive DriveFS content_cache
        let driveRoot = home.appending(path: "Library/Application Support/Google/DriveFS")
        if CanonicalPath.isDirect(driveRoot),
           let profiles = try? fm.contentsOfDirectory(at: driveRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for profile in profiles where CanonicalPath.isDirect(profile) && isDirectory(profile) {
                let cache = profile.appending(path: "content_cache")
                guard CanonicalPath.isDirect(cache), isDirectory(cache) else { continue }
                let bytes = FastSizeCalculator.allocatedBytes(of: cache)
                guard bytes >= minItemBytes else { continue }
                out.append(Finding(
                    id: cache,
                    url: cache,
                    toolID: "gdrive",
                    toolName: "Google Drive",
                    title: "Google Drive 离线内容缓存",
                    detail: "尚未核对同步状态，请在 Google Drive 中管理离线文件。",
                    tier: .staleUpdaterOrCloud,
                    bytes: bytes,
                    modified: modificationDate(of: cache)
                ))
            }
        }

        return out
    }

    // MARK: Safe Reversible Trash Action

    /// Validates the URL stays strictly inside one of the allowlisted subtrees before moving to Trash.
    func trashFindings(_ findings: [Finding], excluding ignored: Set<String> = []) -> (movedCount: Int, movedBytes: Int64, failedCount: Int) {
        let allowedPrefixes = [
            home.appending(path: ".claude/projects/").path,
            home.appending(path: ".codex/sessions/").path,
            home.appending(path: ".codex/archived_sessions").path,
            home.appending(path: ".codex/tmp").path,
            home.appending(path: ".codex/images").path,
            home.appending(path: ".codex/log").path,
            home.appending(path: ".gemini/antigravity/brain/").path,
            home.appending(path: ".cache/huggingface/hub/models--").path,
            home.appending(path: ".lmstudio/models/").path,
            home.appending(path: "Library/Application Support/Cursor/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Windsurf/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Trae/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Trae CN/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Qoder/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Kiro/User/workspaceStorage/").path,
            home.appending(path: "Library/Application Support/Code/User/workspaceStorage/").path,
            home.appending(path: "Library/Caches/ms-playwright/").path,
            home.appending(path: "Library/Caches/").path,
            home.appending(path: "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/").path,
            home.appending(path: "Library/Application Support/Google/DriveFS/").path
        ]
        var moved = 0
        var movedBytes: Int64 = 0
        var failed = 0
        for item in findings {
            let path = CanonicalPath.url(item.url).path
            let allowed = allowedPrefixes.contains(where: { path.hasPrefix($0) })
            guard !item.reviewOnly, !CreativeApp.isReviewCache(item.url),
                  !ignored.contains(where: { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }),
                  !path.lowercased().split(separator: "/").contains(where: { $0.hasSuffix(".fcpbundle") }),
                  CanonicalPath.isDirect(item.url), allowed, !path.hasSuffix("/memory") else {
                failed += 1
                continue
            }
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                moved += 1
                movedBytes += item.bytes
            } catch {
                failed += 1
            }
        }
        return (moved, movedBytes, failed)
    }

    // MARK: Helpers

    private func isDirectory(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func shortHomePath(_ path: String) -> String {
        let prefix = home.path
        if path.hasPrefix(prefix) {
            return "~" + path.dropFirst(prefix.count)
        }
        return path
    }
}
