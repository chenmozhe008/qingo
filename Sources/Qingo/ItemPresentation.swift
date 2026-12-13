import AppKit

/// Human-readable title and icon for a scan item. Raw folder names like `_cacache`
/// or `com.tencent.meeting.UpdateServer` stay visible as the subtitle.
@MainActor
enum ItemPresentation {
    struct Info {
        let title: String
        /// App icon when the item belongs to an installed app.
        let icon: NSImage?
        /// SF Symbol used when there is no app icon.
        let symbol: String
    }

    private static var cache: [URL: Info] = [:]
    private static var appIcons: [String: NSImage] = [:]
    private static var fileIcons: [String: NSImage] = [:]
    private static var cachedAppURLs: [String: URL?] = [:]
    private static let policy = SafetyPolicy()

    /// Finder icon of a file or bundle, cached: list rows ask for it on every redraw.
    static func icon(forPath path: String) -> NSImage {
        if let hit = fileIcons[path] { return hit }
        let icon = NSWorkspace.shared.icon(forFile: path)
        fileIcons[path] = icon
        return icon
    }

    /// Folder name → (title, symbol) for tool caches that have no app of their own.
    private static let known: [String: (String, String)] = [
        "_cacache": ("npm 缓存", "shippingbox.fill"),
        "uv": ("uv 包缓存", "shippingbox.fill"),
        "pip": ("pip 包缓存", "shippingbox.fill"),
        "Homebrew": ("Homebrew 下载", "mug.fill"),
        "org.swift.swiftpm": ("Swift 包缓存", "swift"),
        ".build": ("Swift 构建产物", "swift"),
        "ModuleCache": ("Swift 模块缓存", "swift"),
        "__pycache__": ("Python 缓存", "chevron.left.forwardslash.chevron.right"),
        ".pytest_cache": ("pytest 缓存", "chevron.left.forwardslash.chevron.right"),
        ".mypy_cache": ("mypy 缓存", "chevron.left.forwardslash.chevron.right"),
        "node_modules": ("Node 依赖", "shippingbox.fill"),
        ".venv": ("Python 虚拟环境", "shippingbox.fill"),
        "venv": ("Python 虚拟环境", "shippingbox.fill"),
        "target": ("Rust 构建产物", "gearshape.2.fill"),
        "DerivedData": ("Xcode 构建缓存", "hammer.fill"),
        "recordings": ("闪电说旧录音", "waveform"),
        "Service Worker": ("Notion 离线缓存", "doc.text.fill")
    ]

    /// Folders whose name is not the app's bundle id or .app name.
    private static let aliases: [String: (bundleID: String, title: String)] = [
        "LarkShell": ("com.electron.lark", "飞书"),
        "Google": ("com.google.Chrome", "Google Chrome"),
        "Codex": ("com.openai.codex", "Codex"),
        "codex-runtimes": ("com.openai.codex", "Codex 运行时"),
        "Service Worker": ("notion.id", "Notion 离线缓存")
    ]

    static func info(for item: ScanItem) -> Info {
        if let hit = cache[item.id] { return hit }
        let value = resolve(item)
        cache[item.id] = value
        return value
    }

    /// Short part name inside a creative app group, e.g. "磁盘缓存".
    static func partTitle(for item: ScanItem) -> String {
        let name = item.name
        if name == "Render Files" { return "渲染文件 · \(item.url.deletingLastPathComponent().lastPathComponent)" }
        if name == "CacheClip" { return "渲染缓存 CacheClip" }
        if let model = policy.modelName(item.url) { return "模型 \(model)" }
        if !item.canTrash { return "本地数据" }
        if ["logs", "Logs", "log"].contains(name) || item.url.path.contains("/Library/Logs/") { return "日志" }
        if ["Crashpad", "crashpad"].contains(name) { return "崩溃报告" }
        if name == "cli-connector-cache" { return "连接器下载缓存" }
        if name.hasPrefix("Disk Cache") { return "磁盘缓存" }
        if name.hasPrefix("Media Cache") { return "媒体缓存" }
        if name == "Peak Files" { return "音频峰值文件" }
        if name == "DerivedDataCache" { return "引擎派生数据缓存" }
        if name == "codex-runtimes" { return "运行时缓存" }
        if ["Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs"].contains(name) || name.hasSuffix("ShaderCache") || name.hasPrefix("Dawn") {
            return "界面缓存 · \(name)"
        }
        // An embedded webview's cache: its folder is an id like "wb-webview-c71f1ce8-…", which reads as garbage.
        if item.url.path.contains("/Partitions/") { return "内嵌网页缓存" }
        if name == "Cache", item.url.path.contains("/session/") { return "界面缓存 · Cache" }
        return "缓存"
    }

    static func appIcon(bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        if let hit = appIcons[bundleID] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        appIcons[bundleID] = icon
        return icon
    }

    static func runningOwner(of item: ScanItem, home: URL = AppHome.url) -> String? {
        guard let running = runningApp(of: item, home: home) else { return nil }
        return running.localizedName ?? CreativeApp.of(item)?.title ?? item.name
    }

    /// Snapshots running applications once per cleanup batch instead of hitting LaunchServices/NSWorkspace per item.
    static func runningOwners(for items: [ScanItem], home: URL = AppHome.url) -> [String] {
        let runningApps = NSWorkspace.shared.runningApplications
        var byBundleID: [String: NSRunningApplication] = [:]
        var runningList: [(id: String, name: String, app: NSRunningApplication)] = []
        for app in runningApps {
            guard let id = app.bundleIdentifier else { continue }
            byBundleID[id] = app
            runningList.append((id: id, name: app.localizedName ?? "", app: app))
        }

        var seenKeys: Set<String> = []
        var names: [String] = []
        var seenNames: Set<String> = []
        for item in items {
            if let app = CreativeApp.of(item) {
                guard seenKeys.insert("creative:\(app.id)").inserted else { continue }
                if let match = byBundleID[app.bundleID] ?? runningList.first(where: { r in
                    app.apps.contains { r.id == $0 || r.id.hasPrefix($0 + ".") || r.name.hasPrefix($0) }
                })?.app {
                    let display = match.localizedName ?? app.title
                    if seenNames.insert(display).inserted { names.append(display) }
                }
                continue
            }
            if let chat = ChatCache.part(for: item.url, home: home) {
                guard seenKeys.insert("chat:\(chat.bundleID)").inserted else { continue }
                if let match = byBundleID[chat.bundleID] {
                    let display = match.localizedName ?? item.name
                    if seenNames.insert(display).inserted { names.append(display) }
                }
                continue
            }
            guard seenKeys.insert("name:\(item.name)").inserted else { continue }
            let alias = aliases[item.name]?.bundleID
            if let alias {
                if let match = byBundleID[alias] {
                    let display = match.localizedName ?? item.name
                    if seenNames.insert(display).inserted { names.append(display) }
                }
                continue
            }
            if let applicationURL = application(for: item.name),
               let identifier = Bundle(url: applicationURL)?.bundleIdentifier,
               let match = byBundleID[identifier] {
                let display = match.localizedName ?? item.name
                if seenNames.insert(display).inserted { names.append(display) }
            }
        }
        return names
    }

    /// The running app this cache belongs to, if any (by bundle id, not by open files).
    static func runningApp(of item: ScanItem, home: URL = AppHome.url) -> NSRunningApplication? {
        if let app = CreativeApp.of(item) {
            let running = NSWorkspace.shared.runningApplications.first { running in
                guard let id = running.bundleIdentifier else { return false }
                return id == app.bundleID || app.apps.contains { id == $0 || id.hasPrefix($0 + ".") || (running.localizedName ?? "").hasPrefix($0) }
            }
            if let running { return running }
        }
        // A chat app's cache: the owner is the app itself, not a folder name to look up.
        if let chat = ChatCache.part(for: item.url, home: home) {
            return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == chat.bundleID }
        }
        let alias = aliases[item.name]?.bundleID
        let applicationURL = alias.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            ?? application(for: item.name)
        guard let applicationURL, let identifier = Bundle(url: applicationURL)?.bundleIdentifier else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == identifier }
    }

    private static func resolve(_ item: ScanItem) -> Info {
        let name = item.name
        if item.kind == .cache, item.note == DiagnosticJunk.note {
            return Info(title: "旧诊断报告", icon: nil, symbol: "doc.text.magnifyingglass")
        }
        if item.kind == .cache, let browser = BrowserCaches.owner(of: item.url, home: AppHome.url) {
            return Info(title: "\(browser.name) 网页与渲染缓存", icon: appIcon(bundleID: browser.bundleID), symbol: "globe")
        }
        if let browser = Leftovers.browser(of: item.url) {
            return Info(title: "\(browser.name) 旧版本副本", icon: appIcon(bundleID: browser.bundleID), symbol: "globe")
        }
        if item.url == Leftovers.clangCache { return Info(title: "Clang 编译缓存", icon: nil, symbol: "hammer.fill") }
        if item.kind == .cache, let tool = ToolVersions(home: AppHome.url).tool(for: item.url) {
            return Info(title: "\(tool.name) \(item.name) 旧版本", icon: nil, symbol: "terminal")
        }
        if let backup = policy.iosBackup(item.url) { return Info(title: "\(backup.device) 的备份", icon: nil, symbol: "iphone") }
        if SafetyPolicy.iosFirmwareFolders.contains(where: { item.url.path.hasSuffix("/" + $0) }) {
            return Info(title: "iOS 系统更新文件", icon: nil, symbol: "iphone.and.arrow.forward")
        }
        if let app = CreativeApp.of(item) {
            return Info(title: "\(app.title) \(partTitle(for: item))", icon: appIcon(bundleID: app.bundleID), symbol: app.group.symbol)
        }
        if let alias = aliases[name], let icon = appIcon(bundleID: alias.bundleID) {
            return Info(title: alias.title, icon: icon, symbol: "app.fill")
        }
        if item.kind == .largeFile || item.kind == .project {
            // Real document icons (Keynote, PPT, PSD, Final Cut library…) read better than a generic glyph.
            return Info(title: name, icon: NSWorkspace.shared.icon(forFile: item.url.path), symbol: symbol(for: item))
        }
        if item.kind == .cache, let chat = ChatCache.part(for: item.url, home: AppHome.url) {
            return Info(title: "\(chat.appName) \(chat.title)", icon: appIcon(bundleID: chat.bundleID),
                        symbol: "bubble.left.and.bubble.right.fill")
        }
        if item.kind == .cache, let found = application(for: name) {
            // A helper inside another app (腾讯会议's UpdateServer) is shown as that app.
            let app = outermostApp(found)
            return Info(title: appTitle(app), icon: NSWorkspace.shared.icon(forFile: app.path), symbol: "app.fill")
        }
        if let (title, symbol) = known[name] { return Info(title: title, icon: nil, symbol: symbol) }
        if name.hasSuffix("-updater") {
            return Info(title: "\(name.dropLast("-updater".count)) 更新包", icon: nil, symbol: "arrow.down.circle.fill")
        }
        return Info(title: name, icon: nil, symbol: symbol(for: item))
    }

    private static func symbol(for item: ScanItem) -> String {
        switch item.kind {
        case .cache: "arrow.triangle.2.circlepath"
        case .project: "film.stack.fill"
        case .largeFile: ["dmg", "pkg"].contains(item.url.pathExtension.lowercased()) ? "externaldrive.fill" : "doc.fill"
        case .review: "hand.raised.fill"
        case .folder: "folder.fill"
        }
    }

    /// The name people see in Launchpad and the Dock (网易云音乐, not NeteaseMusic).
    static func appTitle(_ app: URL) -> String {
        let bundle = Bundle(url: app)
        // Ask in the user's languages, not 小清's own (it has no zh localization, so the default lookup gives English).
        var localized: [String: Any] = [:]
        if let bundle, let language = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: Locale.preferredLanguages).first,
           let path = bundle.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: language),
           let strings = NSDictionary(contentsOfFile: path) as? [String: Any] {
            localized = strings
        }
        let info = bundle?.infoDictionary ?? [:]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = localized[key] as? String ?? info[key] as? String, !name.isEmpty { return name }
        }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    static func outermostApp(_ app: URL) -> URL {
        guard let range = app.path.range(of: ".app/") else { return app }
        return URL(fileURLWithPath: String(app.path[..<range.lowerBound]) + ".app")
    }

    private static func application(for name: String) -> URL? {
        if let hit = cachedAppURLs[name] { return hit }
        // Bundle-id style folders: try the full id, then drop trailing parts
        // (com.tencent.meeting.UpdateServer → com.tencent.meeting).
        let resolved: URL?
        if name.contains("."), !name.hasPrefix(".") {
            var parts = name.split(separator: ".").map(String.init)
            var found: URL?
            while parts.count >= 3 {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) {
                    found = url
                    break
                }
                parts.removeLast()
            }
            resolved = found
        } else {
            // Plain names like "Microsoft Edge".
            resolved = ["/Applications", NSHomeDirectory() + "/Applications"]
                .map { URL(fileURLWithPath: $0).appending(path: name + ".app") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        cachedAppURLs[name] = resolved
        return resolved
    }
}
