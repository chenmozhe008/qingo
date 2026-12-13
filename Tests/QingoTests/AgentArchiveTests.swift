import Foundation
import Testing
@testable import Qingo

struct AgentArchiveTests {
    @Test func mixedCacheDoesNotBecomeAnAutomaticTarget() throws {
        let home = try IsolatedFixture.root().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        try Self.exercise(home)
    }

    static func exercise(_ home: URL) throws {
        struct Rejected: Error { let message: String }
        func verify(_ ok: Bool, _ name: String) throws {
            guard ok else { throw Rejected(message: name) }
            print("PASS:", name)
        }
        let fm = FileManager.default
        let template = Data(repeating: 0x48, count: 1_600_000)
        func make(_ name: String) throws -> URL {
            let file = home.appending(path: name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try template.write(to: file, options: .withoutOverwriting)
            return file
        }
        let cache = "Library/Application Support/Notion/Partitions/notion/Cache"
        let pending = try make(cache + "/Cache_Data/1")
        let original = AutoCleanCLI.execute(home: home, mode: .quick, dryRun: true)
        try verify(original.estimatedBytes >= 1_048_576 && original.removedBytes == 0, "before: ordinary cache preview")
        let protectedFiles = try [
            cache + "/inner/Guide.DoCcArChIvE/page",
            "Library/Caches/pip/http-v2/inner/App.xcarchive/archive",
            "Library/Application Support/Slack/Cache/.xcresult/log",
            "Library/Application Support/discord/Cache/keep.key",
            "Library/Application Support/Adobe/Common/Peak Files/Film.fcpbundle/content"
        ].map(make)
        let stale = AutoCleanCLI.execute(home: home, mode: .quick, dryRun: false)
        try verify(stale.removedBytes == 0 && stale.cleanedItems.allSatisfy { $0.status == "skipped" }, "mixed cache not executed from old preview")
        let clean = try make("Library/Application Support/Codex/Cache/Cache_Data/normal")
        let plan = AutoCleanCLI.execute(home: home, mode: .deep, dryRun: true)
        try verify(plan.cleanedItems.filter { $0.status == "dry_run" }.map(\.name) == ["Codex 界面缓存"], "only independent ordinary cache eligible")
        try verify(plan.cleanedItems.filter { $0.status == "skipped" }.count == protectedFiles.count, "archives and personal assets skipped")
        let run = AutoCleanCLI.execute(home: home, mode: .deep, dryRun: false)
        try verify(run.removedBytes == plan.estimatedBytes && !fm.fileExists(atPath: clean.path), "same scope on synthetic execution")
        let retry = AutoCleanCLI.execute(home: home, mode: .deep, dryRun: false)
        try verify(retry.removedBytes == 0 && retry.freedBytes == 0, "no re-count on replay")
        for file in [pending] + protectedFiles {
            try verify(try Data(contentsOf: file) == template, "preserved mixed cache or asset")
        }
    }
}
