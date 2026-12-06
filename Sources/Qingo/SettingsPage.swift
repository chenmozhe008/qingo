import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general = "通用"
    case cleanup = "清理策略"
    case mcp = "AI 与 MCP"
    case about = "关于"

    var id: Self { self }
}

/// Apple-style single-page inset-grouped Settings view (⌘, or sidebar "设置"),
/// with an in-window drill-down for 「更新记录」 reusing Qingo's release card flow.
struct SettingsPage: View {
    @ObservedObject var store: ScanStore
    @State private var showingChangelog = false
    @State private var copiedMCP = false

    private var mcpBinaryPath: String {
        if let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "qingo-mcp").path,
           FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        return "/Applications/小清.app/Contents/MacOS/qingo-mcp"
    }

    private var mcpBinaryReady: Bool {
        FileManager.default.isExecutableFile(atPath: mcpBinaryPath)
    }

    private var mcpJSONSnippet: String {
        """
        {
          "mcpServers": {
            "qingo": {
              "command": "\(mcpBinaryPath)"
            }
          }
        }
        """
    }

    var body: some View {
        if showingChangelog {
            changelogDrillDown
        } else {
            mainSettingsView
        }
    }

    // MARK: - Main Settings View (3 Clean Groups)

    private var mainSettingsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("设置")
                    .font(.system(size: 24, weight: .bold))
                    .padding(.top, 8)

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

                // 2. Agent 工具接入（默认展开，通用 MCP 配置）
                settingsGroup("Agent 工具接入（MCP）") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("允许 Agent 自动清理安全缓存")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                Text("通过标准 MCP 协议，通用接入 Codex、Claude Code、Antigravity、WorkBuddy 等任意 Agent 工具。仅自动清理安全缓存并记录日志，个人文件与工程绝对保护。")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.ink2)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: $store.mcpAutoCleanEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }

                        HStack(spacing: 12) {
                            Button {
                                AppInfo.copy(mcpJSONSnippet)
                                copiedMCP = true
                            } label: {
                                Label(
                                    copiedMCP ? "已复制通用 MCP 配置" : "复制通用 MCP 配置",
                                    systemImage: copiedMCP ? "checkmark" : "doc.on.doc"
                                )
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: true))

                            Spacer()

                            if mcpBinaryReady {
                                Label("已内置就绪", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.green)
                            }
                        }

                        Text(mcpBinaryPath)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.ink2)
                            .textSelection(.enabled)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill(0.05)))
                    }
                    .padding(16)
                }

                // 3. 关于与更新
                settingsGroup("关于与更新") {
                    settingsRow("当前版本") {
                        HStack(spacing: 10) {
                            Text("v\(AppInfo.version)\(AppInfo.isDev ? " 开发版" : "")")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.ink2)
                                .monospacedDigit()
                            Button("检查更新") {
                                store.updates.checkFromMenu()
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: false))
                            Button("更新记录 ›") {
                                store.loadReleaseHistory()
                                withAnimation(.easeOut(duration: 0.16)) {
                                    showingChangelog = true
                                }
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: false))
                        }
                    }

                    rowDivider

                    settingsRow("自动检查更新") {
                        Toggle("", isOn: Binding(
                            get: { store.updates.automatic },
                            set: { store.updates.automatic = $0 }
                        ))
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
                            .buttonStyle(ToolbarButtonStyle(tinted: false))

                            Button {
                                AppInfo.sendFeedback()
                            } label: {
                                Label("发邮件反馈", systemImage: "envelope")
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: true))
                            .help(AppInfo.feedbackEmail)
                        }
                    }
                }
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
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
                    withAnimation(.easeOut(duration: 0.16)) {
                        showingChangelog = false
                    }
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

                                if index == 0 {
                                    Text("最新")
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
