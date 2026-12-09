import Foundation

/// Deterministic, zero-write Git worktree hygiene engine inspired by `fireworks-branch-killer`.
///
/// Key safety invariants (4-Tier Fail-Closed):
/// - All read-only Git probes pass `--no-optional-locks` (zero writes to `.git/objects`).
/// - Batched `lsof -d cwd` detects live processes working inside a worktree.
/// - Tier 3 (Protected): <24h grace period, `.fbk-keep`, `index.lock`, `git worktree lock`,
///   protected base/release branch, active process CWD, or failed `git status` (fail-closed).
/// - Tier 0 (Safe Auto): broken `.git` pointer, or clean linked worktree confirmed merged into base branch.
/// - Tier 1 (Slimmable): idle (>=7d) linked worktree containing regenerable build/dep caches verified
///   via `git ls-files` to contain ZERO tracked files.
/// - Tier 2 (Review Needed): dirty working tree, unmerged branch, or unknown base branch (never auto-cleaned).
/// - Every cleanup action moves targets to Finder Trash (reversible) rather than permanent `rm -rf`.
struct GitWorktreeHygiene: Sendable {
    enum Tier: Int, Codable, Sendable, Comparable {
        case safeAuto = 0
        case slimmable = 1
        case reviewNeeded = 2
        case protected = 3

        static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }

        var badge: String {
            switch self {
            case .safeAuto: "已完成 · 可清理"
            case .slimmable: "闲置缓存 · 可瘦身"
            case .reviewNeeded: "有未提交改动"
            case .protected: "使用中 · 已保护"
            }
        }
    }

    struct SlimCache: Identifiable, Equatable, Codable, Sendable {
        let id: URL
        let name: String
        let bytes: Int64
    }

    struct Entry: Identifiable, Equatable, Codable, Sendable {
        let id: URL
        let name: String
        let mainRepoURL: URL?
        let branch: String?
        let baseBranch: String?
        let tier: Tier
        let reason: String
        let totalBytes: Int64
        let slimCaches: [SlimCache]
        let idleDays: Int

        var slimBytes: Int64 { slimCaches.reduce(0) { $0 + $1.bytes } }
        var reclaimableBytes: Int64 {
            switch tier {
            case .safeAuto: totalBytes
            case .slimmable: slimBytes
            case .reviewNeeded, .protected: 0
            }
        }
    }

    struct Report: Equatable, Codable, Sendable {
        let scannedAt: Date
        let entries: [Entry]

        var reclaimableBytes: Int64 { entries.reduce(0) { $0 + $1.reclaimableBytes } }
        var actionableCount: Int { entries.filter { $0.tier == .safeAuto || $0.tier == .slimmable }.count }
    }

    static let slimCandidateNames: [String] = [
        "node_modules", ".next", "target", ".build", "dist", "build", ".venv", "venv", ".nuxt", ".turbo"
    ]
    static let skipTraversalNames: Set<String> = [
        ".git", "node_modules", ".build", "target", "dist", "build", ".venv", "venv", "Pods", ".Trash", "Library"
    ]
    static let protectedBranchExact: Set<String> = ["main", "master", "develop", "dev", "prod", "production", "trunk"]

    let home: URL
    let gracePeriodHours: Double
    let slimIdleDays: Int
    let minSlimCacheBytes: Int64

    init(
        home: URL = AppHome.url,
        gracePeriodHours: Double = 24,
        slimIdleDays: Int = 7,
        minSlimCacheBytes: Int64 = 5_000_000
    ) {
        self.home = CanonicalPath.url(home)
        self.gracePeriodHours = gracePeriodHours
        self.slimIdleDays = slimIdleDays
        self.minSlimCacheBytes = minSlimCacheBytes
    }

    /// Standard search roots: the user's code folder + common AI coding agent worktree roots.
    func defaultRoots(codeRoot: URL) -> [URL] {
        let candidates = [
            codeRoot,
            home.appending(path: ".claude/worktrees"),
            home.appending(path: ".codex/worktrees"),
            home.appending(path: ".amy/worktrees"),
            home.appending(path: ".t3/worktrees"),
        ]
        var seen = Set<String>()
        var result: [URL] = []
        let fm = FileManager.default
        for url in candidates {
            let canonical = CanonicalPath.url(url)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: canonical.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if seen.insert(canonical.path).inserted {
                result.append(canonical)
            }
        }
        return result
    }

    /// Scans `roots` for linked Git worktrees and classifies each into the 4-tier safety model.
    func scan(roots: [URL], now: Date = Date(), activeCWDs: Set<String>? = nil) -> Report {
        let discovered = discoverLinkedWorktrees(in: roots)
        guard !discovered.isEmpty else {
            return Report(scannedAt: now, entries: [])
        }
        let cwds = activeCWDs ?? Self.captureActiveCWDs()
        var entries: [Entry] = []
        entries.reserveCapacity(discovered.count)
        for wtURL in discovered {
            if let entry = classifyWorktree(at: wtURL, activeCWDs: cwds, now: now) {
                entries.append(entry)
            }
        }
        entries.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.reclaimableBytes != rhs.reclaimableBytes { return lhs.reclaimableBytes > rhs.reclaimableBytes }
            return lhs.totalBytes > rhs.totalBytes
        }
        return Report(scannedAt: now, entries: entries)
    }

    /// Discovers linked worktrees (directories containing a `.git` regular file with `gitdir: ...`) up to depth 3.
    func discoverLinkedWorktrees(in roots: [URL], maxDepth: Int = 3) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        var seen = Set<String>()

        func walk(_ dir: URL, depth: Int) {
            let canonical = CanonicalPath.url(dir)
            guard seen.insert(canonical.path).inserted else { return }

            let dotGit = canonical.appending(path: ".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
                if !isDir.boolValue, Self.parseGitDirPointer(dotGitFile: dotGit) != nil {
                    found.append(canonical)
                    return
                }
                // Primary repo: still check nested agent worktree containers directly inside it (depth + 1)
                if depth < maxDepth {
                    for sub in [".worktrees", "worktrees", ".claude/worktrees", ".codex/worktrees"] {
                        let nested = canonical.appending(path: sub)
                        var nestedDir: ObjCBool = false
                        if fm.fileExists(atPath: nested.path, isDirectory: &nestedDir), nestedDir.boolValue {
                            walk(nested, depth: depth + 1)
                        }
                    }
                }
                return
            }

            guard depth < maxDepth else { return }
            guard let children = try? fm.contentsOfDirectory(
                at: canonical,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ) else { return }

            for child in children {
                let name = child.lastPathComponent
                if Self.skipTraversalNames.contains(name) { continue }
                guard let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      vals.isDirectory == true, vals.isSymbolicLink != true else { continue }
                // Skip unrelated hidden directories except known agent worktree containers
                if name.hasPrefix("."), !Self.isKnownWorktreeContainer(name) { continue }
                walk(child, depth: depth + 1)
            }
        }

        for root in roots {
            walk(root, depth: 0)
        }
        return found
    }

    private static func isKnownWorktreeContainer(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == ".worktrees" || lower == ".claude" || lower == ".codex"
            || lower == ".amy" || lower == ".t3" || lower.hasPrefix(".scratch-")
    }

    static func parseGitDirPointer(dotGitFile: URL) -> URL? {
        guard let text = try? String(contentsOf: dotGitFile, encoding: .utf8) else { return nil }
        guard let firstLine = text.split(whereSeparator: \.isNewline).first else { return nil }
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("gitdir:") else { return nil }
        let rawPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard !rawPath.isEmpty else { return nil }
        if rawPath.hasPrefix("/") {
            return URL(fileURLWithPath: rawPath).standardizedFileURL
        }
        return dotGitFile.deletingLastPathComponent().appending(path: rawPath).standardizedFileURL
    }

    static func isProtectedBranch(_ branch: String?) -> Bool {
        guard let branch = branch?.trimmingCharacters(in: .whitespacesAndNewlines), !branch.isEmpty else {
            return false
        }
        let lower = branch.lowercased()
        if protectedBranchExact.contains(lower) { return true }
        return lower.hasPrefix("release/") || lower.hasPrefix("prod/") || lower.hasPrefix("hotfix/")
    }

    private func classifyWorktree(at wtURL: URL, activeCWDs: Set<String>, now: Date) -> Entry? {
        let fm = FileManager.default
        let dotGit = wtURL.appending(path: ".git")
        guard let gitDir = Self.parseGitDirPointer(dotGitFile: dotGit) else { return nil }

        let totalBytes = Self.directorySize(at: wtURL)
        let lastActivity = Self.lastActivityDate(worktree: wtURL, gitDir: gitDir)
        let idleSeconds = max(0, now.timeIntervalSince(lastActivity))
        let idleDays = Int(idleSeconds / 86_400)
        let wtPath = CanonicalPath.url(wtURL).path

        // 1. Broken worktree pointer -> Tier 0 (unless active process or .fbk-keep)
        var gitDirIsDir: ObjCBool = false
        if !fm.fileExists(atPath: gitDir.path, isDirectory: &gitDirIsDir) || !gitDirIsDir.boolValue {
            if fm.fileExists(atPath: wtURL.appending(path: ".fbk-keep").path) {
                return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: nil, branch: nil, baseBranch: nil,
                             tier: .protected, reason: "存在 .fbk-keep 保护标记", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
            }
            if Self.hasActiveProcess(in: wtPath, activeCWDs: activeCWDs) {
                return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: nil, branch: nil, baseBranch: nil,
                             tier: .protected, reason: "有活跃进程正在此目录工作", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
            }
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: nil, branch: nil, baseBranch: nil,
                         tier: .safeAuto, reason: "损坏的 Worktree 指针（原仓库元数据已不存在）", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }

        let mainRepoURL = Self.resolveMainRepo(fromGitDir: gitDir)
        let branch = Self.currentBranch(in: wtURL)
        let baseBranch = Self.detectBaseBranch(in: mainRepoURL ?? wtURL)

        // 2. Tier 3 Hard Guards (Fail-Closed)
        if fm.fileExists(atPath: wtURL.appending(path: ".fbk-keep").path) {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "存在 .fbk-keep 保护标记", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        if fm.fileExists(atPath: gitDir.appending(path: "locked").path) {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "已被 git worktree lock 锁定", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        if fm.fileExists(atPath: gitDir.appending(path: "index.lock").path) {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "存在 index.lock（Git 正在操作）", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        if Self.hasActiveProcess(in: wtPath, activeCWDs: activeCWDs) {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "有终端或 Agent 进程正在此目录工作", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        if Self.isProtectedBranch(branch) {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "检出受保护主干分支（\(branch ?? "")）", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        if idleSeconds < gracePeriodHours * 3600 {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "\(Int(gracePeriodHours)) 小时冷却保护期内（最近有活动）", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }

        // Fail-Closed: if `git status` errors, refuse cleanup (Tier 3)
        guard let statusOut = Self.runGit(in: wtURL, args: ["status", "--porcelain"]) else {
            return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                         tier: .protected, reason: "Git 状态探测失败（Fail-Closed 保护）", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
        }
        let isClean = statusOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // 3. Tier 0 Safe Auto: clean working tree + no branch stash + confirmed merged into base branch
        if isClean, let base = baseBranch, !Self.hasBranchStash(in: wtURL, branch: branch) {
            let isAncestor = Self.runGitExitCode(in: wtURL, args: ["merge-base", "--is-ancestor", "HEAD", base]) == 0
            let isCherryClean: Bool = {
                guard !isAncestor, let cherry = Self.runGit(in: wtURL, args: ["cherry", base, "HEAD"]) else { return false }
                let lines = cherry.split(whereSeparator: \.isNewline)
                return !lines.isEmpty && !lines.contains { $0.hasPrefix("+") }
            }()
            if isAncestor || isCherryClean {
                let label = branch ?? "detached HEAD"
                return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: base,
                             tier: .safeAuto, reason: "分支「\(label)」已合入 \(base) · 工作区干净", totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
            }
        }

        // 4. Tier 1 Slimmable: idle >= slimIdleDays + untracked regenerable build/dep caches
        if idleDays >= slimIdleDays {
            let slimCaches = findUntrackedSlimCaches(in: wtURL)
            if !slimCaches.isEmpty {
                let names = slimCaches.prefix(3).map(\.name).joined(separator: "、")
                return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                             tier: .slimmable, reason: "闲置 \(idleDays) 天 · 可瘦身 \(names)（保留代码与提交）", totalBytes: totalBytes, slimCaches: slimCaches, idleDays: idleDays)
            }
        }

        // 5. Tier 2 Review Needed
        let reviewReason: String
        if !isClean {
            reviewReason = "存在未提交改动，需人工确认"
        } else if baseBranch == nil {
            reviewReason = "未识别到标准主干分支，需人工确认"
        } else {
            reviewReason = "分支「\(branch ?? "detached HEAD")」尚有未合入 \(baseBranch!) 的提交"
        }
        return Entry(id: wtURL, name: wtURL.lastPathComponent, mainRepoURL: mainRepoURL, branch: branch, baseBranch: baseBranch,
                     tier: .reviewNeeded, reason: reviewReason, totalBytes: totalBytes, slimCaches: [], idleDays: idleDays)
    }

    private func findUntrackedSlimCaches(in wtURL: URL) -> [SlimCache] {
        let fm = FileManager.default
        var caches: [SlimCache] = []
        for name in Self.slimCandidateNames {
            let dir = wtURL.appending(path: name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            // Verify ZERO Git-tracked files inside this cache directory before offering slimming.
            guard let tracked = Self.runGit(in: wtURL, args: ["ls-files", "--", name]),
                  tracked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let size = Self.directorySize(at: dir)
            guard size >= minSlimCacheBytes else { continue }
            caches.append(SlimCache(id: dir, name: name, bytes: size))
        }
        return caches.sorted { $0.bytes > $1.bytes }
    }

    // MARK: - Safe Reversible Actions

    /// Moves a Tier 0 worktree to Trash (reversible) and prunes Git worktree metadata in its main repo.
    func trashSafeWorktree(_ entry: Entry) throws -> Int64 {
        guard entry.tier == .safeAuto else { throw TrashError.notEligible }
        guard !FileManager.default.fileExists(atPath: entry.id.appending(path: ".fbk-keep").path) else {
            throw TrashError.notEligible
        }
        let cwds = Self.captureActiveCWDs()
        guard !Self.hasActiveProcess(in: CanonicalPath.url(entry.id).path, activeCWDs: cwds) else {
            throw TrashError.notEligible
        }
        var resulting: NSURL?
        try FileManager.default.trashItem(at: entry.id, resultingItemURL: &resulting)
        if let mainRepo = entry.mainRepoURL, FileManager.default.fileExists(atPath: mainRepo.path) {
            _ = Self.runGitExitCode(in: mainRepo, args: ["worktree", "prune"])
        }
        return entry.totalBytes
    }

    /// Moves only verified untracked build/dep cache directories inside a Tier 1 worktree to Trash.
    func slimWorktreeCaches(_ entry: Entry) -> (moved: [(url: URL, bytes: Int64)], failed: Int) {
        guard entry.tier == .slimmable || entry.tier == .safeAuto else { return ([], 0) }
        var moved: [(url: URL, bytes: Int64)] = []
        var failed = 0
        for cache in entry.slimCaches {
            // Re-verify zero tracked files right before moving to Trash.
            guard let tracked = Self.runGit(in: entry.id, args: ["ls-files", "--", cache.name]),
                  tracked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                failed += 1
                continue
            }
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: cache.id, resultingItemURL: &resulting)
                moved.append((cache.id, cache.bytes))
            } catch {
                failed += 1
            }
        }
        return (moved, failed)
    }

    // MARK: - Git & Process Helpers (Zero-Write)

    private static func resolveMainRepo(fromGitDir gitDir: URL) -> URL? {
        let commonFile = gitDir.appending(path: "commondir")
        guard let rel = try? String(contentsOf: commonFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !rel.isEmpty else {
            return nil
        }
        let commonURL = rel.hasPrefix("/")
            ? URL(fileURLWithPath: rel).standardizedFileURL
            : gitDir.appending(path: rel).standardizedFileURL
        // `commonURL` is typically `<mainRepo>/.git`
        if commonURL.lastPathComponent == ".git" {
            return commonURL.deletingLastPathComponent()
        }
        return commonURL
    }

    private static func currentBranch(in wtURL: URL) -> String? {
        guard let out = runGit(in: wtURL, args: ["symbolic-ref", "--short", "-q", "HEAD"]) else { return nil }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func detectBaseBranch(in repoURL: URL) -> String? {
        if let sym = runGit(in: repoURL, args: ["symbolic-ref", "-q", "refs/remotes/origin/HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           sym.hasPrefix("refs/remotes/origin/") {
            let short = String(sym.dropFirst("refs/remotes/origin/".count))
            if protectedBranchExact.contains(short.lowercased()) {
                if runGitExitCode(in: repoURL, args: ["rev-parse", "--verify", "--quiet", short]) == 0 {
                    return short
                }
                return "origin/\(short)"
            }
        }
        for candidate in ["main", "master", "develop", "dev", "origin/main", "origin/master", "origin/develop"] {
            if runGitExitCode(in: repoURL, args: ["rev-parse", "--verify", "--quiet", candidate]) == 0 {
                return candidate
            }
        }
        return nil
    }

    private static func hasBranchStash(in wtURL: URL, branch: String?) -> Bool {
        guard let out = runGit(in: wtURL, args: ["stash", "list"]) else { return false }
        let lines = out.split(whereSeparator: \.isNewline)
        guard !lines.isEmpty else { return false }
        if let branch {
            return lines.contains { $0.contains("On \(branch):") || $0.contains("WIP on \(branch):") }
        }
        return lines.contains { $0.contains("(no branch)") }
    }

    private static func lastActivityDate(worktree: URL, gitDir: URL) -> Date {
        let probes = [
            worktree,
            gitDir.appending(path: "index"),
            gitDir.appending(path: "HEAD"),
            gitDir.appending(path: "logs/HEAD"),
        ]
        var newest = Date.distantPast
        for url in probes {
            var st = stat()
            if lstat(url.path, &st) == 0 {
                let d = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                if d > newest { newest = d }
            }
        }
        return newest == .distantPast ? Date() : newest
    }

    private static func hasActiveProcess(in canonicalPath: String, activeCWDs: Set<String>) -> Bool {
        let prefix = canonicalPath + "/"
        return activeCWDs.contains { $0 == canonicalPath || $0.hasPrefix(prefix) }
    }

    private static func captureActiveCWDs(timeout: TimeInterval = 4) -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-d", "cwd", "-F", "n", "-n", "-P"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        var cwds = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) where line.first == "n" {
            let path = String(line.dropFirst())
            if path.hasPrefix("/") {
                cwds.insert(path)
            }
        }
        return cwds
    }

    private static func runGit(in directory: URL, args: [String], timeout: TimeInterval = 5) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["--no-optional-locks", "-C", directory.path] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func runGitExitCode(in directory: URL, args: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["--no-optional-locks", "-C", directory.path] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return -1
        }
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
