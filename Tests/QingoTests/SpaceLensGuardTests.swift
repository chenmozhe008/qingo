import Foundation
import Testing
@testable import Qingo

@MainActor
struct SpaceLensGuardTests {
    @Test func protectedFoldersStayBrowsableAndSelectionsAreRechecked() async throws {
        let root = try IsolatedFixture.root().appending(path: "lens-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await Self.check(in: root)
    }

    // No test invokes trashItem. Exercise exactly the decision immediately preceding that call.
    final class Preferences { var ignored: Set<String>? = [] }
    struct Failure: Error { let check: String }
    static func check(in root: URL) async throws {
        func expect(_ value: Bool, _ name: String) throws {
            guard value else { throw Failure(check: name) }
            print("PASS:", name)
        }
        typealias Row = FastSizeCalculator.ChildEntry
        let fm = FileManager.default
        let state = Preferences()
        let lens = SpaceLensStore(home: root, policy: SafetyPolicy(home: root)) { state.ignored }
        let protected = ["Desktop", "Documents", "Pictures", "Movies", "Music", "Library", "Applications"]
        let payload = Data(repeating: 51, count: 8192)
        for name in protected + ["Downloads", "Work/Keep", "Work/Keep-old"] {
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try payload.write(to: folder.appending(path: "fixture.dat"), options: .withoutOverwriting)
        }
        func row(_ path: String, folder: Bool = true) -> Row {
            let url = root.appending(path: path, directoryHint: folder ? .isDirectory : .notDirectory)
            return FastSizeCalculator.measuredChild(Row(url: url, name: url.lastPathComponent, isDirectory: folder, bytes: 0))
        }
        let folders = FastSizeCalculator.listImmediateChildren(of: root)
        try expect(Set(protected).isSubset(of: Set(folders.map(\.name))), "personal folders remain in listing")
        for name in protected {
            let item = row(name)
            try expect(item.trashIdentity != nil && item.bytes > 0, "\(name): readable, not blocked by a missing fixture")
            lens.toggleCollector(item)
            try expect(!lens.canOfferTrash(for: item) && lens.validatedTrashTarget(item) == nil && lens.collector.isEmpty,
                       "\(name): no row action, no collector, no final target")
        }
        let child = row("Documents/fixture.dat", folder: false)
        try expect(lens.canOfferTrash(for: child) && lens.validatedTrashTarget(child) == child.url, "manual review of normal child")
        let file = row("Downloads/fixture.dat", folder: false)
        try expect(lens.validatedTrashTarget(file) == file.url, "ordinary download is reviewable")
        var measuring = child
        measuring.isMeasuring = true
        lens.toggleCollector(measuring)
        try expect(lens.collector.isEmpty && !lens.canOfferTrash(for: measuring) && lens.validatedTrashTarget(measuring) == nil, "measuring")
        var missing = child
        missing.trashIdentity = nil
        try expect(lens.validatedTrashTarget(missing) == nil, "unknown identity")
        let empty = root.appending(path: "empty")
        try Data().write(to: empty, options: .withoutOverwriting)
        try expect(lens.validatedTrashTarget(row("empty", folder: false)) == nil, "empty")
        try expect(lens.validatedTrashTarget(row("missing", folder: false)) == nil, "missing")
        let work = row("Work"), keep = row("Work/Keep"), leaf = row("Work/Keep/fixture.dat", folder: false)
        let sibling = row("Work/Keep-old")
        lens.toggleCollector(work)
        try expect(lens.collector.count == 1 && lens.validatedTrashTarget(work) == work.url, "ordinary folder before exclusion")
        state.ignored = [keep.url.path]
        if ["/private/var/", "/private/tmp/", "/private/etc/"].contains(where: { keep.url.path.hasPrefix($0) }) {
            state.ignored = [String(keep.url.path.dropFirst("/private".count))]
            try expect(lens.validatedTrashTarget(work) == nil, "macOS alias also excludes the already-selected parent")
            try expect(lens.validatedTrashTarget(leaf) == nil, "macOS alias also excludes descendants")
            state.ignored = [keep.url.path]
        }
        try expect(lens.validatedTrashTarget(lens.collector[0]) == nil, "new exclusion blocks already-selected parent")
        try expect(lens.validatedTrashTarget(keep) == nil, "ignored item")
        try expect(lens.validatedTrashTarget(leaf) == nil, "child of ignored directory")
        try expect(lens.validatedTrashTarget(sibling) == sibling.url, "sibling with same prefix remains reviewable")
        lens.toggleCollector(work)
        try expect(lens.collector.isEmpty, "can deselect now-blocked row")
        state.ignored = nil
        try expect(lens.validatedTrashTarget(sibling) == nil, "missing exclusions fail closed")
        state.ignored = []
        guard let id = child.trashIdentity else { throw Failure(check: "identity") }
        func variant(uuid: String? = nil, inode: ino_t? = nil, path: String? = nil) -> Row {
            var copy = child
            copy.trashIdentity = SpaceLensIdentity(path: path ?? id.path, volumeUUID: uuid ?? id.volumeUUID, device: id.device,
                inode: inode ?? id.inode, parentInode: id.parentInode, changedSeconds: id.changedSeconds,
                changedNanos: id.changedNanos, isDirectory: id.isDirectory)
            return copy
        }
        try expect(lens.validatedTrashTarget(variant(uuid:"different")) == nil, "same path, different volume")
        try expect(lens.validatedTrashTarget(variant(inode:id.inode &+ 1)) == nil, "same name, different file")
        try expect(lens.validatedTrashTarget(variant(path:leaf.url.path)) == nil, "path mismatch")
        let link = root.appending(path:"shortcut")
        try fm.createSymbolicLink(at: link, withDestinationURL: child.url)
        try expect(SpaceLensIdentity.read(link, isDirectory: false) == nil, "symbolic link")
        try payload.write(to: keep.url.appending(path: "later.dat"), options: .withoutOverwriting)
        try expect(lens.validatedTrashTarget(keep) == nil, "directory changed after inspection")
        try expect(try Data(contentsOf: child.url) == payload && fm.fileExists(atPath: keep.url.path), "no move or deletion")
    }
}
