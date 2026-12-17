import Foundation
import XCTest
@testable import Qingo

final class AutoCleanCLITests: XCTestCase {
    private var fakeHome: URL!

    override func setUpWithError() throws {
        fakeHome = try IsolatedFixture.root()
            .appendingPathComponent("qingo-autoclean-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let fakeHome {
            try? FileManager.default.removeItem(at: fakeHome)
        }
    }

    func testCleansAllowlistedCachesAndProtectsRedlines() throws {
        let fm = FileManager.default
        // 1. Create allowlisted cache (> 1 MB)
        let codexCache = fakeHome.appendingPathComponent("Library/Application Support/Codex/Cache", isDirectory: true)
        try fm.createDirectory(at: codexCache, withIntermediateDirectories: true)
        let dummyData = Data(repeating: 0x41, count: 1_500_000)
        try dummyData.write(to: codexCache.appendingPathComponent("cache.bin"))

        // 2. Create protected redline dirs (RecordingInbox, ms-playwright, .Trash)
        let recordingASR = fakeHome.appendingPathComponent("Library/Application Support/RecordingInbox/asr-venv", isDirectory: true)
        let playwright = fakeHome.appendingPathComponent("Library/Caches/ms-playwright", isDirectory: true)
        let trash = fakeHome.appendingPathComponent(".Trash", isDirectory: true)
        for dir in [recordingASR, playwright, trash] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try dummyData.write(to: dir.appendingPathComponent("keep.bin"))
        }

        // Dry run first: nothing deleted
        let dryReport = AutoCleanCLI.execute(home: fakeHome, dryRun: true)
        XCTAssertTrue(dryReport.dryRun)
        XCTAssertTrue(fm.fileExists(atPath: codexCache.appendingPathComponent("cache.bin").path))
        XCTAssertEqual(dryReport.freedBytes, 0)
        XCTAssertGreaterThanOrEqual(dryReport.estimatedBytes, 1_500_000)

        // Real run: allowlisted cache deleted, redlines & Trash untouched
        let report = AutoCleanCLI.execute(home: fakeHome, dryRun: false)
        XCTAssertFalse(report.dryRun)
        XCTAssertFalse(fm.fileExists(atPath: codexCache.appendingPathComponent("cache.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: recordingASR.appendingPathComponent("keep.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: playwright.appendingPathComponent("keep.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: trash.appendingPathComponent("keep.bin").path))
        XCTAssertGreaterThanOrEqual(report.trashBytes, 1_500_000)
    }

    func testUnknownElectronAndDeepModeProtectPersonalHistory() throws {
        let fm = FileManager.default
        let payload = Data(repeating: 0x42, count: 1_500_000)

        let electronGPU = fakeHome.appendingPathComponent("Library/Application Support/CustomApp/GPUCache", isDirectory: true)
        let electronLocalStorage = fakeHome.appendingPathComponent("Library/Application Support/CustomApp/Local Storage", isDirectory: true)
        let adobeMedia = fakeHome.appendingPathComponent("Library/Application Support/Adobe/Common/Media Cache Files", isDirectory: true)
        let codexOldSession = fakeHome.appendingPathComponent(".codex/sessions/2025/01", isDirectory: true)

        for dir in [electronGPU, electronLocalStorage, adobeMedia, codexOldSession] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try payload.write(to: dir.appendingPathComponent("data.bin"))
        }

        // Quick mode keeps unknown Electron folders, preserves Local Storage and does not touch Adobe deep cache
        let quickReport = AutoCleanCLI.execute(home: fakeHome, mode: .quick, dryRun: false)
        XCTAssertEqual(quickReport.mode, "quick")
        XCTAssertTrue(fm.fileExists(atPath: electronGPU.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: electronLocalStorage.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: adobeMedia.appendingPathComponent("data.bin").path))

        // Deep mode cleans Adobe Media Cache, while strictly protecting Codex personal chat history
        let deepReport = AutoCleanCLI.execute(home: fakeHome, mode: .deep, dryRun: false)
        XCTAssertEqual(deepReport.mode, "deep")
        XCTAssertFalse(fm.fileExists(atPath: adobeMedia.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: codexOldSession.appendingPathComponent("data.bin").path))
    }

    func testCleansCommonAppCachesAndStaleUpdatePackagesWhileProtectingWeChatData() throws {
        let fm = FileManager.default
        let payload = Data(repeating: 0x43, count: 1_500_000)

        // Pure regenerable app caches newly covered across macOS
        let jianyingCache = fakeHome.appendingPathComponent("Library/Caches/com.lemon.lvpro", isDirectory: true)
        let wechatCache = fakeHome.appendingPathComponent("Library/Caches/com.tencent.xinWeChat", isDirectory: true)
        let googleUpdaterCache = fakeHome.appendingPathComponent("Library/Application Support/Google/GoogleUpdater/crx_cache", isDirectory: true)
        // Protected WeChat chat container must never be touched
        let wechatData = fakeHome.appendingPathComponent("Library/Containers/com.tencent.xinWeChat/Data", isDirectory: true)
        // Generic desktop app updates/packages: one stale (>48h) and one fresh (<1h)
        let packagesDir = fakeHome.appendingPathComponent("Library/Application Support/SampleDesktopApp/updates/packages", isDirectory: true)

        for dir in [jianyingCache, wechatCache, googleUpdaterCache, wechatData, packagesDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try payload.write(to: jianyingCache.appendingPathComponent("preview.bin"))
        try payload.write(to: wechatCache.appendingPathComponent("tmp.bin"))
        try payload.write(to: googleUpdaterCache.appendingPathComponent("crx.bin"))
        try payload.write(to: wechatData.appendingPathComponent("chat.db"))

        let oldPkg = packagesDir.appendingPathComponent("old-v1.zip")
        let freshPkg = packagesDir.appendingPathComponent("new-v2.zip")
        try payload.write(to: oldPkg)
        try payload.write(to: freshPkg)
        let twoDaysAgo = Date().addingTimeInterval(-2 * 86_400)
        try fm.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: oldPkg.path)

        let report = AutoCleanCLI.execute(home: fakeHome, mode: .quick, dryRun: false)
        XCTAssertFalse(fm.fileExists(atPath: jianyingCache.appendingPathComponent("preview.bin").path))
        XCTAssertFalse(fm.fileExists(atPath: wechatCache.appendingPathComponent("tmp.bin").path))
        XCTAssertFalse(fm.fileExists(atPath: googleUpdaterCache.appendingPathComponent("crx.bin").path))
        XCTAssertFalse(fm.fileExists(atPath: oldPkg.path))
        XCTAssertTrue(fm.fileExists(atPath: freshPkg.path))
        XCTAssertTrue(fm.fileExists(atPath: wechatData.appendingPathComponent("chat.db").path))
        XCTAssertGreaterThanOrEqual(report.removedBytes, 6_000_000)

        // Active download (.part) inside updates/packages must abort cleaning that directory
        let busyPackagesDir = fakeHome.appendingPathComponent("Library/Application Support/BusyDesktopApp/updates/packages", isDirectory: true)
        try fm.createDirectory(at: busyPackagesDir, withIntermediateDirectories: true)
        let busyOldPkg = busyPackagesDir.appendingPathComponent("old.zip")
        let downloading = busyPackagesDir.appendingPathComponent("new.zip.part")
        try payload.write(to: busyOldPkg)
        try Data("downloading".utf8).write(to: downloading)
        try fm.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: busyOldPkg.path)

        _ = AutoCleanCLI.execute(home: fakeHome, mode: .quick, dryRun: false)
        XCTAssertTrue(fm.fileExists(atPath: busyOldPkg.path))
        XCTAssertTrue(fm.fileExists(atPath: downloading.path))
    }

    func testDevScannerSurfacesLargeProjectTmpAsReviewOnlyAndSkipsSmallTmp() throws {
        let fm = FileManager.default
        let projectsRoot = fakeHome.appendingPathComponent("Projects", isDirectory: true)
        let bigProject = projectsRoot.appendingPathComponent("BigAIProject", isDirectory: true)
        let smallProject = projectsRoot.appendingPathComponent("SmallAIProject", isDirectory: true)
        let bigTmp = bigProject.appendingPathComponent("tmp", isDirectory: true)
        let smallTmp = smallProject.appendingPathComponent("tmp", isDirectory: true)

        for dir in [bigTmp, smallTmp] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: bigProject.appendingPathComponent("package.json"))
        try Data("{}".utf8).write(to: smallProject.appendingPathComponent("package.json"))

        // Create sparse 105 MB file in BigAIProject/tmp and 1 MB file in SmallAIProject/tmp
        let bigFile = bigTmp.appendingPathComponent("qa-recording.bin")
        fm.createFile(atPath: bigFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: bigFile)
        try handle.truncate(atOffset: 105_000_000)
        try handle.close()
        try Data(repeating: 0x01, count: 1_000_000).write(to: smallTmp.appendingPathComponent("tiny.bin"))

        let policy = SafetyPolicy(home: fakeHome)
        let result = try DevScanner(policy: policy).scan(projectsRoot)
        XCTAssertEqual(result.projects.count, 1)
        XCTAssertEqual(result.projects.first?.name, "BigAIProject")
        let item = try XCTUnwrap(result.projects.first?.artifacts.first)
        XCTAssertEqual(item.url.lastPathComponent, "tmp")
        XCTAssertEqual(item.kind, .review)
        XCTAssertNotNil(policy.decisionNote(for: item))
    }
}
