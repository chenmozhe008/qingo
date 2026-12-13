import Foundation
import Testing
@testable import Qingo

/// Second tier: things the user may delete after confirming. Never regenerable, never in "全选".
struct DecisionTierTests {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @MainActor
    @Test func onlySafeItemsAndLargeFilesAreSelectable() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let dependencies = home.appending(path: "Web/node_modules")
        let build = home.appending(path: "Tool/.build")
        let installer = home.appending(path: "Downloads/Old.dmg")
        for folder in [dependencies, build, installer.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: home.appending(path: "Web/package.json"))
        try Data("// fixture".utf8).write(to: home.appending(path: "Tool/Package.swift"))
        try writeSparse(dependencies.appending(path: "data"), bytes: 60_000_000)
        try Data(repeating: 1, count: 64).write(to: build.appending(path: "object.o"))
        try writeSparse(installer, bytes: 150_000_000)

        let store = ScanStore()
        store.minShownBytes = 0
        store.result = try DiskScanner(policy: SafetyPolicy(home: home)).scan(home)
        // Tests share one defaults domain; never inherit another test's last category.
        store.filter = .caches
        let node = try #require(store.result?.items.first { $0.url.path == CanonicalPath.url(dependencies).path })
        let dmg = try #require(store.result?.items.first { $0.url.path == CanonicalPath.url(installer).path })
        // Dependencies are never offered (the user can't judge them); a large file is the user's call.
        #expect(!store.isSelectable(node))
        #expect(store.isDecidable(dmg) && store.isSelectable(dmg))
        store.selectAllEligible()
        #expect(store.selectedCleanupItems.map(\.url.lastPathComponent) == [".build"])
        store.setCleanupSelected(node, selected: true)
        store.setCleanupSelected(dmg, selected: true)
        #expect(store.selectedCleanupItems.count == 2)
        #expect(store.selectedDecidedItems.map(\.id) == [dmg.id])
        #expect(!ItemFilter.visible.contains(.review))
    }

    @Test func largeFileCanBeTrashedAfterConfirmingButProjectCannot() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = home.appending(path: "Downloads/Old.dmg")
        try FileManager.default.createDirectory(at: installer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeSparse(installer, bytes: 150_000_000)
        let policy = SafetyPolicy(home: home)
        let item = try #require(DiskScanner(policy: policy).scan(home).items.first { $0.url.path == CanonicalPath.url(installer).path })
        #expect(item.kind == .largeFile && !item.canTrash && policy.decisionNote(for: item) != nil)
        #expect(item.modified != nil)
        let trashed = try TrashService(policy: policy).moveToTrash(item)
        defer { try? FileManager.default.removeItem(at: trashed) }
        #expect(!FileManager.default.fileExists(atPath: installer.path))
        #expect(FileManager.default.fileExists(atPath: trashed.path))
    }

    @Test func largeFileInsideLibraryStaysReadOnly() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let blob = home.appending(path: "Library/SomeApp/blob.bin")
        try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeSparse(blob, bytes: 1_200_000_000)
        let policy = SafetyPolicy(home: home)
        let item = try #require(DiskScanner(policy: policy).scan(home).items.first { $0.url.path == CanonicalPath.url(blob).path })
        #expect(policy.decisionNote(for: item) == nil)
        #expect(throws: TrashError.self) { try TrashService(policy: policy).moveToTrash(item) }
    }

    @Test func modelsAreListedOneByOneAndTheRestStaysReadOnly() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let hfModel = home.appending(path: ".cache/huggingface/hub/models--Qwen--Qwen2.5-7B")
        let hfToken = home.appending(path: ".cache/huggingface/settings")
        let lmModel = home.appending(path: ".lmstudio/models/lmstudio-community/gemma-3")
        let lmChats = home.appending(path: ".lmstudio/conversations")
        for folder in [hfModel, hfToken, lmModel, lmChats] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try writeSparse(folder.appending(path: "data"), bytes: 3_000_000)
        }
        let policy = SafetyPolicy(home: home)
        let result = try DiskScanner(policy: policy).scanKnownCaches()
        func row(_ path: String) -> ScanItem? { result.items.first { $0.url.path == CanonicalPath.url(home.appending(path: path)).path } }
        let hf = try #require(row(".cache/huggingface/hub/models--Qwen--Qwen2.5-7B"))
        let lm = try #require(row(".lmstudio/models/lmstudio-community/gemma-3"))
        #expect(policy.modelName(hf.url) == "Qwen/Qwen2.5-7B" && policy.modelName(lm.url) == "lmstudio-community/gemma-3")
        for model in [hf, lm] {
            #expect(!model.canTrash && policy.decisionNote(for: model) != nil && model.bytes == 3_000_000)
        }
        // The tool rows keep only what is left, and stay read-only.
        for path in [".cache/huggingface", ".lmstudio"] {
            let tool = try #require(row(path))
            #expect(tool.bytes == 3_000_000 && policy.decisionNote(for: tool) == nil)
        }
        #expect(result.totalBytes == 12_000_000)
    }

    @Test func virtualEnvironmentIsDecidedRustTargetIsCacheAndDerivedDataIsProtected() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let venv = home.appending(path: "Py/.venv")
        let target = home.appending(path: "Rs/target")
        let derived = home.appending(path: "Library/Developer/Xcode/DerivedData/App-abc")
        let archives = home.appending(path: "Library/Developer/Xcode/Archives/2026")
        for folder in [venv, target, derived, archives] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try writeSparse(folder.appending(path: "data"), bytes: 60_000_000)
        }
        try Data("home = /usr/bin".utf8).write(to: venv.appending(path: "pyvenv.cfg"))
        try Data("[package]".utf8).write(to: home.appending(path: "Rs/Cargo.toml"))
        let doc = derived.appending(path:"Build/Products/Guide.doccarchive/index.html")
        try FileManager.default.createDirectory(at:doc.deletingLastPathComponent(), withIntermediateDirectories:true)
        try Data("sample".utf8).write(to:doc)
        let policy = SafetyPolicy(home: home)
        let result = try DiskScanner(policy: policy).scan(home)
        func row(_ url: URL) -> ScanItem? { result.items.first { $0.url.path == CanonicalPath.url(url).path } }
        let venvRow = try #require(row(venv))
        #expect(venvRow.kind == .review && policy.decisionNote(for: venvRow) != nil)
        #expect(row(target).map { $0.kind == .cache && $0.canTrash && $0.risk == .a } == true)
        let root = derived.deletingLastPathComponent()
        #expect(policy.isProtected(root) && policy.isProtected(doc))
        #expect(row(root) == nil)
        let old = ScanItem(id:root, url:root, kind:.cache, risk:.a, bytes:60_000_000, note:"old",
                           canTrash:true, identity:try #require(TrashService.currentIdentity(root)))
        #expect(!policy.isDirectPurgeEligible(old))
        #expect(policy.cacheDescription(for:root,isDirectory:true) == nil)
        #expect(try Data(contentsOf:doc) == Data("sample".utf8))
        #expect(!result.items.contains { $0.url.path.contains("/Archives") })
        let quick = try DiskScanner(policy: policy).scanKnownCaches()
        #expect(!quick.items.contains { $0.url.path.hasPrefix(root.path) && $0.canTrash })
    }

    @MainActor
    @Test func cleanupUpdatesResultWithoutRescanAndUndoPutsItBack() async throws {
        let home = try makeHome()
        let build = home.appending(path: "Tool/.build")
        let dependencies = home.appending(path: "Downloads/Old.dmg")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dependencies.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("// fixture".utf8).write(to: home.appending(path: "Tool/Package.swift"))
        try Data(repeating: 1, count: 64).write(to: build.appending(path: "object.o"))
        try writeSparse(dependencies, bytes: 150_000_000)
        // The store saves the edited result under this location's key; remove that file afterwards.
        let key = CanonicalPath.url(home).path
        let saved = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Qingo/results/\(Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")).json")
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: saved)
        }

        let store = ScanStore()
        store.minShownBytes = 0
        store.setRoot(CanonicalPath.url(home))
        store.result = try DiskScanner(policy: SafetyPolicy(home: home)).scan(home)
        store.filter = .large
        let before = try #require(store.result).items.count
        for item in store.result?.items ?? [] where store.isSelectable(item) { store.setCleanupSelected(item, selected: true) }
        #expect(store.selectedCleanupItems.count == 2)
        store.trashSelectedItems()
        while store.isCleaning { try await Task.sleep(for: .milliseconds(20)) }

        #expect(!store.isScanning && store.filter == .large)
        #expect(store.result?.items.count == before - 2)
        #expect(store.cleanupReport?.movedCount == 2 && store.undoable.count == 2)
        #expect(!FileManager.default.fileExists(atPath: build.path) && !FileManager.default.fileExists(atPath: dependencies.path))

        store.undoLastCleanup()
        while store.isRestoring { try await Task.sleep(for: .milliseconds(20)) }
        #expect(FileManager.default.fileExists(atPath: build.appending(path: "object.o").path))
        #expect(FileManager.default.fileExists(atPath: dependencies.path))
        #expect(store.result?.items.count == before && store.undoable.isEmpty)
    }

    /// Project-level `.build` artifacts stay on the reversible Trash confirmation path (not irreversible directPurge),
    /// and still move to Trash even when a file inside is open.
    @MainActor @Test func cacheInUseIsCleanedInOneClick() async throws {
        let home = try makeHome()
        let build = home.appending(path: "Tool/.build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try Data("// fixture".utf8).write(to: home.appending(path: "Tool/Package.swift"))
        let object = build.appending(path: "object.o")
        try Data(repeating: 1, count: 64).write(to: object)
        defer { try? FileManager.default.removeItem(at: home) }

        let store = ScanStore()
        store.minShownBytes = 0
        store.setRoot(CanonicalPath.url(home))
        store.result = try DiskScanner(policy: SafetyPolicy(home: home)).scan(home)
        store.filter = .caches
        let cache = try #require(store.result?.items.first { $0.kind == .cache && $0.canTrash })
        store.selectedCleanupIDs = [cache.id]
        let handle = try FileHandle(forReadingFrom: object)
        defer { try? handle.close() }
        store.reviewCleanup()
        #expect(store.showTrashConfirmation)
        store.trashSelectedItems()
        while store.isCleaning { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.cleanupReport?.movedCount == 1)
        #expect(!FileManager.default.fileExists(atPath: build.path))
    }

    /// An old saved result: one cache was rebuilt since (new folder, same path), one is already gone.
    /// The rebuilt one is cleaned at its real size; the gone one is dropped, not reported as a failure.
    @Test func staleResultCleansRebuiltCacheAndDropsGoneOne() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let rebuilt = home.appending(path: "A/.build")
        let gone = home.appending(path: "B/.build")
        for folder in [rebuilt, gone] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("// fixture".utf8).write(to: folder.deletingLastPathComponent().appending(path: "Package.swift"))
            try Data(repeating: 1, count: 64).write(to: folder.appending(path: "object.o"))
        }
        let policy = SafetyPolicy(home: home)
        let items = try DiskScanner(policy: policy).scan(home).items.filter { $0.kind == .cache && $0.canTrash }
        #expect(items.count == 2)
        try FileManager.default.removeItem(at: rebuilt)
        try FileManager.default.createDirectory(at: rebuilt, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 5_000).write(to: rebuilt.appending(path: "new.o"))
        try FileManager.default.removeItem(at: gone)

        let outcome = await TrashService.moveAll(items, policy: policy)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.moved.count == 1 && outcome.moved.first?.item.bytes == 5_000)
        let capacity = try #require(outcome.volumes.first)
        #expect(capacity.afterMove?.uuid == capacity.before.uuid)
        #expect(capacity.afterMove?.change(since: capacity.before) != nil)
        #expect(outcome.gone.map(\.path) == items.filter { $0.url.path.contains("/B/") }.map(\.id.path))
        #expect(!FileManager.default.fileExists(atPath: rebuilt.path))
        _ = TrashService.putBack(outcome.moved.map { ($0.item.url, $0.trashed) })
    }
}
