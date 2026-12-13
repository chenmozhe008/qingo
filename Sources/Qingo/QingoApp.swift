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
        if CommandLine.arguments.contains(AutoCleanCLI.argument) {
            let dryRun = CommandLine.arguments.contains("--dry-run")
            let jsonOutput = CommandLine.arguments.contains("--json")
            if CommandLine.arguments.contains("--from-mcp"), !dryRun,
               AppHome.isDemo || !UserDefaults.standard.bool(forKey: "mcpAutoCleanEnabled") {
                exit(2)
            }
            guard let mode = AutoCleanCLI.requestedMode(Array(CommandLine.arguments.dropFirst()), dryRun: dryRun) else {
                FileHandle.standardError.write(Data("请核对参数并指定 --mode quick 或 --mode deep。未清理任何文件。\n".utf8))
                exit(2)
            }
            exit(AutoCleanCLI.run(mode: mode, dryRun: dryRun, jsonOutput: jsonOutput, recordLog: !dryRun))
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
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于小清") { store.openSettings(.about) }
                Divider()
                Toggle("剩余空间较少时提醒", isOn: $store.spaceAlertEnabled)
                Divider()
                Button("检查更新…") { store.updates.checkFromMenu() }
                Toggle("自动检查更新", isOn: Binding(get: { store.updates.automatic }, set: { store.updates.automatic = $0 }))
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { store.openSettings(.general) }
                    .keyboardShortcut(",", modifiers: .command)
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
