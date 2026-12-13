import Foundation
import Testing
@testable import Qingo

struct OneClickOrphansTests {
    @Test func tinyAndFailedLeftoversDoNotReturnOnEachScan() throws {
        try Self.check()
    }

    struct FailedCheck: Error { let name: String }
    static func check() throws {
        func expect(_ value: Bool, _ message: String) throws {
            guard value else { throw FailedCheck(name: message) }
            print("PASS:", message)
        }
        func trace(_ name: String, _ bytes: Int64, _ kind: TraceKind = .caches) -> AppTrace {
            AppTrace(id: URL(fileURLWithPath: "/synthetic/" + name, isDirectory: false),
                     kind: kind, bytes: bytes, identity: FileIdentity(device: 1, inode: 7), isDirectory: false)
        }
        func group(_ item: AppTrace) -> OrphanGroup {
            OrphanGroup(id: "test.synthetic." + item.url.lastPathComponent, traces: [item])
        }
        func plan(_ groups: [OrphanGroup], blocked: Set<String> = [], ignored: Set<String> = [],
                  minimum: Int64 = 1_000_000) -> [OrphanGroup] {
            ScanStore.oneClickOrphans(groups, blockedPaths: blocked, ignoredPaths: ignored, minimum: minimum)
        }
        let tiny = trace("small", 168_000)
        let other = trace("other", 832_000, .logs)
        let large = trace("large", 2_000_000)
        let g = group(tiny), b = group(other), largeGroup = group(large)
        try expect(plan([g]).isEmpty, "single 168 KB no action")
        try expect(g.bytes == 168_000 && g.traces.count == 1, "manual group unchanged")
        try expect(plan([g, largeGroup]).map(\.bytes) == [large.bytes], "small tail excluded with large item")
        try expect(plan([g, b]).map(\.bytes) == [168_000, 832_000], "combined 1 MB as in cache list")
        try expect(plan([g, group(trace("short", 831_999))]).isEmpty, "below threshold")
        try expect(plan([g, b], blocked:[other.url.path]).isEmpty, "deferred before threshold")
        try expect(plan([g, b], ignored:[tiny.url.path]).isEmpty, "ignored before threshold")
        try expect(plan([g], minimum:0).first?.bytes == tiny.bytes, "custom zero threshold respected")
        try expect(plan([largeGroup], blocked:[large.url.path]).isEmpty, "regular scan owns duplicate")
        try expect(plan([largeGroup], ignored:[large.url.path + "/keep"]).isEmpty, "ignored descendant protected")
        try expect(plan([largeGroup], ignored:["/synthetic"]).isEmpty, "ignored ancestor protected")
        try expect(plan([largeGroup], ignored:["/synthetic/large2"]).count == 1, "unrelated prefix not protected")
        try expect(plan([group(trace("prefs", 4_000_000, .preferences))]).isEmpty, "preferences never proposed")
        try expect(plan([OrphanGroup(id:"com.1password.app", traces:[large])]).isEmpty, "sensitive excluded")
        let failure = CleanupReport.Failure(id:large.url, name:"fake", reason:"not accessible")
        let first = ScanStore.unresolvedOrphanFailures([failure, failure], in:[largeGroup, g])
        try expect(first.count == 1 && first.first?.reason == failure.reason, "fresh scan does not reset problem")
        let second = ScanStore.unresolvedOrphanFailures(first, in:[largeGroup])
        try expect(plan([largeGroup], blocked:Set(second.map { $0.id.path })).isEmpty, "no retry loop after two rescans")
        try expect(ScanStore.unresolvedOrphanFailures(second, in:[g]).isEmpty, "missing failure cleared")
        try expect(plan([OrphanGroup(id:"test.combined", traces:[tiny,other])]).first?.bytes == 1_000_000,
                   "multiple traces in one group")
    }
}
