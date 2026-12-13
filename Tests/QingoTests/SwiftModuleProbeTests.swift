import Foundation
import Testing
@testable import Qingo

struct SwiftModuleProbeTests {
    @Test func onlySettledIsolatedBuildArtifactsQualify() throws {
        let base = try IsolatedFixture.root().appending(path:"modules-\(UUID().uuidString)",directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:base, withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:base) }
        try Self.exercise(base)
    }

    struct Invalid: Error { let message: String }
    static func exercise(_ base:URL) throws {
        func check(_ test: Bool,_ message:String) throws {
            guard test else { throw Invalid(message:message) }
            print("PASS:",message)
        }
        let temp=base.appending(path:"tmp")
        let dev=base.appending(path:"dev")
        let fm=FileManager.default
        let now=Date(), future=Date().addingTimeInterval(15 * 86400)
        let payload=Data(repeating:13,count:1_310_720)
        func file(_ whereTo: URL,content: Data = Data([1,2,3])) throws {
            try fm.createDirectory(at:whereTo.deletingLastPathComponent(),withIntermediateDirectories:true)
            try content.write(to:whereTo,options:.withoutOverwriting)
        }
        func fixture(_ root:URL,_ name:String,_ signed:Bool = true)throws->URL {
            let scratch=root.appending(path:name)
            if signed {
                for key in ["workspace-state.json","debug.yaml","build.db"] { try file(scratch.appending(path:key)) }
            }
            let leaf=scratch.appending(path:"arm64-apple-macosx/debug/ModuleCache")
            try file(leaf.appending(path:"ABC1234/Foundation-ABC9099.pcm"),content:payload)
            try file(scratch.appending(path:"checkouts/project/sources.swift"))
            try file(scratch.appending(path:"arm64-apple-macosx/debug/Guide.doccarchive/index.html"))
            return leaf
        }
        let cold=try fixture(temp,"scratch")
        let external=try fixture(dev,"custom-location")
        let policy=SafetyPolicy(home:base)
        let probe=SwiftModuleProbe(policy:policy,temporaryRoots:[temp],now:future)
        let before=try DevScanner(policy:policy).scan(temp).projects.flatMap(\.artifacts)
        let beforeDev=try DevScanner(policy:policy).scan(dev).projects.flatMap(\.artifacts)
        try check(before.isEmpty && beforeDev.isEmpty,"baseline development scan: 0 custom build artifacts")
        let active=SwiftModuleProbe(policy:policy,temporaryRoots:[temp],now:now).scan(reviewRoot:dev)
        try check(active.count==2 && active.allSatisfy { !$0.canMove },"recent builds are review-only")
        let t=Date()
        let plan=probe.scan(reviewRoot:dev)
        print("FIXTURE: elapsed_ms",Int(Date().timeIntervalSince(t)*1000),"found",plan.count,"candidate",plan.filter(\.canMove).count,
              "review",plan.filter{!$0.canMove}.count,"logical",plan.map(\.logical),"allocated",plan.map(\.allocated))
        try check(plan.count==2 && plan.allSatisfy { $0.files==1 && $0.logical==payload.count && $0.allocated>0 },"counts only compiler artifacts, not archive or checkout")
        try check(plan.filter(\.canMove).map(\.url.path)==[cold.path],"only cold, local, temporary compiler leaf")
        try check(plan.filter{!$0.canMove}.map(\.url.path)==[external.path],"user-selected dev drive reviewed but not auto-cleaned")
        guard let target=plan.first(where:\.canMove) else { throw Invalid(message:"missing target") }
        try probe.verify(cold,stamp:target.stamp,identity:target.identity,ensureUnused:{_ in})
        func denied(_ work:()throws->Void)->Bool { do {try work();return false} catch {return true} }
        try check(denied{try probe.verify(cold,stamp:target.stamp,identity:target.identity,ensureUnused:{_ in throw TrashError.inUse})},"busy compiler blocked")
        try check(denied{try probe.verify(cold,stamp:target.stamp,identity:target.identity,ensureUnused:{_ in throw TrashError.usageUnknown})},"unknown usage blocked")
        try check(denied{try probe.verify(cold,stamp:"other volume",identity:target.identity,ensureUnused:{_ in})},"stale stamp blocked")
        try check(denied{try probe.verify(cold,stamp:target.stamp,identity:FileIdentity(device:0,inode:0),ensureUnused:{_ in})},"changed inode/device blocked")
        try check(denied{try probe.verify(external,stamp:target.stamp,identity:target.identity,ensureUnused:{_ in})},"foreign location blocked")
        let ignored=SwiftModuleProbe(policy:SafetyPolicy(home:base,extraProtected:[cold.appending(path:"ABC1234")]),temporaryRoots:[temp],now:future)
        try check(ignored.inspect(cold)==nil,"excluded descendant blocks whole leaf")
        let fake=try fixture(temp,"arbitrary",false)
        try check(probe.inspect(fake)==nil,"folder name alone insufficient")
        for fileName in ["notes.md","scene.doccarchive","download.part","cache.lock","secret.swift","unknown.pcm"] {
            let folder=try fixture(temp,"case-"+fileName)
            try file(folder.appending(path:fileName))
            try check(probe.inspect(folder)==nil,"mixed contents blocked: "+fileName)
        }
        let link=try fixture(temp,"link")
        try fm.createSymbolicLink(at:link.appending(path:"X-ABCDEFG.swiftmodule"),withDestinationURL:cold)
        try check(probe.inspect(link)==nil,"symlink blocked")
        let hard=try fixture(temp,"hardlink")
        try fm.linkItem(at:fake.appending(path:"ABC1234/Foundation-ABC9099.pcm"),to:hard.appending(path:"X-ABCDEFG.swiftmodule"))
        try check(probe.inspect(hard)==nil,"hard link blocked")
        let flagged=try fixture(temp,"haslock")
        try file(temp.appending(path:"haslock/.lock"))
        try check(probe.inspect(flagged)?.canMove == false,"lock remains visible but disallows cleanup")
        let locked=try fixture(temp,"writing")
        try file(temp.appending(path:"writing/build.db-wal"))
        try check(probe.inspect(locked)==nil,"active database writer blocked")
        try check(denied{try probe.verify(cold,stamp:target.stamp,identity:target.identity,ensureUnused:{_ in
            try file(cold.appending(path:"Other-ZZZ12345.swiftmodule"))
        })},"new child after last review blocked")
        try check(try Data(contentsOf:cold.appending(path:"ABC1234/Foundation-ABC9099.pcm"))==payload,"no move or deletion")
    }
}
