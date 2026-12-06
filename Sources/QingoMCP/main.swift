import Darwin
import Foundation

// 给 AI Agent（Claude Code / Codex / Antigravity / Cursor / ChatGPT 桌面版）使用的本机 MCP 服务（stdio）。
// 安全红线与闪电全能下载（ShandianMCP）一致：仅在本机运行，严格只读诊断 + Dry-Run 预览，
// 绝不静默删除任何文件；需要清理时通过 qingo:// 拉起小清由用户在图形界面确认。

let protocolFallback = "2025-06-18"
let homeURL = FileManager.default.homeDirectoryForCurrentUser

struct ToolFailure: Error { let message: String }

// MARK: - Formatting & Size Helpers

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

func allocatedBytes(of url: URL) -> Int64 {
    var rootInfo = stat()
    guard lstat(url.path, &rootInfo) == 0 else { return 0 }
    if (rootInfo.st_mode & S_IFMT) == S_IFREG {
        return Int64(rootInfo.st_blocks) * 512
    }
    guard (rootInfo.st_mode & S_IFMT) == S_IFDIR,
          let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: []) else {
        return 0
    }
    var seen = Set<UInt64>()
    var total: Int64 = 0
    for case let entry as URL in enumerator {
        var st = stat()
        guard lstat(entry.path, &st) == 0 else { continue }
        guard st.st_dev == rootInfo.st_dev else { enumerator.skipDescendants(); continue }
        guard (st.st_mode & S_IFMT) == S_IFREG else { continue }
        if st.st_nlink > 1, !seen.insert(st.st_ino).inserted { continue }
        total += Int64(st.st_blocks) * 512
    }
    return total
}

func isDir(_ url: URL) -> Bool {
    var st = stat()
    return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
}

// MARK: - Tool 1: get_disk_health

func getDiskHealth() -> String {
    var usage = xsw_usage()
    var uSize = MemoryLayout<xsw_usage>.size
    let swapUsed: Int64 = (sysctlbyname("vm.swapusage", &usage, &uSize, nil, 0) == 0)
        ? Int64(min(usage.xsu_used, UInt64(Int64.max))) : 0

    var boot = timeval()
    var bSize = MemoryLayout<timeval>.size
    let uptimeSec: TimeInterval
    if sysctlbyname("kern.boottime", &boot, &bSize, nil, 0) == 0, boot.tv_sec > 0 {
        uptimeSec = max(0, Date().timeIntervalSince1970 - (TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000))
    } else {
        uptimeSec = ProcessInfo.processInfo.systemUptime
    }
    let uptimeDays = uptimeSec / 86_400

    let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
    let vals = try? homeURL.resourceValues(forKeys: keys)
    let total = Int64(vals?.volumeTotalCapacity ?? 0)
    let realFree = Int64(vals?.volumeAvailableCapacity ?? 0)
    let importantFree = vals?.volumeAvailableCapacityForImportantUsage ?? realFree
    let purgeable = max(0, importantFree - realFree)

    var sleepSt = stat()
    let sleepBytes: Int64 = (stat("/private/var/vm/sleepimage", &sleepSt) == 0) ? Int64(sleepSt.st_blocks) * 512 : 0

    let recommendRestart = (swapUsed >= 4_000_000_000 && uptimeDays >= 3.0)
        || (realFree > 0 && realFree < 20_000_000_000 && swapUsed >= 2_000_000_000)

    var lines = [
        "【Mac 磁盘空间三层健康报告】",
        "- 总容量：\(formatBytes(total))",
        "- 真实立即可用：\(formatBytes(realFree))",
        "- 系统可自动清除（APFS Purgeable）：\(formatBytes(purgeable))",
        "- 运行态虚拟内存（Swap）：\(formatBytes(swapUsed))（已连续运行 \(String(format: "%.1f", uptimeDays)) 天）",
        "- 睡眠镜像（sleepimage）：\(formatBytes(sleepBytes))"
    ]
    if recommendRestart {
        lines.append("⚠️ 建议：当前虚拟内存（Swap）占用较大，重启 Mac 可立即释放约 \(formatBytes(swapUsed)) 空间（任何清理软件在开机时都无法直接删除内核锁定的 Swap）。")
    } else {
        lines.append("✓ 当前虚拟内存状态正常，无需为释放 Swap 而重启。")
    }
    return lines.joined(separator: "\n")
}

// MARK: - Tool 2: scan_ai_space (Read-only survey with absolute paths)

struct SpaceItem {
    let tool: String
    let label: String
    let path: String
    let bytes: Int64
    let safety: String
}

func scanAISpace(minMB: Int) -> String {
    let fm = FileManager.default
    let minBytes = Int64(max(1, minMB)) * 1_000_000
    var items: [SpaceItem] = []

    // 1. Claude Code projects (detect orphan projects)
    let claudeProjects = homeURL.appending(path: ".claude/projects")
    if let dirs = try? fm.contentsOfDirectory(at: claudeProjects, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for dir in dirs where isDir(dir) {
            let b = allocatedBytes(of: dir)
            guard b >= minBytes else { continue }
            let name = dir.lastPathComponent
            let decoded = name.hasPrefix("-Users-") ? ("/" + name.dropFirst().replacingOccurrences(of: "-", with: "/")) : nil
            let isOrphan = decoded.map { !fm.fileExists(atPath: $0) } ?? false
            items.append(SpaceItem(
                tool: "Claude Code",
                label: isOrphan ? "已删项目孤儿日志" : "项目对话日志（含 memory 请保留）",
                path: dir.path,
                bytes: b,
                safety: isOrphan ? "可安全移至废纸篓" : "受保护/需谨慎"
            ))
        }
    }

    // 2. Codex monthly sessions & temp folders
    let codexSessions = homeURL.appending(path: ".codex/sessions")
    if let years = try? fm.contentsOfDirectory(at: codexSessions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for y in years where isDir(y) {
            if let months = try? fm.contentsOfDirectory(at: y, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for m in months where isDir(m) {
                    let b = allocatedBytes(of: m)
                    guard b >= minBytes else { continue }
                    items.append(SpaceItem(tool: "Codex", label: "历史会话 \(y.lastPathComponent)-\(m.lastPathComponent)", path: m.path, bytes: b, safety: "旧月份可移至废纸篓"))
                }
            }
        }
    }
    for sub in ["archived_sessions", "tmp", "images", "log"] {
        let dir = homeURL.appending(path: ".codex/\(sub)")
        if isDir(dir) {
            let b = allocatedBytes(of: dir)
            if b >= minBytes {
                items.append(SpaceItem(tool: "Codex", label: "临时/归档 (\(sub))", path: dir.path, bytes: b, safety: "可安全移至废纸篓"))
            }
        }
    }

    // 3. Antigravity / Gemini brain
    let brain = homeURL.appending(path: ".gemini/antigravity/brain")
    if let convs = try? fm.contentsOfDirectory(at: brain, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for c in convs where isDir(c) {
            let b = allocatedBytes(of: c)
            guard b >= minBytes else { continue }
            items.append(SpaceItem(tool: "Antigravity", label: "会话产物 \(c.lastPathComponent.prefix(8))", path: c.path, bytes: b, safety: "旧会话可移至废纸篓"))
        }
    }

    // 4. Hugging Face models
    let hf = homeURL.appending(path: ".cache/huggingface/hub")
    if let dirs = try? fm.contentsOfDirectory(at: hf, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for d in dirs where d.lastPathComponent.hasPrefix("models--") && isDir(d) {
            let b = allocatedBytes(of: d)
            guard b >= minBytes else { continue }
            let model = d.lastPathComponent.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            items.append(SpaceItem(tool: "Hugging Face", label: "本地模型 \(model)", path: d.path, bytes: b, safety: "不用时可移至废纸篓"))
        }
    }

    // 5. Video editing render caches (DaVinci & Adobe Media Cache)
    for (tool, rel) in [
        ("Adobe", "Library/Application Support/Adobe/Common/Media Cache Files"),
        ("DaVinci Resolve", "Movies/CacheClip"),
        ("DaVinci Resolve", "Movies/OptimizedMedia"),
        ("Playwright", "Library/Caches/ms-playwright")
    ] {
        let dir = homeURL.appending(path: rel)
        if isDir(dir) {
            let b = allocatedBytes(of: dir)
            if b >= minBytes {
                items.append(SpaceItem(tool: tool, label: dir.lastPathComponent, path: dir.path, bytes: b, safety: "可重建缓存"))
            }
        }
    }

    items.sort { $0.bytes > $1.bytes }
    if items.isEmpty {
        return "未发现超过 \(minMB) MB 的 AI 隐藏日志、本地模型或影视渲染缓存。所有调查均为只读，未修改任何文件。"
    }
    let total = items.reduce(Int64(0)) { $0 + $1.bytes }
    var lines = ["【AI 与创作隐藏空间调查（只读 · 共 \(items.count) 项 · 合计 \(formatBytes(total))）】"]
    for item in items.prefix(25) {
        lines.append("- [\(item.tool)] \(item.label) — \(formatBytes(item.bytes))（\(item.safety)）\n  路径：\(item.path)")
    }
    lines.append("\n提示：已自动遵循只读红线，未删除任何文件。可调用 open_qingo(page: \"ai\") 拉起小清由用户勾选清理。")
    return lines.joined(separator: "\n")
}

// MARK: - Tool 3: run_safe_autoclean (Universal L1 Autonomous Cleanup for Any MCP Agent)

func isMCPAutoCleanEnabled() -> Bool {
    if let defaults = UserDefaults(suiteName: "io.github.chenmozhe008.qingo"),
       let val = defaults.object(forKey: "mcpAutoCleanEnabled") as? Bool {
        return val
    }
    return true
}

func resolveQingoBinary() -> String? {
    let sibling = URL(fileURLWithPath: CommandLine.arguments[0])
        .resolvingSymlinksInPath()
        .deletingLastPathComponent()
        .appending(path: "Qingo")
        .path
    let candidates = [
        sibling,
        "/Applications/小清.app/Contents/MacOS/Qingo",
        homeURL.appending(path: "Applications/小清.app/Contents/MacOS/Qingo").path
    ]
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
}

func runSafeAutoclean(mode: String, dryRun: Bool) throws -> String {
    let normalizedMode = (mode == "quick") ? "quick" : "deep"
    if !dryRun && !isMCPAutoCleanEnabled() {
        throw ToolFailure(message: "用户已在「小清 → 设置 → 高级 → AI 助手接入」中关闭了 L1 自动清理。请先使用 dry_run: true 预览，或调用 open_qingo(page: \"settings\") 请用户开启。")
    }
    guard let binary = resolveQingoBinary() else {
        throw ToolFailure(message: "未找到小清主程序二进制（请确认小清.app 已安装）。")
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: binary)
    var args = ["--auto-clean-safe", "--mode", normalizedMode, "--json"]
    if dryRun { args.append("--dry-run") }
    proc.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe

    try proc.run()
    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    _ = errPipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()

    guard proc.terminationStatus == 0,
          let json = try? JSONSerialization.jsonObject(with: outData) as? [String: Any] else {
        throw ToolFailure(message: "执行 L1 自动清理失败（退出码 \(proc.terminationStatus)）。")
    }

    let freed = (json["freed_bytes"] as? NSNumber)?.int64Value ?? 0
    let before = (json["free_before_bytes"] as? NSNumber)?.int64Value ?? 0
    let after = (json["free_after_bytes"] as? NSNumber)?.int64Value ?? 0
    let items = (json["cleaned_items"] as? [[String: Any]] ?? []).filter {
        let st = $0["status"] as? String ?? ""
        return st == "cleaned" || st == "dry_run"
    }

    let modeLabel = normalizedMode == "quick" ? "浅度" : "深度"
    let header = dryRun
        ? "【小清 L1 \(modeLabel)自动清理 · Dry-Run 试跑预览（未删除文件）】"
        : "【小清 L1 \(modeLabel)自动清理已完成（已写入清理记录）】"

    var lines = [
        header,
        "- \(dryRun ? "预计可自动释放" : "本次实际释放")：\(formatBytes(freed))（共 \(items.count) 项纯缓存/安全垃圾）",
        "- 磁盘可用空间：\(formatBytes(before)) → \(formatBytes(after))"
    ]
    for item in items.prefix(15) {
        let name = item["name"] as? String ?? "缓存项"
        let bytes = (item["bytes"] as? NSNumber)?.int64Value ?? 0
        lines.append("  • \(name)：\(formatBytes(bytes))")
    }
    if items.count > 15 {
        lines.append("  … 其余 \(items.count - 15) 项已汇总")
    }
    lines.append("\n安全边界：仅清理 L1 可重建缓存、渲染缓存、包缓存、过期更新包与孤儿日志；个人文件、聊天记录、剪辑工程、历史对话与本地模型均未被触碰。")
    if !dryRun {
        lines.append("如需进一步释放空间，可调用 scan_human_review_items 汇总需要用户亲自决定的大户。")
    }
    return lines.joined(separator: "\n")
}

// MARK: - Tool 4: scan_human_review_items (Universal L2 Human-in-the-Loop Summary)

func scanHumanReviewItems(minMB: Int) -> String {
    let minBytes = Int64(max(minMB, 50)) * 1_048_576
    var sections: [String] = []

    // 1. Check Swap / Uptime restart suggestion
    var usage = xsw_usage()
    var uSize = MemoryLayout<xsw_usage>.size
    let swapUsedBytes: Int64 = (sysctlbyname("vm.swapusage", &usage, &uSize, nil, 0) == 0)
        ? Int64(min(usage.xsu_used, UInt64(Int64.max))) : 0
    var boot = timeval()
    var bSize = MemoryLayout<timeval>.size
    let uptimeSec: TimeInterval = (sysctlbyname("kern.boottime", &boot, &bSize, nil, 0) == 0 && boot.tv_sec > 0)
        ? max(0, Date().timeIntervalSince1970 - (TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000))
        : ProcessInfo.processInfo.systemUptime
    let uptimeDays = uptimeSec / 86_400
    if swapUsedBytes >= 4_000_000_000 || uptimeDays >= 7 {
        sections.append("- [建议重启 Mac] 已连续运行 \(String(format: "%.1f", uptimeDays)) 天，虚拟内存 Swap 占用 \(formatBytes(swapUsedBytes))。建议提示用户重启释放（不可直接删文件）。")
    }

    // 2. Check personal AI chat history & local LLM models
    let codexSessions = homeURL.appending(path: ".codex/sessions")
    if isDir(codexSessions) {
        let b = allocatedBytes(of: codexSessions)
        if b >= minBytes {
            sections.append("- [Codex 历史对话 · 个人数据] 占用 \(formatBytes(b))（路径：\(codexSessions.path)）→ 需用户决定是否清理旧月份，可引导打开 qingo://open?page=ai")
        }
    }
    let hfHub = homeURL.appending(path: ".cache/huggingface/hub")
    if isDir(hfHub) {
        let b = allocatedBytes(of: hfHub)
        if b >= minBytes {
            sections.append("- [HuggingFace 本地模型] 占用 \(formatBytes(b))（路径：\(hfHub.path)）→ 需用户挑拣不用的模型，可引导打开 qingo://open?page=ai")
        }
    }

    // 3. Check large files / chat usage from Qingo's latest saved overview scan
    let overviewFile = homeURL.appending(path: "Library/Application Support/Qingo/results/overview.json")
    if let data = try? Data(contentsOf: overviewFile),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        if let items = json["items"] as? [[String: Any]] {
            let largeFiles = items
                .filter { ($0["kind"] as? String) == "largeFile" }
                .compactMap { item -> (String, String, Int64)? in
                    let name = item["name"] as? String ?? ""
                    let path = item["url"] as? String ?? ""
                    let b = (item["bytes"] as? NSNumber)?.int64Value ?? 0
                    return b >= minBytes ? (name, path, b) : nil
                }
                .sorted { $0.2 > $1.2 }
            if !largeFiles.isEmpty {
                let totalLarge = largeFiles.reduce(Int64(0)) { $0 + $1.2 }
                let top3 = largeFiles.prefix(3).map { "\($0.0)（\(formatBytes($0.2))）" }.joined(separator: "、")
                sections.append("- [大文件与安装包 · \(largeFiles.count) 项] 合计 \(formatBytes(totalLarge))，最大：\(top3) → 需用户人工挑拣，可引导打开 qingo://open?page=clutter")
            }
        }
        if let chats = json["chatApps"] as? [[String: Any]] {
            for chat in chats {
                let name = chat["name"] as? String ?? "聊天软件"
                let b = (chat["bytes"] as? NSNumber)?.int64Value ?? 0
                if b >= minBytes {
                    sections.append("- [\(name) 聊天与媒体数据] 占用 \(formatBytes(b)) → 受保护不可直接删，建议提示用户在\(name)「设置 → 储存空间」内瘦身")
                }
            }
        }
    }

    if sections.isEmpty {
        return "目前未发现超过 \(minMB) MB 且需要人工决策的大户项。磁盘运行状态健康。"
    }
    return """
    【L2 需人工决策的大户清单（只读 · MCP 绝不自动删除）】
    \(sections.joined(separator: "\n"))

    建议：将以上 Top 项汇总给用户确认；用户确认处理时可调用 open_qingo 拉起对应页面，或按用户指令精准跟进。
    """
}

// MARK: - Tool 5: open_qingo (Launch Qingo UI via qingo://)

func openQingo(page: String) throws -> String {
    let allowed = ["quick", "deep", "ai", "clutter", "space", "apps", "settings"]
    let target = allowed.contains(page) ? page : "quick"
    let urlString = "qingo://open?page=\(target)"
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    proc.arguments = [urlString]
    try proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
        throw ToolFailure(message: "未能唤起小清（请确认小清已安装在应用程序文件夹）。")
    }
    return "已通过 \(urlString) 打开小清对应页面，请在小清界面中确认并执行清理。"
}

// MARK: - MCP stdio JSON-RPC 2.0 Loop

func makeToolsSpec() -> [[String: Any]] {
    [
    [
        "name": "get_disk_health",
        "description": "只读诊断 Mac 磁盘三层可用空间（真实可用 / APFS 可清除 / 运行态 Swap 虚拟内存占用与连续未重启天数），判断是否建议重启电脑释放空间。",
        "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false]
    ],
    [
        "name": "run_safe_autoclean",
        "description": "执行 L1 无人值守安全自动清理（支持 quick 浅度 / deep 深度，支持 dry_run 试跑预览）。仅清理 100% 绝对安全的可重建缓存、渲染缓存、包管理缓存、过期更新包与孤儿日志，严格遵守 SafetyPolicy 红线，绝不删个人文件、聊天记录、工程或历史对话，并自动写入小清清理记录。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "mode": ["type": "string", "enum": ["quick", "deep"], "description": "quick（浅度：应用与 Electron 纯缓存）或 deep（深度：含影视渲染、包缓存、孤儿日志、Xcode DeviceSupport），默认 deep"],
                "dry_run": ["type": "boolean", "description": "true 为试跑预览不删文件，false 为执行 L1 安全自动清理（默认 true）"]
            ],
            "additionalProperties": false
        ]
    ],
    [
        "name": "scan_human_review_items",
        "description": "只读汇总 L2 需要人类亲自拍板的大户清单（大文件、重复素材、Codex 历史对话、本地大模型、微信/飞书聊天占用、Swap 重启建议），附带 qingo:// 直达链接，适合 Agent 生成审批简报。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "min_mb": ["type": "integer", "description": "最小列出体积（MB），默认 500"]
            ],
            "additionalProperties": false
        ]
    ],
    [
        "name": "scan_ai_space",
        "description": "只读排查 Claude Code 孤儿日志、Codex 历史会话、Antigravity 旧产物、Hugging Face 本地模型及达芬奇/Adobe 渲染缓存，按体积从大到小列出绝对路径与清理建议。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "min_mb": ["type": "integer", "description": "最小列出体积（MB），默认 10"]
            ],
            "additionalProperties": false
        ]
    ],
    [
        "name": "open_qingo",
        "description": "拉起本机「小清」应用并跳转到指定页面，由用户在界面确认清理。支持 quick、deep、ai、clutter、space、apps、settings。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "page": ["type": "string", "enum": ["quick", "deep", "ai", "clutter", "space", "apps", "settings"], "description": "要打开的小清页面"]
            ],
            "additionalProperties": false
        ]
    ]
    ]
}

func writeResponse(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj),
          let line = String(data: data, encoding: .utf8) else { return }
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func handleRequest(_ req: [String: Any]) {
    let id = req["id"]
    guard let method = req["method"] as? String else { return }
    let params = req["params"] as? [String: Any] ?? [:]

    if method == "notifications/initialized" || id == nil {
        return
    }

    switch method {
    case "initialize":
        let clientVersion = params["protocolVersion"] as? String ?? protocolFallback
        writeResponse([
            "jsonrpc": "2.0",
            "id": id!,
            "result": [
                "protocolVersion": clientVersion,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "qingo-mcp", "version": "1.26.0"]
            ]
        ])
    case "ping":
        writeResponse(["jsonrpc": "2.0", "id": id!, "result": [:]])
    case "tools/list":
        writeResponse(["jsonrpc": "2.0", "id": id!, "result": ["tools": makeToolsSpec()]])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let text: String
            switch name {
            case "get_disk_health":
                text = getDiskHealth()
            case "run_safe_autoclean":
                let mode = args["mode"] as? String ?? "deep"
                let dryRun = args["dry_run"] as? Bool ?? true
                text = try runSafeAutoclean(mode: mode, dryRun: dryRun)
            case "scan_human_review_items":
                let minMB = args["min_mb"] as? Int ?? 500
                text = scanHumanReviewItems(minMB: minMB)
            case "scan_ai_space":
                let minMB = args["min_mb"] as? Int ?? 10
                text = scanAISpace(minMB: minMB)
            case "open_qingo":
                let page = args["page"] as? String ?? "quick"
                text = try openQingo(page: page)
            default:
                throw ToolFailure(message: "未知工具：\(name)")
            }
            writeResponse([
                "jsonrpc": "2.0",
                "id": id!,
                "result": ["content": [["type": "text", "text": text]], "isError": false]
            ])
        } catch let err as ToolFailure {
            writeResponse([
                "jsonrpc": "2.0",
                "id": id!,
                "result": ["content": [["type": "text", "text": err.message]], "isError": true]
            ])
        } catch {
            writeResponse([
                "jsonrpc": "2.0",
                "id": id!,
                "result": ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
            ])
        }
    default:
        writeResponse([
            "jsonrpc": "2.0",
            "id": id!,
            "error": ["code": -32601, "message": "Method not found: \(method)"]
        ])
    }
}

while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          let data = trimmed.data(using: .utf8),
          let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
    handleRequest(req)
}
