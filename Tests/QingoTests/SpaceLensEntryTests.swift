import Foundation
import SwiftUI
import AppKit
import Testing
@testable import Qingo

/// Run once per fresh process against one fixed, purpose-built fixture. Never enumerate the user's home.
@MainActor
struct SpaceLensEntryTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["QINGO_ENTRY_TEST"] == "1"))
    func coldEntryAndFirstListLayout() async throws {
        let env = ProcessInfo.processInfo.environment
        try #require(AppHome.isDemo && env["QINGO_RESULTS_DIR"] != nil)
        let home = AppHome.url
        try #require(home.lastPathComponent == "lens-entry-demo-115" && home.path.hasPrefix("/Volumes/"))
        let store = ScanStore(policy: SafetyPolicy(home: home))
        try #require(store.dev.root.path.hasPrefix(home.path + "/"))
        try #require(store.spaceMap == nil)
        let frame = CGRect(x: 0, y: 0, width: 750, height: 570)
        let host = NSHostingView(rootView: AnyView(Color.clear.frame(width: frame.width, height: frame.height)))
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = frame
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        let lens = store.spaceLens
        let start = ProcessInfo.processInfo.systemUptime
        func ms() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1_000 }
        store.navigate(to: .spaceLens)
        let didStartMap = store.measuringSpaceMap != nil
        host.rootView = AnyView(SpaceLensPage(store: store).frame(width: frame.width, height: frame.height))
        host.layoutSubtreeIfNeeded()
        let shell = ms()
        var maxGap = shell, last = shell, firstList: Double?, measured: Double?
        repeat {
            try await Task.sleep(for: .milliseconds(5))
            let hasRows = !lens.entries.isEmpty
            let sized = !lens.isLoading && hasRows
            host.layoutSubtreeIfNeeded()
            let now = ms()
            maxGap = max(maxGap, now - last)
            last = now
            if firstList == nil && hasRows { firstList = now }
            if measured == nil && sized { measured = now }
            if let measured, now >= measured + 100 && store.measuringSpaceMap == nil { break }
        } while ms() < 15_000
        #expect(lens.entries.count == 115 && lens.collector.isEmpty && lens.totalBytes > 0)
        let first = try #require(firstList), ready = try #require(measured)
        print("LENS_ENTRY shell_ms=\(shell) first_list_layout_ms=\(first) sized_layout_ms=\(ready) max_poll_gap_ms=\(maxGap) category_started=\(didStartMap)")
    }
}
