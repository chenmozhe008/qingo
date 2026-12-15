import Foundation
import Testing
@testable import Qingo

@MainActor
struct SpaceLensFolderScopeTests {
    private final class Exclusions { var paths: Set<String> = [] }
    enum TimedOut: Error { case listing, selection }

    @Test func wholeFolderAndItsContentsAreSeparateSafeChoices() async throws {
        let base = try IsolatedFixture.root()
        let root = base.appending(path: "lens-folder-scope-\(UUID().uuidString)", directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let payload = Data(repeating: 23, count: 8192)
        for path in ["ordinary/one", "ordinary/two", "mixed/keep", "mixed/remove",
                     "Documents/photo", "Library/CloudStorage/Provider-Synthetic/cloud-only-copy"] {
            let target = root.appending(path: path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: target)
        }
        let excluded = Exclusions()
        excluded.paths.insert(root.appending(path: "mixed/keep").path)
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root)) { excluded.paths }
        func browse(_ folder: URL) async throws {
            lens.navigate(to: folder)
            for _ in 0..<200 {
                if !lens.isLoading { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw TimedOut.listing
        }
        func all() async throws {
            lens.selectCurrentDirectory()
            for _ in 0..<200 {
                if !lens.selectingAll { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw TimedOut.selection
        }

        try await browse(root)
        let whole = try #require(lens.entries.first(where: { $0.name == "ordinary" }))
        let mixed = try #require(lens.entries.first(where: { $0.name == "mixed" }))
        let documentRoot = try #require(lens.entries.first(where: { $0.name == "Documents" }))
        lens.toggleCollector(whole)
        #expect(lens.collector.map(\.name) == ["ordinary"])
        #expect(lens.validatedTrashTarget(whole) == whole.url)
        #expect(lens.validatedTrashTarget(mixed) == nil)
        #expect(lens.validatedTrashTarget(documentRoot) == nil)

        try await browse(whole.url)
        #expect(lens.collector.isEmpty)
        let one = try #require(lens.entries.first(where: { $0.name == "one" }))
        lens.toggleCollector(one)
        #expect(lens.collector.map(\.name) == ["one"])
        #expect(lens.validatedTrashTarget(one) == one.url)
        lens.requestTrashReview()
        #expect(lens.showingCollector)
        #expect(lens.trashReviewTitle == "查看已选（1）")

        try await browse(mixed.url)
        #expect(lens.collector.isEmpty)
        try await all()
        #expect(lens.collector.map(\.name) == ["remove"])
        let keep = try #require(lens.entries.first(where: { $0.name == "keep" }))
        #expect(lens.validatedTrashTarget(keep) == nil)
        #expect(try Data(contentsOf: keep.url) == payload)
        #expect(try Data(contentsOf: one.url) == payload)

        try await browse(root.appending(path: "Library/CloudStorage/Provider-Synthetic"))
        let synced = try #require(lens.entries.first(where: { $0.name == "cloud-only-copy" }))
        #expect(lens.validatedTrashTarget(synced) == nil)
        #expect(!lens.canSelectAll)
        #expect(try Data(contentsOf: synced.url) == payload)
    }

    @Test func knownSyncRootsAndRedirectedHomeOnlyAreReadOnly() async throws {
        let base = try IsolatedFixture.root()
        let root = base.appending(path: "lens-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let payload = Data(repeating: 68, count: 8192)
        let synced = ["同步空间/工作项目（文档类）/合同", "Library/Mobile Documents/com~apple~CloudDocs/fixture",
                      "Library/CloudStorage/Provider-Synthetic/fixture", "Dropbox/job", "OneDrive/job",
                      "Google Drive/job", "Durable/redirected/job"]
        let local = ["普通素材/同步空间/fixture", "同步空间-本地/fixture", "Google Drive Backup/job", "Durable/else/job"]
        for path in synced + local {
            let target = root.appending(path: path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: target)
        }
        try fm.createSymbolicLink(at: root.appending(path: "iCloud Drive"), withDestinationURL: root.appending(path: "Durable/redirected"))
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        func visit(_ url: URL) async throws {
            lens.navigate(to: url)
            for _ in 0..<600 {
                if !lens.isLoading { return }
                try await Task.sleep(for: .milliseconds(8))
            }
            throw TimedOut.listing
        }
        try await visit(root)
        for name in ["同步空间","Library","Durable","OneDrive","Dropbox","Google Drive"] {
            let row = try #require(lens.entries.first { $0.name == name })
            #expect(!lens.isSelectable(row) && lens.validatedTrashTarget(row) == nil)
            #expect(lens.reviewForDisplay(row)?.badge == .sync)
            lens.check(row)
            #expect(lens.collector.isEmpty)
        }
        let onlyFolders = try #require(lens.entries.first { $0.name == "普通素材" })
        #expect(!lens.canSelectAll && lens.isSelectable(onlyFolders))
        lens.check(onlyFolders, modifiers: .shift)
        #expect(lens.collector.isEmpty)
        lens.check(onlyFolders)
        #expect(lens.collector == [onlyFolders])
        for path in synced + local {
            let file = root.appending(path: path)
            try await visit(file.deletingLastPathComponent())
            let row = try #require(lens.entries.first { $0.name == file.lastPathComponent })
            let canSelect = local.contains(path)
            #expect(lens.isSelectable(row) == canSelect)
            #expect((lens.validatedTrashTarget(row) != nil) == canSelect)
            #expect(lens.canSelectAll == canSelect)
            lens.check(row)
            #expect(lens.collector.count == (canSelect ? 1 : 0))
            #expect(try Data(contentsOf: file) == payload)
        }
    }

    @Test func safetyRecheckedWhenASelectedLocationBecomesSynced() async throws {
        let base = try IsolatedFixture.root()
        let root = base.appending(path: "lens-resync-\(UUID().uuidString)", directoryHint: .isDirectory)
        let fm = FileManager.default
        let folder = root.appending(path: "work", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let url = folder.appending(path: "sample")
        let payload = Data(repeating: 3, count: 8192)
        try payload.write(to: url)
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root))
        lens.navigate(to: folder)
        for _ in 0..<600 {
            if !lens.isLoading { break }
            try await Task.sleep(for: .milliseconds(8))
        }
        let item = try #require(lens.entries.first)
        lens.check(item)
        lens.requestTrashReview()
        #expect(lens.showingCollector && lens.validatedTrashTarget(item) == url)
        let before = LensChangeStamp.read(folder)
        #expect(lens.reviewStillCurrent())
        try fm.createSymbolicLink(at: root.appending(path: "同步空间"), withDestinationURL: folder)
        // The parent and the item did not change; only the sync shortcut did.
        #expect(before == LensChangeStamp.read(folder))
        #expect(SpaceLensIdentity.read(url, isDirectory: false) == item.trashIdentity)
        #expect(lens.validatedTrashTarget(item) == nil)
        try payload.write(to: folder.appending(path: "another"), options: .withoutOverwriting)
        #expect(!lens.reviewStillCurrent())
        lens.cancelTrashReview()
        #expect(!lens.reviewStillCurrent())
        #expect(try Data(contentsOf: url) == payload)
    }
}
