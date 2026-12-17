import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general = "通用"
    case cleanup = "清理策略"
    case mcp = "Agent 助手（MCP）"
    case about = "关于"
    case releaseHistory = "更新记录"

    var id: Self { self }
}

/// Local configuration only. Never modify a client, contact a service, or start the helper here.
struct QingoMCPSetup {
    let path: String
    init?(executable: URL? = Bundle.main.executableURL) {
        guard let executable, executable.isFileURL else { return nil }
        let helper = executable.deletingLastPathComponent().appending(path: "qingo-mcp")
        let path = helper.path
        guard path.hasPrefix("/"), path.rangeOfCharacter(from: .controlCharacters) == nil,
              let values = try? helper.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        self.path = path
    }

    var prompt: String {
        // This is a configuration description, not a command to be run automatically.
        let service = ["command": path, "args": [String]()] as [String: Any]
        guard let data = try? JSONSerialization.data(withJSONObject: service, options: [.sortedKeys, .withoutEscapingSlashes]),
              let config = String(data: data, encoding: .utf8) else { return "" }
        return """
        请在这台 Mac 上为「小清」添加本机 MCP 服务 qingo（stdio）。按你的配置格式只合并这一项，保留其他设置。
        \(config)
        若已有 qingo，请先核对并告诉我，不要覆盖。连接后只调用 get_disk_health 查询可用空间，本次不要清理文件，也不要修改清理权限。
        """
    }
}

/// Apple-style single-page inset-grouped Settings view (⌘, or sidebar "设置"),
/// with an in-window drill-down for 「更新记录」 reusing Qingo's release card flow.
struct SettingsPage: View {
    @ObservedObject var store: ScanStore
    @ObservedObject private var updates: UpdateChecker

    init(store: ScanStore) {
        self.store = store
        self.updates = store.updates
    }

    @State private var confirmMCPCleanup = false
    @State private var copyResult: Bool?
    @State private var copyID = UUID()
    private let mcpSetup = QingoMCPSetup()

    // A single navigation state lets the About menu and the in-page back button
    // return to the same section, even if the history is already open.
    func navigate(to tab: SettingsTab) {
        if tab == .releaseHistory { store.loadReleaseHistory() }
        withAnimation(.easeOut(duration: 0.16)) { store.settingsTab = tab }
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if store.settingsTab == .releaseHistory {
                    changelogDrillDown
                } else {
                    mainSettingsView
                }
            }
            // Honor both the About menu and repeated requests while Settings is open.
            .onReceive(store.$settingsTab) { tab in
                guard tab != .releaseHistory else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard store.settingsTab == tab else { return }
                    proxy.scrollTo(tab == .cleanup ? SettingsTab.general : tab, anchor: .top)
                }
            }
        }
    }

    // MARK: - Main Settings View (3 Clean Groups)

    private var mainSettingsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("设置")
                    .font(.system(size: 24, weight: .bold))
                    .padding(.top, 8)
                    .id(SettingsTab.general)

                // 1. 通用
                settingsGroup("通用") {
                    settingsRow("外观") {
                        Picker("", selection: $store.appearance) {
                            ForEach(AppearanceMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    rowDivider

                    settingsRow("低空间提醒") {
                        Toggle("", isOn: $store.spaceAlertEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    rowDivider

                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("低空间自动清理安全缓存")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.ink)
                            Text("可用空间低于 10 GB 时后台自动清理安全缓存并记录日志，不触碰个人文件与聊天记录。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.ink3)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: $store.lowSpaceAutoCleanEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    rowDivider

                    settingsRow("完全磁盘访问") {
                        if store.hasFullDiskAccess {
                            Label("已开启", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.green)
                        } else {
                            Button("前往开启 ›") {
                                store.openFullDiskAccessSettings()
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: true))
                        }
                    }

                    rowDivider

                    settingsRow("已忽略的项目") {
                        HStack(spacing: 10) {
                            Text(store.ignoredPaths.isEmpty ? "无" : "\(store.ignoredPaths.count) 项")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.ink3)
                            if !store.ignoredPaths.isEmpty {
                                Button("全部恢复") {
                                    store.restoreIgnored()
                                }
                                .buttonStyle(ToolbarButtonStyle(tinted: false))
                            }
                        }
                    }
                }

                // Opening Settings, scrolling to this card and copying the prompt never grant cleanup.
                settingsGroup("Agent 助手（MCP）") {
                    mcpConnection
                    rowDivider
                    mcpPermission
                }
                .id(SettingsTab.mcp)

                // 3. 关于与更新
                settingsGroup("关于与更新") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("当前版本")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Text("\(AppInfo.version)（\(AppInfo.build)）\(AppInfo.isDev ? " · 开发版" : "")")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.ink2)
                                .monospacedDigit()
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        updateAction
                            .fixedSize()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)

                    rowDivider

                    settingsRow("更新记录") {
                        Button {
                            navigate(to: .releaseHistory)
                        } label: {
                            Label("查看记录", systemImage: "clock.arrow.circlepath")
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                        .accessibilityLabel("查看更新记录")
                        .accessibilityIdentifier("qingo.settings.history")
                    }

                    rowDivider

                    settingsRow("自动检查更新") {
                        Toggle("自动检查更新", isOn: $updates.automatic)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    rowDivider

                    settingsRow("开源代码（MIT）") {
                        Button {
                            NSWorkspace.shared.open(AppInfo.repository)
                        } label: {
                            Label("在 GitHub 查看", systemImage: "arrow.up.right")
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                    }

                    rowDivider

                    settingsRow("问题反馈") {
                        HStack(spacing: 8) {
                            Button {
                                NSWorkspace.shared.open(AppInfo.issues)
                            } label: {
                                Label("GitHub 提问题", systemImage: "exclamationmark.bubble")
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: true))
                        }
                    }
                }
                .id(SettingsTab.about)
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var updateAction: some View {
        if updates.isCheckingManually {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在检查…").foregroundStyle(Theme.ink2)
            }
        } else if updates.phase == .idle, let release = updates.available {
            Button("查看新版本 \(release.version)") { updates.offerAvailable() }
                .buttonStyle(ToolbarButtonStyle(tinted: true))
                .disabled(store.isCleaning)
        } else if updates.phase == .idle {
            Button("检查更新") { updates.checkFromMenu() }
                .buttonStyle(ToolbarButtonStyle(tinted: false))
                .disabled(store.isCleaning)
        } else {
            UpdateButton(checker: updates, busy: store.isCleaning)
        }
    }

    // MARK: - Local Agent setup

    private func mcpNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.ink2)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func copyPrompt(_ value: String) -> some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let copied = pasteboard.setString(value, forType: .string)
            let token = UUID()
            copyID = token
            copyResult = copied
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if copyID == token { copyResult = nil }
            }
        } label: {
            if let copied = copyResult {
                Label(copied ? "已复制" : "复制失败", systemImage: copied ? "checkmark" : "exclamationmark.circle")
            } else {
                Label("复制配置指令", systemImage: "doc.on.doc")
            }
        }
        .buttonStyle(ToolbarButtonStyle(tinted: true))
        .fixedSize()
        .accessibilityIdentifier("qingo.settings.mcp.copy")
        .help("指令包含小清的安装路径，请只发给信任的助手。不会自动修改配置。")
    }

    private var mcpConnection: some View {
        VStack(alignment: .leading, spacing: 9) {
            mcpNote("查可用空间和 AI 缓存，找出需要你确认的大文件，也能预览可清理项。")
            if let setup = mcpSetup, !setup.prompt.isEmpty {
                HStack(spacing: 10) {
                    Text("把指令发给信任的助手。接入无需完全磁盘访问。")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    copyPrompt(setup.prompt)
                }
                mcpNote("接好后试试：「先预览可清项」或「帮我清理安全缓存」。")
                    .textSelection(.enabled)
                mcpNote("可接入 Codex CLI、Claude Code 及其他支持本机 MCP（stdio）的助手。")
            } else {
                mcpNote("未找到可用的连接组件。请重新安装完整的小清。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var mcpPermission: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("允许助手清理缓存")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.ink)
                mcpNote(store.mcpAutoCleanEnabled
                        ? "所有已连接的助手可直接删除指定的可重建缓存，不进废纸篓。不能处理的项目会跳过。"
                        : "默认关闭。授权后可直接删除指定的可重建缓存，不进废纸篓。不能处理的项目会跳过。")
            }
            Spacer(minLength: 8)
            Toggle("允许助手清理缓存", isOn: Binding(
                get: { store.mcpAutoCleanEnabled },
                set: { requested in
                    if requested { confirmMCPCleanup = true }
                    else { store.mcpAutoCleanEnabled = false }
                }))
            .toggleStyle(.switch)
            .labelsHidden()
            .accessibilityIdentifier("qingo.settings.mcp.cleanup")
            .disabled(!store.mcpAutoCleanEnabled && mcpSetup == nil)
            .alert("允许助手直接清理缓存？", isPresented: $confirmMCPCleanup) {
                Button("取消", role: .cancel) {}
                Button("允许清理", role: .destructive) {
                    if QingoMCPSetup() != nil { store.mcpAutoCleanEnabled = true }
                }
            } message: {
                Text("开启后，所有已连接的助手均可直接删除指定应用缓存，深度清理还包括部分媒体缓存和依赖包缓存。小清不会逐次询问，直接清理的缓存不进废纸篓，无法撤销。不会清空废纸篓。")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - In-Window Changelog Drill-Down (Reuses Release Card Flow)

    private var changelogDrillDown: some View {
        let text = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let releases = ReleaseHistory.merge(
            local: ReleaseHistory.local(text, includeDevelopment: AppInfo.isDev),
            online: store.onlineReleases
        )

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    navigate(to: .about)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                        Text("返回设置")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.blue))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)

                Text("更新记录")
                    .font(.system(size: 20, weight: .bold))

                Spacer()

                Button(store.loadingReleaseHistory ? "正在获取…" : "刷新记录") {
                    store.loadReleaseHistory()
                }
                .buttonStyle(ToolbarButtonStyle(tinted: false))
                .disabled(store.loadingReleaseHistory)

                Link(destination: URL(string: "https://github.com/chenmozhe008/qingo/releases")!) {
                    Label("GitHub 发布页", systemImage: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.blue)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.line).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = store.releaseHistoryMessage {
                        Text(message)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink2)
                    }

                    ForEach(Array(releases.enumerated()), id: \.element.id) { index, release in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("v\(release.version)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .frame(height: 24)
                                    .background(Capsule().fill(Theme.blueFill))

                                if release.isCurrent {
                                    Text("当前使用")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Theme.blue)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22)
                                        .background(Capsule().strokeBorder(Theme.blue, lineWidth: 1))
                                }

                                if release.isDevelopment {
                                    Text("开发版")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Theme.ink2)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22)
                                        .background(Capsule().fill(Theme.fill(0.08)))
                                }

                                Spacer()

                                if let page = release.page {
                                    Link("发布页", destination: page)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Theme.blue)
                                }
                                if !release.date.isEmpty {
                                    Text(release.date)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.ink3)
                                        .monospacedDigit()
                                }
                            }

                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(release.notes, id: \.self) { note in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Circle().fill(Theme.blue).frame(width: 5.5, height: 5.5).offset(y: -2)
                                        Text(note)
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(index == 0 ? Theme.ink : Theme.ink2)
                                            .lineSpacing(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appleGroupedCard(radius: 14)
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Apple Inset-Grouped Primitives

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink3)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                content()
            }
            .glass(radius: 14)
        }
    }

    private func settingsRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 1)
            .padding(.leading, 16)
    }
}
