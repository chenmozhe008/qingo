import AppKit
import SwiftUI

// MARK: Shared parts

/// Checkbox in the two cleanup colors: cyan for regenerable, amber for items the user decides about.
struct ToolCheckbox: View {
    let on: Bool
    var amber = false
    var partial = false

    var body: some View {
        let tint = amber ? Theme.amber : Theme.cyan
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(on ? (amber ? AnyShapeStyle(Theme.amber) : AnyShapeStyle(Theme.accent)) : AnyShapeStyle(Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(on ? .clear : (amber ? Theme.amber.opacity(0.8) : Theme.ink3), lineWidth: 1.5))
            .overlay {
                if on { Image(systemName: partial ? "minus" : "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white) }
            }
            .frame(width: 18, height: 18)
            .shadow(color: on ? tint.opacity(0.6) : .clear, radius: 5)
    }
}

struct ToolTag: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.1)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.3)))
            .fixedSize()
    }
}

/// Result line after a cleanup: what moved, undo, open the Trash; or a plain message.
struct ToolResultBanner: View {
    let report: CleanupReport?
    let message: String?
    let canUndo: Bool
    let undo: () -> Void
    let close: () -> Void

    var body: some View {
        if let report {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: report.movedCount > 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(report.movedCount > 0 ? Theme.green : Theme.amber)
                    Text(report.movedCount > 0 ? "已清理 \(ByteFormat.string(report.movedBytes))，文件已移到废纸篓" : "未能清理")
                        .font(.system(size: 13.5, weight: .semibold))
                    if report.movedCount > 0 {
                        Text("清空废纸篓后释放空间").font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                    }
                    Spacer()
                    if canUndo { Button("撤销", action: undo).buttonStyle(ResultActionButtonStyle()).help("恢复刚才清理的项目") }
                    if report.movedCount > 0 {
                        Button("打开废纸篓") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")) }
                            .buttonStyle(ResultActionButtonStyle())
                    }
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Theme.fill(0.07)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink3)
                }
                if !report.failures.isEmpty {
                    ForEach(report.failures) { failure in
                        HStack(spacing: 8) {
                            Text(failure.name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(failure.reason).font(.system(size: 12)).foregroundStyle(Theme.amber)
                        }
                        .padding(.leading, 24)
                    }
                }
            }
            .padding(12)
            .glass(radius: 12)
        } else if let message {
            Label(message, systemImage: "info.circle")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ConfirmRow: Identifiable {
    let id: URL
    let title: String
    let detail: String
    let bytes: Int64
    /// What deleting this costs; amber rows need the "我已确认" box.
    let warning: String?
}

/// Confirmation before moving things to the Trash, shared by the tool pages.
struct TrashConfirmSheet: View {
    let title: String
    let subtitle: String
    let rows: [ConfirmRow]
    @Binding var confirmed: Bool
    let actionTitle: String
    let appearance: AppearanceMode
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let warned = rows.filter { $0.warning != nil }.count
        let height = rows.reduce(CGFloat(0)) { $0 + ($1.warning == nil ? 52 : 72) }
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accent)
                    .shadow(color: Theme.cyan.opacity(0.5), radius: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 20, weight: .bold))
                    Text(subtitle).font(.system(size: 13.5)).foregroundStyle(Theme.ink2)
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                                Text(row.detail)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.ink3)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                if let warning = row.warning {
                                    Text(warning).font(.system(size: 12)).foregroundStyle(Theme.amber).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(ByteFormat.string(row.bytes)).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                    }
                }
            }
            .frame(height: min(height, 320))
            .glass(radius: 12)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if warned > 0 {
                Toggle(isOn: $confirmed) {
                    Text("我已确认可以删除标黄的 \(warned) 项").font(.system(size: 13, weight: .medium))
                }
                .toggleStyle(.checkbox)
            }
            HStack {
                Text("小清不会自动清空废纸篓。").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                Spacer()
                Button("返回", action: onCancel).buttonStyle(GhostButtonStyle()).keyboardShortcut(.cancelAction)
                Button(actionTitle, action: onConfirm)
                    .buttonStyle(HeroButtonStyle())
                    .disabled(rows.isEmpty || (warned > 0 && !confirmed))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Theme.ink)
        .background(Backdrop())
    }
}

enum ToolText {
    static func short(_ url: URL) -> String {
        url.path.replacingOccurrences(of: AppHome.url.path, with: "~")
    }

    /// "今天打开 / 昨天打开 / 3 天前打开 / 5 个月未使用 / 超过 1 年未使用"
    static func lastUsed(_ date: Date?) -> String? {
        guard let date else { return nil }
        if Calendar.current.isDateInToday(date) { return "今天打开" }
        if Calendar.current.isDateInYesterday(date) { return "昨天打开" }
        let days = Int(Date().timeIntervalSince(date) / 86_400)
        if days < 30 { return "\(max(days, 2)) 天前打开" }
        if days < 365 { return "\(days / 30) 个月未使用" }
        return days < 730 ? "超过 1 年未使用" : "超过 \(days / 365) 年未使用"
    }

    /// Untouched for half a year or more: worth pointing out.
    static func isStale(_ date: Date?) -> Bool {
        guard let date else { return false }
        return Date().timeIntervalSince(date) > 180 * 86_400
    }

}

private struct ToolTopBar<Trailing: View>: View {
    let title: String
    let meta: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(meta).font(.system(size: 12.5)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
            Spacer()
            trailing
        }
        .padding(.leading, 12)
        .padding(.trailing, 18)
        .frame(height: 62)
    }
}

// MARK: Uninstall

struct UninstallView: View {
    @ObservedObject var store: UninstallStore
    let appearance: AppearanceMode
    var sentinelEnabled: Binding<Bool> = .constant(true)
    var embedded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                ToolTopBar(title: "卸载应用", meta: store.apps.isEmpty && store.isLoading ? "正在读取…" : "\(store.apps.count) 个应用") {
                    Toggle("卸载残留提醒", isOn: sentinelEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .help("将应用移到废纸篓时自动提醒清理其关联残留")
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        TextField("搜索应用", text: $store.search).textFieldStyle(.plain).font(.system(size: 13))
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 120, maxWidth: 210, minHeight: 32, maxHeight: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                    Picker("排序", selection: $store.sort) {
                        ForEach(UninstallStore.Sort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // As wide as its labels need: a fixed width let it spill over the search field.
                    .fixedSize()
                }
            }
            // Narrow windows give the list less room, so the details keep enough to read.
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 14) {
                    appList.frame(width: proxy.size.width < 760 ? 260 : 330)
                    detail.frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, embedded ? 30 : 22)
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $store.showConfirm) { confirmSheet }
        .onAppear { store.loadIfNeeded() }
    }

    // MARK: List

    /// Leftovers sit in their own card above the list, so the list ends cleanly instead of being cut by a pinned row.
    private var appList: some View {
        VStack(spacing: 10) {
            if !embedded {
                orphanRow
                    .glass(radius: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                launchAgentsRow
                    .glass(radius: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            ScrollView {
                if store.visibleApps.isEmpty && !store.apps.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(Theme.ink3)
                        Text("未找到匹配的应用").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.ink2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(store.visibleApps) { app in appRow(app) }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .glass()
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func appRow(_ app: InstalledApp) -> some View {
        let selected = store.selectedID == app.id
        let used = ToolText.lastUsed(app.lastUsed)
        return Button { withAnimation(.easeOut(duration: 0.15)) { store.select(app) } } label: {
            HStack(spacing: 12) {
                Image(nsImage: ItemPresentation.icon(forPath: app.appURL.path)).resizable().interpolation(.high).frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.system(size: 14, weight: selected ? .semibold : .medium)).lineLimit(1)
                    if let used {
                        Text(used).font(.system(size: 12)).foregroundStyle(ToolText.isStale(app.lastUsed) ? Theme.amber : Theme.ink3)
                    }
                }
                Spacer(minLength: 8)
                if let total = app.totalBytes {
                    Text(ByteFormat.string(total)).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(selected ? Theme.blue.opacity(0.12) : .clear)
            .overlay(alignment: .leading) { if selected { Rectangle().fill(Theme.blue).frame(width: 3) } }
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var orphanRow: some View {
        let groups = store.orphans ?? []
        return Button { withAnimation(.easeOut(duration: 0.15)) { store.selectOrphans() } } label: {
            HStack(spacing: 12) {
                IconTile(symbol: "trash.slash.fill", tint: Theme.amber, size: 32)
                // The size goes on the second line: beside the title it would squeeze the title onto two lines in a narrow window.
                VStack(alignment: .leading, spacing: 3) {
                    Text("已删除应用的残留").font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: 8) {
                        Text(store.orphans == nil ? "正在查找…" : groups.isEmpty ? "未发现" : "\(groups.count) 项")
                            .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        Spacer(minLength: 8)
                        if !groups.isEmpty {
                            Text(ByteFormat.string(groups.reduce(0) { $0 + $1.bytes })).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                        }
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(store.showOrphans ? Theme.amber.opacity(0.12) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var launchAgentsRow: some View {
        let orphanCount = store.launchAgents.filter(\.orphaned).count
        return Button { withAnimation(.easeOut(duration: 0.15)) { store.selectLaunchAgents() } } label: {
            HStack(spacing: 12) {
                IconTile(symbol: "gearshape.2.fill", tint: Theme.indigo, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("后台启动项").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(store.launchAgents.isEmpty ? "暂无记录" : "\(store.launchAgents.count) 项")
                            .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        if orphanCount > 0 {
                            ToolTag(text: "\(orphanCount) 个失效", tint: Theme.amber)
                        }
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(store.showLaunchAgents ? Theme.indigo.opacity(0.12) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        VStack(spacing: 12) {
            ToolResultBanner(report: store.report, message: store.message, canUndo: !store.undoable.isEmpty,
                             undo: store.undo, close: { store.report = nil; store.message = nil })
            Group {
                if store.showLaunchAgents {
                    launchAgentsDetail
                } else if store.showOrphans {
                    orphanDetail
                } else if let app = store.selectedApp, store.visibleApps.contains(where: { $0.id == app.id }) {
                    appDetail(app)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "app.badge.checkmark").font(.system(size: 34)).foregroundStyle(Theme.ink3)
                        Text("选择应用以查看其相关文件").font(.system(size: 14)).foregroundStyle(Theme.ink2)
                        Text("卸载时，应用及其缓存、设置和后台程序将一并移到废纸篓。").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .glass()
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var launchAgentsDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("开机自启与后台服务").font(.system(size: 17, weight: .bold))
                    Text("移除前会先尝试停用服务，再将配置文件移到废纸篓，随时可恢复。")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                }
                Spacer()
            }
            .padding(20)
            InsetHairlineDivider(leading: 20)
            if store.launchAgents.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal").font(.system(size: 28)).foregroundStyle(Theme.ink3)
                    Text("当前没有第三方后台自启服务").font(.system(size: 14)).foregroundStyle(Theme.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.launchAgents.enumerated()), id: \.element.id) { idx, agent in
                            if idx > 0 { InsetHairlineDivider(leading: 20) }
                            HStack(spacing: 12) {
                                IconTile(symbol: agent.orphaned ? "exclamationmark.triangle.fill" : "bolt.fill",
                                         tint: agent.orphaned ? Theme.amber : Theme.indigo, size: 28)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(agent.label).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                    HStack(spacing: 8) {
                                        if agent.orphaned {
                                            ToolTag(text: "原应用已卸载", tint: Theme.amber)
                                        }
                                        Text(agent.program ?? ToolText.short(agent.url))
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(Theme.ink3)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 10)
                                Button("在访达中显示", systemImage: "folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([agent.url])
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.ink2)
                                Button("移到废纸篓…") {
                                    store.pendingLaunchAgent = agent
                                }
                                .buttonStyle(ToolbarButtonStyle(tinted: agent.orphaned))
                                .disabled(store.isWorking || store.removingLaunchAgentID != nil)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                        }
                    }
                }
            }
        }
        .background {
            Color.clear
                .alert("移除后台启动项", isPresented: Binding(
                    get: { store.pendingLaunchAgent != nil },
                    set: { if !$0 { store.pendingLaunchAgent = nil } }
                ), presenting: store.pendingLaunchAgent) { agent in
                    Button("取消", role: .cancel) {}
                    Button("移到废纸篓", role: .destructive) { store.removeLaunchAgent(agent) }
                } message: { agent in
                    Text("将尝试停用后台服务「\(agent.label)」并把配置文件移到废纸篓，可在访达中随时恢复。")
                }
        }
    }

    private func appDetail(_ app: InstalledApp) -> some View {
        let traces = store.traces[app.id]
        let leftovers = (traces ?? []).filter { $0.kind != .app && store.picked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        return ScrollView {
            VStack(spacing: 0) {
                // Side by side when there is room; otherwise the button goes under the name, never squeezed.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) {
                        appIdentity(app, fitsWhole: true)
                        Spacer(minLength: 8)
                        uninstallButton(app, leftovers: leftovers, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        appIdentity(app, fitsWhole: false)
                        uninstallButton(app, leftovers: leftovers, alignment: .leading)
                    }
                }
                .padding(18)
                VStack(alignment: .leading, spacing: 0) {
                    if let traces {
                        let cacheTraces = traces.filter { $0.kind == .caches }
                        if !cacheTraces.isEmpty {
                            let cacheBytes = cacheTraces.reduce(0) { $0 + $1.bytes }
                            HStack(spacing: 10) {
                                Text("可仅清理缓存，保留应用本体与账号设置")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.ink2)
                                Spacer()
                                Button {
                                    store.clearAppCaches(of: app)
                                } label: {
                                    if store.isWorking {
                                        HStack(spacing: 6) {
                                            ProgressView().controlSize(.small)
                                            Text("正在清理…")
                                        }
                                    } else {
                                        Text("仅清缓存（\(ByteFormat.string(cacheBytes))）")
                                    }
                                }
                                .buttonStyle(ToolbarButtonStyle(tinted: true))
                                .disabled(store.isWorking || store.isRunning(app))
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Theme.blue.opacity(0.06))
                            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        }
                    }
                }
                if let traces {
                    // The bundle, then all small leftovers as one row (details on demand), then a tool's own data.
                    let related = traces.filter { ![.app, .toolData, .projects, .system].contains($0.kind) }
                    ForEach(traces.filter { $0.kind == .app }) { trace in traceRow(trace) }
                    if related.count > 1 {
                        mergedRow("相关文件", traces: related, amber: false, open: $store.showRelated)
                        if store.showRelated {
                            ForEach(related) { trace in traceRow(trace).padding(.leading, 30) }
                        }
                    } else {
                        ForEach(related) { trace in traceRow(trace) }
                    }
                    let toolData = traces.filter { $0.kind == .toolData || $0.kind == .projects }
                    if toolData.count > 1 {
                        mergedRow(toolData[0].kind.title, traces: toolData, amber: false, open: $store.showToolData, dataNote: store.dataNote(for: app))
                        if store.showToolData {
                            ForEach(toolData) { trace in traceRow(trace).padding(.leading, 30) }
                        }
                    } else {
                        ForEach(toolData) { trace in traceRow(trace, note: toolData[0].kind == .projects ? "默认保留" : nil) }
                    }
                    ForEach(traces.filter { $0.kind == .system }) { trace in traceRow(trace, note: "默认保留，可能含自行添加的 LUT；需管理员密码") }
                    slimSection(app)
                } else {
                    ProgressView().padding(30)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if store.isRunning(app) {
                        Label("\(app.name) 正在运行，请先退出再卸载。", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.amber)
                    }
                    if store.hasContainer(app) {
                        Text("该应用在 ~/Library/Containers 中还有沙盒数据，系统不允许其他应用读取。如需彻底删除，请在访达中手动处理。")
                            .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
    }

    /// Several traces as one row: "相关文件：缓存、偏好设置，共 5 处", or a tool's own data, unpicked by default.
    private func mergedRow(_ title: String, traces: [AppTrace], amber: Bool, open: Binding<Bool>, dataNote: String? = nil) -> some View {
        let picked = traces.filter { store.picked.contains($0.id) }.count
        let kinds = traces.reduce(into: [String]()) { names, trace in
            if !names.contains(trace.kind.title) { names.append(trace.kind.title) }
        }
        let detail = dataNote.map { "\($0)，共 \(traces.count) 项" } ?? kinds.joined(separator: "、") + "，共 \(traces.count) 项"
        return HStack(spacing: 12) {
            ToolCheckbox(on: picked > 0, amber: amber, partial: picked > 0 && picked < traces.count)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 12)).foregroundStyle(amber ? Theme.amber : Theme.ink3).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Text(ByteFormat.string(traces.reduce(0) { $0 + $1.bytes })).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Button { withAnimation(.easeOut(duration: 0.18)) { open.wrappedValue.toggle() } } label: {
                Image(systemName: open.wrappedValue ? "chevron.up.circle.fill" : "chevron.down.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(open.wrappedValue ? Theme.cyan : Theme.ink3)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open.wrappedValue ? "收起" : "显示全部")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { store.toggle(traces) }
    }

    /// What can go while the app stays: parts it runs without, and where the app clears its own generated files.
    @ViewBuilder
    private func slimSection(_ app: InstalledApp) -> some View {
        let items = store.slimItems[app.id] ?? []
        let path = AppSlimming.inAppPath(for: app)
        if !items.isEmpty || path != nil {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("不卸载也可腾出").font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 8)
                    if !items.isEmpty {
                        Text(ByteFormat.string(items.reduce(0) { $0 + $1.bytes })).font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 10)
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                            Text(item.note).font(.system(size: 12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(ByteFormat.string(item.bytes)).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                        Button("移除") { store.removeSlimItem(item, of: app) }
                            .buttonStyle(ToolbarButtonStyle(tinted: true))
                            .disabled(store.isWorking)
                            .help("移到废纸篓，可恢复")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    .contextMenu { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } }
                }
                if let path {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("缓存在应用内清理").font(.system(size: 13.5, weight: .medium))
                        Text(path).font(.system(size: 12)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                }
                if !items.isEmpty {
                    Text("以上各项不影响应用的日常功能，移除后可从废纸篓放回。").font(.system(size: 12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                }
                if let why = AppSlimming.whyLarge(for: app) {
                    Text(why).font(.system(size: 12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func traceRow(_ trace: AppTrace, note: String? = nil) -> some View {
        let on = trace.kind == .app || store.picked.contains(trace.id)
        return HStack(spacing: 12) {
            ToolCheckbox(on: on)
                .opacity(trace.kind == .app ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(trace.kind.title).font(.system(size: 13.5, weight: .medium))
                Text(ToolText.short(trace.url)).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            Text(ByteFormat.string(trace.bytes)).font(.system(size: 13.5, weight: .medium)).monospacedDigit().frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { store.toggle(trace) }
        .contextMenu { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([trace.url]) } }
        .help(trace.kind == .app ? "卸载即将应用移到废纸篓" : "")
    }

    private var orphanDetail: some View {
        let groups = store.orphans ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已删除应用的残留").font(.system(size: 20, weight: .bold))
                        Text("这些应用已删除，残留的设置和缓存可以清理。")
                            .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    let picked = groups.filter { store.pickedOrphans.contains($0.id) }
                    if !groups.isEmpty {
                        Button(picked.isEmpty ? "清理" : "清理 \(ByteFormat.string(picked.reduce(0) { $0 + $1.bytes }))") { store.reviewCleanup() }
                            .buttonStyle(HeroButtonStyle())
                            .disabled(picked.isEmpty || store.isWorking)
                            .opacity(picked.isEmpty ? 0.55 : 1)
                    }
                }
                .padding(18)
                if store.orphans == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                } else if groups.isEmpty {
                    Label("未发现残留", systemImage: "checkmark.circle").font(.system(size: 14)).foregroundStyle(Theme.green).padding(18)
                }
                ForEach(groups) { group in
                    HStack(spacing: 12) {
                        ToolCheckbox(on: store.pickedOrphans.contains(group.id))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.id).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                            Text(Array(Set(group.traces.map(\.kind.title))).sorted().joined(separator: "、") + "，共 \(group.traces.count) 项")
                                .font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(ByteFormat.string(group.bytes)).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    .contentShape(Rectangle())
                    .onTapGesture { store.toggleOrphan(group) }
                    .contextMenu {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(group.traces.map(\.url)) }
                    }
                }
            }
        }
    }

    // MARK: Footer & confirm

    /// The page's one action, beside the app it removes; size and what is left behind underneath.
    /// `fitsWhole`: the side-by-side layout needs the full name to fit; stacked, a long name shrinks instead.
    private func appIdentity(_ app: InstalledApp, fitsWhole: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Image(nsImage: ItemPresentation.icon(forPath: app.appURL.path)).resizable().interpolation(.high).frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 20, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(fitsWhole ? 1 : 0.6)
                    .fixedSize(horizontal: fitsWhole, vertical: false)
                if let used = ToolText.lastUsed(app.lastUsed) {
                    Text(used).font(.system(size: 12.5)).foregroundStyle(ToolText.isStale(app.lastUsed) ? Theme.amber : Theme.ink2)
                }
                if let version = app.version { Text("版本 \(version)").font(.system(size: 12.5)).foregroundStyle(Theme.ink3) }
            }
        }
    }

    private func uninstallButton(_ app: InstalledApp, leftovers: Int64, alignment: HorizontalAlignment) -> some View {
        let bytes = (store.traces[app.id] ?? []).filter { $0.kind == .app || store.picked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        let running = store.isRunning(app)
        return VStack(alignment: alignment, spacing: 8) {
            Button(store.isWorking ? "正在卸载…" : "卸载 \(ByteFormat.string(bytes))") { store.reviewCleanup() }
                .buttonStyle(HeroButtonStyle())
                .disabled(store.isWorking || running || store.traces[app.id] == nil)
                .opacity(running ? 0.55 : 1)
            Text(running ? "请先退出 \(app.name)" : leftovers > 0 ? "其中残留文件 \(ByteFormat.string(leftovers))" : "移到废纸篓，可随时恢复")
                .font(.system(size: 12)).foregroundStyle(running ? Theme.amber : Theme.ink3)
        }
    }

    @ViewBuilder
    private var confirmSheet: some View {
        if store.showOrphans {
            let groups = (store.orphans ?? []).filter { store.pickedOrphans.contains($0.id) }
            TrashConfirmSheet(title: "删除残留", subtitle: "共 \(groups.count) 项，\(ByteFormat.string(groups.reduce(0) { $0 + $1.bytes }))。移到废纸篓后可随时恢复。",
                              rows: groups.map { ConfirmRow(id: URL(fileURLWithPath: "/" + $0.id), title: $0.id,
                                                            detail: $0.traces.map { ToolText.short($0.url) }.joined(separator: "，"),
                                                            bytes: $0.bytes, warning: nil) },
                              confirmed: $store.confirmDecided, actionTitle: "移到废纸篓", appearance: appearance,
                              onConfirm: store.removeOrphans, onCancel: { store.showConfirm = false })
        } else if let app = store.selectedApp {
            let traces = (store.traces[app.id] ?? []).filter { $0.kind == .app || store.picked.contains($0.id) }
            TrashConfirmSheet(title: "卸载 \(app.name)",
                              subtitle: "共 \(traces.count) 项，\(ByteFormat.string(traces.reduce(0) { $0 + $1.bytes }))"
                                + (traces.contains { $0.kind == .toolData || $0.kind == .projects } ? "，包括它的\(store.dataNote(for: app))" : "") + "。移到废纸篓后可随时恢复。",
                              rows: traces.map { ConfirmRow(id: $0.url, title: $0.kind.title, detail: ToolText.short($0.url), bytes: $0.bytes,
                                                            warning: nil) },
                              confirmed: $store.confirmDecided, actionTitle: "卸载", appearance: appearance,
                              onConfirm: store.uninstall, onCancel: { store.showConfirm = false })
        }
    }
}

// MARK: Dev projects

struct DevProjectsView: View {
    @ObservedObject var store: DevStore
    let appearance: AppearanceMode
    var embedded: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                ToolTopBar(title: "开发缓存", meta: meta) {
                    Button("更换文件夹…") { store.chooseRoot() }
                        .buttonStyle(ToolbarButtonStyle(large: true))
                        .disabled(store.isScanning || store.isCleaning)
                    Button { store.scan() } label: { Label(store.result == nil ? "开始扫描" : "重新扫描", systemImage: "arrow.clockwise") }
                        .buttonStyle(ToolbarButtonStyle(large: true))
                        .disabled(store.isScanning || store.isCleaning)
                }
            }
            if store.isScanning {
                scanning
            } else if let result = store.result {
                content(result)
            } else {
                VStack(spacing: 12) {
                    IconTile(symbol: "chevron.left.forwardslash.chevron.right", tint: Theme.blue, size: 56)
                    Text("查找项目中的构建缓存").font(.system(size: 22, weight: .bold)).padding(.top, 8)
                    Text("将在「\(ToolText.short(store.root))」中查找，不影响代码和依赖。")
                        .font(.system(size: 13.5)).foregroundStyle(Theme.ink2)
                    if let message = store.message { Text(message).font(.system(size: 12.5)).foregroundStyle(Theme.amber) }
                    Button { store.scan() } label: { Label("开始扫描", systemImage: "play.fill") }
                        .buttonStyle(HeroButtonStyle())
                        .padding(.top, 14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $store.showConfirm) { confirmSheet }
        .onAppear {
            if store.worktreeReport == nil && !store.isScanningWorktrees {
                store.refreshWorktrees()
            }
        }
    }

    /// Same shape as the main scan: a turning ring with the count, where it is, progress, and projects as they turn up.
    private var scanning: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 820
            let ring: CGFloat = compact ? 220 : 270
            HStack(spacing: compact ? 28 : 44) {
                VStack(spacing: 0) {
                    ZStack {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                            ZStack {
                                Circle().stroke(Theme.indigo.opacity(0.12), lineWidth: 26)
                                Circle()
                                    .trim(from: 0, to: 0.32)
                                    .stroke(AngularGradient(colors: [Theme.indigo.opacity(0), Theme.indigo.opacity(0.55), Theme.indigo],
                                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(115)),
                                            style: StrokeStyle(lineWidth: 26, lineCap: .round))
                                    .rotationEffect(.degrees(time * 200))
                                    .shadow(color: Theme.indigo.opacity(0.3), radius: 8)
                                // A thinner inner arc turning the other way.
                                Circle()
                                    .trim(from: 0, to: 0.18)
                                    .stroke(AngularGradient(colors: [Theme.blue.opacity(0), Theme.blue],
                                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(65)),
                                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                    .rotationEffect(.degrees(-time * 120))
                                    .padding(30)
                            }
                            .padding(13)
                        }
                        VStack(spacing: 4) {
                            Text(store.scannedCount.formatted())
                                .font(.system(size: compact ? 28 : 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Text("已检查文件").font(.system(size: 13)).foregroundStyle(Theme.ink2)
                        }
                    }
                    .frame(width: ring, height: ring)
                    Text("正在查找构建缓存").font(.system(size: 22, weight: .semibold)).padding(.top, 22)
                    Text(ToolText.short(URL(fileURLWithPath: store.currentFolder)))
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 300).padding(.top, 8)
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        ScanProgressBar(fraction: store.estimatedProgress,
                                        fill: LinearGradient(colors: [Theme.indigo, Theme.blue], startPoint: .leading, endPoint: .trailing),
                                        glow: Theme.indigo)
                            .frame(width: compact ? 220 : 270, height: 6)
                    }
                    .padding(.top, 18)
                    Button { store.cancelScan() } label: { Label("停止扫描", systemImage: "stop.circle.fill") }
                        .buttonStyle(ToolbarButtonStyle(large: true, tinted: true))
                        .keyboardShortcut(.cancelAction).padding(.top, 22)
                }
                .frame(width: compact ? 250 : 310)
                liveFeed
            }
            .padding(.horizontal, compact ? 26 : 40)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
    }

    private struct LiveProject: Identifiable {
        let id: URL
        var items: [ScanItem]
        var bytes: Int64 { ScanStore.sum(items) }
    }

    /// Finds grouped by project, the most recently found first; small ones are left out as in the result.
    private var liveProjects: [LiveProject] {
        var order: [URL] = []
        var byProject: [URL: [ScanItem]] = [:]
        for found in store.liveFound {
            order.removeAll { $0 == found.project }
            order.append(found.project)
            byProject[found.project, default: []].append(found.item)
        }
        return order.reversed().map { LiveProject(id: $0, items: byProject[$0]!) }.filter { $0.bytes >= DevScanner.minProjectBytes }
    }

    private var liveFeed: some View {
        let projects = liveProjects
        let total = ScanStore.sum(projects.flatMap(\.items))
        return VStack(alignment: .leading, spacing: 10) {
            Text("已发现的项目")
                .font(.system(size: 12.5)).foregroundStyle(Theme.ink3).padding(.horizontal, 4)
            VStack(spacing: 0) {
                if projects.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "folder.badge.gearshape").font(.system(size: 28)).foregroundStyle(Theme.ink3)
                        Text("找到的项目将显示在此处").font(.system(size: 13)).foregroundStyle(Theme.ink3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(projects.prefix(7)) { project in
                        liveRow(project)
                            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.35), value: store.liveFound.count)
            .glass()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, Theme.base.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 70)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            HStack(spacing: 10) {
                liveTotal("项目", symbol: "folder.fill", value: "\(projects.count) 个")
                liveTotal("构建缓存", symbol: "hammer.fill", value: ByteFormat.string(total))
            }
        }
    }

    private func liveRow(_ project: LiveProject) -> some View {
        var kinds: [String] = []
        for item in project.items.sorted(by: { $0.bytes > $1.bytes }) where !kinds.contains(artifactTitle(item)) {
            kinds.append(artifactTitle(item))
        }
        return HStack(spacing: 12) {
            IconTile(symbol: "chevron.left.forwardslash.chevron.right", tint: Theme.indigo, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.id.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(kinds.joined(separator: "、")).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            Spacer(minLength: 10)
            Text(ByteFormat.string(project.bytes)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func liveTotal(_ title: String, symbol: String, value: String) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: Theme.indigo, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.ink2)
                Text(value).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glass(radius: 18)
    }

    private var meta: String {
        guard let result = store.result, !store.isScanning else { return ToolText.short(store.root) }
        return "在 \(ToolText.short(result.root)) 中找到 \(result.projects.count) 个项目"
    }

    private func content(_ result: DevScanResult) -> some View {
        let total = ScanStore.sum(result.projects.flatMap(\.artifacts))
        return ScrollView {
            GlassGroup {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(symbol: "hammer.fill", tint: Theme.indigo, title: result.projects.isEmpty ? "未发现可清理的构建缓存" : "\(ByteFormat.string(total)) 构建缓存",
                           subtitle: "构建时生成的缓存，清理后会自动重建。不影响代码、依赖和设置。") {
                    devActions
                }
                .padding(.bottom, 4)
                ToolResultBanner(report: store.report, message: store.message, canUndo: !store.undoable.isEmpty,
                                 undo: store.undo, close: { store.report = nil; store.message = nil })
                if let wtReport = store.worktreeReport, !wtReport.entries.isEmpty {
                    worktreeSection(wtReport)
                }
                ForEach(result.projects) { project in projectCard(project) }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 6)
            .padding(.bottom, 16)
            }
        }
    }

    private struct ArtifactGroup: Identifiable {
        let id: String
        let items: [ScanItem]
    }

    private func groups(_ project: DevProject) -> [ArtifactGroup] {
        var order: [String] = []
        var buckets: [String: [ScanItem]] = [:]
        for item in project.artifacts {
            let key = artifactTitle(item)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.map { ArtifactGroup(id: project.id.path + "|" + $0, items: buckets[$0]!) }
            .sorted { ScanStore.sum($0.items) > ScanStore.sum($1.items) }
    }

    private func worktreeSection(_ report: GitWorktreeHygiene.Report) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: "arrow.triangle.branch", tint: Theme.violet, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI 编程临时工作副本（\(report.entries.count) 个）")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("Claude Code / Codex 等工具留下的临时副本；已合入或闲置的缓存可放心移到废纸篓，使用中的会自动保护。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if report.reclaimableBytes > 0 {
                    Text("可释放 \(ByteFormat.string(report.reclaimableBytes))")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(Theme.blue)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            ForEach(report.entries) { entry in
                let tierTint: Color = switch entry.tier {
                case .safeAuto: Theme.green
                case .slimmable: Theme.blue
                case .reviewNeeded: Theme.amber
                case .protected: Theme.ink3
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                            Text(entry.tier.badge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(tierTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(tierTint.opacity(0.12)))
                            if let branch = entry.branch {
                                Text(branch)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.ink3)
                                    .lineLimit(1)
                            }
                        }
                        Text(entry.reason)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(ByteFormat.string(entry.reclaimableBytes > 0 ? entry.reclaimableBytes : entry.totalBytes))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(entry.reclaimableBytes > 0 ? tierTint : Theme.ink3)
                        .monospacedDigit()
                    if entry.tier == .safeAuto {
                        Button("移到废纸篓") {
                            store.trashWorktree(entry)
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: true))
                        .disabled(store.isCleaning)
                    } else if entry.tier == .slimmable {
                        Button("瘦身缓存") {
                            store.slimWorktree(entry)
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: true))
                        .disabled(store.isCleaning)
                    }
                    Button("在访达中显示", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.id])
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink3)
                    .help(ToolText.short(entry.id))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            }
        }
        .glass()
    }

    private func projectCard(_ project: DevProject) -> some View {
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: "chevron.left.forwardslash.chevron.right", tint: Theme.blue, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name).font(.system(size: 14.5, weight: .semibold))
                    Text(ToolText.short(project.id)).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(ByteFormat.string(project.bytes)).font(.system(size: 15, weight: .bold)).monospacedDigit()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            ForEach(groups(project)) { group in artifactRow(group, project: project) }
        }
        .glass()
    }

    private func artifactRow(_ group: ArtifactGroup, project: DevProject) -> some View {
        let first = group.items[0]
        let pickedCount = group.items.filter { store.selected.contains($0.id) }.count
        let failure = group.items.compactMap { store.failureReasons[$0.id] }.first
        let relative = { (item: ScanItem) in String(item.url.path.dropFirst(project.id.path.count + 1)) }
        // Where the copies sit: "packages/ui、apps/web 等", or the path itself for a single one.
        let places = group.items.map { item in
            let parent = (relative(item) as NSString).deletingLastPathComponent
            return parent.isEmpty ? "项目根目录" : parent
        }
        let detail = failure.map { "未清理：\($0)" }
            ?? (group.items.count == 1 ? relative(first) : "位于 " + places.prefix(2).joined(separator: "、") + (places.count > 2 ? " 等位置" : ""))
        return HStack(spacing: 12) {
            ToolCheckbox(on: pickedCount > 0, partial: pickedCount > 0 && pickedCount < group.items.count)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.items.count > 1 ? "\(artifactTitle(first))（\(group.items.count) 项）" : artifactTitle(first))
                    .font(.system(size: 13.5, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(failure == nil ? Theme.ink3 : Theme.amber).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(ByteFormat.string(ScanStore.sum(group.items))).font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.leading, 62)
        .padding(.trailing, 18)
        .padding(.vertical, 9)
        .background(pickedCount > 0 ? Theme.cyan.opacity(0.07) : .clear)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { store.toggle(group.items) } }
        .contextMenu { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(group.items.map(\.url)) } }
        .help(first.note)
    }

    private func artifactTitle(_ item: ScanItem) -> String {
        let name = item.name
        switch name {
        case "node_modules": return "Node 依赖 node_modules"
        case ".venv", "venv": return "Python 虚拟环境 \(name)"
        case ".build": return "Swift 构建产物 .build"
        case "target": return "Rust 构建产物 target"
        case "__pycache__": return "Python 缓存"
        case ".pytest_cache": return "pytest 缓存"
        case ".mypy_cache": return "mypy 缓存"
        case ".ruff_cache": return "Ruff 缓存"
        case ".gradle": return "Gradle 缓存"
        case "cache" where item.url.deletingLastPathComponent().lastPathComponent == ".next": return "Next.js 构建缓存"
        default:
            if let tool = SafetyPolicy.frontEndCaches[name] { return "\(tool) 缓存 \(name)" }
            return name
        }
    }

    private var devActions: some View {
        let items = store.selectedItems
        let all = store.allArtifacts
        let allPicked = !all.isEmpty && items.count == all.count
        return HStack(spacing: 16) {
            if !all.isEmpty {
                Button(allPicked ? "取消全选" : "全选") { withAnimation(.easeOut(duration: 0.15)) { allPicked ? store.clearSelection() : store.selectAll() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.blue)
                    .keyboardShortcut("a", modifiers: .command)
                Button { store.reviewCleanup() } label: {
                    if store.isCleaning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("正在清理…")
                        }
                    } else {
                        Text(items.isEmpty ? "清理" : "清理 \(ByteFormat.string(ScanStore.sum(items)))")
                    }
                }
                .buttonStyle(HeroButtonStyle())
                .disabled(items.isEmpty || store.isCleaning)
                    .opacity(items.isEmpty ? 0.55 : 1)
            }
        }
    }

    private var confirmSheet: some View {
        let items = store.selectedDecided + store.selectedItems.filter { !store.isDecidable($0) }
        return TrashConfirmSheet(title: "移到废纸篓",
                                 subtitle: "共 \(items.count) 项，\(ByteFormat.string(ScanStore.sum(items)))。移到废纸篓后可随时恢复。",
                                 rows: items.map { ConfirmRow(id: $0.id, title: artifactTitle($0), detail: ToolText.short($0.url), bytes: $0.bytes,
                                                              warning: store.decisionNotes[$0.id]) },
                                 confirmed: $store.confirmDecided, actionTitle: "移到废纸篓", appearance: appearance,
                                 onConfirm: store.trashSelected, onCancel: { store.showConfirm = false })
    }
}
