import AppKit
import SwiftUI

@main
struct QingoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ScanStore()

    init() {
        // Launched by the background agent: check free space, maybe notify, and quit before any UI exists.
        if CommandLine.arguments.contains(SpaceAlert.checkArgument) {
            SpaceAlert.runCheck()
            exit(0)
        }
        LegacyMigration.run()
    }

    // The Dock uses the bundle's AppIcon.icns. Setting applicationIconImage at runtime
    // bypasses the system squircle mask and shows a raw square.

    var body: some Scene {
        // A single `Window`, not a WindowGroup: closing it and clicking the Dock icon brings it back.
        // (The WindowGroup had its New Window command removed, which also left the Dock icon unable to reopen it.)
        Window("小清 Mac 清理工具", id: "main") {
            MainView(store: store)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于小清") { store.showAbout = true }
                Divider()
                Toggle("剩余空间较少时提醒", isOn: $store.spaceAlertEnabled)
                Divider()
                Button("检查更新…") { store.updates.checkFromMenu() }
                Toggle("自动检查更新", isOn: Binding(get: { store.updates.automatic }, set: { store.updates.automatic = $0 }))
            }
            CommandMenu("外观") {
                Picker("外观", selection: $store.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            }
            CommandMenu("扫描") {
                Button("快速扫描") { store.scanKnownCaches() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("深度扫描") { store.scanOverview() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("选择文件夹…") { store.chooseFolder() }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button("最近的清理记录…") { store.openCleanupHistory() }
                Button(store.ignoredPaths.isEmpty ? "恢复已忽略的项目" : "恢复已忽略的项目（\(store.ignoredPaths.count) 项）") { store.restoreIgnored() }
                    .disabled(store.ignoredPaths.isEmpty)
            }
        }
    }
}
