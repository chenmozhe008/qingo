import Foundation
import AppKit
import SwiftUI
import Testing
@testable import Qingo

@MainActor
struct SpaceLensInteractionTests {
    // The snapshot run must never inspect the real home or write to the user's history.
    private func fixture() throws -> URL {
        guard AppHome.isDemo, ProcessInfo.processInfo.environment["QINGO_RESULTS_DIR"] != nil,
              ProcessInfo.processInfo.environment["QINGO_TEST_TMPDIR"] != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let root = try IsolatedFixture.root().appending(path: "space-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func waitUntilLoaded(_ lens: SpaceLensStore) async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(30))
        while lens.isLoading && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!lens.isLoading)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func syntheticInteractiveList() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data(repeating: 12, count: 16384)
        for i in 1...115 {
            let folder = root.appending(path: "样片-\(i)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try data.write(to: folder.appending(path: "test.dat"), options: .withoutOverwriting)
        }
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        let start = ContinuousClock.now
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let elapsed = start.duration(to: .now)
        #expect(lens.entries.count == 115)
        print("PROFILE scan", elapsed)
        let view = ScrollView { SpaceLensInlineView(store: lens) }.frame(width: 750, height: 570)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 750, height: 570)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let entry = try #require(lens.entries.first)
        var samples = [Double]()
        for pass in 0..<9 {
            let t = CFAbsoluteTimeGetCurrent()
            lens.toggleCollector(entry)
            host.layoutSubtreeIfNeeded()
            let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
            if pass > 0 { samples.append(ms) }
            try await Task.sleep(for: .milliseconds(30))
        }
        print("PROFILE toggle+layout ms", samples, "median", (samples.sorted()[3] + samples.sorted()[4]) / 2)
        #expect(lens.collector.count == 1)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_TEST_TMPDIR"] != nil
                  && ProcessInfo.processInfo.environment["QINGO_HOME"] != nil
                  && ProcessInfo.processInfo.environment["QINGO_RESULTS_DIR"] != nil))
    func directoryScopedSelectionAndObsoleteLoads() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let policy = SafetyPolicy(home: root)
        let preferences = SpaceLensGuardTests.Preferences()
        let lens = SpaceLensStore(home: root, policy: policy) { preferences.ignored }
        let fm = FileManager.default
        let data = Data(repeating: 22, count: 16_384)
        let a = root.appending(path: "A", directoryHint: .isDirectory)
        let b = root.appending(path: "B", directoryHint: .isDirectory)
        let protected = root.appending(path: "Documents", directoryHint: .isDirectory)
        for directory in [a,b,protected] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            try data.write(to: directory.appending(path: "同名.mp4"), options: .withoutOverwriting)
        }
        #expect(lens.collector.isEmpty)
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let parent = try #require(lens.entries.first { $0.name == "A" })
        let personal = try #require(lens.entries.first { $0.name == "Documents" })
        #expect(!lens.isSelectable(personal))
        lens.toggleCollector(personal)
        #expect(lens.collector.isEmpty)
        // Rapid successive navigations should never allow a late result to overwrite the active directory.
        for _ in 0..<5 { lens.navigate(to: b); lens.navigate(to: a) }
        try await waitUntilLoaded(lens)
        try await Task.sleep(for: .milliseconds(30))
        let first = try #require(lens.entries.first)
        #expect(lens.currentDirectory == a && first.url.deletingLastPathComponent().path == a.path)
        #expect(lens.isSelectable(first))
        lens.toggleCollector(first)
        lens.navigate(to: b)
        try await waitUntilLoaded(lens)
        let second = try #require(lens.entries.first)
        #expect(lens.collector.isEmpty)
        lens.toggleCollector(second)
        #expect(lens.collector.count == 1 && lens.collectorBytes == second.bytes)
        #expect(first.name == second.name && first.id != second.id)
        #expect(!lens.showingCollector)
        lens.toggleCollector(parent)
        lens.toggleCollector(first)
        #expect(lens.collector.count == 1 && lens.isInCollector(second))
        preferences.ignored = [second.url.path]
        #expect(lens.validatedTrashTarget(second) == nil)
        preferences.ignored = []
        try Data(repeating: 3, count: 32768).write(to: second.url, options: .atomic)
        #expect(lens.validatedTrashTarget(second) == nil)
        lens.toggleCollector(second)
        #expect(lens.collector.isEmpty)
        #expect(try Data(contentsOf: first.url) == data)
        #expect(try Data(contentsOf: second.url).count == 32768)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func exerciseDirectoryPageAndCollectorPanel() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for i in 1...115 {
            let folder = root.appending(path: i == 1 ? "Documents" : "样片-\(i)", directoryHint: .isDirectory)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data(repeating: 1, count: i == 1 ? 65_536 : 8192).write(to: folder.appending(path: "模拟素材.dat"))
        }
        let store = ScanStore(policy: SafetyPolicy(home: root))
        let lens = store.spaceLens
        let start = CFAbsoluteTimeGetCurrent()
        store.navigate(to: .spaceLens)
        #expect(!lens.showCategoryMap && store.measuringSpaceMap == nil)
        let limit = ContinuousClock.now.advanced(by: .seconds(10))
        while lens.entries.isEmpty && lens.isLoading && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(1))
        }
        print("PROFILE first listing ms", (CFAbsoluteTimeGetCurrent() - start) * 1000)
        try await waitUntilLoaded(lens)
        #expect(lens.entries.count == 115 && lens.totalBytes > 0)
        #expect(store.measuringSpaceMap == nil)
        try await render(SpaceLensPage(store: store), named: "browse", width: 700, height: 570)
        #expect(lens.trashReviewTitle == nil)
        lens.requestTrashReview()
        #expect(!lens.showingCollector)
        try await render(SpaceLensPage(store: store), named: "zero", width: 700, height: 570)
        let candidates = lens.entries.filter { lens.isSelectable($0) }
        let first = try #require(candidates.first)
        let saved = try Data(contentsOf: first.url.appending(path: "模拟素材.dat"))
        lens.toggleCollector(first)
        #expect(lens.trashReviewTitle == "查看已选（1）")
        try await render(SpaceLensPage(store: store), named: "one", width: 700, height: 570)
        lens.requestTrashReview()
        #expect(lens.showingCollector && lens.collector.count == 1)
        lens.toggleCollector(candidates[1])
        #expect(lens.collector.count == 1) // An open confirmation cannot gain more files.
        lens.cancelTrashReview()
        #expect(!lens.showingCollector && lens.collector.isEmpty && lens.trashReviewTitle == nil)
        #expect(try Data(contentsOf: first.url.appending(path: "模拟素材.dat")) == saved)
        lens.check(first)
        lens.requestTrashReview()
        lens.toggleCollector(first)
        #expect(!lens.showingCollector && lens.collector.isEmpty)
        for entry in candidates.prefix(3) { lens.toggleCollector(entry) }
        #expect(lens.trashReviewTitle == "查看已选（3）" && lens.collector.count == 3)
        try await render(SpaceLensPage(store: store), named: "select", width: 700, height: 570)
        try await render(SpaceLensPage(store: store), named: "narrow", width: 650, height: 495)
        try await render(SpaceLensPage(store: store).preferredColorScheme(.dark), named: "select-dark", width: 928, height: 670)
        lens.requestTrashReview()
        try await render(SpaceLensCollectorSheet(lens: lens), named: "review", width: 600, height: 440)
        lens.toggleCollector(first)
        #expect(lens.showingCollector && lens.collector.count == 2)
        SpaceLensControls.reviewVisibility(lens).wrappedValue = false
        #expect(!lens.showingCollector && lens.collector.isEmpty && lens.trashReviewTitle == nil)
        for entry in candidates.prefix(12) { lens.check(entry) }
        #expect(lens.collector.count == 12)
        lens.requestTrashReview()
        try await render(SpaceLensCollectorSheet(lens: lens), named: "panel", width: 600, height: 440)
        #expect(lens.showingCollector && lens.trashReviewTitle != nil)
        lens.clearCollector()
        #expect(!lens.showingCollector)
        for entry in candidates.prefix(12) {
            let file = entry.url.appending(path: "模拟素材.dat")
            #expect(try Data(contentsOf: file) == saved)
        }
        try await render(SpaceLensCollectorSheet(lens: lens), named: "empty", width: 600, height: 440)
        #expect(lens.collector.isEmpty && lens.entries.count == 115)
    }

    // A private, never-ordered AppKit window. It does not take focus or use a screen capture.
    private func render<V: View>(_ content: V, named: String, width: CGFloat, height: CGFloat) async throws {
        let host = NSHostingView(rootView: content.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: named.contains("dark") ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(70))
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(data.count > 4000)
        let path = AppHome.resultsDirectory.appending(path: "lens-\(named).png")
        try data.write(to: path, options: .atomic)
    }

    private func waitForSelection(_ lens: SpaceLensStore) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(15))
        while lens.selectingAll && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!lens.selectingAll)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func stableListingAndRootReplacement() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let folder = root.appending(path: "A", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let payload = Data(repeating: 1, count: 32_768)
        for i in 0..<1550 {
            let name = String(format: "项目-%04d", i)
            let url = folder.appending(path: name)
            if i < 23 {
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
            } else {
                try payload.prefix((i % 6 + 1) * 4096).write(to: url, options: .withoutOverwriting)
            }
        }
        let store = ScanStore(policy: SafetyPolicy(home: root))
        let lens = store.spaceLens
        lens.navigate(to: folder)
        let cutoff = ContinuousClock.now.advanced(by: .seconds(20))
        while lens.entries.isEmpty && lens.isLoading && ContinuousClock.now < cutoff { try await Task.sleep(for: .milliseconds(3)) }
        try #require(lens.isLoading)
        let listed = lens.entries.map(\.id)
        #expect(listed.count == 1550 && lens.totalBytes == 0 && !lens.canSelectAll)
        #expect(lens.scanLabel.contains("/ 1550 项"))
        try await render(SpaceLensPage(store: store), named: "loading", width: 700, height: 570)
        var checks = 0
        while lens.isLoading && ContinuousClock.now < cutoff {
            #expect(lens.entries.allSatisfy { $0.isMeasuring && $0.bytes == 0 })
            #expect(lens.entries.map(\.id) == listed)
            checks += 1
            try await Task.sleep(for: .milliseconds(8))
        }
        try #require(!lens.isLoading)
        #expect(lens.entries.count == 1550)
        let zero = lens.entries.filter { $0.bytes == 0 }
        #expect(zero.count == 23)
        #expect(zero.allSatisfy { $0.isDirectory && !lens.isSelectable($0) })
        #expect(zip(lens.entries,lens.entries.dropFirst()).allSatisfy { $0.bytes >= $1.bytes })
        print("STABLE names=\(listed.count) checks=\(checks) final=\(lens.entries.count)")
        // A different directory at the same path must not overwrite history or present mixed rows.
        let previous = root.appending(path: "previous", directoryHint: .isDirectory)
        let history = AppHome.resultsDirectory.appending(path: "space-lens-history.json")
        let old = try Data(contentsOf: history)
        lens.refresh()
        try #require(lens.showingPrevious)
        try await render(SpaceLensPage(store: store), named: "refresh", width: 700, height: 570)
        try #require(lens.isLoading)
        try fm.moveItem(at: folder, to: previous)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try payload.write(to: folder.appending(path: "新目录"))
        try await waitUntilLoaded(lens)
        #expect(lens.entries.isEmpty && lens.collector.isEmpty && lens.message != nil)
        #expect(try Data(contentsOf: history) == old)
        lens.refresh()
        try await waitUntilLoaded(lens)
        #expect(lens.entries.map(\.name) == ["新目录"])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func refreshHoldsSelectionAndBlocksStaleTargets() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let urlA = root.appending(path: "A")
        let urlB = root.appending(path: "B")
        try Data(repeating: 8, count: 32_768).write(to: urlA)
        try Data(repeating: 2, count: 8192).write(to: urlB)
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let a = try #require(lens.entries.first)
        #expect(a.name == "A")
        lens.check(a)
        try Data(repeating: 7, count: 65_536).write(to: urlB)
        lens.refresh()
        #expect(lens.showingPrevious && lens.entries.first?.name == "A")
        #expect(!lens.isSelectable(a) && lens.validatedTrashTarget(a) == nil && lens.trashReviewTitle == nil)
        lens.requestTrashReview()
        #expect(!lens.showingCollector)
        try await waitUntilLoaded(lens)
        #expect(lens.sortDeferred && lens.entries.map(\.name) == ["A","B"] && lens.collector == [a])
        lens.clearCollector()
        #expect(!lens.sortDeferred && lens.entries.map(\.name) == ["B","A"])
        lens.check(a)
        try Data(repeating: 2, count: 8192).write(to: urlA, options: .atomic)
        lens.refresh()
        try await waitUntilLoaded(lens)
        #expect(lens.collector.isEmpty && !lens.isSelectable(a))
        #expect(lens.validatedTrashTarget(a) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func nativeClicksAndSelectAllAreLocal() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        for (i,name) in ["A","B","Documents","Keep","Folder","X"].enumerated() {
            let folder = ["Documents", "Keep", "Folder"].contains(name)
            let url = root.appending(path: name, directoryHint: folder ? .isDirectory : .notDirectory)
            if folder { try fm.createDirectory(at: url, withIntermediateDirectories: false) }
            try Data(repeating: 3, count: (6-i)*16384).write(to: folder ? url.appending(path: "clip") : url)
        }
        let emptyFolder = root.appending(path:"Empty", directoryHint: .isDirectory)
        try fm.createDirectory(at: emptyFolder, withIntermediateDirectories: false)
        let prefs = SpaceLensGuardTests.Preferences()
        prefs.ignored = [root.appending(path:"Keep").path]
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root)) { prefs.ignored }
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let a = try #require(lens.entries.first { $0.name == "A" })
        let b = try #require(lens.entries.first { $0.name == "B" })
        let personal = try #require(lens.entries.first { $0.name == "Documents" })
        let content = VStack {
            SpaceLensControls(lens: lens)
            LensDirectoryStatus(lens: lens)
            SpaceLensInlineView(store: lens)
        }.frame(width: 710,height: 600)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0,y: 0,width: 710,height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(80))
        host.layoutSubtreeIfNeeded()
        func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }
        let targets = allViews(host).compactMap { $0 as? LensClickTarget.Target }.filter { $0.bounds.width > 120 }
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        try #require(targets.count == 7)
        let actions = allViews(host).compactMap { $0 as? LensItemButton.Target }
        let checks = actions.filter { $0.accessibilityLabel()?.hasSuffix("，文件") == true }
        let folderCheck = try #require(actions.first { $0.accessibilityLabel()?.hasPrefix("Folder，整个文件夹") == true })
        let browse = actions.filter { $0.accessibilityLabel()?.contains("打开文件夹") == true }
        try #require(checks.count == 3 && browse.count == 4)
        let all = try #require(actions.first { $0.accessibilityLabel() == "全选" })
        #expect(all.title == "全选" && all.allowsMixedState && all.state == .off)
        #expect(all.toolTip?.contains("受保护") == true)
        let eyes = actions.filter { $0.accessibilityLabel()?.hasPrefix("预览「") == true }
        #expect(eyes.count == 7 && eyes.allSatisfy { !$0.isHidden && $0.isEnabled && $0.alphaValue == 1 })
        let checkA = try #require(checks.first { $0.accessibilityLabel()?.hasPrefix("A，文件") == true })
        let checkB = try #require(checks.first { $0.accessibilityLabel()?.hasPrefix("B，文件") == true })
        #expect(browse.contains { $0.accessibilityLabel() == "打开文件夹「Folder」" })
        let keep = try #require(lens.entries.first { $0.name == "Keep" })
        #expect(lens.reviewForDisplay(keep)?.badge == .ignored)
        #expect(lens.reviewForDisplay(personal)?.protected == true)
        checkA.performClick(nil)
        #expect(lens.collector == [a] && lens.currentDirectory == root && !lens.showingCollector)
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        #expect(lens.selectionState == .partial && all.state == .mixed)
        checkB.performClick(nil)
        #expect(lens.collector == [a,b] && lens.trashReviewTitle == "查看已选（2）")
        checkA.performClick(nil)
        #expect(lens.collector == [b])
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        #expect(window.performKeyEquivalent(with: escape))
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        func press(_ i: Int, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws {
            let rect = targets[i].convert(targets[i].bounds, to: nil)
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
                location: NSPoint(x: rect.midX,y: rect.midY), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            // NSView.hitTest(_:) takes a point in its superview’s coordinates (not the flipped hosting view’s).
            let parent = try #require(host.superview)
            let hit = try #require(host.hitTest(parent.convert(event.locationInWindow, from: nil)))
            try #require(hit === targets[i])
            hit.mouseDown(with: event)
        }
        // Verify a real AppKit hit in the empty part of the list. The background must
        // not steal pointer events from named rows or the native checkbox column.
        func clickBlank() throws {
            let parent = try #require(host.superview)
            let target = try #require(allViews(host).compactMap { $0 as? LensBlankTarget.Target }.first)
            let area = target.convert(target.bounds, to: nil)
            let point = NSPoint(x: area.midX, y: area.minY + 3)
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 4, clickCount: 1, pressure: 1))
            let hit = try #require(host.hitTest(parent.convert(point, from: nil)))
            try #require(hit === target)
            hit.mouseDown(with: event)
        }
        folderCheck.performClick(nil)
        #expect(lens.collector.map(\.name) == ["Folder"])
        try clickBlank()
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        folderCheck.performClick(nil)
        try press(0)
        #expect(lens.collector.isEmpty && lens.highlightedURL == a.id && lens.trashReviewTitle == nil)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        let space = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        let receiver = try #require(allViews(host).compactMap { $0 as? LensSelectionKeys.Receiver }.first)
        var previews = [URL]()
        lens.previewItem = { previews.append($0) } // Exercise native input, never open an external Quick Look window.
        for flags: NSEvent.ModifierFlags in [[], .shift, .command, [.command, .shift]] {
            try press(0, flags: flags)
            #expect(window.firstResponder === targets[0])
            #expect(lens.highlightedURL == a.id && lens.collector.isEmpty && lens.trashReviewTitle == nil)
            #expect(!receiver.performKeyEquivalent(with: key))
            _ = window.performKeyEquivalent(with: key)
            #expect(!lens.selectingAll && lens.collector.isEmpty)
        }
        #expect(window.performKeyEquivalent(with: space))
        #expect(previews == [a.url] && lens.collector.isEmpty && lens.trashReviewTitle == nil)
        try press(2)
        targets[2].keyDown(with: space)
        #expect(previews == [a.url, personal.url] && lens.collector.isEmpty)
        try #require(eyes.first { $0.accessibilityLabel() == "预览「B」" }).performClick(nil)
        #expect(previews.last == b.url && lens.collector.isEmpty)
        all.performClick(nil)
        try await waitForSelection(lens)
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        #expect(lens.selectionState == .all && all.state == .on)
        #expect(lens.collector.map(\.name) == ["A","B","X"])
        all.performClick(nil)
        #expect(lens.collector.isEmpty && lens.selectionState == .none)
        let shiftedClick = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: .shift, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
        let checkX = try #require(checks.first { $0.accessibilityLabel()?.hasPrefix("X，文件") == true })
        // No checkboxes: highlight A, preview B without moving the anchor, Shift-click X.
        try press(0)
        try #require(eyes.first { $0.accessibilityLabel() == "预览「B」" }).performClick(nil)
        #expect(lens.highlightedURL == a.id && lens.collector.isEmpty && lens.trashReviewTitle == nil)
        try press(5, flags: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["A","B","X"]) // Documents, Keep and Folder skipped.
        folderCheck.activate(with: shiftedClick)
        #expect(lens.collector.map(\.name) == ["A","B","X"])
        #expect(!lens.showingCollector)
        try press(1, flags: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector == [a,b])
        lens.requestTrashReview()
        lens.cancelTrashReview()
        try press(5, flags: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        try press(5)
        checkB.activate(with: shiftedClick)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["B","X"])
        lens.clearCollector()
        try press(5)
        #expect(window.performKeyEquivalent(with: escape))
        try press(0, flags: .shift)
        #expect(lens.collector.isEmpty && !lens.selectingAll)
        checkX.activate(with: shiftedClick)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["X"] && lens.highlightedURL == nil)
        lens.clearCollector()
        checkA.performClick(nil)
        try press(1, flags: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector == [a,b])
        try press(2, flags: .command)
        #expect(lens.collector == [a,b])
        try press(0)
        try press(5, flags: [.command, .shift])
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["A","B","X"])
        #expect(!receiver.performKeyEquivalent(with: key))
        checkX.activate(with: shiftedClick)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["A", "B", "X"]) // Merely browsing did not reset the cleanup anchor.
        checkB.activate(with: shiftedClick)
        try await waitForSelection(lens)
        #expect(lens.collector == [a, b])
        try press(2, flags: .shift)
        #expect(lens.collector == [a, b] && lens.highlightedURL == personal.id)
        lens.requestTrashReview()
        #expect(!window.performKeyEquivalent(with: space))
        lens.cancelTrashReview()
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        editor.string = "输入文字"
        host.addSubview(editor)
        try #require(window.makeFirstResponder(editor))
        #expect(!receiver.performKeyEquivalent(with: key))
        _ = window.performKeyEquivalent(with: key)
        #expect(!targets[2].performKeyEquivalent(with: space))
        #expect(lens.collector.isEmpty && !lens.selectingAll)
        window.makeFirstResponder(nil)
        editor.removeFromSuperview()
        #expect(!receiver.performKeyEquivalent(with: key))
        checkA.performClick(nil)
        #expect(window.firstResponder === checkA)
        #expect(window.performKeyEquivalent(with: key))
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["A","B","X"])
        #expect(!lens.isInCollector(personal))
        lens.requestTrashReview()
        #expect(!receiver.performKeyEquivalent(with: key) && !lens.canSelectAll)
        lens.cancelTrashReview()
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        checkA.performClick(nil)
        try press(2, clicks: 2)
        try await waitUntilLoaded(lens)
        #expect(lens.currentDirectory == personal.url && lens.collector.isEmpty)
        #expect(lens.entries.map(\.name) == ["clip"] && lens.highlightedURL == nil)
        let child = try #require(lens.entries.first)
        lens.click(child, count: 1, modifiers: .shift)
        #expect(lens.highlightedURL == child.id && lens.trashReviewTitle == nil)
        lens.click(child, count: 2, modifiers: [])
        #expect(lens.collector.isEmpty && previews.last == child.url)
        lens.selectCurrentDirectory()
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["clip"])
        lens.showCategoryMap = true
        #expect(!receiver.performKeyEquivalent(with: key) && lens.collector.isEmpty)
        lens.showCategoryMap = false
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let empty = try #require(lens.entries.first { $0.name == "Empty" })
        #expect(empty.bytes == 0 && !lens.isSelectable(empty) && lens.validatedTrashTarget(empty) == nil)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        let updated = allViews(host).compactMap { $0 as? LensItemButton.Target }
        let emptyButton = try #require(updated.first { $0.accessibilityLabel() == "打开文件夹「Empty」" })
        emptyButton.performClick(nil)
        try await waitUntilLoaded(lens)
        #expect(lens.currentDirectory == emptyFolder && lens.entries.isEmpty && lens.collector.isEmpty)
        #expect(try Data(contentsOf: a.url).count == 98304)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func reviewUsesDistinctFileAndWholeFolderScope() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let payload = Data(repeating: 1, count: 16_384)
        let folder = root.appending(path: "样片", directoryHint: .isDirectory)
        let clip = folder.appending(path: "镜头.mov")
        let single = root.appending(path: "选段.mov")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try payload.write(to: clip)
        try payload.write(to: single)
        let store = ScanStore(policy: SafetyPolicy(home: root))
        let lens = store.spaceLens
        lens.navigate(to: root)
        try await waitUntilLoaded(lens)
        let dir = try #require(lens.entries.first { $0.isDirectory })
        let file = try #require(lens.entries.first { !$0.isDirectory })
        lens.click(file, count: 1, modifiers: [])
        #expect(lens.highlightedURL == file.id && lens.trashReviewTitle == nil)
        try await render(SpaceLensPage(store: store), named: "highlight", width: 650, height: 495)
        lens.check(dir)
        lens.click(file, count: 1, modifiers: [])
        #expect(lens.highlightedURL == file.id && lens.collector.isEmpty && lens.trashReviewTitle == nil)
        lens.check(dir)
        try await render(SpaceLensPage(store: store), named: "folder-check", width: 650, height: 495)
        lens.check(file)
        try #require(lens.collector == [dir, file])
        try await render(SpaceLensPage(store: store), named: "mixed-page", width: 650, height: 495)
        lens.requestTrashReview()
        try await render(SpaceLensCollectorSheet(lens: lens), named: "mixed-sheet", width: 600, height: 440)
        lens.check(file)
        #expect(lens.collector == [dir, file]) // Underlying rows cannot change the review while it is open.
        lens.toggleCollector(dir)
        #expect(lens.collector == [file] && lens.showingCollector)
        lens.cancelTrashReview()
        #expect(lens.collectorBytes == 0 && lens.trashReviewTitle == nil && !lens.showingCollector)
        lens.check(file)
        SpaceLensControls.reviewVisibility(lens).wrappedValue = false
        #expect(lens.collector == [file]) // A late, repeated system close must not clear another choice.
        #expect(try Data(contentsOf: clip) == payload)
        #expect(try Data(contentsOf: single) == payload)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func shiftRangeUsesDisplayOrderAndFreshAnchors() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let payload = Data(repeating: 9, count: 65_536)
        let alpha = root.appending(path: "alpha", directoryHint: .isDirectory)
        let beta = root.appending(path: "beta", directoryHint: .isDirectory)
        for folder in [alpha, beta] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            for (i, name) in ["Z", "B", "Y", "D"].enumerated() {
                try payload.prefix(16_384 * (4 - i)).write(to: folder.appending(path: name))
            }
        }
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        lens.navigate(to: alpha)
        try await waitUntilLoaded(lens)
        try #require(lens.entries.map(\.name) == ["Z", "B", "Y", "D"])
        let first = lens.entries
        lens.click(first[0], count: 1, modifiers: [])
        lens.navigate(to: beta)
        try await waitUntilLoaded(lens)
        lens.click(lens.entries[3], count: 1, modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.isEmpty)
        lens.navigate(to: alpha)
        try await waitUntilLoaded(lens)
        lens.click(first[0], count: 1, modifiers: [])
        lens.refresh()
        try await waitUntilLoaded(lens)
        lens.click(first[3], count: 1, modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.isEmpty)
        lens.check(first[3])
        lens.check(first[1], modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["B", "Y", "D"])
        lens.clearCollector()
        lens.check(first[0])
        lens.check(first[2], modifiers: .command)
        lens.check(first[3], modifiers: [.command, .shift])
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["Z", "Y", "D"])
        lens.check(first[2])
        lens.check(first[1], modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.map(\.name) == ["B"])
        lens.check(first[3], modifiers: .shift)
        lens.navigate(to: beta)
        try await waitUntilLoaded(lens)
        try #require(lens.entries.count == 4 && lens.collector.isEmpty)
        let second = lens.entries
        lens.check(second[3], modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector == [second[3]])
        lens.check(first[0], modifiers: .shift)
        #expect(lens.collector == [second[3]])
        try payload.write(to: second[3].url, options: .atomic)
        lens.check(second[0], modifiers: .shift)
        try await waitForSelection(lens)
        #expect(lens.collector.isEmpty && lens.trashReviewTitle == nil)
        #expect(try Data(contentsOf: second[3].url) == payload)
    }

    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var counters: [URL: Int] = [:]
        var gate: URL?
        let allow = DispatchSemaphore(value: 0)
        func didFinish(_ item: URL) {
            let first = lock.withLock {
                counters[item, default: 0] += 1
                return counters[item] == 1
            }
            if first && item == gate { _ = allow.wait(timeout: .now() + 6) }
        }
        func count(_ url: URL) -> Int { lock.withLock { counters[url, default: 0] } }
        var total: Int { lock.withLock { counters.values.reduce(0, +) } }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func pauseSwitchAndResumeOnlyMissingSiblings() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let a = root.appending(path: "A", directoryHint: .isDirectory)
        let b = root.appending(path: "B", directoryHint: .isDirectory)
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        let urls = (1...5).map { a.appending(path: "片段\($0).bin") }
        for (index,url) in urls.enumerated() { try Data(repeating: 3, count: (index+1)*16_384).write(to: url) }
        let store = ScanStore(policy: SafetyPolicy(home: root))
        let lens = store.spaceLens
        let probe = Probe()
        probe.gate = urls[1]
        defer { probe.allow.signal() }
        lens.maxWorkers = 1
        lens.siblingFinished = { probe.didFinish($0) }
        lens.navigate(to: a)
        #expect(lens.scanLabel == "正在读取目录…" && lens.progressTotal == 0)
        let cutoff = ContinuousClock.now.advanced(by: .seconds(5))
        while lens.progressCount != 2 && ContinuousClock.now < cutoff { try await Task.sleep(for: .milliseconds(8)) }
        try #require(lens.progressCount == 2 && lens.progressTotal == 5)
        lens.navigate(to: a) // A repeated chip tap must not restart the same scan.
        #expect(lens.progressCount == 2 && probe.total == 2)
        try await render(SpaceLensPage(store: store), named: "progress-narrow", width: 610, height: 495)
        lens.pause()
        probe.allow.signal()
        try await Task.sleep(for: .milliseconds(60))
        #expect(lens.isPaused && lens.progressCount == 2 && probe.total == 2 && !lens.canSelectAll)
        #expect(lens.entries.allSatisfy { $0.isMeasuring })
        try await render(SpaceLensPage(store: store), named: "paused", width: 610, height: 495)
        lens.navigate(to: b)
        try await waitUntilLoaded(lens)
        #expect(lens.entries.isEmpty && lens.currentDirectory == b && !lens.isPaused)
        lens.navigate(to: a)
        try await waitUntilLoaded(lens)
        #expect(lens.progressCount == 5 && probe.total == 5 && lens.cachedDirectoryCount == 2)
        #expect(urls.allSatisfy { probe.count($0) == 1 })
        #expect(lens.entries.map(\.name) == urls.reversed().map(\.lastPathComponent))
        print("RESUME paused=2/5 held=2/5 complete=\(lens.progressCount) measured=\(probe.total)")
        lens.navigate(to: b)
        try await waitUntilLoaded(lens)
        lens.navigate(to: a)
        try await waitUntilLoaded(lens)
        #expect(lens.currentSnapshot && probe.total == 5 && !lens.isStale)
        // Also check Pause/Continue during indeterminate listing, without navigation.
        lens.refresh()
        lens.pause()
        #expect(lens.isPaused && !lens.canSelectAll)
        lens.resume()
        try await waitUntilLoaded(lens)
        #expect(lens.currentSnapshot && probe.total == 10)
        // Actual page navigation pauses work; only returning to the page resumes it.
        let other = Probe()
        other.gate = urls[1]
        defer { other.allow.signal() }
        lens.siblingFinished = { other.didFinish($0) }
        store.destination = .spaceLens
        lens.refresh()
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while lens.progressCount != 2 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(8)) }
        store.destination = .overview
        other.allow.signal()
        try await Task.sleep(for: .milliseconds(80))
        #expect(lens.isPaused && lens.progressCount == 2 && other.total == 2)
        store.navigate(to: .spaceLens)
        try await waitUntilLoaded(lens)
        #expect(other.total == 5 && lens.currentSnapshot)
    }

    private func waitForVerification(_ lens: SpaceLensStore) async throws {
        try await waitUntilLoaded(lens)
        let limit = ContinuousClock.now.advanced(by: .seconds(10))
        while lens.isRechecking && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!lens.isRechecking)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func cacheClockChangesAndRemount() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let a = root.appending(path: "A", directoryHint: .isDirectory)
        let b = root.appending(path: "B", directoryHint: .isDirectory)
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        let url = a.appending(path: "片段.bin")
        let data = Data(repeating: 3, count: 16_384)
        try data.write(to: url)
        let store = ScanStore(policy: SafetyPolicy(home: root))
        let lens = store.spaceLens
        let probe = Probe()
        lens.siblingFinished = { probe.didFinish($0) }
        var clock = Date(timeIntervalSince1970: 1_797_159_100)
        lens.now = { clock }
        func visit(_ folder: URL) async throws {
            lens.navigate(to: folder)
            try await waitUntilLoaded(lens)
        }
        try await visit(a)
        let original = try #require(lens.entries.first)
        let start = try #require(lens.lastScanned)
        try await visit(b)
        clock = start.addingTimeInterval(299)
        try await visit(a)
        #expect(lens.currentSnapshot && probe.count(url) == 1 && lens.lastScanned == start)
        lens.check(original)
        lens.requestTrashReview()
        try #require(lens.showingCollector)
        clock = start.addingTimeInterval(300)
        #expect(lens.trashReviewTitle == nil && lens.validatedTrashTarget(original) == nil)
        lens.expireIfNeeded()
        #expect(lens.staleReason == "上次统计" && !lens.showingCollector && lens.collector.isEmpty)
        try await visit(b)
        try await visit(a)
        #expect(lens.staleReason == "上次统计" && lens.lastScanned == start && lens.entries == [original])
        #expect(!lens.canSelectAll && !lens.isSelectable(original) && probe.count(url) == 1)
        try await render(SpaceLensPage(store: store), named: "expired", width: 530, height: 495)
        try await waitForVerification(lens)
        #expect(lens.verificationCount == 1 && lens.currentSnapshot && lens.lastScanned == start)
        #expect(probe.count(url) == 1 && lens.isSelectable(original) && lens.collector.isEmpty && !lens.showingCollector)
        try await render(SpaceLensPage(store: store), named: "auto-current", width: 530, height: 495)
        lens.refresh()
        try await waitUntilLoaded(lens)
        #expect(lens.currentSnapshot && probe.count(url) == 2 && lens.lastScanned == clock)
        try await visit(b)
        let fresh = a.appending(path: "新增.bin")
        try data.write(to: fresh)
        try await visit(a)
        #expect(lens.staleReason == "目录有变化" && lens.entries.count == 1 && !lens.canSelectAll)
        #expect(lens.validatedTrashTarget(original) == nil && probe.count(url) == 2 && probe.count(fresh) == 0)
        try await waitForVerification(lens)
        #expect(lens.verificationCount == 2 && lens.currentSnapshot && lens.entries.count == 2 && lens.isSelectable(original))
        #expect(lens.entries.allSatisfy { lens.isSelectable($0) } && probe.count(fresh) == 0)
        lens.refresh()
        try await waitUntilLoaded(lens)
        #expect(lens.currentSnapshot && lens.entries.count == 2 && probe.count(fresh) == 1)
        try await visit(b)
        try Data(repeating: 9, count: 32_768).write(to: fresh)
        try await visit(a)
        #expect(lens.staleReason == "目录有变化" && !lens.canSelectAll)
        try await visit(b)
        let old = root.appending(path: "previous", directoryHint: .isDirectory)
        try fm.moveItem(at: a, to: old)
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        try await visit(a)
        #expect(lens.staleReason == "目录不可用" && lens.entries.isEmpty && lens.lastScanned == nil)
        try await render(SpaceLensPage(store: store), named: "unavailable", width: 530, height: 495)
        try data.write(to: url)
        lens.refresh()
        try await waitUntilLoaded(lens)
        #expect(lens.currentSnapshot && lens.entries.first?.trashIdentity != original.trashIdentity)
        lens.volumeChanged(root)
        #expect(lens.cachedDirectoryCount == 0 && lens.entries.isEmpty && lens.staleReason == "目录不可用")
        #expect(try Data(contentsOf: url) == data)
        print("TTL 299s=cache 300s=verified-once no-deep-scan changed=per-row replaced=discard remount=invalidated")
        for i in 0..<12 {
            let dir = root.appending(path: "temp\(i)", directoryHint: .isDirectory)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try await visit(dir)
        }
        #expect(lens.cachedDirectoryCount == 8)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func busyHomeResumesWithoutRefreshingTheWholeTree() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let home = root.appending(path: "Home", directoryHint: .isDirectory)
        let other = root.appending(path: "Other", directoryHint: .isDirectory)
        let busy = home.appending(path: ".busy", directoryHint: .isDirectory)
        try fm.createDirectory(at: busy, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let clip = home.appending(path: "clip.mov")
        let data = Data(repeating: 2, count: 16384)
        try data.write(to: clip)
        try data.write(to: busy.appending(path: "cache"))
        let store = ScanStore(policy: SafetyPolicy(home: home))
        let lens = store.spaceLens
        let probe = Probe()
        probe.gate = busy
        lens.siblingFinished = { probe.didFinish($0) }
        lens.maxWorkers = 1
        defer { probe.allow.signal() }
        lens.navigate(to: home)
        let end = ContinuousClock.now.advanced(by: .seconds(6))
        while lens.progressCount != 1 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(lens.progressCount == 1 && lens.progressTotal == 2)
        lens.navigate(to: other)
        probe.allow.signal()
        try await waitUntilLoaded(lens)
        try data.write(to: busy.appending(path: "changed"))
        try data.write(to: home.appending(path: ".DS_Store"))
        lens.navigate(to: home)
        try await waitUntilLoaded(lens)
        try #require(lens.isRechecking && lens.entries.count == 2)
        let order = lens.entries.map(\.id)
        #expect(lens.entries.allSatisfy { !$0.isMeasuring && $0.bytes > 0 })
        try await render(SpaceLensPage(store: store), named: "busy-check", width: 530, height: 495)
        for i in 0..<45 {
            try data.write(to: busy.appending(path: "log-\(i)"))
            try data.write(to: home.appending(path: ".DS_Store"), options: .atomic)
            try await Task.sleep(for: .milliseconds(18))
            #expect(lens.entries.map(\.id) == order)
        }
        try await waitForVerification(lens)
        #expect(lens.currentSnapshot && lens.verificationCount == 1 && !lens.isStale)
        #expect(probe.count(clip) == 1 && probe.count(busy) == 1 && probe.total == 2)
        let folder = try #require(lens.entries.first { $0.id == busy })
        let file = try #require(lens.entries.first { $0.id == clip })
        #expect(!lens.isSelectable(folder) && folder.bytes > 0 && lens.validatedTrashTarget(folder) == nil)
        #expect(lens.isSelectable(file) && lens.validatedTrashTarget(file) == file.url)
        lens.selectCurrentDirectory()
        try await waitForSelection(lens)
        #expect(lens.collector == [file])
        try await render(SpaceLensPage(store: store), named: "busy-ready", width: 530, height: 495)
        lens.requestTrashReview()
        #expect(!lens.reviewStillCurrent()) // Further parent writes after this audit cannot release an old confirmation.
        lens.cancelTrashReview()
        #expect(try Data(contentsOf: file.url) == data)
        print("BUSY writes=90 measured=\(probe.total) rechecks=\(lens.verificationCount) order=stable files_only=1")
        let measuredAt = try #require(lens.lastScanned)
        lens.now = { measuredAt.addingTimeInterval(600) }
        lens.expireIfNeeded()
        try await waitForVerification(lens)
        let again = try #require(lens.entries.first { $0.id == busy })
        #expect(again.bytes == folder.bytes && again.trashIdentity == nil && !lens.isSelectable(again))
        #expect(lens.lastScanned == measuredAt && lens.verificationCount == 2 && probe.total == 2)
        #expect(lens.currentSnapshot && lens.isSelectable(file) && lens.collector.isEmpty)
        let parked = other.appending(path: ".moved", directoryHint: .isDirectory)
        try fm.moveItem(at: busy, to: parked)
        try fm.createDirectory(at: busy, withIntermediateDirectories: false)
        lens.now = { measuredAt.addingTimeInterval(1200) }
        lens.expireIfNeeded()
        try await waitForVerification(lens)
        let swapped = try #require(lens.entries.first { $0.id == busy })
        #expect(swapped.bytes == 0 && swapped.trashIdentity == nil && !lens.isSelectable(swapped))
        #expect(lens.verificationCount == 3 && probe.total == 2 && lens.isSelectable(file))
        print("RECHECK second=kept-read-only-size third=replaced-no-size no-rewalk")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_PROFILE_LENS"] == "1"))
    func busyFirstScanCanRecoverWithNoUserAction() async throws {
        let root = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let data = Data(repeating: 11, count: 16384)
        let early = root.appending(path: "A")
        let stable = root.appending(path: "B")
        try data.write(to: early)
        try data.write(to: stable)
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        let probe = Probe()
        probe.gate = early
        lens.siblingFinished = { probe.didFinish($0) }
        lens.maxWorkers = 1
        defer { probe.allow.signal() }
        lens.navigate(to: root)
        let end = ContinuousClock.now.advanced(by: .seconds(6))
        while probe.total == 0 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(8)) }
        try #require(probe.count(early) == 1)
        try Data(repeating: 12, count: 8192).write(to: early, options: .atomic)
        probe.allow.signal()
        try await waitForVerification(lens)
        #expect(lens.verificationCount == 1 && lens.currentSnapshot && probe.total == 2)
        let replacement = try #require(lens.entries.first { $0.id == early })
        let good = try #require(lens.entries.first { $0.id == stable })
        #expect(!lens.isSelectable(replacement) && lens.validatedTrashTarget(replacement) == nil)
        #expect(lens.isSelectable(good) && lens.validatedTrashTarget(good) == stable)
        lens.selectCurrentDirectory()
        try await waitForSelection(lens)
        #expect(lens.collector == [good])
        #expect(try Data(contentsOf: stable) == data)
    }
}
