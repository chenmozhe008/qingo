import Foundation
import XCTest
@testable import Qingo

final class AutoCleanCLITests: XCTestCase {
    private var fakeHome: URL!

    override func setUpWithError() throws {
        fakeHome = FileManager.default.temporaryDirectory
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
        let dryReport = AutoCleanCLI.execute(home: fakeHome, dryRun: true, includeCLI: false)
        XCTAssertTrue(dryReport.dryRun)
        XCTAssertTrue(fm.fileExists(atPath: codexCache.appendingPathComponent("cache.bin").path))
        XCTAssertGreaterThanOrEqual(dryReport.freedBytes, 1_500_000)

        // Real run: allowlisted cache deleted, redlines & Trash untouched
        let report = AutoCleanCLI.execute(home: fakeHome, dryRun: false, includeCLI: false)
        XCTAssertFalse(report.dryRun)
        XCTAssertFalse(fm.fileExists(atPath: codexCache.appendingPathComponent("cache.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: recordingASR.appendingPathComponent("keep.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: playwright.appendingPathComponent("keep.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: trash.appendingPathComponent("keep.bin").path))
        XCTAssertGreaterThanOrEqual(report.trashBytes, 1_500_000)
    }

    func testDynamicElectronAndDeepModeProtectPersonalHistory() throws {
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

        // Quick mode cleans dynamic Electron leaf cache, preserves Local Storage and does not touch Adobe deep cache
        let quickReport = AutoCleanCLI.execute(home: fakeHome, mode: .quick, dryRun: false, includeCLI: false)
        XCTAssertEqual(quickReport.mode, "quick")
        XCTAssertFalse(fm.fileExists(atPath: electronGPU.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: electronLocalStorage.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: adobeMedia.appendingPathComponent("data.bin").path))

        // Deep mode cleans Adobe Media Cache, while strictly protecting Codex personal chat history
        let deepReport = AutoCleanCLI.execute(home: fakeHome, mode: .deep, dryRun: false, includeCLI: false)
        XCTAssertEqual(deepReport.mode, "deep")
        XCTAssertFalse(fm.fileExists(atPath: adobeMedia.appendingPathComponent("data.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: codexOldSession.appendingPathComponent("data.bin").path))
    }
}
