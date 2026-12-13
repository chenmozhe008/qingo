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
    enum Format: String, CaseIterable, Identifiable {
        case codex = "Codex CLI"
        case claude = "Claude Code"
        case json = "通用 stdio 配置"
        var id: Self { self }
    }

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
        """
        请在这台 Mac 上把「小清」添加到你的本机 MCP 配置。服务名 qingo，类型 stdio，参数留空。
        可执行文件：\(path)
        只合并这一项，保留其他服务和设置；已有同名项时先告诉我，不要覆盖。连接后只用 get_disk_health 查询可用空间，不要清理文件或修改小清的权限。
        """
    }

    func snippet(_ format: Format) -> String? {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        switch format {
        case .codex:
            // "mcp add" may replace a same-name service. Fail closed if get or its response changes.
            return """
            if [ "$(codex mcp get qingo --json 2>&1)" = "Error: No MCP server named 'qingo' found." ]; then
              codex mcp add qingo -- \(quoted)
            else
              echo '未更改，请先核对 qingo 配置。'
            fi
            """
        case .claude: return "claude mcp add --transport stdio --scope user qingo -- \(quoted)"
        case .json:
            let payload = ["mcpServers": ["qingo": ["command": path, "args": [String]()] as [String: Any]]]
            guard let data = try? JSONSerialization.data(withJSONObject: payload,
                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
            return String(data: data, encoding: .utf8)
        }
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

    @State private var mcpFormat: QingoMCPSetup.Format = .codex
    @State private var showMCPConfiguration = false
    @State private var confirmMCPCleanup = false
    @State private var copyResult: (String, Bool)?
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
                } else if store.settingsTab == .mcp {
                    mcpGuide
                } else {
                    mainSettingsView
                }
            }
            // Honor both the About menu and repeated requests while Settings is open.
            .onReceive(store.$settingsTab) { tab in
                guard tab != .releaseHistory && tab != .mcp else { return }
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

                // 2. The bundled stdio helper and the user's deletion permission are independent.
                settingsGroup("Agent 助手（MCP）") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 9) {
                                Label(mcpSetup == nil ? "组件不可用" : "可连接",
                                      systemImage: mcpSetup == nil ? "exclamationmark.circle" : "checkmark.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(mcpSetup == nil ? Theme.ink2 : Theme.green)
                                if mcpSetup != nil {
                                    Text(store.mcpAutoCleanEnabled ? "已允许清理指定缓存" : "仅检查和预览")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.ink2)
                                }
                            }
                            mcpNote(mcpSetup == nil ? "请打开完整安装的小清，再按指南连接。" : "查询可用空间，找出占用大户，预览可清理的缓存。")
                        }
                        Spacer(minLength: 4)
                        Button { navigate(to: .mcp) } label: {
                            Label("连接指南", systemImage: "book")
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                        .fixedSize()
                        .accessibilityIdentifier("qingo.settings.mcp.guide")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }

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

    private func mcpCopy(_ title: String, value: String, primary: Bool = false) -> some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let copied = pasteboard.setString(value, forType: .string)
            let token = UUID()
            copyID = token
            copyResult = (title, copied)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if copyID == token { copyResult = nil }
            }
        } label: {
            if let result = copyResult, result.0 == title {
                Label(result.1 ? "已复制" : "复制失败", systemImage: result.1 ? "checkmark" : "exclamationmark.circle")
            } else {
                Label(title, systemImage: "doc.on.doc")
            }
        }
        .buttonStyle(ToolbarButtonStyle(tinted: primary))
        .fixedSize()
    }

    private func mcpAction(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.blue)
                .frame(width: 18)
            Text(title).font(.system(size: 14, weight: .medium))
                .frame(width: 92, alignment: .leading)
            mcpNote(detail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var mcpGuide: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { navigate(to: .general) } label: {
                    Label("返回设置", systemImage: "chevron.left")
                }
                .buttonStyle(ToolbarButtonStyle(tinted: false))
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityIdentifier("qingo.settings.mcp.back")
                Text("Agent 助手（MCP）")
                    .font(.system(size: 20, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    settingsGroup("助手能做什么") {
                        mcpAction("internaldrive", "查询可用空间", "区分现在可用的空间、系统可清除的空间和交换空间。")
                        rowDivider
                        mcpAction("chart.bar", "查看 AI 占用", "查看 Codex 会话、Claude Code 项目和本地模型占用了多少空间。")
                        rowDivider
                        mcpAction("list.bullet", "列出待确认项", "查看最近 24 小时内深度体检记录的大文件和聊天软件占用。")
                        rowDivider
                        mcpAction("eye", "预览清理", "列出快速或深度清理会涉及的缓存，不删除文件。")
                    }

                    settingsGroup("第一次使用") {
                        mcpConnection
                    }

                    settingsGroup("可接入的助手") {
                        mcpClients
                    }

                    settingsGroup("清理权限") {
                        mcpPermission
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var mcpConnection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let setup = mcpSetup {
                HStack(spacing: 12) {
                    mcpNote("把配置指令发给支持本机 MCP 的助手。连接后，试着问它：")
                    Spacer(minLength: 4)
                    mcpCopy("复制配置指令", value: setup.prompt, primary: true)
                }
                Text("“用小清查一下，我的 Mac 现在还有多少可用空间？”")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                mcpNote("查询可用空间无需完全磁盘访问权限。未读取的项目不计入结果。")
            } else {
                mcpNote("未找到随小清安装的连接程序。请使用完整的应用程序重新安装，再复制配置。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var mcpClients: some View {
        VStack(alignment: .leading, spacing: 10) {
            mcpNote("Codex CLI、Claude Code 可用命令添加。其他助手需支持本机 MCP（stdio）。")
            if let setup = mcpSetup {
                DisclosureGroup("手动配置", isExpanded: $showMCPConfiguration) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("助手", selection: $mcpFormat) {
                            ForEach(QingoMCPSetup.Format.allCases) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .onChange(of: mcpFormat) { _, _ in copyResult = nil }
                        if let snippet = setup.snippet(mcpFormat) {
                            mcpNote(mcpFormat == .json ? "适用于使用 mcpServers 的助手。只合并 qingo 这一项，不要覆盖原配置。"
                                    : "已配置过 qingo？请先核对，勿重复添加。首次使用可在终端运行以下命令。")
                            Text(verbatim: snippet)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.fill(0.05), in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                mcpCopy(mcpFormat == .json ? "复制配置" : "复制命令", value: snippet)
                                mcpCopy("复制程序路径", value: setup.path)
                            }
                        }
                        mcpNote("服务名 qingo，参数留空。若没看到工具，请确认路径并重新连接助手。")
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 13, weight: .medium))
            }
            mcpNote("配置指令和检查结果可能包含本机路径，请只交给你信任的助手。")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var mcpPermission: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("允许助手清理指定缓存")
                    .font(.system(size: 14, weight: .medium))
                mcpNote(store.mcpAutoCleanEnabled
                        ? "已授权。助手可直接删除指定缓存，不再逐次询问。关闭后仍可检查和预览。"
                        : "默认关闭。检查和预览不需要此权限。")
            }
            Spacer(minLength: 8)
            Toggle("允许助手清理指定缓存", isOn: Binding(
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
                    if mcpSetup != nil { store.mcpAutoCleanEnabled = true }
                }
            } message: {
                Text("开启后，已连接的助手可直接删除指定应用缓存，深度清理还包括部分媒体缓存和依赖包缓存。小清不会逐次询问，也不会清空废纸篓。")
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
