import Foundation
import Testing
@testable import Qingo

struct WorktreeAndSpaceLensTests {
    private func runGit(_ dir: URL, _ args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", dir.path] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_AUTHOR_NAME"] = "Test"
        env["GIT_AUTHOR_EMAIL"] = "test@example.com"
        env["GIT_COMMITTER_NAME"] = "Test"
        env["GIT_COMMITTER_EMAIL"] = "test@example.com"
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }

    @Test func gitWorktreeHygieneClassifiesAllFourTiersFailClosed() throws {
        let tmp = CanonicalPath.url(FileManager.default.temporaryDirectory)
            .appending(path: "qingo-wt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fm = FileManager.default

        // 1) Missing Git metadata may mean an offline external volume, never auto-delete
        let brokenWT = tmp.appending(path: "broken-wt")
        try fm.createDirectory(at: brokenWT, withIntermediateDirectories: true)
        try "gitdir: /nonexistent/path/.git/worktrees/broken-wt\n".write(
            to: brokenWT.appending(path: ".git"), atomically: true, encoding: .utf8
        )

        // 2) Real git repo on `main` with 3 linked worktrees
        let repo = tmp.appending(path: "main-repo")
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        try runGit(repo, ["init", "-b", "main"])
        try "hello\n".write(to: repo.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try runGit(repo, ["add", "."])
        try runGit(repo, ["commit", "-m", "init"])

        // 2a) Clean merged worktree -> Tier 0 (safeAuto)
        let mergedWT = tmp.appending(path: "wt-merged")
        try runGit(repo, ["worktree", "add", "-b", "feat/merged", mergedWT.path, "main"])

        // 2b) Protected worktree via .fbk-keep -> Tier 3 (protected)
        let keptWT = tmp.appending(path: "wt-kept")
        try runGit(repo, ["worktree", "add", "-b", "feat/kept", keptWT.path, "main"])
        try Data().write(to: keptWT.appending(path: ".fbk-keep"))

        // 2c) Unmerged idle worktree with untracked node_modules & tracked dist -> Tier 1 (slimmable, only node_modules!)
        let slimWT = tmp.appending(path: "wt-slim")
        try runGit(repo, ["worktree", "add", "-b", "feat/unmerged", slimWT.path, "main"])
        let trackedDist = slimWT.appending(path: "dist")
        try fm.createDirectory(at: trackedDist, withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 64 * 1024).write(to: trackedDist.appending(path: "bundle.js"))
        try runGit(slimWT, ["add", "dist/bundle.js"])
        try runGit(slimWT, ["commit", "-m", "wip unmerged"])
        let untrackedNM = slimWT.appending(path: "node_modules")
        try fm.createDirectory(at: untrackedNM, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 128 * 1024).write(to: untrackedNM.appending(path: "pkg.bin"))

        // Simulate 10 days later so grace period (24h) and slimIdleDays (7d) both pass
        let futureNow = Date().addingTimeInterval(10 * 86_400)
        let hygiene = GitWorktreeHygiene(home: tmp, gracePeriodHours: 24, slimIdleDays: 7, minSlimCacheBytes: 32 * 1024)
        let report = hygiene.scan(roots: [tmp], now: futureNow, activeCWDs: [])

        let byName = Dictionary(uniqueKeysWithValues: report.entries.map { ($0.name, $0) })
        #expect(byName["broken-wt"]?.tier == .protected)
        #expect(byName["wt-merged"]?.tier == .safeAuto)
        #expect(byName["wt-kept"]?.tier == .protected)
        #expect(byName["wt-slim"]?.tier == .slimmable)
        // Must ONLY offer untracked node_modules, NEVER Git-tracked dist/
        #expect(byName["wt-slim"]?.slimCaches.map(\.name) == ["node_modules"])

        // Active process CWD must force Tier 3 protection
        let activeReport = hygiene.scan(roots: [tmp], now: futureNow, activeCWDs: [mergedWT.path])
        let activeByName = Dictionary(uniqueKeysWithValues: activeReport.entries.map { ($0.name, $0) })
        #expect(activeByName["wt-merged"]?.tier == .protected)
    }

    @Test func spaceLensHistoryDetectsDirectoryGrowthAndShrinkage() throws {
        let tmp = CanonicalPath.url(FileManager.default.temporaryDirectory)
            .appending(path: "qingo-lens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let historyFile = tmp.appending(path: "space-lens-history.json")
        let dir = tmp.appending(path: "Home")
        func entry(_ name: String, _ bytes: Int64) -> FastSizeCalculator.ChildEntry {
            FastSizeCalculator.ChildEntry(url: dir.appending(path: name), name: name, isDirectory: true, bytes: bytes, isMeasuring: false)
        }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // First visit records baseline -> no diff yet
        let firstDiff = SpaceLensHistory.recordAndCompare(
            directory: dir,
            entries: [entry(".codex", 2_000_000_000), entry("Caches", 1_000_000_000), entry("Tiny", 5_000_000)],
            now: t0,
            fileURL: historyFile
        )
        #expect(firstDiff == nil)

        // Second visit: .codex grew by +2.5 GB, Caches shrank by -600 MB, Tiny grew by +2 MB (below 10 MB noise)
        let secondDiff = SpaceLensHistory.recordAndCompare(
            directory: dir,
            entries: [entry(".codex", 4_500_000_000), entry("Caches", 400_000_000), entry("Tiny", 7_000_000)],
            now: t0.addingTimeInterval(3600),
            fileURL: historyFile
        )
        let diff = try #require(secondDiff)
        #expect(diff.totalDelta == 1_902_000_000)
        #expect(diff.childDeltas[".codex"] == 2_500_000_000)
        #expect(diff.childDeltas["Caches"] == -600_000_000)
        #expect(diff.childDeltas["Tiny"] == nil)
        #expect(diff.topGrowers.first?.name == ".codex")
    }

    @MainActor @Test func spaceLensExplanationsCoverAIAndSystemFolders() {
        let home = URL(fileURLWithPath: "/Users/test")
        let policy = SafetyPolicy(home: home)

        let codex = FastSizeCalculator.ChildEntry(url: home.appending(path: ".codex"), name: ".codex", isDirectory: true, bytes: 1_000, isMeasuring: false)
        let codexInfo = SpaceLensStore.explanation(for: codex, home: home, policy: policy)
        #expect(codexInfo?.safety == .caution)

        let nm = FastSizeCalculator.ChildEntry(url: home.appending(path: "Coding/app/node_modules"), name: "node_modules", isDirectory: true, bytes: 1_000, isMeasuring: false)
        let nmInfo = SpaceLensStore.explanation(for: nm, home: home, policy: policy)
        #expect(nmInfo?.safety == .safe)

        let lib = FastSizeCalculator.ChildEntry(url: home.appending(path: "Library"), name: "Library", isDirectory: true, bytes: 1_000, isMeasuring: false)
        let libInfo = SpaceLensStore.explanation(for: lib, home: home, policy: policy)
        #expect(libInfo?.safety == .protect)
    }
}
