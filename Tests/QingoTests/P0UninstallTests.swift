import Foundation
import XCTest
@testable import Qingo

final class P0UninstallTests: XCTestCase {
    func testMixedFoldersAndStaleSuites() throws {
        let home = try IsolatedFixture.root().appending(path: "qingo-mixed-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "Applications/Studio")
        func add(_ name: String, _ id: String) throws {
            let contents = folder.appending(path: name + ".app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier":id, "CFBundleName":name, "CFBundlePackageType":"APPL"]
            try PropertyListEncoder().encode(plist).write(to: contents.appending(path: "Info.plist"))
        }
        try add("Studio", "com.a.studio")
        try add("Helper", "com.a.studio.helper")
        let service = AppUninstaller(policy: SafetyPolicy(home: home))
        let suite = try XCTUnwrap(service.installedApps().first { $0.bundleID == "com.a.studio" })
        let identity = try XCTUnwrap(TrashService.currentIdentity(suite.id))
        XCTAssertEqual(suite.id.path, CanonicalPath.url(folder).path)
        XCTAssertTrue(service.stillMatches(suite, identity: identity))
        try Data([1]).write(to: folder.appending(path: "example.mov"))
        XCTAssertFalse(service.stillMatches(suite, identity: identity))
        XCTAssertFalse(service.installedApps().contains { $0.id.path == folder.path })
        try add("Renderer", "org.b.render")
        try add("Other", "com.apple.other")
        let apps = service.installedApps()
        XCTAssertTrue(apps.contains { $0.bundleID == "org.b.render" })
        XCTAssertFalse(apps.contains { $0.id.path == folder.path || $0.bundleID == "com.apple.other" })
        let launch = home.appending(path: "Library/LaunchAgents")
        try FileManager.default.createDirectory(at: launch, withIntermediateDirectories: true)
        try Data([1]).write(to: launch.appending(path: "com.a.studioPro.plist"))
        let single = try XCTUnwrap(apps.first { $0.bundleID == "com.a.studio" })
        XCTAssertFalse(service.traces(for: single).contains { $0.kind == .background })
    }

    func testMissingLaunchTargetsAreNotNecessarilyOrphans() {
        let home = URL(fileURLWithPath: "/synthetic")
        for target in ["agent", "/Volumes/Offline/tool", "/synthetic/Library/CloudStorage/tool",
                       "/synthetic/Library/Mobile Documents/tool", "/Applications/../Volumes/Offline/tool"] {
            XCTAssertFalse(UserLaunchAgent.missingLocalProgram(target, home: home))
        }
    }

    func testDataAndPreferencesNeverPreselected() {
        for kind in TraceKind.allCases {
            let trace = AppTrace(id: URL(fileURLWithPath: "/synthetic/.ollama"), kind: kind, bytes: 1,
                                 identity: FileIdentity(device: 1, inode: 1), isDirectory: true)
            XCTAssertEqual(AppUninstaller.pickedByDefault(trace), [.app, .caches, .logs].contains(kind))
        }
    }
}
