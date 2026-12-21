import Foundation
import Testing
@testable import Qingo

struct CleanupFollowupTests {
    @Test func smartOrphansLeaveBlockedRowsOutOfTheOneClickTotalUntilReassessment() {
        let a = AppTrace(id: URL(fileURLWithPath: "/tmp/synthetic-a"), kind: .caches, bytes: 168_000,
                         identity: FileIdentity(device: 1, inode: 2), isDirectory: false)
        let b = AppTrace(id: URL(fileURLWithPath: "/tmp/synthetic-b"), kind: .logs, bytes: 32,
                         identity: FileIdentity(device: 1, inode: 3), isDirectory: false)
        let groups = [OrphanGroup(id: "dev.fixture.stale", traces: [a]), OrphanGroup(id: "dev.fixture.mixed", traces: [a, b])]
        let deferred = ScanStore.eligibleSmartOrphans(groups, blockedPaths: [a.url.path])
        #expect(deferred.map(\.id) == ["dev.fixture.mixed"])
        #expect(deferred.map(\.bytes) == [32])
        #expect(ScanStore.eligibleSmartOrphans(groups, blockedPaths: []).count == 2)
    }

    @Test func orphanMoveDistinguishesMissingAndChangedWithoutTouchingAnyRealFile() throws {
        try withHome { home in
            let url = home.appending(path: "Library/Caches/dev.fixture.stale")
            let trace = AppTrace(id: url, kind: .caches, bytes: 168_000,
                                 identity: FileIdentity(device: 0, inode: 0), isDirectory: false)
            let service = AppUninstaller(policy: SafetyPolicy(home: home))
            #expect(throws: TrashError.gone) { try service.moveTrace(trace) }
            try file(url, Data([1, 2, 3]))
            #expect(throws: TrashError.changed) { try service.moveTrace(trace) }
            #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
        }
    }

    @Test func swapDetailsStartAtFiveDecimalGigabytes() {
        #expect(!SmartCleanHomeView.showsSwapDetails(0))
        #expect(!SmartCleanHomeView.showsSwapDetails(4_999_999_999))
        #expect(SmartCleanHomeView.showsSwapDetails(5_000_000_000))
        #expect(SmartCleanHomeView.showsSwapDetails(9_000_000_000))
    }

    @Test func cleanupReportSeparatesActionsFromActualSpace() {
        let now = Date()
        let disk = URL(fileURLWithPath: "/")
        let before = VolumeSpaceReading(uuid: "disk", mount: disk, label: "Mac", available: 100, measuredAt: now)
        let after = VolumeSpaceReading(uuid: "disk", mount: disk, label: "Mac", available: 100, measuredAt: now.addingTimeInterval(1))
        var report = CleanupReport(movedCount: 1, movedBytes: 200, failures: [], openApps: [], purgedCount: 2, purgedBytes: 300)
        #expect(report.actionSummary.contains("已移到废纸篓 1 项"))
        #expect(report.actionSummary.contains("已清理 2 项缓存"))
        #expect(!report.actionSummary.contains("释放"))
        report.volumeReadings = [CleanupVolumeReading(before: before, afterMove: nil)]
        #expect(report.measuredSpaceChanges.isEmpty)
        report.volumeReadings = [CleanupVolumeReading(before: before, afterMove: after)]
        #expect(report.measuredSpaceChanges.map(\.text) == ["Mac可用空间：无变化"])
    }

    @Test func volumeChangesUseTheSameDiskAndForwardTime() throws {
        let now = Date()
        let before = VolumeSpaceReading(uuid: "disk-one", mount: URL(fileURLWithPath: "/"),
                                        label: "Mac", available: 100, measuredAt: now)
        let after = VolumeSpaceReading(uuid: "disk-one", mount: before.mount,
                                       label: "Mac", available: 70, measuredAt: now.addingTimeInterval(1))
        let different = VolumeSpaceReading(uuid: "disk-two", mount: before.mount,
                                           label: "Mac", available: 120, measuredAt: now.addingTimeInterval(1))
        #expect(after.change(since: before) == -30)
        #expect(before.change(since: after) == nil)
        #expect(different.change(since: before) == nil)
        #expect((try JSONDecoder().decode(VolumeSpaceReading.self, from: JSONEncoder().encode(before))) == before)
        let measured = try #require(VolumeSpaceReading.read(at: FileManager.default.temporaryDirectory))
        #expect(!measured.uuid.isEmpty && measured.available >= 0)
    }

    @Test func trashMayBeEmptyWithoutConflatingLinksAndUnreadableTrees() throws {
        try withHome { home in
            let trash = home.appending(path: ".Trash")
            #expect(DirectoryOccupancy.bytes(at: trash, missingIsEmpty: true) == 0)
            #expect(DirectoryOccupancy.bytes(at: trash) == nil)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            #expect(DirectoryOccupancy.bytes(at: trash) == 0)
            let file = trash.appending(path: "data")
            try Data(repeating: 1, count: 1000).write(to: file)
            let allocated = try #require(DirectoryOccupancy.bytes(at: trash))
            #expect(allocated >= 1000)
            try FileManager.default.linkItem(at: file, to: trash.appending(path: "hard-link"))
            let alias = home.appending(path: "trash-alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: trash)
            #expect(DirectoryOccupancy.bytes(at: trash) == allocated)
            #expect(DirectoryOccupancy.bytes(at: alias) == nil)
        }
    }

    @Test func updaterStagingIsReadOnlyButSiblingBrowserCachesRemainCleanable() throws {
        try withHome { home in
            let paths = [
                "Library/Caches/com.example.editor/org.sparkle-project.Sparkle/Installation/build-current",
                "Library/Caches/com.example.editor/Code Cache",
                "Library/Caches/com.example.editor.ShipIt/update.current",
                "Library/Application Support/Caches/another-updater/pending"
            ]
            for path in paths { try file(home.appending(path: path + "/data"), Data([1])) }
            let policy = SafetyPolicy(home: home)
            let scanner = DiskScanner(policy: policy)
            let parent = home.appending(path: "Library/Caches/com.example.editor")
            for result in try [scanner.scanKnownCaches(), scanner.scan(home)] {
                let safe = Set(result.items.filter(\.canTrash).map(\.url.path))
                #expect(safe == [home.appending(path: paths[1]).path])
                #expect(result.items.count { $0.kind == .review && $0.note.contains("应用更新暂存") } == 3)
            }
            let identity = try #require(TrashService.currentIdentity(parent))
            let stale = ScanItem(id: parent, url: parent, kind: .cache, risk: .b, bytes: 5000,
                                 note: "旧扫描缓存", canTrash: true, identity: identity)
            #expect(throws: TrashError.notEligible) { try TrashService(policy: policy).moveToTrash(stale) }
            #expect(FileManager.default.fileExists(atPath: home.appending(path: paths[0] + "/data").path))
        }
    }

    @Test func playwrightPreviewRespectsVersionsAndFlagsBrokenRegistrations() throws {
        try withHome { home in
            let root = home.appending(path: "Library/Caches/ms-playwright")
            let references = root.appending(path: ".links")
            let package = home.appending(path: "fixture-playwright-package")
            try file(package.appending(path: "browsers.json"), Data("""
                {"browsers":[{"name":"chromium","revision":"1217"},{"name":"webkit","revision":"2272",
                "revisionOverrides":{"mac14":"2251"}}]}
                """.utf8))
            try file(references.appending(path: "one"), Data(package.path.utf8))
            for name in ["chromium-1217", "chromium-1223", "webkit-2251"] {
                try file(root.appending(path: name + "/INSTALLATION_COMPLETE"), Data())
            }
            try file(root.appending(path: "chromium-1248/partial"), Data())
            let complete = try PlaywrightPreview.scan(home: home, environment: [:])
            let states = Dictionary(uniqueKeysWithValues: complete.entries.map { ($0.url.lastPathComponent, $0.state) })
            #expect(states["chromium-1217"] == .registered)
            #expect(states["chromium-1223"] == .unlisted)
            #expect(states["webkit-2251"] == .registered)
            #expect(states["chromium-1248"] == .incomplete)

            let custom = try PlaywrightPreview.scan(home: home, environment: ["PLAYWRIGHT_BROWSERS_PATH": "0"])
            #expect(custom.customRoot)
            #expect(!custom.entries.contains { $0.state == .unlisted })

            try file(references.appending(path: "broken"), Data(home.appending(path: "no-project").path.utf8))
            let uncertain = try PlaywrightPreview.scan(home: home, environment: [:])
            #expect(uncertain.unreadableRegistrations == 1)
            #expect(uncertain.entries.first { $0.url.lastPathComponent == "chromium-1223" }?.state == .unknown)

            try FileManager.default.createDirectory(at: root.appending(path: "__dirlock"), withIntermediateDirectories: true)
            #expect(try PlaywrightPreview.scan(home: home, environment: [:]).isInstalling)
        }
    }

    @Test func sameVersionAndUnrecognizedClonesNeverCountAsObsolete() {
        #expect(Leftovers.isObsolete("158.0.7.51", installed: "158.0.8127.36"))
        #expect(!Leftovers.isObsolete("158.0.8127.36", installed: "158.0.8127.36"))
        #expect(!Leftovers.isObsolete("159.0.8127.36", installed: "158.0.8127.36"))
        #expect(!Leftovers.isObsolete("unknown", installed: "158.0.8127.36"))
    }

    @Test func scanEventsKeepTheLatestProgressAndDrainItemsOnce() {
        let feed = ScanEventBuffer()
        let url = URL(fileURLWithPath: "/tmp/test-cache")
        let found = ScanItem(id: url, url: url, kind: .cache, risk: .a, bytes: 5,
                             note: "", canTrash: true, identity: FileIdentity(device: 1, inode: 2))
        feed.record(ScanProgress(scannedCount: 100, currentFolder: "a"))
        feed.record(found)
        feed.record(ScanProgress(scannedCount: 200, currentFolder: "b"))
        let first = feed.drain()
        #expect(first.progress?.scannedCount == 200)
        #expect(first.items.map(\.url) == [url])
        let next = feed.drain()
        #expect(next.progress == nil && next.items.isEmpty)
    }

    @Test func directPurgeRemovesReadOnlyGoStyleModuleCacheDirectories() async throws {
        try await withHomeAsync { home in
            let cacheRoot = home.appending(path: "Library/Caches/FixtureBuild")
            let modDir = cacheRoot.appending(path: "gopath/pkg/mod/example.org@v1.0.0/sub")
            let modFile = modDir.appending(path: "file.go")
            let pkgDir = modDir.deletingLastPathComponent()
            try file(modFile, Data(repeating: 0x42, count: 4096))
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: modFile.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: modDir.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: pkgDir.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pkgDir.path)
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: modDir.path)
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: modFile.path)
            }

            let policy = SafetyPolicy(home: home)
            let identity = try #require(TrashService.currentIdentity(cacheRoot))
            let item = ScanItem(id: cacheRoot, url: cacheRoot, kind: .cache, risk: .b, bytes: 4096,
                                note: "应用缓存，下次使用时自动重建。", canTrash: true, identity: identity, allocatedBytes: 4096)
            let outcome = await TrashService.purgeAll([item], policy: policy)
            #expect(outcome.purgedCount == 1)
            #expect(outcome.failures.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: cacheRoot.path))
        }
    }

    @Test func directPurgeRefusesLockedFilesWithClearReasonAndDoesNotMaskError() async throws {
        try await withHomeAsync { home in
            let cacheRoot = home.appending(path: "Library/Caches/LockedCache")
            let lockedFile = cacheRoot.appending(path: "locked.dat")
            try file(lockedFile, Data(repeating: 0x55, count: 2048))
            let rc = chflags(lockedFile.path, UInt32(UF_IMMUTABLE))
            #expect(rc == 0)
            defer { _ = chflags(lockedFile.path, 0) }

            let policy = SafetyPolicy(home: home)
            let identity = try #require(TrashService.currentIdentity(cacheRoot))
            let item = ScanItem(id: cacheRoot, url: cacheRoot, kind: .cache, risk: .b, bytes: 2048,
                                note: "应用缓存，下次使用时自动重建。", canTrash: true, identity: identity, allocatedBytes: 2048)
            let outcome = await TrashService.purgeAll([item], policy: policy)
            #expect(outcome.purgedCount == 0)
            #expect(outcome.failures.count == 1)
            #expect(outcome.failures.first?.reason.contains("锁定") == true)
            #expect(FileManager.default.fileExists(atPath: lockedFile.path))
        }
    }

    @Test @MainActor func failedCacheItemsAreExcludedFromEligibleItemsAndRemeasured() async throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let home = CanonicalPath.url(tmp)

        let cacheRoot = home.appending(path: "Library/Caches/PartialCache")
        let writableFile = cacheRoot.appending(path: "writable.bin")
        let lockedFile = cacheRoot.appending(path: "locked.bin")
        try file(writableFile, Data(repeating: 0x11, count: 32_768))
        try file(lockedFile, Data(repeating: 0x22, count: 4_096))
        let rc = chflags(lockedFile.path, UInt32(UF_IMMUTABLE))
        #expect(rc == 0)
        defer { _ = chflags(lockedFile.path, 0) }

        let policy = SafetyPolicy(home: home)
        let store = ScanStore(policy: policy)
        store.minShownBytes = 0
        store.includeOrphansInSmartClean = false
        store.setRoot(home)
        let scanned = try DiskScanner(policy: policy).scanKnownCaches()
        let initialBytes = try #require(scanned.items.first(where: { $0.url.path == cacheRoot.path })?.bytes)
        store.result = scanned
        store.selectAllEligible()
        #expect(store.eligibleItems.count == 1)

        store.triggerSmartClean()
        while store.isCleaning {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(store.eligibleItems.isEmpty)
        #expect(store.selectedCacheItems.isEmpty)
        #expect(store.failedCacheItems.count == 1)
        let remaining = try #require(store.failedCacheItems.first)
        #expect(remaining.bytes < initialBytes)
        #expect(store.failureReasons[remaining.id]?.contains("锁定") == true)

        store.ignore([remaining])
        #expect(store.failedCacheItems.isEmpty)
        #expect(store.failureReasons[remaining.id] == nil)
    }

    @Test func recreatedCacheCountRecognizesDirectPurgeAndOneClickActions() throws {
        try withHome { home in
            let cache = home.appending(path: "Library/Caches/RecreatedApp")
            try file(cache.appending(path: "data"), Data([1]))
            let identity = try #require(TrashService.currentIdentity(cache))
            let item = ScanItem(id: cache, url: cache, kind: .cache, risk: .b, bytes: 1,
                                note: "", canTrash: true, identity: identity)
            let moved = [CleanupLog.Entry.Moved(path: CleanupLog.display(cache), bytes: 1)]
            let older = CleanupLog.Entry(date: Date().addingTimeInterval(-60), action: "直接清理缓存", moved: moved, failedCount: 0, disposition: .purged)
            let newer = CleanupLog.Entry(date: Date().addingTimeInterval(60), action: "直接清理缓存", moved: moved, failedCount: 0, disposition: .purged)
            #expect(CleanupLog.recreatedCacheCount(in: [item], entries: [older]) == 1)
            #expect(CleanupLog.recreatedCacheCount(in: [item], entries: [newer]) == 0)
        }
    }

    private func file(_ url: URL, _ bytes: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }

    private func withHome(_ body: (URL) throws -> Void) throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try body(CanonicalPath.url(tmp))
    }

    private func withHomeAsync(_ body: (URL) async throws -> Void) async throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try await body(CanonicalPath.url(tmp))
    }
}
