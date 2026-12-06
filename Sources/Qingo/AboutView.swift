import AppKit
import SwiftUI

enum AppInfo {
    static let author = "@沉默者之二"
    static let feedbackEmail = "327529709@qq.com"
    static let repository = URL(string: "https://github.com/chenmozhe008/qingo")!
    static let issues = URL(string: "https://github.com/chenmozhe008/qingo/issues")!

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "开发版"
    }

    /// A build for this Mac, not yet published: marked so it is not taken for the released version.
    static var isDev: Bool { (Bundle.main.infoDictionary?["QGDevBuild"] as? String) == "1" }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
    }

    /// Pasted into feedback mails so problems can be reproduced.
    static var diagnostics: String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return "小清 Qingo \(version)（\(build)），macOS \(os)"
    }

    /// Matches LSMinimumSystemVersion and the arm64-only build.
    static let requirements = "macOS 14 Sonoma 及以上，Apple 芯片（M1 及更新）的 Mac。扫描范围取决于已授予的文件访问权限"

    static func sendFeedback() {
        let subject = "小清反馈 v\(version)"
        let body = "\n\n（请在此描述遇到的问题，并附上截图）\n\n\(Diagnostics.report())"
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = feedbackEmail
        components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

enum AboutTab: String, CaseIterable, Identifiable {
    case intro = "介绍"
    case changelog = "更新记录"
    case feedback = "反馈"
    var id: String { rawValue }
}

/// Competitor facts from official sites and 2025–2026 reviews (checked 2026-10-21).
/// Cells we could not verify show "—" instead of a guess.
private enum Comparison {
    enum Mark { case good, partial, bad, none }
    struct Cell { let mark: Mark; let text: String }
    static func c(_ mark: Mark, _ text: String) -> Cell { Cell(mark: mark, text: text) }

    /// Ours first, so the eye lands on it.
    static let products = ["小清", "CleanMyMac", "柠檬清理", "BuhoCleaner", "DaisyDisk"]
    static let rows: [(title: String, cells: [Cell])] = [
        ("价格", [c(.good, "免费"), c(.partial, "订阅，约 $39.95/年起"), c(.good, "免费，开源"), c(.partial, "买断约 $20–30"), c(.partial, "$9.99 买断")]),
        ("可恢复", [c(.good, "移到废纸篓，可恢复"), c(.none, "一键清理"), c(.none, "一键清理"), c(.none, "一键清理"), c(.bad, "直接永久删除")]),
        ("AI Coding 与影视工具", [c(.good, "按工具区分缓存和作品"), c(.none, "通用应用缓存、Xcode 垃圾"), c(.none, "—"), c(.none, "应用缓存，含 Final Cut、Adobe"), c(.bad, "不区分")]),
        ("代码开源", [c(.good, "MIT 开源"), c(.bad, "闭源"), c(.good, "开源"), c(.bad, "闭源"), c(.bad, "闭源")]),
        ("常用通讯", [c(.good, "缓存可直接清理，聊天记录不删"), c(.none, "—"), c(.good, "扫描并清理聊天文件"), c(.none, "—"), c(.partial, "只显示文件夹大小")]),
        ("逐项说明", [c(.good, "中文名称、可否清理及原因"), c(.partial, "按类别汇总"), c(.partial, "按类别汇总"), c(.partial, "按类别汇总"), c(.bad, "只有文件夹名")])
    ]
}

struct AboutView: View {
    @ObservedObject var store: ScanStore
    @State private var copiedCommand: String?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { store.showAbout = false }
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(24)
                    tabs.padding(.horizontal, 24).padding(.bottom, 18)
                    Divider()
                    ScrollView {
                        Group {
                            switch store.aboutTab {
                            case .intro: intro
                            case .changelog: changelog
                            case .feedback: feedback
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                    }
                    .id(store.aboutTab)
                }
                .frame(width: min(860, max(320, geometry.size.width - 48)),
                       height: min(760, max(320, geometry.size.height - 48)))
                .background(Theme.base)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Theme.ink)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            SidebarBrandMark(size: 60)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("小清").font(.system(size: 26, weight: .bold))
                    Text("Mac 清理工具").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink2)
                }
                HStack(spacing: 14) {
                    Text("Qingo v\(AppInfo.version)\(AppInfo.isDev ? "（开发版）" : "")").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink2)
                    Text("作者 \(AppInfo.author)").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                    Button { NSWorkspace.shared.open(AppInfo.repository) } label: {
                        HStack(spacing: 6) {
                            GitHubMark(size: 13)
                            Text("GitHub")
                        }
                        .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))
                    .help(AppInfo.repository.absoluteString)
                }
            }
            Spacer(minLength: 8)
            Button { store.showAbout = false } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.fill(0.06)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭关于与反馈")
            .help("关闭（Esc）")
        }
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(AboutTab.allCases) { tab in
                let on = store.aboutTab == tab
                Button { store.aboutTab = tab } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(on ? Theme.ink : Theme.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        // Like a system segmented control: the chosen tab is a raised neutral pill, not a colour block.
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.raised : .clear)
                            .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 2, y: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.fill(0.07)))
    }

    // MARK: AI Tools (Local MCP)

    private var mcpBinaryPath: String {
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/MacOS/qingo-mcp").path
        if FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        return "/Applications/小清.app/Contents/MacOS/qingo-mcp"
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

    private var claudeMCPCommand: String {
        "claude mcp add qingo -- \"\(mcpBinaryPath)\""
    }

    private var codexMCPCommand: String {
        "codex mcp add qingo -- \"\(mcpBinaryPath)\""
    }

    private var mcpIntegration: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("接入 AI 工具（本机 MCP 服务）")
                    .font(.system(size: 16, weight: .bold))
                Text("内置轻量本机 MCP 服务（stdio），可接入 Antigravity、Claude Code、Codex、Cursor、Windsurf 或 ChatGPT 桌面版。仅在本机运行，严格只读诊断与 Dry-Run 预览，绝不静默删除任何文件；需要清理时通过 qingo:// 拉起小清由你确认。")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("开放的能力（4 个安全工具）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                VStack(alignment: .leading, spacing: 6) {
                    mcpToolRow("get_disk_health", "三层空间诊断（真实可用 / APFS 可清除 / 运行态 Swap 与重启建议）")
                    mcpToolRow("scan_ai_space", "只读排查 Claude Code / Codex / Antigravity / Hugging Face / 达芬奇缓存与绝对路径")
                    mcpToolRow("preview_safe_cleanup", "Dry-Run 预览可安全清理的常规缓存项数与预计释放空间")
                    mcpToolRow("open_qingo", "通过 qingo:// 拉起小清并直达对应页面，由你在界面确认清理")
                }
                .padding(14)
                .glass(radius: 14)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("一键复制配置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink2)

                HStack(spacing: 10) {
                    Button {
                        AppInfo.copy(claudeMCPCommand)
                        copiedCommand = claudeMCPCommand
                    } label: {
                        Label(copiedCommand == claudeMCPCommand ? "已复制 Claude Code 命令" : "复制 Claude Code 命令", systemImage: "terminal")
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))

                    Button {
                        AppInfo.copy(codexMCPCommand)
                        copiedCommand = codexMCPCommand
                    } label: {
                        Label(copiedCommand == codexMCPCommand ? "已复制 Codex 命令" : "复制 Codex 命令", systemImage: "terminal")
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: false))

                    Button {
                        AppInfo.copy(mcpJSONSnippet)
                        copiedCommand = mcpJSONSnippet
                    } label: {
                        Label(copiedCommand == mcpJSONSnippet ? "已复制 MCP JSON" : "复制通用 MCP JSON", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: false))
                }

                Text(mcpJSONSnippet)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.ink2)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill(0.05)))
            }
        }
    }

    private func mcpToolRow(_ name: String, _ desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.blue)
                .frame(width: 158, alignment: .leading)
            Text(desc)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink2)
        }
    }

    // MARK: Intro

    /// Order the user asked for: what it is → strengths (AI first, film as the bonus) → comparison.
    private var intro: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI 时代的 Mac 清理工具")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text("AI 工具和创作软件会在 Mac 上留下大量运行时、缓存和模型文件，常达数 GB。通用清理工具难以区分哪些可以重建、哪些是对话和作品。小清按工具识别这些文件：清理可重建的缓存，保留项目、对话和模型。")
                    .font(.system(size: 14.5)).foregroundStyle(Theme.ink2)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                // Open source is a reason to trust a cleaner; make the repository the obvious next click.
                Button { NSWorkspace.shared.open(AppInfo.repository) } label: {
                    HStack(spacing: 12) {
                        GitHubMark(size: 20)
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.14, green: 0.16, blue: 0.18)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("代码完全开源").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                            Text("github.com/chenmozhe008/qingo").font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                        Spacer(minLength: 8)
                        Label("在 GitHub 查看", systemImage: "arrow.up.right")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Theme.blueFill))
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill(0.06)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()

            VStack(alignment: .leading, spacing: 12) {
                Text("主要特点").font(.system(size: 18, weight: .bold))
                advantage("识别 AI Coding 工具", nil, "chevron.left.forwardslash.chevron.right", Theme.blue,
                          "支持 Cursor、Claude Code、Codex、WorkBuddy、CodeBuddy、Trae、Qoder 等主流 AI Coding 与智能体工具，以及 Ollama、LM Studio 等本地模型。",
                          clean: "清理运行时、下载包和界面缓存，均可自动重建",
                          keep: "保留对话记录、工作区、扩展和模型")
                advantage("识别影视创作软件", nil, "film.stack.fill", Theme.pink,
                          "支持剪映、达芬奇、After Effects、Premiere、Final Cut、Blender 等主流剪辑和设计软件。",
                          clean: "直接清理剪映缓存、AE 磁盘缓存和 Adobe 媒体缓存；达芬奇、Final Cut 的渲染缓存提供软件内清理路径",
                          keep: "保留项目、草稿和素材")
                advantage("只清理可重建的内容", nil, "checkmark.shield.fill", Theme.green,
                          "列出的项目均可自动重建，默认全选，一键清理。无法确认安全的内容不会列出。",
                          clean: "文件移到废纸篓，可随时恢复",
                          keep: "不会自动清空废纸篓")
                advantage("开源，持续更新", nil, "lock.open.fill", Theme.violet,
                          "全部代码在 GitHub 公开，清理规则可供查验。AI 工具更新频繁，识别清单集中维护，新工具可以快速加入，也欢迎提交。",
                          clean: "MIT 许可证，免费使用",
                          keep: "仅检查更新时访问 GitHub，不上传数据，扫描结果仅保存在本机")
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("对比与说明").font(.system(size: 18, weight: .bold))
                comparisonTable
                Text("资料整理于 2026 年 10 月，价格和功能以各产品官方说明为准。")
                    .font(.system(size: 13)).foregroundStyle(Theme.ink2)
            }

            Label(AppInfo.requirements, systemImage: "laptopcomputer")
                .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 20)
        }
    }

    /// One strength: what it knows, then the two-line rule (what gets cleaned / what is kept).
    private func advantage(_ title: String, _ badge: String?, _ symbol: String, _ tint: Color, _ description: String,
                           clean: String, keep: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            IconTile(symbol: symbol, tint: tint, size: 40)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 17, weight: .bold))
                    if let badge {
                        Text(badge)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tint.opacity(0.12)))
                    }
                }
                Text(description)
                    .font(.system(size: 14)).foregroundStyle(Theme.ink2)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    ruleLine("checkmark.circle.fill", Theme.green, clean)
                    ruleLine("lock.fill", Theme.amber, keep)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glass()
    }

    private func ruleLine(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(tint).frame(width: 16)
            Text(text).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var comparisonTable: some View {
        let ours = 0
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                Color.clear.frame(width: 1, height: 1).gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(Array(Comparison.products.enumerated()), id: \.offset) { index, name in
                    Text(name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(index == ours ? Color.white : Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(index == ours ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(Color.clear))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
                }
            }
            ForEach(Array(Comparison.rows.enumerated()), id: \.offset) { rowIndex, row in
                if rowIndex > 0 { Rectangle().fill(Theme.line).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    Text(row.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 110, alignment: .leading)
                        .padding(.vertical, 12)
                        .frame(maxHeight: .infinity, alignment: .center)
                    ForEach(Array(row.cells.enumerated()), id: \.offset) { index, cell in
                        comparisonCell(cell, ours: index == ours)
                            .background(index == ours ? Theme.blue.opacity(0.09) : .clear)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .glass(radius: 12)
    }

    private func comparisonCell(_ cell: Comparison.Cell, ours: Bool) -> some View {
        let symbol: String? = switch cell.mark {
        case .good: "checkmark.circle.fill"
        case .partial: "minus.circle.fill"
        case .bad: "xmark.circle.fill"
        case .none: nil
        }
        let tint: Color = switch cell.mark {
        case .good: Theme.green
        case .partial: Theme.amber
        default: Theme.ink3
        }
        return VStack(spacing: 5) {
            // Keep text on the same line across a row whether or not the cell has a mark.
            Image(systemName: symbol ?? "circle").font(.system(size: 15)).foregroundStyle(tint).opacity(symbol == nil ? 0 : 1)
            Text(cell.text)
                .font(.system(size: 13, weight: ours ? .semibold : .regular))
                .foregroundStyle(ours ? Theme.ink : (cell.mark == .none ? Theme.ink3 : Theme.ink2))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Changelog (aligned with Shandian Download ReleaseHistory card flow)

    private var mergedReleases: [HistoryEntry] {
        let text = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return ReleaseHistory.merge(
            local: ReleaseHistory.local(text, includeDevelopment: AppInfo.isDev),
            online: store.onlineReleases
        )
    }

    private var changelog: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button(store.loadingReleaseHistory ? "正在获取…" : "刷新发布记录") {
                    store.loadReleaseHistory()
                }
                .buttonStyle(ToolbarButtonStyle(tinted: false))
                .disabled(store.loadingReleaseHistory)

                Spacer()

                Link(destination: URL(string: "https://github.com/chenmozhe008/qingo/releases")!) {
                    Label("GitHub 发布页", systemImage: "arrow.up.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.blue)
                }
            }

            if let message = store.releaseHistoryMessage {
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink2)
            }

            ForEach(Array(mergedReleases.enumerated()), id: \.element.id) { index, release in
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
                                .help("本机修改过、尚未公开发布的版本")
                        }

                        Spacer()

                        if let page = release.page {
                            Link("发布页", destination: page)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.blue)
                        }
                        if !release.date.isEmpty {
                            Text(release.date)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.ink3)
                                .monospacedDigit()
                        }
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(release.notes, id: \.self) { note in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Theme.blue).frame(width: 5, height: 5).offset(y: -2)
                                Text(note)
                                    .font(.system(size: 13))
                                    .foregroundStyle(index == 0 ? Theme.ink : Theme.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appleGroupedCard(radius: 14)
            }
        }
        .onAppear {
            store.loadReleaseHistory()
        }
    }

    // MARK: Feedback

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("使用中遇到问题或扫描结果有误，欢迎反馈").font(.system(size: 20, weight: .bold))
                Text("每条反馈都会查看。请描述问题并附上截图，便于定位。")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.ink2)
            }
            HStack(spacing: 10) {
                Button { AppInfo.sendFeedback() } label: { Label("发反馈邮件", systemImage: "envelope.fill") }
                    .buttonStyle(ToolbarButtonStyle(prominent: true))
                let emailCopied = store.copiedText == AppInfo.feedbackEmail
                Button { NSWorkspace.shared.open(AppInfo.issues) } label: { Label("在 GitHub 提问题", systemImage: "exclamationmark.bubble") }
                    .buttonStyle(ToolbarButtonStyle())
                Button { store.copy(AppInfo.feedbackEmail) } label: {
                    Label(emailCopied ? "已复制邮箱" : AppInfo.feedbackEmail, systemImage: emailCopied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(emailCopied ? Theme.green : Theme.ink)
                }
                    .buttonStyle(ToolbarButtonStyle())
                    .help("复制邮箱")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("反馈时请尽量包括").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink2)
                tip("1", "操作步骤，例如扫描的位置、点击的按钮")
                tip("2", "实际看到的结果，最好附截图（按 ⇧⌘4 可截取区域）")
                tip("3", "诊断信息（「发反馈邮件」会自动附上，也可在下方复制）")
                VStack(alignment: .leading, spacing: 10) {
                    Text("诊断信息仅用于排查问题：版本、系统、Mac 型号、可用空间、最近一次清理移到废纸篓的项目，以及近 3 天的崩溃与无响应记录名称。不包含文件内容，发送前可在此查看全部内容。")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        Text(store.diagnosticsText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(maxHeight: 180)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill(0.06)))
                    let infoCopied = !store.diagnosticsText.isEmpty && store.copiedText == store.diagnosticsText
                    Button { store.copy(store.diagnosticsText) } label: {
                        Label(infoCopied ? "已复制" : "复制诊断信息", systemImage: infoCopied ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(infoCopied ? Theme.green : Theme.ink)
                    }
                        .buttonStyle(GhostButtonStyle())
                }
                .padding(.leading, 30)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(radius: 12)
        }
        .onAppear { store.refreshDiagnostics() }
    }

    private func tip(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(Theme.cyan)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.cyan.opacity(0.14)))
            Text(text).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
