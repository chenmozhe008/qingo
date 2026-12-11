import Foundation
import Testing
@testable import Qingo

struct EditorAppSpaceTests {
    private func item(_ url: URL, bytes: Int64, kind: ScanKind) -> ScanItem {
        ScanItem(id: url, url: url, kind: kind, risk: .c, bytes: bytes, note: "",
                 canTrash: false, identity: FileIdentity(device: 0, inode: 0))
    }

    @Test func recognizesInstalledEditorsWithoutCacheFindings() {
        #expect(EditorAppSpace.installedIDs { $0 == "com.apple.FinalCutApp" } == ["fcp"])
        #expect(EditorAppSpace.installedIDs { $0 == "com.blackmagic-design.DaVinciResolve" } == ["resolve"])
        #expect(EditorAppSpace.installedIDs { $0 == "com.apple.iWork.Keynote" }.isEmpty)
    }

    @Test func countsNestedRenderAndDuplicateCacheOnce() throws {
        let library = URL(fileURLWithPath: "/tmp/Custom/Film.fcpbundle")
        let render = library.appending(path: "Event/Render Files")
        let clip = URL(fileURLWithPath: "/tmp/Movies/CacheClip")
        func finding(_ url: URL, id: String) -> AIHiddenSpaceScanner.Finding {
            .init(id: url, url: url, toolID: id, toolName: id, title: url.lastPathComponent,
                  detail: "", tier: .videoRenderCache, bytes: 40, modified: nil)
        }
        let project = item(library, bytes: 100, kind: .project)
        #expect(CreativeApp.of(project) == .finalCut)
        let fcp = EditorAppSpace.rows(items: [project, item(render, bytes: 50, kind: .review)], findings: [finding(render, id: "fcp")])
        #expect(fcp.count == 2)
        #expect(EditorAppSpace.occupiedBytes(fcp) == 100)
        let matched = fcp.first { $0.isMedia }
        let renderRow = try #require(matched)
        #expect(renderRow.bytes == 50)
        #expect(EditorAppSpace.isIncludedInLibrary(renderRow, rows: fcp))
        let resolve = EditorAppSpace.rows(items: [item(clip, bytes: 80, kind: .review)], findings: [finding(clip, id: "resolve")])
        #expect(resolve.count == 1)
        #expect(EditorAppSpace.occupiedBytes(resolve) == 80)
    }

    @Test func selectedLibrariesAreReadOnlyAndUnselectedRootsAreNotScanned() throws {
        let fm = FileManager.default
        let home = CanonicalPath.url(fm.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? fm.removeItem(at: home) }
        let library = home.appending(path: "Chosen/Film.fcpbundle")
        let chosen = library.appending(path: "Event/Render Files")
        let originals = library.appending(path: "Event/Original Media")
        let outside = home.appending(path: "NotChosen/Other.fcpbundle/Event/Render Files")
        let resolve = home.appending(path: "Movies/ProxyMedia")
        for url in [chosen, originals, outside, resolve] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(repeating: 42, count: 16_384).write(to: url.appending(path: "sample.mov"))
        }
        let scanner = AIHiddenSpaceScanner(home: home, minItemBytes: 1, finalCutLibraries: [library, library])
        let found = scanner.scan().findings.filter { $0.tier == .videoRenderCache }
        #expect(found.count == 2)
        #expect(Set(found.map { $0.url.path }) == Set([chosen, resolve].map { CanonicalPath.url($0).path }))
        let outcome = scanner.trashFindings(found)
        #expect(outcome.movedCount == 0)
        #expect(outcome.failedCount == 2)
        #expect(fm.fileExists(atPath: chosen.appending(path: "sample.mov").path))
        #expect(fm.fileExists(atPath: originals.appending(path: "sample.mov").path))
        #expect(fm.fileExists(atPath: resolve.appending(path: "sample.mov").path))
    }
}
