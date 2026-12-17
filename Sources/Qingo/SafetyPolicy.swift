import Foundation

struct SafetyPolicy: Sendable {
    let home: URL
    let protectedRoots: [URL]
    let extraProtectedRoots: [URL]
    /// Rebuildable folders inside the chat apps' otherwise protected containers (see `ChatCache`).
    let chatCacheRoots: [String]
    private let chatCacheNotes: [String: String]

    init(home: URL = AppHome.url, extraProtected: [URL] = []) {
        let canonicalHome = CanonicalPath.url(home)
        self.home = canonicalHome
        self.extraProtectedRoots = extraProtected.map(CanonicalPath.url)
        let chatCaches = ChatCache.parts(home: canonicalHome)
        self.chatCacheRoots = chatCaches.map { CanonicalPath.url($0.url).path }
        self.chatCacheNotes = Dictionary(chatCaches.map { (CanonicalPath.url($0.url).path, $0.note) }, uniquingKeysWith: { first, _ in first })
        let names = [
            "Library/Application Support/RecordingInbox",
            "Library/Application Support/LarkShell",
            "Library/Application Support/Codex",
            "Library/Application Support/Shandianshuo",
            "Library/Containers/com.tencent.xinWeChat",
            "Library/Containers/com.tencent.WeWorkMac",
            "Library/Caches/ms-playwright", "Library/Caches/llama.cpp", "Library/Caches/huggingface",
            "Library/Mobile Documents", "Library/CloudStorage",
            ".cache/whisper",
            "Library/Developer/Xcode",
            ".ssh", ".aws", ".codex", ".Trash"
        ]
        protectedRoots = names.map { canonicalHome.appending(path: $0) }
            + extraProtectedRoots
    }

    func isProtected(_ url: URL) -> Bool {
        let path = CanonicalPath.url(url).path
        if extraProtectedRoots.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) { return true }
        // A chat app's container stays protected except for the cache folders listed in `ChatCache`.
        if chatCacheRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        let allowedInside = (["Library/Application Support/Shandianshuo/recordings"]
            + DeveloperCaches.allowedXcodeSubfolders.map { "Library/Developer/Xcode/\($0)" })
            .map { home.appending(path: $0).path }
        if Self.codexCacheLeaves.contains(where: {
            let leaf = home.path + "/Library/Application Support/Codex/" + $0
            return path == leaf || path.hasPrefix(leaf + "/")
        }) || allowedInside.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        return protectedRoots.contains { protected in
            path == protected.path || path.hasPrefix(protected.path + "/")
        }
    }

    func hasProtectedDescendant(_ url: URL) -> Bool {
        let prefix = CanonicalPath.url(url).path + "/"
        return protectedRoots.contains { $0.path.hasPrefix(prefix) } ||
            AppUpdateStaging(home: home).protectedChild(of: CanonicalPath.url(url)) != nil
    }

    private static let codexCacheLeaves = ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache",
                                          "DawnWebGPUCache", "GraphiteDawnCache", "ShaderCache", "GrShaderCache"]
    private static let ownerManagedStores: [String: String] = [
        ".cache/uv": "uv 的包存储。部分 Python 环境可能通过符号链接使用其中的文件，请用 uv cache prune 清理。",
        "Library/Caches/uv": "uv 的包存储。部分 Python 环境可能通过符号链接使用其中的文件，请用 uv cache prune 清理。",
        ".npm/_npx": "npx 的临时安装。运行中的命令可能依赖其中的包，请用 npm cache npx ls 查看和管理。",
        ".cache/codex-runtimes": "Codex 的 Node.js 和 Python 运行环境。正在使用的工具可能依赖这里的文件，请通过 Codex 更新。",
        "Library/pnpm/store": "pnpm 的共享包存储，请用 pnpm store prune 移除未被引用的包。"
    ]

    func ownerManagedNote(for url: URL) -> String? {
        if let note = AppUpdateStaging(home: home).note(for: url) { return note }
        let path = CanonicalPath.url(url).path
        let prefix = home.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return Self.ownerManagedStores[String(path.dropFirst(prefix.count))]
    }

    func allowedChildren(ofProtectedRoot url: URL) -> [URL]? {
        let path = CanonicalPath.url(url).path
        if extraProtectedRoots.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) { return nil }
        if path == home.appending(path: "Library/Application Support/Codex").path {
            return Self.codexCacheLeaves.map { url.appending(path: $0) }
        }
        if path == home.appending(path: "Library/Application Support/Shandianshuo").path {
            return [url.appending(path: "recordings")]
        }
        // Only Xcode's rebuildable caches and debug symbols; Archives and UserData stay protected.
        if path == home.appending(path: "Library/Developer/Xcode").path {
            return DeveloperCaches.allowedXcodeSubfolders.map { url.appending(path: $0) }
        }
        return nil
    }

    func isProject(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["fcpbundle", "xcodeproj", "xcworkspace", "logicx", "band", "als",
            "aep", "aepx", "blend", "blend1", "blend2", "drp", "dra", "fig",
            "psd", "psb", "prproj", "ai", "aepx", "sesx", "lrcat", "lrcat-data"].contains(ext) {
            return true
        }
        let path = CanonicalPath.url(url).path
        return ["Library/Application Support/Figma", "Library/Application Support/Blender",
                "Library/Application Support/Blackmagic Design/DaVinci Resolve"]
            .contains { path == home.appending(path: $0).path }
    }

    /// 访达给 iPhone / iPad 下载的系统更新（.ipsw），可重新下载（照腾讯柠檬清理的「iOS 软件升级数据缓存」）
    static let iosFirmwareFolders = ["Library/iTunes/iPhone Software Updates", "Library/iTunes/iPad Software Updates",
                                     "Library/iTunes/iPod Software Updates"]

    /// 访达在本机做的 iPhone / iPad 备份：每台设备一个文件夹，Info.plist 里有设备名和最后备份时间。
    /// 只在完整扫描列出、要用户确认才删（删了就不能用这次备份恢复设备）
    func iosBackup(_ url: URL) -> (device: String, date: Date?)? {
        let backups = home.appending(path: "Library/Application Support/MobileSync/Backup").path
        guard CanonicalPath.url(url.deletingLastPathComponent()).path == backups,
              let info = NSDictionary(contentsOf: url.appending(path: "Info.plist")) else { return nil }
        let device = (info["Device Name"] as? String) ?? (info["Display Name"] as? String) ?? "iOS 设备"
        return (device, info["Last Backup Date"] as? Date)
    }

    func reviewDescription(for url: URL, isDirectory: Bool) -> String? {
        guard isDirectory, !isProtected(url) else { return nil }
        if let note = ownerManagedNote(for: url) {
            return note
        }
        if let backup = iosBackup(url) {
            let date = backup.date.map { " \($0.formatted(date: .numeric, time: .omitted))" } ?? ""
            return "「\(backup.device)」的本机备份\(date)。删除后无法用这次备份恢复设备。"
        }
        let path = CanonicalPath.url(url).path
        // One downloaded model inside a model tool's folder: listed on its own so it can be picked.
        if let model = modelName(url) {
            return "下载的模型 \(model)，删除后需重新下载。"
        }
        if isVirtualEnvironment(url) {
            return "Python 虚拟环境，删除后需重新创建并安装依赖。"
        }
        // Only the outermost folder of a recognized tool; its cleanable caches are listed separately.
        if let app = CreativeApp.dataOwner(url, home: home), CreativeApp.cacheNote(url, home: home) == nil,
           CreativeApp.dataOwner(url.deletingLastPathComponent(), home: home) != app || isProtected(url.deletingLastPathComponent()) {
            return app.dataDescription
        }
        // Only the outermost node_modules; nested ones are already counted inside it.
        if url.lastPathComponent == "node_modules", hasNodeManifest(near: url),
           !url.deletingLastPathComponent().path.contains("/node_modules") {
            return "项目依赖文件夹，删除后需重新安装。"
        }
        if path == home.appending(path: "Library/Application Support/Shandianshuo/recordings").path {
            return "闪电说的录音，仅列出超过 15 天的录音，需逐条确认。"
        }
        if path == home.appending(path: "Library/Application Support/Notion/Partitions/notion/Service Worker").path {
            return "Notion 的离线缓存可能包含未同步的改动，仅显示大小。"
        }
        if url.lastPathComponent == "Render Files", path.contains(".fcpbundle/") {
            return "Final Cut 的渲染文件。请在 Final Cut 中选中资源库，选择「文件 → 删除已生成的资源库文件」。此处不直接清理。"
        }
        if url.lastPathComponent == "CacheClip" {
            return "达芬奇的渲染缓存。请在达芬奇中使用「删除渲染缓存」清理，此处不直接清理。"
        }
        return nil
    }

    func cacheDescription(for url: URL, isDirectory: Bool) -> String? {
        guard isDirectory, !isProtected(url) else { return nil }
        if let note = Leftovers.note(for: url) { return note }
        let path = CanonicalPath.url(url).path
        let automations = home.path + "/Library/LaunchAgents"
        guard path != automations, !path.hasPrefix(automations + "/") else { return nil }
        let updates = AppUpdateStaging(home: home)
        let canonical = URL(fileURLWithPath: path)
        guard updates.root(containing: path) == nil, updates.protectedChild(of: canonical) == nil else { return nil }
        if BrowserCaches.handles(path, home: home) {
            guard CanonicalPath.isDirect(url), let browser = BrowserCaches.owner(of: URL(fileURLWithPath: path), home: home) else { return nil }
            return "\(browser.name) 的网页或渲染缓存。退出浏览器后可清理。"
        }
        if Self.ownerManagedStores.keys.contains(where: {
            let root = home.path + "/" + $0
            return path == root || path.hasPrefix(root + "/")
        }) { return nil }
        if path.hasPrefix(home.path + "/Library/Application Support/Codex/"),
           Self.codexCacheLeaves.contains(where: { path == home.path + "/Library/Application Support/Codex/" + $0 }) {
            return "Codex 的界面缓存，下次使用时会重新生成。"
        }
        if updates.cacheLeaf(canonical) { return "应用的网页或渲染缓存，下次使用时会重新生成。" }
        if let note = chatCacheNotes[CanonicalPath.url(url).path] { return note }
        if let note = CreativeApp.cacheNote(url, home: home) { return note }
        guard !isProject(url), CreativeApp.dataOwner(url, home: home) == nil else { return nil }
        let name = url.lastPathComponent

        if let devMatch = DeveloperCaches.match(for: url, home: home) {
            return devMatch.note
        }
        // Library/Caches is a cache namespace, but only its direct children become actions.
        let libraryCaches = home.appending(path: "Library/Caches").path
        if CanonicalPath.url(url.deletingLastPathComponent()).path == libraryCaches {
            if name.hasPrefix("com.apple.") || ["GeoServices", "SharedImageCache", "OTFileCache", "CloudKit", "FamilyCircle", "familycircled"].contains(name) {
                return nil
            }
            if name == "Adobe" {
                return nil
            }
            if name == "Blender" {
                return "Blender 的应用缓存，不包含 .blend 文件和用户设置，下次打开时会重新生成。"
            }
            if name == "Homebrew" {
                return "Homebrew 的下载缓存。清理旧版本请使用 brew cleanup，小清不会自动运行。"
            }
            return "应用缓存，下次使用时自动重建。"
        }
        let directCaches = [
            (".cache/pip", "pip 的包缓存，下次安装依赖时可能需要重新下载。"),
            (".npm/_cacache", "npm 的包缓存，下次安装依赖时可能需要重新下载。"),
            ("Library/Application Support/Notion/Partitions/notion/Cache", "Notion 的浏览器缓存，下次打开时自动重建。"),
            ("Library/Application Support/Notion/Partitions/notion/Code Cache", "Notion 的代码缓存，下次打开时自动重建。")
        ]
        if let ruleMatch = RuleCatalog.match(for: url, home: home) {
            return ruleMatch.note
        }
        if let electronNote = ElectronCaches.cacheDescription(for: url, home: home) {
            return electronNote
        }
        if let sandboxNote = SandboxCaches.note(for: url, home: home) {
            return sandboxNote
        }
        if let match = directCaches.first(where: { path == home.appending(path: $0.0).path }) {
            return match.1
        }
        if Self.iosFirmwareFolders.contains(where: { path == home.appending(path: $0).path }) {
            return "iPhone、iPad 的系统更新文件，需要时访达会重新下载。"
        }

        // Build artifacts inside projects. The source and the project root stay untouched.
        if name == ".build", FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appending(path: "Package.swift").path) {
            return "Swift 的构建产物，下次构建时会重新生成。"
        }
        if name == "target", FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appending(path: "Cargo.toml").path) {
            return "Rust 的构建产物，下次构建时会重新生成。"
        }
        if ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"].contains(name) {
            return "开发工具生成的缓存，运行时会重新生成。"
        }
        // Front-end build caches, only next to the project manifest that produces them.
        if let tool = Self.frontEndCaches[name], hasNodeManifest(near: url) {
            return "\(tool) 的构建缓存，下次构建时会重新生成。"
        }
        if name == ".gradle", ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
            .contains(where: { FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appending(path: $0).path) }) {
            return "Gradle 的项目缓存，下次构建时会重新生成。"
        }
        if name == "cache", url.deletingLastPathComponent().lastPathComponent == ".next" {
            return "Next.js 的构建缓存，下次构建时会重新生成。"
        }
        // Never infer that arbitrary folders named Cache inside a bundle are safe.
        if path.contains(".fcpbundle/") { return nil }
        return nil
    }

    /// Stricter whitelist for irreversible direct deletion (`TrashService.directPurge`, bypassing Trash).
    /// Project-level build artifacts matched by folder name stay on the reversible Trash path.
    func isDirectPurgeEligible(_ item: ScanItem) -> Bool {
        guard item.swiftModuleStamp == nil, item.kind == .cache, item.canTrash,
              decisionNote(for: item) == nil else { return false }
        let url = CanonicalPath.url(item.url)
        guard !isProtected(url), !hasProtectedDescendant(url) else { return false }
        let name = url.lastPathComponent
        if [".build", "target", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".gradle"].contains(name) {
            return false
        }
        if Self.frontEndCaches[name] != nil { return false }
        if name == "cache", url.deletingLastPathComponent().lastPathComponent == ".next" { return false }
        if DiagnosticJunk.recognizes(url, home: home) { return true }
        if ToolVersions(home: home).tool(for: url) != nil { return true }
        return cacheDescription(for: url, isDirectory: true) != nil
    }

    var quickScanLocations: [URL] {
        let libraryCaches = home.appending(path: "Library/Caches")
        let updateStaging = AppUpdateStaging(home: home)
        let cacheChildren = ((try? FileManager.default.contentsOfDirectory(at: libraryCaches, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .flatMap(updateStaging.splitCacheRoot)
        let extra = [
            ".cache/pip", ".npm/_cacache",
            "Library/iTunes/iPhone Software Updates", "Library/iTunes/iPad Software Updates", "Library/iTunes/iPod Software Updates",
            "Library/Application Support/Notion/Partitions/notion/Cache",
            "Library/Application Support/Notion/Partitions/notion/Code Cache",
            "Library/Application Support/Notion/Partitions/notion/Service Worker"
        ].map { home.appending(path: $0) } + Self.ownerManagedStores.keys.map { home.appending(path: $0) }
          + Self.codexCacheLeaves.map { home.appending(path: "Library/Application Support/Codex/" + $0) }
          + BrowserCaches.locations(home: home)
          + DeveloperCaches.locations(home: home)
          + RuleCatalog.locations(home: home)
          + ElectronCaches.cacheDirectories(home: home, policy: self)
          + SandboxCaches.cacheDirectories(home: home)
        // WeChat's and WeCom's rebuildable caches; the rest of their containers is never scanned.
        let chatCaches = chatCacheRoots.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let updaterRoot = home.appending(path: "Library/Application Support/Caches")
        let updaters = (try? FileManager.default.contentsOfDirectory(at: updaterRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let recordings = home.appending(path: "Library/Application Support/Shandianshuo/recordings")
        let toolData = CreativeApp.dataLocations(home: home).filter { !isProtected($0) }
        let locations = Set(cacheChildren + extra + chatCaches + updaters + [recordings] + toolData).filter {
            CanonicalPath.isDirect($0) &&
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true &&
                (cacheDescription(for: $0, isDirectory: true) != nil || reviewDescription(for: $0, isDirectory: true) != nil)
        }
        // A parent owns its whole measured subtree; never scan/count the same data twice.
        return locations.filter { child in
            !locations.contains { parent in child != parent && child.path.hasPrefix(parent.path + "/") }
        }.sorted { $0.path < $1.path }
    }

    func risk(for url: URL, kind: ScanKind) -> ScanRisk {
        guard kind == .cache else { return .c }
        let path = CanonicalPath.url(url).path
        let relative = path.hasPrefix(home.path + "/") ? String(path.dropFirst(home.path.count + 1)) : ""
        if let devMatch = DeveloperCaches.match(for: url, home: home), devMatch.isHighConfidenceA {
            return .a
        }
        if let ruleMatch = RuleCatalog.match(for: url, home: home), ruleMatch.highConfidence {
            return .a
        }
        if ElectronCaches.cacheDescription(for: url, home: home) != nil {
            return .a
        }
        if relative.hasPrefix(".cache/") || relative == ".npm/_cacache" ||
            relative == "Library/Caches/Homebrew" ||
            relative.hasPrefix("Library/Application Support/Adobe/Common/") ||
            relative.hasPrefix("Library/Caches/Adobe/After Effects/") {
            return .a
        }
        // Build artifacts and tool caches regenerate on the next build/run; no app needs quitting.
        let name = url.lastPathComponent
        if [".build", "target", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".gradle"].contains(name) ||
            Self.frontEndCaches[name] != nil ||
            (name == "cache" && url.deletingLastPathComponent().lastPathComponent == ".next") {
            return .a
        }
        return .b
    }

    static let frontEndCaches = [".turbo": "Turborepo", ".parcel-cache": "Parcel", ".nuxt": "Nuxt", ".svelte-kit": "SvelteKit"]

    /// What deleting this costs, for items the user may delete after confirming (not regenerable caches).
    /// nil means it is not offered for deletion here. `TrashService` re-checks this before moving anything.
    func decisionNote(for item: ScanItem) -> String? {
        let url = item.url
        guard !isProtected(url) else { return nil }
        switch item.kind {
        case .review:
            if iosBackup(url) != nil {
                return "删除后无法用这次备份恢复设备。设备仍在使用时，请先确认已开启 iCloud 云备份或重新备份一次。"
            }
            if url.lastPathComponent == "node_modules", hasNodeManifest(near: url),
               !url.deletingLastPathComponent().path.contains("/node_modules") {
                return "删除后需重新安装依赖（npm install 等），依赖它的定时任务会停止。"
            }
            if isVirtualEnvironment(url) { return "删除后需重新创建虚拟环境并安装依赖，依赖它的定时任务会停止。" }
            if modelName(url) != nil { return "删除后，使用该模型需重新下载。" }
            if DevScanner.projectTmpFolderNames.contains(url.lastPathComponent.lowercased()) {
                return "项目临时文件夹通常存放测试、日志或 AI 运行中间产物，移到废纸篓后仍可恢复；若你曾手动往里放过重要文件，请先打开检查。"
            }
            return nil
        case .largeFile:
            // The user's own files; anything inside ~/Library belongs to an app.
            let path = CanonicalPath.url(url).path
            guard !path.hasPrefix(home.appending(path: "Library").path + "/") else { return nil }
            if ["dmg", "pkg"].contains(url.pathExtension.lowercased()) { return "安装包，删除后如需使用需重新下载。" }
            return "删除后无法自动恢复，请确认不再需要。"
        default:
            return nil
        }
    }

    /// Whether a folder found inside a tool's data is listed on its own (a model) rather than counted in the data row.
    func isOwnRowInToolData(_ url: URL) -> Bool { modelName(url) != nil }

    /// "Qwen/Qwen2.5-7B" for a Hugging Face hub model or an LM Studio model folder, nil otherwise.
    func modelName(_ url: URL) -> String? {
        let path = CanonicalPath.url(url).path
        let parent = CanonicalPath.url(url.deletingLastPathComponent()).path
        let name = url.lastPathComponent
        if parent == home.appending(path: ".cache/huggingface/hub").path, name.hasPrefix("models--") {
            return name.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
        }
        for root in [".lmstudio/models", ".cache/lm-studio/models"] {
            let base = home.appending(path: root).path + "/"
            guard path.hasPrefix(base) else { continue }
            let parts = path.dropFirst(base.count).split(separator: "/")
            if parts.count == 2 { return parts.joined(separator: "/") }
        }
        return nil
    }

    private func isVirtualEnvironment(_ url: URL) -> Bool {
        [".venv", "venv"].contains(url.lastPathComponent)
            && FileManager.default.fileExists(atPath: url.appending(path: "pyvenv.cfg").path)
    }

    private func hasNodeManifest(near url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: parent.appending(path: "package.json").path)
    }
}
