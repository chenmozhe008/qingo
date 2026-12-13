import Foundation
import Testing
@testable import Qingo

@Test func installedAppleStoreAppsAreListedButSystemAppsAndLinksStayHidden() throws {
    let fm = FileManager.default
    let temp = try IsolatedFixture.root().appending(path: UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    let home = CanonicalPath.url(temp)
    defer { try? fm.removeItem(at: home) }
    let apps = home.appending(path: "Applications")
    func app(_ root: URL, _ name: String, _ id: String, receipt: Bool) throws -> URL {
        let bundle = root.appending(path: "\(name).app")
        let contents = bundle.appending(path: "Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        if receipt {
            let folder = contents.appending(path: "_MASReceipt")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appending(path: "receipt"))
        }
        return bundle
    }

    let finalCut = try app(apps, "Final Cut Pro", "com.apple.FinalCutApp", receipt: true)
    let keynote = try app(apps, "Keynote Creator Studio", "com.apple.Keynote", receipt: true)
    let settings = try app(apps, "Settings", "com.apple.systempreferences", receipt: false)
    let safari = try app(apps, "Safari", "com.apple.Safari", receipt: true)
    let linked = apps.appending(path: "Linked Motion.app")
    let motion = try app(home, "Motion", "com.apple.motionapp", receipt: true)
    try fm.createSymbolicLink(at: linked, withDestinationURL: motion)
    let library = home.appending(path: "Movies/Example.fcpbundle")
    let support = home.appending(path: "Library/Application Support/com.apple.FinalCutApp")
    for folder in [library, support] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appending(path: "project"))
    }

    let uninstaller = AppUninstaller(policy: SafetyPolicy(home: home))
    let list = uninstaller.installedApps()
    let selected = try #require(list.first { $0.id.path == finalCut.path })
    #expect(list.contains { $0.id.path == keynote.path })
    #expect(!list.contains { [settings.path, safari.path, linked.path].contains($0.id.path) })
    let traces = uninstaller.traces(for: selected)
    #expect(uninstaller.isAllowedTrace(support))
    let projectSupport = try #require(traces.first { $0.url.lastPathComponent == "com.apple.FinalCutApp" })
    #expect(projectSupport.kind == .projects)
    #expect(!AppUninstaller.pickedByDefault(projectSupport))
    #expect(!traces.contains { $0.url.path == CanonicalPath.url(library).path })
}
