import AppKit
import CryptoKit

/// Checks GitHub on launch and every four hours while Qingo is running. Reads the version and
/// the download, sends nothing about this Mac. Updating happens in the app: download with progress, check the file
/// against GitHub's SHA-256 and the bundle's identity and signature, then swap the app and reopen it.
/// A download made by the app itself carries no quarantine flag, so Gatekeeper does not stop the new version.
enum UpdateCheckSchedule {
    static let interval: Duration = .seconds(4 * 60 * 60)

    @MainActor
    static func run(
        interval: Duration = Self.interval,
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        check: () async -> Void
    ) async {
        while !Task.isCancelled {
            await check()
            do { try await sleep(interval) } catch { return }
        }
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Equatable, Sendable {
        let version: String
        let page: URL
        /// Only a verified metadata pair is eligible for download; page-only releases are informational.
        let asset: URL?
        /// "sha256:…" from GitHub's asset listing.
        let digest: String?
        /// Bullets of the release's "更新内容" section.
        let notes: [String]

        // Construct only in this file, from the official feed or a page-only notice.
        fileprivate init(version: String, page: URL, asset: URL?, digest: String?, notes: [String]) {
            self.version = version; self.page = page; self.asset = asset
            self.digest = digest; self.notes = notes
        }
    }

    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case installing
    }

    @Published private(set) var available: Release?
    @Published private(set) var isCheckingManually = false
    @Published private(set) var phase: Phase = .idle
    private var automaticTask: Task<Void, Never>?
    private var fetchTask: Task<Release?, Never>?

    deinit { automaticTask?.cancel() }

    @Published var automatic = UserDefaults.standard.object(forKey: Keys.automatic) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Keys.automatic)
            if automatic {
                startAutomaticChecks()
            } else {
                automaticTask?.cancel()
                automaticTask = nil
                available = nil
            }
        }
    }

    nonisolated static let latestAPI = URL(string: "https://api.github.com/repos/chenmozhe008/qingo/releases/latest")!
    private nonisolated static let releases = "https://github.com/chenmozhe008/qingo/releases"

    private enum Keys {
        static let automatic = "updateAutoCheck"
    }

    func startAutomaticChecks() {
        // Screenshot fixture never contacts GitHub.
        if let pretend = ProcessInfo.processInfo.environment["QINGO_PRETEND_UPDATE"] {
            available = Release(version: pretend, page: AppInfo.repository.appending(path: "releases/latest"),
                                asset: nil, digest: nil, notes: [])
            return
        }
        guard automatic, automaticTask == nil, !AppHome.isDemo,
              Bundle.main.bundleURL.pathExtension == "app" else { return }
        automaticTask = Task { [weak self] in
            await UpdateCheckSchedule.run {
                guard let self, self.automatic else { return }
                await self.check(automaticRequest: true)
            }
        }
    }

    /// Manual checks run immediately. If a scheduled check is already fetching,
    /// use its result instead of issuing a duplicate request.
    @discardableResult
    func check(automaticRequest: Bool = false) async -> Release? {
        let task: Task<Release?, Never>
        if let fetchTask {
            task = fetchTask
        } else {
            let newTask = Task { [weak self] in
                let result = await Self.fetchRelease()
                self?.fetchTask = nil
                return result
            }
            fetchTask = newTask
            task = newTask
        }
        let release = await task.value
        guard !Task.isCancelled, !automaticRequest || automatic else { return nil }
        if let release { show(release) }
        return release
    }

    private nonisolated static func fetchRelease() async -> Release? {
        #if DEBUG
        // Local metadata can preview a notice, never install or initiate a download.
        if let fixture = ProcessInfo.processInfo.environment["QINGO_UPDATE_FEED"] {
            guard let url = URL(string: fixture), url.isFileURL, let data = try? Data(contentsOf: url),
                  let release = parse(data) else { return nil }
            return Release(version: release.version, page: release.page, asset: nil, digest: nil, notes: release.notes)
        }
        #endif
        var request = URLRequest(url: latestAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let (data, response) = try? await fetchGitHubData(request),
           let release = releaseFromAPI(data, response: response) { return release }
        return await checkReleasePage()
    }

    nonisolated static func releaseFromAPI(_ data: Data, response: URLResponse) -> Release? {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.absoluteString == latestAPI.absoluteString else { return nil }
        return parse(data)
    }

    /// 先按系统设置走，失败或被限流时直连再试一次：代理节点多人共用，GitHub 匿名额度经常用完
    nonisolated static func fetchGitHubData(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var firstError: Error?
        do {
            let result = try await URLSession.shared.data(for: request)
            guard let status = (result.1 as? HTTPURLResponse)?.statusCode, status != 200 else { return result }
        } catch { firstError = error }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        do { return try await URLSession(configuration: configuration).data(for: request) }
        catch { throw firstError ?? error }
    }

    private nonisolated static func checkReleasePage() async -> Release? {
        let url = URL(string: "\(releases)/latest")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url else { return nil }
        return releaseFromPage(finalURL)
    }

    nonisolated static func releaseFromPage(_ url: URL) -> Release? {
        let tag = url.lastPathComponent
        guard url.absoluteString == "\(releases)/tag/\(tag)" else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !version.isEmpty, parts.allSatisfy({ part in
            !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) } && Int(part) != nil
        }) else { return nil }
        // The HTML fallback has no trusted digest. Do not fabricate an installable URL.
        return Release(version: version, page: url, asset: nil, digest: nil, notes: [])
    }

    private struct Metadata: Decodable {
        struct Asset: Decodable {
            let name, browser_download_url, digest, state: String?
        }
        let tag_name, html_url: String
        let draft, prerelease: Bool
        let body: String?
        let assets: [Asset]?
    }

    nonisolated static func parse(_ data: Data) -> Release? {
        guard let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
              !metadata.draft, !metadata.prerelease,
              let page = URL(string: metadata.html_url), let notice = releaseFromPage(page),
              metadata.tag_name == page.lastPathComponent else { return nil }
        let version = notice.version, notes = notes(metadata.body ?? "")
        let name = "Qingo-\(version).zip"
        let address = "\(releases)/download/\(metadata.tag_name)/\(name)"
        let matches = (metadata.assets ?? []).filter { $0.name == name || $0.browser_download_url == address }
        guard matches.count == 1, let zip = matches.first, zip.state == "uploaded",
              zip.name == name, zip.browser_download_url == address, let asset = URL(string: address),
              let digest = zip.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
              digest.dropFirst(7).utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return Release(version: version, page: page, asset: nil, digest: nil, notes: notes) }
        return Release(version: version, page: page, asset: asset, digest: digest.lowercased(), notes: notes)
    }

    /// The "- " lines under the release's "更新内容" heading.
    nonisolated static func notes(_ body: String) -> [String] {
        var inSection = false
        var lines: [String] = []
        for line in body.components(separatedBy: .newlines) {
            if line.hasPrefix("#") { inSection = line.contains("更新内容"); continue }
            if inSection, line.hasPrefix("- ") { lines.append(String(line.dropFirst(2))) }
        }
        return lines
    }

    /// The menu's 检查更新…: asks now and says what it found.
    func checkFromMenu() {
        guard !isCheckingManually, phase == .idle else { return }
        isCheckingManually = true
        Task {
            let release = await check()
            isCheckingManually = false
            if let release, Self.isNewer(release.version, than: AppInfo.version) {
                offer(release)
            } else {
                let alert = NSAlert()
                alert.messageText = release == nil ? "无法检查更新" : "小清已是最新版本"
                alert.informativeText = release == nil ? "连不上 GitHub：检查更新需要科学上网，请检查网络设置。" : "当前版本 \(AppInfo.version)。"
                alert.runModal()
            }
        }
    }

    /// The toolbar and menu both show release notes before any download.
    func offerAvailable(present: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }) {
        if let available, phase == .idle { offer(available, present: present) }
    }

    private func offer(_ release: Release, present: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }) {
        guard phase == .idle else { return }
        let alert = NSAlert()
        alert.messageText = "新版本 \(release.version) 可用"
        let ready = release.asset != nil
        var text = "当前版本 \(AppInfo.version)。"
        if !release.notes.isEmpty {
            text += "\n\n更新内容\n" + release.notes.prefix(6).map { "• " + $0 }.joined(separator: "\n")
        }
        text += ready ? "\n\n确认后下载并校验，安装完成后小清会重新打开。"
                      : "\n\n暂时无法核对安装包。小清不会自动安装，可重新检查或查看官方发布页。"
        alert.informativeText = text
        alert.addButton(withTitle: ready ? "更新并重新打开" : "查看发布页")
        alert.addButton(withTitle: "稍后").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: ready ? "完整说明" : "重新检查")
        switch present(alert) {
        case .alertFirstButtonReturn:
            if ready { install(release) } else { NSWorkspace.shared.open(release.page) }
        case .alertThirdButtonReturn:
            if ready { NSWorkspace.shared.open(release.page) } else { checkFromMenu() }
        default: break
        }
    }

    // MARK: Installing

    private func install(_ release: Release) {
        guard phase == .idle, Self.isNewer(release.version, than: AppInfo.version),
              let asset = release.asset, release.digest != nil else { return }
        phase = .downloading(0)
        Task {
            do {
                let zip = try await Self.download(asset) { fraction in
                    Task { @MainActor [weak self] in
                        if case .downloading = self?.phase { self?.phase = .downloading(fraction) }
                    }
                }
                phase = .installing
                let app = try await Task.detached { try Self.prepare(zip, release: release) }.value
                installPrepared(app)
            } catch {
                let wasDownloading: Bool
                if case .downloading = phase { wasDownloading = true } else { wasDownloading = false }
                phase = .idle
                let alert = NSAlert()
                alert.messageText = "未能完成更新"
                let hint = wasDownloading ? "更新包放在 GitHub 上，需要科学上网。请检查网络设置，或前往下载页面手动下载。" : "更新文件无法使用，请重新下载后重试。"
                alert.informativeText = "\(error.localizedDescription)\n\n\(hint)"
                alert.addButton(withTitle: "重试")
                alert.addButton(withTitle: "取消")
                alert.addButton(withTitle: "前往下载页面")
                let response = alert.runModal()
                if response == .alertFirstButtonReturn { install(release) }
                else if response == .alertThirdButtonReturn { NSWorkspace.shared.open(release.page) }
            }
        }
    }

    /// 下载和校验完成后复用已解压的应用，安装失败不再让用户重复下载。
    private func installPrepared(_ app: URL) {
        do {
            phase = .installing
            try Self.swapAndRelaunch(with: app)
            NSApp.terminate(nil)
        } catch {
            phase = .idle
            let alert = NSAlert()
            alert.messageText = "未能自动安装更新"
            guard FileManager.default.fileExists(atPath: app.path) else {
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "好")
                alert.runModal()
                return
            }
            alert.informativeText = "\(error.localizedDescription)\n\n更新包已下载并校验。可以重试，或显示已下载的应用并手动替换；系统可能要求管理员授权。"
            alert.addButton(withTitle: "重试安装")
            alert.addButton(withTitle: "显示已下载的应用")
            alert.addButton(withTitle: "取消")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn { installPrepared(app) }
            else if response == .alertSecondButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([app]) }
        }
    }

    struct UpdateError: LocalizedError {
        let errorDescription: String?
        var permissionDenied = false
        init(_ message: String, permissionDenied: Bool = false) {
            errorDescription = message
            self.permissionDenied = permissionDenied
        }
    }

    private nonisolated static func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let delegate = DownloadDelegate(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    /// The one transition into unpacking. There is no install path without a matching digest.
    nonisolated static func withVerifiedDownload<T>(_ zip: URL, release: Release, current: String,
                                                    unpack: () throws -> T) throws -> T {
        guard isNewer(release.version, than: current), release.asset != nil, let digest = release.digest else {
            throw UpdateError("无法核对更新版本或安装包。")
        }
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard "sha256:\(hash)" == digest else { throw UpdateError("下载的文件不完整或已损坏。") }
        return try unpack()
    }

    private nonisolated static func prepare(_ zip: URL, release: Release) throws -> URL {
        try withVerifiedDownload(zip, release: release, current: AppInfo.version) {
            try unpack(zip, release: release)
        }
    }

    private nonisolated static func unpack(_ zip: URL, release: Release) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "qingo-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path]) else { throw UpdateError("无法解压下载的文件。") }
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let app = apps.first(where: { $0.pathExtension == "app" }), let bundle = Bundle(url: app),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.infoDictionary?["CFBundleShortVersionString"] as? String == release.version else {
            throw UpdateError("下载的文件不是小清 \(release.version)。")
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) else { throw UpdateError("新版本的签名校验未通过。") }
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    /// Moves the running app to the Trash (macOS allows this; the process keeps running), puts the new one in
    /// its place, and leaves a small script to open it once this process has quit. A failed move puts the old app back.
    /// 没有写权限（标准账号、App 属于别的用户）时弹系统授权框，由管理员密码完成替换，不让用户手动替换。
    private static func swapAndRelaunch(with app: URL) throws {
        let target = installTarget(for: Bundle.main.bundleURL)
        let relaunch = {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"",
                                 "qingo-update", String(getpid()), target.path]
            try process.run()
        }
        let backupOld: () throws -> URL? = {
            guard FileManager.default.fileExists(atPath: target.path) else { return nil }
            var trashed: NSURL?
            try FileManager.default.trashItem(at: target, resultingItemURL: &trashed)
            guard let backup = trashed as URL? else {
                throw UpdateError("旧版已移入废纸篓，但无法确定其位置；请从废纸篓恢复旧版。")
            }
            return backup
        }
        do {
            guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
                throw UpdateError("没有权限写入「\(target.deletingLastPathComponent().path)」。", permissionDenied: true)
            }
            try replaceApp(at: target, with: app, backup: backupOld, scheduleRelaunch: relaunch)
        } catch where isPermissionDenied(error) {
            try replaceAsAdministrator(target: target, with: app)
            try relaunch()
        }
    }

    /// 从「下载」等位置直接运行时系统把 App 放在只读的临时路径（App Translocation），替换不了也留不住，改装进「应用程序」。
    nonisolated static func installTarget(for bundle: URL) -> URL {
        guard bundle.path.contains("/AppTranslocation/") else { return bundle }
        return URL(fileURLWithPath: "/Applications", isDirectory: true).appendingPathComponent(bundle.lastPathComponent)
    }

    nonisolated static func isPermissionDenied(_ error: Error) -> Bool {
        if let error = error as? UpdateError { return error.permissionDenied }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain { return [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code) }
        return ns.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains(ns.code)
    }

    /// 旧版移进废纸篓再放新版，放不进去就把旧版放回；路径单独加引号，可含空格、中文和单引号。
    nonisolated static func replaceCommand(target: URL, app: URL, backup: URL) -> String {
        let quote = { (path: String) in "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let (t, a, b) = (quote(target.path), quote(app.path), quote(backup.path))
        return "if [ -e \(t) ]; then mv \(t) \(b) || exit 1; fi; mv \(a) \(t) || { [ -e \(b) ] && mv \(b) \(t); exit 1; }"
    }

    private static func replaceAsAdministrator(target: URL, with app: URL) throws {
        let backup = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
            .appendingPathComponent("小清-旧版-\(AppInfo.version)-\(UUID().uuidString.prefix(8)).app")
        let escape = { (text: String) in text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let command = replaceCommand(target: target, app: app, backup: backup)
        let source = "do shell script \"\(escape(command))\" with prompt \"\(escape("小清需要授权才能安装新版本。"))\" with administrator privileges"
        var failure: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&failure)
        guard let failure else { return }
        if failure[NSAppleScript.errorNumber] as? Int == -128 { throw UpdateError("已取消授权，小清没有更改。") }
        let reason = failure[NSAppleScript.errorMessage] as? String ?? "未知错误"
        throw UpdateError("授权安装失败：\(reason)")
    }

    /// 把备份和启动操作作为参数，以便在独立临时目录验证失败回滚。
    nonisolated static func replaceApp(at target: URL, with app: URL, backup: () throws -> URL?,
                                       scheduleRelaunch: () throws -> Void) throws {
        let backup = try backup()
        do {
            try FileManager.default.moveItem(at: app, to: target)
        } catch {
            let failure = error.localizedDescription
            let denied = isPermissionDenied(error)
            if let backup {
                do { try FileManager.default.moveItem(at: backup, to: target) }
                catch { throw UpdateError("无法替换应用，且自动恢复旧版失败。请从废纸篓恢复旧版。") }
            }
            throw UpdateError("无法替换小清，旧版已恢复：\(failure)", permissionDenied: denied)
        }
        do {
            try scheduleRelaunch()
        } catch {
            // 重新启动助手未能启动时，恢复旧版；别报告失败却留下已替换的应用。
            do {
                try FileManager.default.moveItem(at: target, to: app)
                if let backup { try FileManager.default.moveItem(at: backup, to: target) }
            } catch {
                throw UpdateError("无法启动更新后的应用，且恢复旧版失败；请检查废纸篓中的旧版和更新文件。")
            }
            throw UpdateError("无法启动更新后的应用，旧版已恢复。")
        }
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    func show(_ release: Release, current: String = AppInfo.version) {
        available = automatic && Self.isNewer(release.version, than: current) ? release : nil
    }

    /// Numeric, part by part with optional `-dev.N` pre-release support:
    /// `1.26.20 < 1.26.21-dev.1 < 1.26.21-dev.2 < 1.26.21`. Non-numeric strings (e.g. "开发版") never ask.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parse(_ value: String) -> (core: [Int], dev: Int?)? {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.components(separatedBy: "-dev.")
            guard parts.count <= 2 else { return nil }
            let coreRaw = parts[0].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard !coreRaw.isEmpty, !coreRaw.contains(nil) else { return nil }
            let dev: Int?
            if parts.count == 2 {
                guard let n = Int(parts[1]), n >= 0 else { return nil }
                dev = n
            } else {
                dev = nil
            }
            return (coreRaw.compactMap { $0 }, dev)
        }
        guard let new = parse(candidate), let old = parse(current) else { return false }
        for index in 0..<max(new.core.count, old.core.count) {
            let a = index < new.core.count ? new.core[index] : 0
            let b = index < old.core.count ? old.core[index] : 0
            if a != b { return a > b }
        }
        switch (new.dev, old.dev) {
        case (nil, nil): return false
        case (nil, .some): return true
        case (.some, nil): return false
        case (.some(let a), .some(let b)): return a > b
        }
    }
}

/// Reports download progress and hands back the finished file (moved out of URLSession's temporary spot,
/// which is deleted as soon as the callback returns).
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void
    var continuation: CheckedContinuation<URL, Error>?

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
            continuation?.resume(throwing: UpdateChecker.UpdateError("下载失败（HTTP \(status)）。"))
            continuation = nil
            return
        }
        let kept = FileManager.default.temporaryDirectory.appending(path: "qingo-update-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            continuation?.resume(returning: kept)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: UpdateChecker.UpdateError("下载中断：\(error.localizedDescription)"))
        continuation = nil
    }
}
