import Darwin
import Foundation

import QingoContracts

// Read-only unless the installed host explicitly enables MCP cache cleanup and callers specify scope.
let protocolFallback = "2025-06-18"
let homeURL = ProcessInfo.processInfo.environment["QINGO_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.homeDirectoryForCurrentUser
let serverVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.26.13"

struct ToolFailure: Error { let message: String }

// MARK: - Formatting & Size Helpers

func formatBytes(_ bytes: Int64) -> String {
    bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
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
        lines.append("⚠️ 建议：当前虚拟内存（Swap）占用较大，保存工作后可考虑重启，实际可用空间以重启后为准（任何清理软件在开机时都无法直接删除内核锁定的 Swap）。")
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
    let minBytes = Int64(min(1_000_000_000,max(1, minMB))) * 1_000_000
    var items: [SpaceItem] = []

    // 1. Claude Code projects (detect orphan projects)
    let claudeProjects = homeURL.appending(path: ".claude/projects")
    if let dirs = try? fm.contentsOfDirectory(at: claudeProjects, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for dir in dirs where isDir(dir) {
            let b = allocatedBytes(of: dir)
            guard b >= minBytes else { continue }
            items.append(SpaceItem(
                tool: "Claude Code",
                label: "项目对话日志与记忆",
                path: dir.path,
                bytes: b,
                safety: "项目可能改名或位于离线磁盘，请保留"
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
                    items.append(SpaceItem(tool: "Codex", label: "历史会话 \(y.lastPathComponent)-\(m.lastPathComponent)", path: m.path, bytes: b, safety: "个人记录，需在原应用核对"))
                }
            }
        }
    }
    for sub in ["archived_sessions", "tmp", "images", "log"] {
        let dir = homeURL.appending(path: ".codex/\(sub)")
        if isDir(dir) {
            let b = allocatedBytes(of: dir)
            if b >= minBytes {
                items.append(SpaceItem(tool: "Codex", label: "临时/归档 (\(sub))", path: dir.path, bytes: b, safety: "可能包含个人资料，请先核对"))
            }
        }
    }

    // 3. Antigravity / Gemini brain
    let brain = homeURL.appending(path: ".gemini/antigravity/brain")
    if let convs = try? fm.contentsOfDirectory(at: brain, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for c in convs where isDir(c) {
            let b = allocatedBytes(of: c)
            guard b >= minBytes else { continue }
            items.append(SpaceItem(tool: "Antigravity", label: "会话产物 \(c.lastPathComponent.prefix(8))", path: c.path, bytes: b, safety: "会话产物，请确认备份"))
        }
    }

    // 4. Hugging Face models
    let hf = homeURL.appending(path: ".cache/huggingface/hub")
    if let dirs = try? fm.contentsOfDirectory(at: hf, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for d in dirs where d.lastPathComponent.hasPrefix("models--") && isDir(d) {
            let b = allocatedBytes(of: d)
            guard b >= minBytes else { continue }
            let model = d.lastPathComponent.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            items.append(SpaceItem(tool: "Hugging Face", label: "本地模型 \(model)", path: d.path, bytes: b, safety: "共享模型，请在原工具管理"))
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
                items.append(SpaceItem(tool: tool, label: dir.lastPathComponent, path: dir.path, bytes: b, safety: "请在原软件核对是否仍在使用"))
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
    guard ProcessInfo.processInfo.environment["QINGO_HOME"] == nil else { return false }
    let hostID = "io.github.chenmozhe008.qingo"
    // Do not construct a suite with our own identifier; macOS rejects that initializer.
    // Choose exactly one domain. Missing or malformed values must never fall back to another.
    let defaults: UserDefaults? = Bundle.main.bundleIdentifier == hostID
        ? .standard : UserDefaults(suiteName: hostID)
    guard let stored = defaults?.object(forKey: "mcpAutoCleanEnabled") as? NSNumber,
          CFGetTypeID(stored) == CFBooleanGetTypeID() else { return false }
    return stored.boolValue
}

func resolveQingoBinary() -> String? {
    let sibling = URL(fileURLWithPath: CommandLine.arguments[0])
        .resolvingSymlinksInPath()
        .deletingLastPathComponent()
        .appending(path: "Qingo")
        .path
    // Never fall through to another installation: it may predate the narrowed cleanup policy.
    guard FileManager.default.isExecutableFile(atPath: sibling),
          URL(fileURLWithPath: sibling).resolvingSymlinksInPath().path == sibling else { return nil }
    return sibling
}

func runSafeAutoclean(mode: String, dryRun: Bool) throws -> String {
    guard ["quick","deep"].contains(mode) else { throw ToolFailure(message: "范围无效，请指定 quick 或 deep。") }
    let normalizedMode = mode
    if !dryRun && !isMCPAutoCleanEnabled() {
        throw ToolFailure(message: "未授权清理，本次没有删除文件。请先告知用户，可用 dry_run: true 预览；如需直接清理，请用户在「小清 → 设置 → Agent 助手（MCP）」开启「允许助手清理缓存」。")
    }
    guard let binary = resolveQingoBinary() else {
        throw ToolFailure(message: "未找到配套的小清主程序，请从已安装的小清应用中重新配置 MCP。")
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: binary)
    var args = ["--auto-clean-safe", "--mode", normalizedMode, "--json", "--from-mcp"]
    if dryRun { args.append("--dry-run") }
    proc.arguments = args
    let outPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = FileHandle.nullDevice

    try proc.run()
    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()

    if !dryRun, proc.terminationStatus == 2 {
        throw ToolFailure(message: "未能确认当前清理授权或设置，本次未执行。请核对小清设置中的「允许助手清理缓存」。")
    }
    guard proc.terminationStatus == 0,
          let json = try? JSONSerialization.jsonObject(with: outData) as? [String: Any] else {
        throw ToolFailure(message: "小清未能完成请求，请在小清中检查可访问的范围后重试（退出码 \(proc.terminationStatus)）。")
    }

    return try renderCleanup(json, mode: normalizedMode, dryRun: dryRun)
}

func renderCleanup(_ json: [String: Any], mode: String, dryRun: Bool) throws -> String {
    guard (json["dry_run"] as? Bool) == dryRun, (json["mode"] as? String) == mode,
          let estimated = json["estimated_bytes"] as? NSNumber, let removed = json["removed_bytes"] as? NSNumber,
          let measured = json["volume_delta_measured"] as? Bool, let delta = json["volume_delta_bytes"] as? NSNumber,
          let items = json["cleaned_items"] as? [[String: Any]] else {
        throw ToolFailure(message: "未取得完整的清理报告，请先核对小清版本及清理记录，勿重复执行。")
    }
    let count = { (key: String) in items.filter { ($0["status"] as? String) == key }.count }
    let label = mode == "quick" ? "快速" : "深度"
    let incomplete = count("failed") + count("partial")
    var lines = [dryRun ? "【\(label)清理预览 · 未删除文件】" : "【\(label)清理报告】"]
    if dryRun {
        lines.append("候选缓存 \(count("dry_run")) 项，约 \(formatBytes(estimated.int64Value))，不代表可释放空间。")
    } else {
        let change = delta.int64Value
        let text = !measured ? "未知" : change == 0 ? "无变化"
            : (change > 0 ? "增加 " : "减少 ") + formatBytes(change.magnitude > UInt64(Int64.max) ? Int64.max : Int64(change.magnitude))
        let partial = count("partial") > 0 ? "（含部分处理）" : ""
        lines.append("已直接清理 \(count("cleaned")) 项，移除的缓存约 \(formatBytes(removed.int64Value))\(partial)，未移入废纸篓。")
        lines.append(measured ? "磁盘可用空间净变化：\(text)。此变化也受其他进程影响。" : "未能测量可用空间净变化，无法确认实际释放量。")
    }
    lines.append("跳过 \(count("skipped")) 项，失败或部分完成 \(incomplete) 项。")
    for item in items {
        let status = item["status"] as? String ?? ""
        let label = ["dry_run":"候选", "cleaned":"已处理", "partial":"部分完成", "failed":"失败", "skipped":"跳过"][status] ?? "未知"
        let note = (item["note"] as? String).map { "，" + $0 } ?? ""
        lines.append("• \(item["name"] as? String ?? "缓存")：\(label)\(note)")
    }
    return lines.joined(separator: "\n")
}

// MARK: - Tool 4: scan_human_review_items (Universal L2 Human-in-the-Loop Summary)

func scanHumanReviewItems(minMB: Int) -> String {
    let minBytes = Int64(min(1_000_000_000,max(minMB, 50))) * 1_048_576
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

    let directory = ProcessInfo.processInfo.environment["QINGO_RESULTS_DIR"].map { URL(fileURLWithPath: $0) }
        ?? homeURL.appending(path: "Library/Application Support/Qingo/results")
    let file = Overview.file(for: "overview", in: directory)
    if let data = try? Data(contentsOf: file, options: .mappedIfSafe),
       let snapshot = try? JSONDecoder().decode(Overview.Snapshot.self, from: data),
       snapshot.isCurrent(home: homeURL) {
        let large = snapshot.items.filter { $0.isLarge && $0.bytes >= minBytes }
        if !large.isEmpty {
            let bytes = large.reduce(Int64(0)) { sum, item in sum + min(Int64.max - sum, item.bytes) }
            sections.append("- 大文件与安装包：\(large.count) 项，合计 \(formatBytes(bytes))。在小清「文件整理」中查看。")
        }
        for chat in snapshot.chatApps {
            guard let bytes = chat.bytes else {
                sections.append("- \(chat.name)：未取得读取权限，占用未知。")
                continue
            }
            if bytes >= minBytes { sections.append("- \(chat.name)：\(formatBytes(bytes))，请在原软件中管理。") }
        }
        if snapshot.skippedCount > 0 { sections.append("- 最近一次体检跳过了 \(snapshot.skippedCount) 项，结果仅覆盖已读取内容。") }
        sections.append("- 体检时间：\(snapshot.scannedAt.formatted())（以已保存结果为准，非实时扫描）。")
    } else {
        sections.append("- 大文件及聊天占用未知：没有可用的近期完整体检结果，请先在小清重新深度扫描。")
    }
    return "【需人工复核 · 只读】\n" + sections.joined(separator: "\n")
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
        "description": "默认只预览。用户明确要求清理安全缓存时传 mode: quick 和 dry_run: false，明确要求深度清理时才传 deep。已授权时直接处理指定缓存，跳过受保护或占用中的项目，无须打开小清再次确认。若未授权请提示用户。任意路径、下载、历史会话、工作副本及废纸篓不在范围内。",
        "annotations": ["readOnlyHint": false, "destructiveHint": true, "idempotentHint": false, "openWorldHint": false],
        "inputSchema": [
            "type": "object",
            "properties": [
                "mode": ["type": "string", "enum": ["quick", "deep"], "description": "quick：指定应用缓存；deep：另含部分媒体与包缓存。预览默认 quick，实际清理必填"],
                "dry_run": ["type": "boolean", "description": "true 为试跑预览不删文件，false 为执行 L1 安全自动清理（默认 true）"]
            ],
            "additionalProperties": false
        ]
    ],
    [
        "name": "scan_human_review_items",
        "description": "只读汇总 L2 需要人类亲自拍板的大户清单（大文件、Codex 历史对话、本地大模型、微信/企业微信聊天占用、Swap 重启建议），附带 qingo:// 直达链接，适合 Agent 生成审批简报。",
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
        let clientVersion = protocolFallback
        writeResponse([
            "jsonrpc": "2.0",
            "id": id!,
            "result": [
                "protocolVersion": clientVersion,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "qingo-mcp", "version": serverVersion]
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
                guard Set(args.keys).isSubset(of: ["mode","dry_run"]),
                      args["mode"] == nil || args["mode"] is String,
                      args["dry_run"] == nil || ((args["dry_run"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false)
                else { throw ToolFailure(message: "请核对清理参数，未执行任何操作。") }
                let dryRun = args["dry_run"] as? Bool ?? true
                guard dryRun || args["mode"] != nil else { throw ToolFailure(message: "实际清理必须明确指定 quick 或 deep。") }
                let mode = args["mode"] as? String ?? "quick"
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
