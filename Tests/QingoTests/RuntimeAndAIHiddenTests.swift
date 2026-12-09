import Foundation
import Testing
@testable import Qingo

struct RuntimeAndAIHiddenTests {
    @Test func swapUsageParserAndRestartThresholds() {
        let parsed = RuntimeSpaceDiagnostics.parseSwapUsageText("vm.swapusage: total = 16384.00M  used = 14320.00M  free = 2064.00M  (encrypted)")
        #expect(parsed.total == Int64(16384.0 * 1_048_576))
        #expect(parsed.used == Int64(14320.0 * 1_048_576))

        // 5 GB swap + 4 days uptime -> recommend restart
        let highSwap = RuntimeSpaceDiagnostics.Snapshot(
            measuredAt: Date(),
            swapUsedBytes: 5_000_000_000,
            swapTotalBytes: 8_000_000_000,
            sleepImageBytes: 0,
            uptimeSeconds: 4 * 86_400,
            realAvailableBytes: 50_000_000_000,
            importantAvailableBytes: 56_000_000_000,
            topMemoryApps: [],
            ghostHolders: []
        )
        #expect(highSwap.shouldRecommendRestart(freeBytes: 50_000_000_000))
        #expect(highSwap.purgeableBytes == 6_000_000_000)

        // 2.5 GB swap + only 12 hours uptime + plenty of free space -> do NOT nag
        let mildSwap = RuntimeSpaceDiagnostics.Snapshot(
            measuredAt: Date(),
            swapUsedBytes: 2_500_000_000,
            swapTotalBytes: 4_000_000_000,
            sleepImageBytes: 0,
            uptimeSeconds: 12 * 3600,
            realAvailableBytes: 80_000_000_000,
            importantAvailableBytes: 80_000_000_000,
            topMemoryApps: [],
            ghostHolders: []
        )
        #expect(!mildSwap.shouldRecommendRestart(freeBytes: 80_000_000_000))
        // But when disk free drops below 20 GB, 2.5 GB swap IS worth flagging
        #expect(mildSwap.shouldRecommendRestart(freeBytes: 13_000_000_000))
    }

    @Test func lsofGhostParserAggregatesByProcessAndFiltersSmall() {
        let sample = """
        p1234
        cChrome
        s150000000
        n/private/var/folders/xx/temp1
        s180000000
        n/private/var/folders/xx/temp2
        p5678
        cSmallApp
        s50000000
        n/tmp/tiny
        """
        let holders = RuntimeSpaceDiagnostics.parseLsofGhostOutput(sample, minBytes: 200_000_000)
        #expect(holders.count == 1)
        #expect(holders.first?.processName == "Chrome")
        #expect(holders.first?.bytes == 330_000_000)
        #expect(holders.first?.fileCount == 2)
    }

    @Test func lsofGhostParserMergesHelpersToHostAppAndMarksNonGuiHelpers() {
        let helperPath = "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions/158.0/Helpers/Microsoft Edge Helper (Aperitif Renderer).app/Contents/MacOS/Microsoft Edge Helper (Aperitif Renderer)"
        #expect(RuntimeSpaceDiagnostics.outermostAppURL(fromExecutablePath: helperPath)?.path == "/Applications/Microsoft Edge.app")
        #expect(RuntimeSpaceDiagnostics.outermostAppURL(fromExecutablePath: "/System/Library/Frameworks/CoreServices.framework/Foo.app/Contents/MacOS/Foo") == nil)

        let sample = """
        p101
        cMicrosoft Edge Helper
        s300000000
        n/tmp/a
        p102
        cMicrosoft Edge Helper
        s350000000
        n/tmp/b
        p202
        cdiskimages-helper
        s500000000
        n/tmp/dmg
        """
        let holders = RuntimeSpaceDiagnostics.parseLsofGhostOutput(sample, minBytes: 200_000_000) { pid, cmd in
            if pid == 101 || pid == 102 {
                return RuntimeSpaceDiagnostics.ResolvedProcess(
                    groupKey: "com.microsoft.edgemac",
                    displayName: "Microsoft Edge",
                    bundleID: "com.microsoft.edgemac",
                    pid: 100,
                    canQuitGracefully: true,
                    guidance: nil
                )
            }
            return RuntimeSpaceDiagnostics.ResolvedProcess(
                groupKey: "diskimages-helper-\(pid)",
                displayName: cmd,
                bundleID: nil,
                pid: pid,
                canQuitGracefully: false,
                guidance: "请在访达边栏推出已挂载的 DMG 磁盘映像，或等待安装镜像校验完成后自动释放。"
            )
        }
        #expect(holders.count == 2)
        #expect(holders[0].processName == "Microsoft Edge")
        #expect(holders[0].bytes == 650_000_000)
        #expect(holders[0].fileCount == 2)
        #expect(holders[0].canQuitGracefully)
        #expect(holders[0].pid == 100)
        #expect(holders[1].processName == "diskimages-helper")
        #expect(!holders[1].canQuitGracefully)
        #expect(holders[1].guidance != nil)
    }

    @Test func spaceAlertMentionsRestartWhenSwapIsLarge() {
        let msg = SpaceAlert.body(free: 8_000_000_000, history: [], now: Date(), swapBytes: 12_000_000_000)
        #expect(msg.contains("虚拟内存"))
        #expect(msg.contains("重启 Mac"))
    }

    @Test func aiHiddenScannerDetectsOrphanClaudeStaleCodexAndHFModelsWhileProtectingActiveMemory() throws {
        let tmp = CanonicalPath.url(FileManager.default.temporaryDirectory).appending(path: "qingo-ai-hidden-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let payload = Data(repeating: 0x41, count: 64 * 1024)

        // 1) Orphan Claude Code project (cwd points to non-existent folder)
        let orphanClaude = tmp.appending(path: ".claude/projects/-Users-ghost-deleted-proj")
        try FileManager.default.createDirectory(at: orphanClaude, withIntermediateDirectories: true)
        let orphanLog = orphanClaude.appending(path: "session.jsonl")
        let cwdLine = "{\"cwd\":\"\(tmp.appending(path: "nonexistent-project").path)\"}\n"
        var orphanData = Data(cwdLine.utf8)
        orphanData.append(payload)
        try orphanData.write(to: orphanLog)

        // 2) Active Claude Code project with memory/ -> must NEVER be flagged as orphan
        let activeWorkspace = tmp.appending(path: "active-workspace")
        try FileManager.default.createDirectory(at: activeWorkspace, withIntermediateDirectories: true)
        let activeClaude = tmp.appending(path: ".claude/projects/-Users-active-proj")
        try FileManager.default.createDirectory(at: activeClaude.appending(path: "memory"), withIntermediateDirectories: true)
        let activeLog = activeClaude.appending(path: "recent.jsonl")
        var activeData = Data("{\"cwd\":\"\(activeWorkspace.path)\"}\n".utf8)
        activeData.append(payload)
        try activeData.write(to: activeLog)

        // 3) Codex stale month (2025/01) vs recent month (2026/12)
        let oldCodex = tmp.appending(path: ".codex/sessions/2025/01")
        let newCodex = tmp.appending(path: ".codex/sessions/2026/12")
        try FileManager.default.createDirectory(at: oldCodex, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newCodex, withIntermediateDirectories: true)
        try payload.write(to: oldCodex.appending(path: "rollout.jsonl"))
        try payload.write(to: newCodex.appending(path: "rollout.jsonl"))

        // 4) Hugging Face single model directory
        let hfModel = tmp.appending(path: ".cache/huggingface/hub/models--Qwen--Qwen2.5-7B")
        try FileManager.default.createDirectory(at: hfModel, withIntermediateDirectories: true)
        try payload.write(to: hfModel.appending(path: "weights.bin"))

        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 6))!
        let scanner = AIHiddenSpaceScanner(home: tmp, minItemBytes: 1_024, staleDays: 30)
        let report = scanner.scan(now: now)

        #expect(report.findings.contains { $0.tier == .orphanProjectLog && $0.url.path == orphanClaude.path })
        #expect(!report.findings.contains { $0.url.path == activeClaude.path })
        #expect(report.findings.contains { $0.tier == .staleSessionOrMedia && $0.url.path == oldCodex.path })
        #expect(!report.findings.contains { $0.url.path == newCodex.path })
        #expect(report.findings.contains { $0.tier == .localModel && $0.title == "Qwen/Qwen2.5-7B" })
    }

    @Test func extendedScannerDetectsEditorOrphansVideoRenderPlaywrightAndStaleUpdaters() throws {
        let tmp = CanonicalPath.url(FileManager.default.temporaryDirectory).appending(path: "qingo-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let payload = Data(repeating: 0x42, count: 64 * 1024)

        // 1) Cursor orphan workspaceStorage (points to deleted folder) vs active workspaceStorage
        let deletedFolder = tmp.appending(path: "deleted-proj")
        let aliveFolder = tmp.appending(path: "alive-proj")
        try FileManager.default.createDirectory(at: aliveFolder, withIntermediateDirectories: true)

        let orphanWS = tmp.appending(path: "Library/Application Support/Cursor/User/workspaceStorage/hash-orphan")
        let aliveWS = tmp.appending(path: "Library/Application Support/Cursor/User/workspaceStorage/hash-alive")
        try FileManager.default.createDirectory(at: orphanWS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: aliveWS, withIntermediateDirectories: true)
        try Data("{\"folder\":\"\(deletedFolder.absoluteString)\"}".utf8).write(to: orphanWS.appending(path: "workspace.json"))
        try payload.write(to: orphanWS.appending(path: "state.vscdb"))
        try Data("{\"folder\":\"\(aliveFolder.absoluteString)\"}".utf8).write(to: aliveWS.appending(path: "workspace.json"))
        try payload.write(to: aliveWS.appending(path: "state.vscdb"))

        // 2) Final Cut Pro Render Files & DaVinci CacheClip
        let fcpRender = tmp.appending(path: "Movies/MyMovie.fcpbundle/Event1/Render Files")
        let resolveCache = tmp.appending(path: "Movies/CacheClip")
        try FileManager.default.createDirectory(at: fcpRender, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resolveCache, withIntermediateDirectories: true)
        try payload.write(to: fcpRender.appending(path: "frame.mov"))
        try payload.write(to: resolveCache.appending(path: "clip.dvcc"))

        // 3) Playwright old vs new Chromium
        let pwOld = tmp.appending(path: "Library/Caches/ms-playwright/chromium-1140")
        let pwNew = tmp.appending(path: "Library/Caches/ms-playwright/chromium-1208")
        try FileManager.default.createDirectory(at: pwOld, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pwNew, withIntermediateDirectories: true)
        try payload.write(to: pwOld.appending(path: "chrome"))
        try payload.write(to: pwNew.appending(path: "chrome"))

        // 4) Stale updater (> 7 days) vs fresh updater (today)
        let staleUpdater = tmp.appending(path: "Library/Caches/notion-updater")
        let freshUpdater = tmp.appending(path: "Library/Caches/cursor-updater")
        try FileManager.default.createDirectory(at: staleUpdater, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshUpdater, withIntermediateDirectories: true)
        try payload.write(to: staleUpdater.appending(path: "update.zip"))
        try payload.write(to: freshUpdater.appending(path: "update.zip"))
        let tenDaysAgo = Date().addingTimeInterval(-10 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: staleUpdater.path)

        let scanner = AIHiddenSpaceScanner(home: tmp, minItemBytes: 1_024, staleDays: 30)
        let report = scanner.scan(now: Date())

        #expect(report.findings.contains { $0.toolID == "cursor" && $0.url.path == orphanWS.path })
        #expect(!report.findings.contains { $0.url.path == aliveWS.path })
        #expect(report.findings.contains { $0.toolID == "fcp" && $0.url.path == fcpRender.path })
        #expect(report.findings.contains { $0.toolID == "resolve" && $0.url.path == resolveCache.path })
        #expect(report.findings.contains { $0.toolID == "playwright" && $0.url.path == pwOld.path })
        #expect(!report.findings.contains { $0.url.path == pwNew.path })
        #expect(report.findings.contains { $0.toolID == "updater" && $0.url.path == staleUpdater.path })
        #expect(!report.findings.contains { $0.url.path == freshUpdater.path })
    }

    @Test @MainActor func qingoURLSchemeRoutesCleanly() {
        let store = ScanStore()
        store.handleIncomingURL(URL(string: "qingo://open?page=ai")!)
        #expect(store.destination == .devMaintenance)
        #expect(store.devMaintenanceTab == .ai)
        #expect(store.returnDestination == .deepCheck)

        store.handleIncomingURL(URL(string: "qingo://open?page=clutter")!)
        #expect(store.destination == .clutter)
        #expect(!store.showingSettings)

        store.handleIncomingURL(URL(string: "qingo://open?page=settings")!)
        #expect(store.showingSettings)
        #expect(store.settingsTab == .general)

        store.openSettings(.mcp)
        #expect(store.showingSettings)
        #expect(store.settingsTab == .mcp)

        store.navigate(to: .overview)
        #expect(!store.showingSettings)
    }
}
