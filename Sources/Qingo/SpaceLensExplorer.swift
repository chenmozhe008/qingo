import AppKit
import SwiftUI

/// Interactive Space Lens drill-down store powered by `FastSizeCalculator`.
/// Lets users explore any folder layer-by-layer with semantic labels and safe contextual actions.
@MainActor
final class SpaceLensStore: ObservableObject {
    @Published var isPresented = false
    @Published var showCategoryMap = false
    @Published private(set) var currentDirectory: URL
    @Published private(set) var breadcrumbs: [URL] = []
    @Published private(set) var entries: [FastSizeCalculator.ChildEntry] = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    @Published var pendingTrash: FastSizeCalculator.ChildEntry?
    @Published private(set) var collector: [FastSizeCalculator.ChildEntry] = []
    @Published var confirmCollectorTrash = false
    @Published private(set) var currentDiff: SpaceLensHistory.DirectoryDiff?

    var collectorBytes: Int64 {
        collector.reduce(0) { sum, item in
            let add = sum.addingReportingOverflow(item.bytes)
            return add.overflow ? Int64.max : add.partialValue
        }
    }

    func isInCollector(_ entry: FastSizeCalculator.ChildEntry) -> Bool {
        collector.contains { $0.id == entry.id }
    }

    func toggleCollector(_ entry: FastSizeCalculator.ChildEntry) {
        if let idx = collector.firstIndex(where: { $0.id == entry.id }) {
            collector.remove(at: idx)
            return
        }
        guard !entry.isMeasuring, canOfferTrash(for: entry) else { return }
        let candidatePath = CanonicalPath.url(entry.url).path
        if collector.contains(where: { candidatePath.hasPrefix(CanonicalPath.url($0.url).path + "/") }) {
            message = "「\(entry.name)」的父级文件夹已在批量删除清单中。"
            return
        }
        collector.removeAll { CanonicalPath.url($0.url).path.hasPrefix(candidatePath + "/") }
        collector.append(entry)
    }

    func clearCollector() {
        collector.removeAll()
    }

    func trashCollectorConfirmed() {
        confirmCollectorTrash = false
        let items = collector
        guard !items.isEmpty else { return }
        var movedLog: [(url: URL, bytes: Int64)] = []
        var removedIDs: Set<URL> = []
        var failed = 0
        for entry in items {
            do {
                try moveReviewedItem(entry)
                movedLog.append((entry.url, entry.bytes))
                removedIDs.insert(entry.id)
            } catch {
                failed += 1
            }
        }
        entries.removeAll { removedIDs.contains($0.id) }
        collector.removeAll { removedIDs.contains($0.id) }
        if !movedLog.isEmpty {
            CleanupLog.record("空间透视批量清理", moved: movedLog, failedCount: failed)
        }
        let freed = movedLog.reduce(Int64(0)) { $0 + $1.bytes }
        message = failed == 0
            ? "已将清单中的 \(movedLog.count) 项（约 \(ByteFormat.string(freed))）移到废纸篓。"
            : "已移走 \(movedLog.count) 项，\(failed) 项未能移到废纸篓。"
    }

    let rootHome: URL
    let policy: SafetyPolicy
    private var loadTask: Task<Void, Never>?

    private let ignoredPaths: @MainActor () -> Set<String>?

    init(home: URL = AppHome.url, policy: SafetyPolicy = SafetyPolicy(),
         ignoredPaths: @escaping @MainActor () -> Set<String>? = { [] }) {
        self.ignoredPaths = ignoredPaths
        self.rootHome = CanonicalPath.url(home)
        self.currentDirectory = self.rootHome
        self.policy = policy
    }

    var totalBytes: Int64 {
        entries.reduce(0) { $0 + $1.bytes }
    }

    func open(at directory: URL? = nil) {
        let target = CanonicalPath.url(directory ?? rootHome)
        isPresented = true
        navigate(to: target)
    }

    func navigate(to directory: URL) {
        loadTask?.cancel()
        let target = CanonicalPath.url(directory)
        currentDirectory = target
        breadcrumbs = buildBreadcrumbs(for: target)
        entries = []
        currentDiff = nil
        message = nil
        isLoading = true
        loadTask = Task { [weak self] in
            let initial = await Task.detached(priority: .utility) {
                FastSizeCalculator.listImmediateChildren(of: target)
            }.value
            guard !Task.isCancelled, let self, self.currentDirectory == target else { return }
            self.entries = initial
            var byID = Dictionary(uniqueKeysWithValues: initial.map { ($0.id, $0) })
            var lastFlush = Date()
            let stream = FastSizeCalculator.childrenSizeStream(of: target, entries: initial)
            for await measured in stream {
                if Task.isCancelled || self.currentDirectory != target { return }
                if measured.bytes == 0 {
                    byID.removeValue(forKey: measured.id)
                } else {
                    byID[measured.id] = measured
                }
                let now = Date()
                if now.timeIntervalSince(lastFlush) >= 0.22 {
                    lastFlush = now
                    self.entries = Self.sortedEntries(Array(byID.values))
                }
            }
            guard !Task.isCancelled, self.currentDirectory == target else { return }
            let finalEntries = Self.sortedEntries(byID.values.filter { $0.bytes > 0 })
            self.entries = finalEntries
            self.isLoading = false
            self.currentDiff = SpaceLensHistory.recordAndCompare(directory: target, entries: finalEntries)
        }
    }

    func pinCurrentAsBaseline() {
        guard !isLoading, !entries.isEmpty else { return }
        SpaceLensHistory.pinBaseline(directory: currentDirectory, entries: entries)
        currentDiff = nil
        message = "已将当前统计结果设为「\(Self.semanticTitle(for: currentDirectory, home: rootHome))」的对比基线。"
    }

    private static func sortedEntries(_ items: [FastSizeCalculator.ChildEntry]) -> [FastSizeCalculator.ChildEntry] {
        items.sorted { lhs, rhs in
            if lhs.isMeasuring != rhs.isMeasuring { return !lhs.isMeasuring }
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func canOfferTrash(for entry: FastSizeCalculator.ChildEntry) -> Bool {
        guard !entry.isMeasuring, entry.trashIdentity != nil else { return false }
        let path = entry.url.path
        // Never allow trashing top-level system or home-critical directories directly from Space Lens.
        let forbidden = [
            rootHome.path,
            rootHome.appending(path: "Library").path,
            rootHome.appending(path: "Applications").path,
            "/", "/Applications", "/Library", "/System", "/Users", "/Volumes"
        ]
        let protected = forbidden.contains(path) || policy.isProtected(entry.url)
            || policy.hasProtectedDescendant(entry.url)
            || Self.explanation(for: entry, home: rootHome, policy: policy)?.safety == .protect
        return SpaceLensTrashGuard.allows(entry, protected: protected, ignored: ignoredPaths())
    }

    /// The same last check for the single-item alert and each individual item in the basket.
    func validatedTrashTarget(_ entry: FastSizeCalculator.ChildEntry) -> URL? {
        guard canOfferTrash(for: entry), let original = entry.trashIdentity,
              let fresh = SpaceLensIdentity.read(entry.url, isDirectory: entry.isDirectory),
              fresh == original else { return nil }
        return entry.url
    }

    private enum ReviewError: LocalizedError {
        case unavailable
        var errorDescription: String? { "项目受保护、无法核实或已变化，请重新查看。" }
    }

    private func moveReviewedItem(_ entry: FastSizeCalculator.ChildEntry) throws {
        guard let target = validatedTrashTarget(entry) else { throw ReviewError.unavailable }
        try FileManager.default.trashItem(at: target, resultingItemURL: nil)
    }

    func trashConfirmed(_ entry: FastSizeCalculator.ChildEntry) {
        pendingTrash = nil
        do {
            try moveReviewedItem(entry)
            entries.removeAll { $0.id == entry.id }
            let trashedPath = CanonicalPath.url(entry.url).path
            collector.removeAll { item in
                let p = CanonicalPath.url(item.url).path
                return p == trashedPath || p.hasPrefix(trashedPath + "/")
            }
            CleanupLog.record("空间透视清理", moved: [(entry.url, entry.bytes)], failedCount: 0)
            message = "已将「\(Self.semanticTitle(for: entry.url, home: rootHome))」移到废纸篓。"
        } catch {
            message = "无法移到废纸篓：\(error.localizedDescription)"
        }
    }

    private func buildBreadcrumbs(for target: URL) -> [URL] {
        var chain: [URL] = []
        var cursor = target
        let homePath = rootHome.path
        while true {
            chain.append(cursor)
            if cursor.path == homePath || cursor.path == "/" { break }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return chain.reversed()
    }

    static func semanticTitle(for url: URL, home: URL) -> String {
        if url.path == home.path { return "个人文件夹" }
        let map: [String: String] = [
            "Desktop": "桌面",
            "Documents": "文稿",
            "Downloads": "下载",
            "Movies": "影片",
            "Music": "音乐",
            "Pictures": "图片",
            "Library": "资源库",
            "Applications": "应用程序",
            "Caches": "应用缓存",
            "Application Support": "应用支持数据",
            "Containers": "沙盒应用容器",
            "Developer": "开发者工具与模拟器"
        ]
        return map[url.lastPathComponent] ?? url.lastPathComponent
    }

    struct EntryExplanation: Equatable, Sendable {
        enum Safety: Sendable {
            case safe
            case caution
            case protect

            var label: String {
                switch self {
                case .safe: "可放心清理"
                case .caution: "建议进入子目录按需清理"
                case .protect: "核心/个人目录 · 请勿整体删除"
                }
            }
        }

        let title: String
        let safety: Safety
        let purpose: String
        let impact: String
    }

    /// Deterministic offline explanation of what a folder stores and what happens if removed (MangoDisk-inspired).
    static func explanation(for entry: FastSizeCalculator.ChildEntry, home: URL, policy: SafetyPolicy) -> EntryExplanation? {
        if let cacheNote = policy.cacheDescription(for: entry.url, isDirectory: entry.isDirectory) {
            return EntryExplanation(
                title: entry.name,
                safety: .safe,
                purpose: cacheNote,
                impact: "删除后应用或工具下次运行时会自动重建，不会丢失个人文档或账号配置。"
            )
        }
        guard entry.isDirectory else { return nil }
        let name = entry.url.lastPathComponent
        let lower = name.lowercased()
        switch lower {
        case ".codex":
            return EntryExplanation(title: "Codex 本地数据（.codex）", safety: .caution,
                                    purpose: "存放 Codex CLI / 桌面端的会话记录（sessions）、线程数据库与生成图片。",
                                    impact: "整体删除会丢失配置与会话历史；建议进入目录后只清理旧 sessions 或 generated_images。")
        case ".claude":
            return EntryExplanation(title: "Claude Code 本地数据（.claude）", safety: .caution,
                                    purpose: "存放 Claude Code 项目对话日志、worktree、技能与项目 memory。",
                                    impact: "切勿删除 memory/ 与 settings.json；仅可清理已删除项目的旧日志或已合入 worktree。")
        case ".gemini":
            return EntryExplanation(title: "Antigravity / Gemini 本地数据（.gemini）", safety: .caution,
                                    purpose: "存放对话产物（brain）、插件配置与本地缓存。",
                                    impact: "整体删除会丢失插件与历史产物；建议只清理不再需要的旧会话产物目录。")
        case ".workbuddy", ".cursor", ".kimi-code":
            return EntryExplanation(title: "\(name) AI 工具数据", safety: .caution,
                                    purpose: "AI 编程工具的本地运行时、扩展缓存与会话记录。",
                                    impact: "整体删除可能需要重新登录或重装扩展；建议进入子目录清理缓存与旧日志。")
        case ".cache", "caches":
            return EntryExplanation(title: "通用缓存目录（\(name)）", safety: .safe,
                                    purpose: "浏览器、包管理器（pip/uv/HuggingFace 等）和应用下载的可重建缓存。",
                                    impact: "删除后会在下次使用时自动重建；如含大模型缓存，删除后需重新下载。")
        case ".npm", ".pnpm-store", ".bun", ".gradle", ".pyenv":
            return EntryExplanation(title: "开发包/运行时目录（\(name)）", safety: .caution,
                                    purpose: "存放开发语言运行时或包管理器下载缓存。",
                                    impact: "缓存类子目录可安全重建；删除 .pyenv 等运行时本身会影响依赖该版本的项目。")
        case "node_modules", ".build", "target", ".next", ".nuxt", ".turbo", "deriveddata", "pods":
            return EntryExplanation(title: "项目构建/依赖目录（\(name)）", safety: .safe,
                                    purpose: "代码项目编译产物或可重新安装的第三方依赖。",
                                    impact: "删除不影响源代码，下次执行构建或安装依赖命令（如 npm install / swift build）即可恢复。")
        case ".venv", "venv":
            return EntryExplanation(title: "Python 虚拟环境（\(name)）", safety: .caution,
                                    purpose: "单个项目隔离安装的 Python 解释器链接与第三方库。",
                                    impact: "删除不影响代码，但需要通过 requirements.txt / uv sync 重新创建环境。")
        case "library":
            return EntryExplanation(title: "用户资源库（Library）", safety: .protect,
                                    purpose: "macOS 所有应用的配置、缓存、聊天记录、沙盒容器与邮件数据。",
                                    impact: "绝不可整体删除；请进入 Caches 或使用小清「快速清理 / 应用空间清理」定向处理。")
        case "application support":
            return EntryExplanation(title: "应用支持数据（Application Support）", safety: .protect,
                                    purpose: "应用的核心数据库、插件、本地工作区与 Electron 缓存。",
                                    impact: "不可整体删除；可进入具体应用目录清理 Cache / Code Cache / GPUCache。")
        case "containers", "group containers":
            return EntryExplanation(title: "沙盒应用容器（\(name)）", safety: .protect,
                                    purpose: "微信、企业微信、飞书等沙盒应用的聊天记录、附件与数据。",
                                    impact: "不可直接整目录删除，否则会丢失聊天记录与本地资料。")
        case "developer":
            return EntryExplanation(title: "Xcode 与模拟器数据（Developer）", safety: .caution,
                                    purpose: "存放 DerivedData、iOS 模拟器镜像与设备调试符号。",
                                    impact: "DerivedData 可能包含文档归档和源码副本，请在 Xcode 中核对。")
        case "downloads":
            return EntryExplanation(title: "下载文件夹（Downloads）", safety: .caution,
                                    purpose: "浏览器与下载工具保存的安装包（DMG/PKG）、压缩包和临时文件。",
                                    impact: "建议进入目录按需清理过期安装包和大文件，避免误删重要文档。")
        case "movies", "pictures", "documents", "desktop", "music":
            return EntryExplanation(title: "\(semanticTitle(for: entry.url, home: home))", safety: .protect,
                                    purpose: "你的个人创作素材、文档、照片或剪辑工程。",
                                    impact: "请进入子目录人工核对后再清理，小清不会自动删除任何个人文件。")
        case "applications":
            return EntryExplanation(title: "应用程序（Applications）", safety: .protect,
                                    purpose: "本机已安装的 macOS 应用程序本体。",
                                    impact: "如需卸载软件，建议使用左侧「应用卸载」一并清理后台残留。")
        default:
            if policy.isProtected(entry.url) {
                return EntryExplanation(title: name, safety: .protect,
                                        purpose: "受小清安全策略保护的个人或系统关键目录。",
                                        impact: "禁止自动或一键整体删除，请进入内部核对具体文件。")
            }
            return nil
        }
    }
}

/// Persists per-directory Space Lens snapshots so users can see exactly which folders grew or shrank over time.
enum SpaceLensHistory {
    struct DirectorySnapshot: Codable, Equatable, Sendable {
        let measuredAt: Date
        let totalBytes: Int64
        let children: [String: Int64]
    }

    struct DirectoryRecord: Codable, Equatable, Sendable {
        var baseline: DirectorySnapshot
        var latest: DirectorySnapshot
    }

    struct DirectoryDiff: Equatable, Sendable {
        let baselineDate: Date
        let totalDelta: Int64
        let childDeltas: [String: Int64]
        let topGrowers: [(name: String, delta: Int64)]

        static let minDisplayDelta: Int64 = 10_000_000 // 10 MB

        var hasNotableChange: Bool {
            abs(totalDelta) >= Self.minDisplayDelta || !topGrowers.isEmpty
        }

        static func == (lhs: DirectoryDiff, rhs: DirectoryDiff) -> Bool {
            lhs.baselineDate == rhs.baselineDate
                && lhs.totalDelta == rhs.totalDelta
                && lhs.childDeltas == rhs.childDeltas
                && lhs.topGrowers.map(\.name) == rhs.topGrowers.map(\.name)
                && lhs.topGrowers.map(\.delta) == rhs.topGrowers.map(\.delta)
        }
    }

    private static var storeURL: URL {
        AppHome.resultsDirectory.appending(path: "space-lens-history.json")
    }

    static func diff(baseline: DirectorySnapshot, current: DirectorySnapshot) -> DirectoryDiff {
        var deltas: [String: Int64] = [:]
        var growers: [(name: String, delta: Int64)] = []
        for (name, nowBytes) in current.children {
            let oldBytes = baseline.children[name] ?? 0
            let delta = nowBytes - oldBytes
            if abs(delta) >= DirectoryDiff.minDisplayDelta {
                deltas[name] = delta
            }
            if delta >= DirectoryDiff.minDisplayDelta {
                growers.append((name, delta))
            }
        }
        growers.sort { $0.delta > $1.delta }
        return DirectoryDiff(
            baselineDate: baseline.measuredAt,
            totalDelta: current.totalBytes - baseline.totalBytes,
            childDeltas: deltas,
            topGrowers: Array(growers.prefix(3))
        )
    }

    static func recordAndCompare(
        directory: URL,
        entries: [FastSizeCalculator.ChildEntry],
        now: Date = Date(),
        fileURL: URL? = nil
    ) -> DirectoryDiff? {
        let url = fileURL ?? storeURL
        let key = CanonicalPath.url(directory).path
        let current = makeSnapshot(entries: entries, now: now)
        var all = loadAll(from: url)

        let resultDiff: DirectoryDiff?
        if var existing = all[key] {
            let candidateDiff = diff(baseline: existing.baseline, current: current)
            resultDiff = candidateDiff.hasNotableChange ? candidateDiff : nil
            // Roll baseline forward only when previous latest is at least 12h old
            if now.timeIntervalSince(existing.latest.measuredAt) >= 12 * 3600 {
                existing.baseline = existing.latest
            }
            existing.latest = current
            all[key] = existing
        } else {
            all[key] = DirectoryRecord(baseline: current, latest: current)
            resultDiff = nil
        }

        // Keep storage bounded to 64 most recently visited directories
        if all.count > 64 {
            let keptKeys = all.sorted { $0.value.latest.measuredAt > $1.value.latest.measuredAt }.prefix(64).map(\.key)
            let keepSet = Set(keptKeys)
            all = all.filter { keepSet.contains($0.key) }
        }
        saveAll(all, to: url)
        return resultDiff
    }

    static func pinBaseline(
        directory: URL,
        entries: [FastSizeCalculator.ChildEntry],
        now: Date = Date(),
        fileURL: URL? = nil
    ) {
        let url = fileURL ?? storeURL
        let key = CanonicalPath.url(directory).path
        let current = makeSnapshot(entries: entries, now: now)
        var all = loadAll(from: url)
        all[key] = DirectoryRecord(baseline: current, latest: current)
        saveAll(all, to: url)
    }

    private static func makeSnapshot(entries: [FastSizeCalculator.ChildEntry], now: Date) -> DirectorySnapshot {
        var map: [String: Int64] = [:]
        var total: Int64 = 0
        for entry in entries where !entry.isMeasuring && entry.bytes > 0 {
            map[entry.name] = entry.bytes
            total += entry.bytes
        }
        return DirectorySnapshot(measuredAt: now, totalBytes: total, children: map)
    }

    private static func loadAll(from url: URL) -> [String: DirectoryRecord] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: DirectoryRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveAll(_ records: [String: DirectoryRecord], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Inline interactive Space Lens drill-down view embedded directly inside the 「空间」 workbench.
struct SpaceLensInlineView: View {
    @ObservedObject var store: SpaceLensStore
    @ObservedObject private var hover = HoverTracker()
    @State private var inspectedEntryID: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Breadcrumbs + Space Changes diff bar
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(store.breadcrumbs.enumerated()), id: \.element) { idx, url in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.ink3)
                            }
                            Button(SpaceLensStore.semanticTitle(for: url, home: store.rootHome)) {
                                store.navigate(to: url)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 13, weight: idx == store.breadcrumbs.count - 1 ? .semibold : .regular))
                            .foregroundStyle(idx == store.breadcrumbs.count - 1 ? Theme.ink : Theme.blue)
                        }
                    }
                }
                if !store.isLoading && !store.entries.isEmpty {
                    Button("设为对比基线") {
                        store.pinCurrentAsBaseline()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.ink3)
                    .help("记录当前目录各子项大小，后续重新统计时自动对比涨跌")
                }
            }

            if let diff = store.currentDiff, diff.hasNotableChange {
                let isGrowth = diff.totalDelta > 0
                let tint = isGrowth ? Theme.amber : Theme.green
                let totalStr = (isGrowth ? "+" : "−") + ByteFormat.string(abs(diff.totalDelta))
                HStack(spacing: 8) {
                    Image(systemName: isGrowth ? "chart.line.uptrend.xyaxis" : "chart.line.downtrend.xyaxis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                    Text("较 \(diff.baselineDate.formatted(.dateTime.month(.defaultDigits).day().hour().minute()))：总计 \(totalStr)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .monospacedDigit()
                    if !diff.topGrowers.isEmpty {
                        let summary = diff.topGrowers.map { "\($0.name) +\(ByteFormat.string($0.delta))" }.joined(separator: "、")
                        Text("（增长最多：\(summary)）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.08)))
            }

            if store.isLoading && store.entries.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在读取目录…").foregroundStyle(Theme.ink2)
                }
                .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
            } else if store.entries.isEmpty {
                Text("当前目录没有可统计的占用项。")
                    .foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
            } else {
                let total = max(store.totalBytes, 1)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(store.entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            InsetHairlineDivider(leading: 42)
                        }
                        let share = entry.isMeasuring ? 0.02 : min(max(Double(entry.bytes) / Double(total), 0.01), 1.0)
                        let badge = semanticBadge(for: entry)
                        let explanation = SpaceLensStore.explanation(for: entry, home: store.rootHome, policy: store.policy)
                        let delta = store.currentDiff?.childDeltas[entry.name]
                        let hovered = hover.id == entry.id
                        let inBasket = store.isInCollector(entry)
                        let canTrash = store.canOfferTrash(for: entry) && !entry.isMeasuring
                        HStack(spacing: 12) {
                            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                .foregroundStyle(entry.isDirectory ? Theme.blue : Theme.ink2)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(SpaceLensStore.semanticTitle(for: entry.url, home: store.rootHome))
                                        .font(.system(size: 13.5, weight: .medium))
                                        .lineLimit(1)
                                    if let badge {
                                        Text(badge.label)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(badge.tint)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(badge.tint.opacity(0.12)))
                                    }
                                    if let delta, abs(delta) >= SpaceLensHistory.DirectoryDiff.minDisplayDelta {
                                        let grew = delta > 0
                                        Text((grew ? "+" : "−") + ByteFormat.string(abs(delta)))
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(grew ? Theme.amber : Theme.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill((grew ? Theme.amber : Theme.green).opacity(0.12)))
                                            .monospacedDigit()
                                    }
                                    if entry.isDirectory {
                                        Text("›")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.ink3)
                                    }
                                    Spacer(minLength: 0)
                                }
                                GeometryReader { geo in
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(entry.isMeasuring ? Theme.fill(0.12) : Theme.blue.opacity(0.32))
                                        .frame(width: max(5, geo.size.width * share), height: 4)
                                }
                                .frame(height: 4)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if entry.isDirectory {
                                    store.navigate(to: entry.url)
                                } else {
                                    QuickLookPreviewController.shared.preview(entry.url)
                                }
                            }

                            HStack(spacing: 6) {
                                if let explanation {
                                    Button("用途与风险说明", systemImage: "info.circle") {
                                        inspectedEntryID = (inspectedEntryID == entry.id) ? nil : entry.id
                                    }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(inspectedEntryID == entry.id ? Theme.blue : Theme.ink2)
                                    .frame(width: 18, height: 18)
                                    .opacity(hovered || inspectedEntryID == entry.id ? 1 : 0)
                                    .allowsHitTesting(hovered || inspectedEntryID == entry.id)
                                    .help("查看此目录的用途与清理风险说明")
                                    .popover(isPresented: Binding(
                                        get: { inspectedEntryID == entry.id },
                                        set: { if !$0 && inspectedEntryID == entry.id { inspectedEntryID = nil } }
                                    )) {
                                        explanationPopover(explanation)
                                    }
                                }

                                Button("快速预览", systemImage: "eye") {
                                    QuickLookPreviewController.shared.preview(entry.url)
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.ink2)
                                .frame(width: 18, height: 18)
                                .opacity(hovered && !entry.isDirectory ? 1 : 0)
                                .allowsHitTesting(hovered && !entry.isDirectory)
                                .help("快速预览（Quick Look）")

                                Button("在访达中显示", systemImage: "folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.ink2)
                                .frame(width: 18, height: 18)
                                .opacity(hovered ? 1 : 0)
                                .allowsHitTesting(hovered)
                                .help("在访达中显示")

                                Button {
                                    store.toggleCollector(entry)
                                } label: {
                                    Text(inBasket ? "已选 ✓" : "+ 清单")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(inBasket ? Theme.blue : Theme.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(inBasket ? Theme.blue.opacity(0.16) : Theme.fill(0.08))
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(inBasket ? Theme.blue.opacity(0.4) : Theme.line)
                                        )
                                }
                                .buttonStyle(.plain)
                                .opacity(inBasket || (canTrash && hovered) ? 1 : 0)
                                .allowsHitTesting(inBasket || (canTrash && hovered))
                                .help(inBasket ? "从批量删除清单移除" : "加入批量删除清单，稍后统一移到废纸篓")

                                Button("移到废纸篓", systemImage: "trash") {
                                    store.pendingTrash = entry
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.amber)
                                .frame(width: 18, height: 18)
                                .opacity(canTrash && hovered ? 1 : 0)
                                .allowsHitTesting(canTrash && hovered)
                                .help("移到废纸篓")
                            }
                            .frame(width: 160, height: 22, alignment: .trailing)

                            Group {
                                if entry.isMeasuring {
                                    Text("统计中…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.ink3)
                                } else {
                                    Text(ByteFormat.string(entry.bytes))
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .monospacedDigit()
                                }
                            }
                            .frame(width: 80, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovered ? Theme.selection.opacity(0.45) : .clear))
                        .contentShape(Rectangle())
                        .onHover { hover.update(entry.id, inside: $0) }
                        .contextMenu {
                            if !entry.isDirectory {
                                Button("快速预览") { QuickLookPreviewController.shared.preview(entry.url) }
                            }
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                            if store.canOfferTrash(for: entry) {
                                Button("移到废纸篓…", role: .destructive) { store.pendingTrash = entry }
                            }
                        }
                    }
                }
                .frame(minHeight: 340, alignment: .top)
            }

            if !store.collector.isEmpty {
                HStack(spacing: 12) {
                    IconTile(symbol: "tray.full.fill", tint: Theme.blue, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("批量删除清单 · 已选 \(store.collector.count) 项")
                            .font(.system(size: 13.5, weight: .bold))
                            .monospacedDigit()
                        Text(store.collector.map(\.name).joined(separator: "、"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 10)
                    Button("清空") { store.clearCollector() }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                    Button("全部移到废纸篓（\(ByteFormat.string(store.collectorBytes))）") {
                        store.confirmCollectorTrash = true
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))
                }
                .padding(12)
                .glass(radius: 13)
            }

            if let message = store.message {
                Text(message).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(16)
        .appleGroupedCard(radius: 14)
        .background {
            Color.clear
                .alert("移到废纸篓", isPresented: Binding(
                    get: { store.pendingTrash != nil },
                    set: { if !$0 { store.pendingTrash = nil } }
                ), presenting: store.pendingTrash) { entry in
                    Button("取消", role: .cancel) {}
                    Button("移到废纸篓", role: .destructive) { store.trashConfirmed(entry) }
                } message: { entry in
                    Text("将把「\(entry.name)」（约 \(ByteFormat.string(entry.bytes))）移到废纸篓，可在访达中恢复。")
                }
        }
        .background {
            Color.clear
                .alert("批量移到废纸篓", isPresented: $store.confirmCollectorTrash) {
                    Button("取消", role: .cancel) {}
                    Button("移到废纸篓", role: .destructive) { store.trashCollectorConfirmed() }
                } message: {
                    Text("将把清单中的 \(store.collector.count) 项（约 \(ByteFormat.string(store.collectorBytes))）全部移到废纸篓，可在访达中恢复。")
                }
        }
    }

    private func explanationPopover(_ info: SpaceLensStore.EntryExplanation) -> some View {
        let safetyTint: Color = switch info.safety {
        case .safe: Theme.green
        case .caution: Theme.amber
        case .protect: Theme.ink2
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(info.title)
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 6)
                Text(info.safety.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(safetyTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(safetyTint.opacity(0.12)))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("存放内容").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
                Text(info.purpose).font(.system(size: 12)).foregroundStyle(Theme.ink)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("清理影响").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
                Text(info.impact).font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }

    private func semanticBadge(for entry: FastSizeCalculator.ChildEntry) -> (label: String, tint: Color)? {
        guard entry.isDirectory else { return nil }
        if store.policy.cacheDescription(for: entry.url, isDirectory: true) != nil {
            return ("可清理缓存", Theme.blue)
        }
        if entry.url.lastPathComponent.contains("xinWeChat") || entry.url.lastPathComponent.contains("WeWorkMac") {
            return ("聊天受保护", Theme.green)
        }
        if store.policy.isProtected(entry.url) {
            return ("受保护", Theme.ink3)
        }
        return nil
    }
}

struct SpaceLensSheet: View {
    @ObservedObject var store: SpaceLensStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: "square.grid.2x2", tint: Theme.blue, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("空间透视").font(.system(size: 19, weight: .bold))
                    Text("按实际占用排序，点文件夹逐层查看空间去向。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Button("完成") { store.isPresented = false }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))
            }

            // Breadcrumbs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(store.breadcrumbs.enumerated()), id: \.element) { idx, url in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.ink3)
                        }
                        Button(SpaceLensStore.semanticTitle(for: url, home: store.rootHome)) {
                            store.navigate(to: url)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: idx == store.breadcrumbs.count - 1 ? .semibold : .regular))
                        .foregroundStyle(idx == store.breadcrumbs.count - 1 ? Theme.ink : Theme.blue)
                    }
                }
            }

            if store.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在统计当前目录实际占用…").foregroundStyle(Theme.ink2)
                }
                .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
            } else if store.entries.isEmpty {
                Text("当前目录没有可统计的占用项。")
                    .foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
            } else {
                let total = max(store.totalBytes, 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(store.entries) { entry in
                            let share = min(max(Double(entry.bytes) / Double(total), 0.01), 1.0)
                            HStack(spacing: 10) {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                    .foregroundStyle(entry.isDirectory ? Theme.blue : Theme.ink2)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(SpaceLensStore.semanticTitle(for: entry.url, home: store.rootHome))
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Spacer()
                                        Text(ByteFormat.string(entry.bytes))
                                            .font(.system(size: 13, weight: .semibold))
                                            .monospacedDigit()
                                    }
                                    GeometryReader { geo in
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Theme.blue.opacity(0.28))
                                            .frame(width: max(6, geo.size.width * share), height: 5)
                                    }
                                    .frame(height: 5)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if entry.isDirectory { store.navigate(to: entry.url) }
                                }

                                Button("在访达中显示", systemImage: "folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.ink2)

                                if store.canOfferTrash(for: entry) {
                                    Button("移到废纸篓", systemImage: "trash") {
                                        store.pendingTrash = entry
                                    }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Theme.amber)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                        }
                    }
                }
                .frame(height: 320)
            }

            if let message = store.message {
                Text(message).font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(24)
        .frame(width: 720)
        .alert("移到废纸篓", isPresented: Binding(
            get: { store.pendingTrash != nil },
            set: { if !$0 { store.pendingTrash = nil } }
        ), presenting: store.pendingTrash) { entry in
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) { store.trashConfirmed(entry) }
        } message: { entry in
            Text("将把「\(entry.name)」（约 \(ByteFormat.string(entry.bytes))）移到废纸篓，可在访达中恢复。")
        }
    }

    private func explanationPopover(_ info: SpaceLensStore.EntryExplanation) -> some View {
        let safetyTint: Color = switch info.safety {
        case .safe: Theme.green
        case .caution: Theme.amber
        case .protect: Theme.ink2
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(info.title)
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 6)
                Text(info.safety.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(safetyTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(safetyTint.opacity(0.12)))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("存放内容").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
                Text(info.purpose).font(.system(size: 12)).foregroundStyle(Theme.ink)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("清理影响").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
                Text(info.impact).font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }

    private func semanticBadge(for entry: FastSizeCalculator.ChildEntry) -> (label: String, tint: Color)? {
        guard entry.isDirectory else { return nil }
        if store.policy.cacheDescription(for: entry.url, isDirectory: true) != nil {
            return ("可清理缓存", Theme.blue)
        }
        if entry.url.lastPathComponent.contains("xinWeChat") || entry.url.lastPathComponent.contains("WeWorkMac") {
            return ("聊天受保护", Theme.green)
        }
        if store.policy.isProtected(entry.url) {
            return ("受保护", Theme.ink3)
        }
        return nil
    }
}
