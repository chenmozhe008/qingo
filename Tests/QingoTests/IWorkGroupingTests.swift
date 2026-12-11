import Foundation
import Testing
@testable import Qingo

@MainActor @Test func iWorkGroupsOnlyItsThreeSeparateRows() {
    func app(_ name: String, _ id: String, _ bytes: Int64, _ lastUsed: TimeInterval) -> InstalledApp {
        InstalledApp(id: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleID: id,
                     version: nil, appBytes: bytes, lastUsed: Date(timeIntervalSince1970: lastUsed))
    }
    let store = UninstallStore()
    store.apps = [
        app("Final Cut Pro", "com.apple.FinalCutApp", 80, 2),
        app("Keynote", "com.apple.Keynote", 100, 7),
        app("Pages", "com.apple.Pages", 40, 1),
        app("Numbers", "com.apple.Numbers", 20, 4),
        app("Safari", "com.apple.Safari", 60, 3),
    ]
    #expect(store.visibleApps.map(\.name) == ["Keynote", "Pages", "Numbers", "Final Cut Pro", "Safari"])
    store.sort = .idle
    #expect(store.visibleApps.map(\.name) == ["Pages", "Numbers", "Keynote", "Final Cut Pro", "Safari"])
    store.search = "Numbers"
    #expect(store.visibleApps.map(\.name) == ["Numbers"])
}
