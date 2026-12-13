import Foundation
import XCTest
@testable import Qingo

final class P0AutomationTests: XCTestCase {
    func testReportedDeltaIsNotASumOrAnEstimate() {
        let g: Int64 = 1 << 30
        let now = Date()
        func disk(_ bytes: Int64, _ uuid: String = "a") -> VolumeSpaceReading {
            .init(uuid: uuid, mount: URL(fileURLWithPath: "/"), label: "Test", available: bytes, measuredAt: now)
        }
        func run(_ status: String?, _ after: VolumeSpaceReading?, dry: Bool = false) -> AutoCleanCLI.Report {
            let items: [AutoCleanCLI.CleanedItem] = status.map {
                [.init(name: "sample", path: "/synthetic", kind: "cache", bytes: 4*g, status: $0, note: nil)]
            } ?? []
            return AutoCleanCLI.report(mode: .deep, dryRun: dry, before: disk(6*g), after: after, trashBytes: 4*g, items: items)
        }
        XCTAssertEqual(run("cleaned",disk(6*g)).freedBytes, 0)
        XCTAssertEqual(run("trashed",disk(8*g)).freedBytes, 0)
        XCTAssertEqual(run(nil,disk(8*g)).freedBytes, 0)
        XCTAssertEqual(run("failed",disk(8*g)).freedBytes, 0)
        XCTAssertEqual(run("cleaned",disk(8*g)).freedBytes, 2*g)
        XCTAssertEqual(run("cleaned",disk(12*g)).freedBytes, 4*g)
        XCTAssertEqual(run("cleaned",disk(5*g)).volumeDeltaBytes, -g)
        XCTAssertEqual(run("dry_run",disk(8*g),dry:true).estimatedBytes, 4*g)
        XCTAssertEqual(run("dry_run",disk(8*g),dry:true).freedBytes, 0)
        XCTAssertFalse(run("cleaned",nil).volumeDeltaMeasured)
        XCTAssertFalse(run("cleaned",disk(8*g,"b")).volumeDeltaMeasured)
    }

    func testExplicitScopeAndExclusionsOnly() throws {
        for args in [[], ["--mode"], ["--mode","other"], ["--mode","quick","--mode","deep"],
                     ["--mode","quick","--dryrun"], ["--mode","deep","--scope","all"]] {
            XCTAssertNil(AutoCleanCLI.requestedMode(args, dryRun: false))
        }
        for mode in ["quick", "deep"] {
            XCTAssertEqual(AutoCleanCLI.requestedMode(["--auto-clean-safe","--mode",mode,"--json"], dryRun: false)?.rawValue, mode)
        }
        let root = try IsolatedFixture.root().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = ["Library/Application Support/Codex/Cache/Cache_Data", "Library/Application Support/Caches/test-updater",
                    "Movies/JianyingPro/User Data/Download", "Library/Application Support/Google/DriveFS/id/content_cache",
                    ".claude/projects/disconnected/memory", ".codex/sessions/2025/01", ".ollama", "Coding/old-copy"]
        for path in fake {
            let folder = root.appending(path: path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: 1_500_000).write(to: folder.appending(path: "sample.bin"))
        }
        let ignored = root.appending(path: fake[0])
        let report = AutoCleanCLI.execute(home: root, mode: .deep, dryRun: true, excluded: [ignored])
        XCTAssertEqual(report.estimatedBytes, 0)
        XCTAssertFalse(report.cleanedItems.contains { $0.status == "dry_run" })
        XCTAssertTrue(report.cleanedItems.contains { $0.status == "skipped" })
        try Data([1]).write(to: ignored.appending(path: "paused.part"))
        XCTAssertEqual(AutoCleanCLI.execute(home: root, mode: .deep, dryRun: true).estimatedBytes, 0)
    }

    func testCloudAndUnknownWorkspacesAreReviewOnly() {
        for tier in [AIHiddenSpaceScanner.Tier.orphanProjectLog, .staleUpdaterOrCloud, .videoRenderCache] {
            let url=URL(fileURLWithPath: "/synthetic")
            let finding=AIHiddenSpaceScanner.Finding(id: url, url: url, toolID: "example", toolName: "example",
                title: "test", detail: "test", tier: tier, bytes: 1, modified: nil)
            XCTAssertTrue(finding.reviewOnly)
        }
    }
}
