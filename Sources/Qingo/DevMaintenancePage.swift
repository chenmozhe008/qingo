import AppKit
import SwiftUI

/// Dedicated 「开发与 AI 工具」 hub unifying:
/// 1) AI Coding & Local LLM Models (Cursor, Claude Code, Codex, WorkBuddy, Ollama, LM Studio, HuggingFace)
/// 2) Code Project Build Artifacts (~/Coding `.build`, `target`, `DerivedData`, `.next/cache`, etc.)
/// 3) Package Managers & Simulators (Homebrew, pnpm, uv, Docker, Xcode Simulators)
struct DevMaintenancePage: View {
    @ObservedObject var store: ScanStore
    @ObservedObject private var storageTools: StorageToolsStore
    @State private var selectedAIHiddenIDs: Set<URL> = []
    @State private var confirmTrashAIHidden = false
    @State private var appCategoryFilter: AppSpaceCategory = .all
    @State private var expandedHistoryBuckets: Set<String> = []
    @State private var expandedExtraBuckets: Set<String> = []
    @State private var installedEditorIDs: Set<String> = []

    enum AppSpaceCategory: String, CaseIterable, Identifiable {
        case all = "全部软件"
        case media = "影音设计"
        case social = "社交办公"
        case dev = "效率与开发"

        var id: Self { self }
    }

    init(store: ScanStore) {
        self.store = store
        self.storageTools = store.storageTools
    }

    private struct AIBucket: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let category: AppSpaceCategory
        let app: CreativeApp?
        let chatUsage: ChatAppUsage?
        let symbol: String
        let tint: Color
        let cleanable: [ScanItem]
        let deepFindings: [AIHiddenSpaceScanner.Finding]
        let readOnly: [ScanItem]

        var isEditor: Bool { EditorAppSpace.ids.contains(id) }
        let editorRows: [EditorAppSpace.Row]

        var cleanableBytes: Int64 { ScanStore.cleanupSum(cleanable) }
        var deepBytes: Int64 { deepFindings.reduce(0) { $0 + $1.bytes } }
        var readOnlyBytes: Int64 { readOnly.reduce(0) { $0 + $1.bytes } }
        var chatBytes: Int64 { chatUsage?.bytes ?? 0 }
        var totalBytes: Int64 {
            if isEditor { return cleanableBytes + EditorAppSpace.occupiedBytes(editorRows) }
            return cleanableBytes + max(deepBytes, 0) + readOnlyBytes + chatBytes
        }
    }

    private var aiBuckets: [AIBucket] {
        let groups: Set<CreativeApp.Group> = [.aiCode, .aiChat, .aiCreate, .localModel, .video, .design]
        var scanMap: [String: (app: CreativeApp, cleanable: [ScanItem], readOnly: [ScanItem])] = [:]
        for item in store.shownItems {
            guard let app = CreativeApp.of(item), groups.contains(app.group) else { continue }
            var current = scanMap[app.id] ?? (app, [], [])
            if item.kind == .cache && item.canTrash && !CreativeApp.isReviewCache(item.url) {
                current.cleanable.append(item)
            } else {
                current.readOnly.append(item)
            }
            scanMap[app.id] = current
        }

        // Group deep findings (orphan logs, stale sessions, per-model weights, video render caches, stale updaters) by toolID
        var deepMap: [String: [AIHiddenSpaceScanner.Finding]] = [:]
        for finding in store.aiHiddenReport?.findings ?? [] {
            deepMap[finding.toolID, default: []].append(finding)
        }

        let appByID = Dictionary(uniqueKeysWithValues: CreativeApp.allCases.map { ($0.id, $0) })
        let allIDs = Set(scanMap.keys).union(deepMap.keys).union(installedEditorIDs)

        var buckets: [AIBucket] = allIDs.compactMap { id -> AIBucket? in
            let scanned = scanMap[id]
            let findings = (deepMap[id] ?? []).sorted { $0.bytes > $1.bytes }
            let app = scanned?.app ?? appByID[id]
            let title = app?.title ?? findings.first?.toolName ?? id
            let category: AppSpaceCategory = {
                if let app {
                    switch app.group {
                    case .video, .design: return .media
                    case .aiCode, .aiChat, .aiCreate, .localModel: return .dev
                    }
                }
                switch id {
                case "fcp", "resolve": return .media
                case "telegram", "gdrive": return .social
                default: return .dev
                }
            }()
            let subtitle: String = {
                if EditorAppSpace.ids.contains(id) { return "影音剪辑 · 项目与素材受保护" }
                if let app {
                    switch app.group {
                    case .video: return "影音剪辑 · 缓存与工程已分开"
                    case .design: return "视觉设计 · 缓存与工程已分开"
                    case .aiCode, .aiChat, .aiCreate, .localModel: return "效率与开发 · 缓存与历史已分开"
                    }
                }
                switch id {
                case "playwright": return "自动化测试浏览器"
                case "updater": return "超 7 天未安装的应用更新包"
                case "telegram": return "社交沟通 · 云端媒体缓存"
                case "gdrive": return "云盘离线缓存"
                default: return "应用深度缓存"
                }
            }()
            let symbol: String = {
                if let app { return app.group.symbol }
                switch id {
                case "playwright": return "globe"
                case "updater": return "arrow.down.circle.fill"
                case "telegram": return "paperplane.fill"
                case "gdrive": return "externaldrive.badge.icloud"
                case "fcp", "resolve": return "film.stack.fill"
                default: return "app.fill"
                }
            }()
            let tint: Color = {
                switch id {
                case "playwright": return Theme.cyan
                case "updater": return Theme.amber
                case "telegram": return Theme.blue
                case "gdrive": return Theme.green
                case "fcp", "resolve": return Theme.pink
                default: return Theme.indigo
                }
            }()
            let bucket = AIBucket(
                id: id,
                title: title,
                subtitle: subtitle,
                category: category,
                app: app,
                chatUsage: nil,
                symbol: symbol,
                tint: tint,
                cleanable: scanned?.cleanable ?? [],
                deepFindings: findings,
                readOnly: scanned?.readOnly ?? [],
                editorRows: EditorAppSpace.ids.contains(id)
                    ? EditorAppSpace.rows(items: scanned?.readOnly ?? [], findings: findings) : []
            )
            return bucket.totalBytes > 0 || installedEditorIDs.contains(id) ? bucket : nil
        }

        // Unify consumer social/chat apps (WeChat, Feishu, WeCom, etc.) into the same per-app view
        for chat in store.result?.chatApps ?? [] where (chat.bytes ?? 0) > 0 {
            buckets.append(AIBucket(
                id: "chat:\(chat.id)",
                title: chat.name,
                subtitle: "社交沟通 · 聊天记录受保护，可在软件内瘦身",
                category: .social,
                app: nil,
                chatUsage: chat,
                symbol: "bubble.left.and.bubble.right.fill",
                tint: Theme.green,
                cleanable: [],
                deepFindings: [],
                readOnly: [],
                editorRows: []
            ))
        }

        return buckets.sorted { $0.totalBytes > $1.totalBytes }
    }

    private var availableCategories: [AppSpaceCategory] {
        let present = Set(aiBuckets.map(\.category))
        return AppSpaceCategory.allCases.filter { $0 == .all || present.contains($0) }
    }

    private var filteredBuckets: [AIBucket] {
        if store.devMaintenanceFocusUpdaterOnly {
            return aiBuckets.filter { $0.id == "updater" }
        }
        guard appCategoryFilter != .all else { return aiBuckets }
        return aiBuckets.filter { $0.category == appCategoryFilter }
    }

    private var selectedAICleanable: [ScanItem] {
        aiBuckets.flatMap(\.cleanable).filter { store.isPicked($0.id) }
    }

    private var selectedDeepFindings: [AIHiddenSpaceScanner.Finding] {
        (store.aiHiddenReport?.findings ?? []).filter { !$0.reviewOnly && selectedAIHiddenIDs.contains($0.id) }
    }

    private var subtitleText: String {
        switch store.devMaintenanceTab {
        case .ai:
            "按软件查看已识别的本机数据。可清理的缓存可勾选；工程、素材和受保护的数据仅显示占用。"
        case .projects:
            "在「\(ToolText.short(store.dev.root))」中查找可安全清理的项目构建产物，源代码与依赖配置保持不动。"
        case .cli:
            "仅针对本机已安装的开发包管理器、Xcode 旧模拟器与 Docker 提供官方安全清理命令。"
        }
    }

    var body: some View {
        let probes = storageTools.cliProbes
        let ordered = probes.map(\.id).filter { storageTools.selectedCLIAdapters.contains($0) }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    IconTile(symbol: store.devMaintenanceTab == .ai ? "square.stack.3d.up.fill" : "hammer.fill",
                             tint: store.devMaintenanceTab == .ai ? Theme.blue : Theme.amber,
                             size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.devMaintenanceTab == .ai ? "应用空间清理" : "系统与专业工具").font(.system(size: 21, weight: .bold))
                        Text(subtitleText)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    headerActions(ordered: ordered)
                }

                subTabBar

                if store.devMaintenanceTab == .cli || store.isCleaning {
                    statusBanner
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 20)
            .padding(.bottom, 12)

            switch store.devMaintenanceTab {
            case .ai:
                aiToolsView
            case .projects:
                DevProjectsView(store: store.dev, appearance: store.appearance, embedded: true)
            case .cli:
                cliToolsView
            }
        }
        .background {
            Color.clear
                .alert(storageTools.confirmation?.action ?? "", isPresented: Binding(
                    get: { storageTools.confirmation != nil },
                    set: { if !$0 { storageTools.confirmation = nil } }
                ), presenting: storageTools.confirmation) { operation in
                    Button("取消", role: .cancel) {}
                    Button(operation.action, role: .destructive) { storageTools.confirm(operation) }
                } message: { operation in
                    Text(operation.detail)
                }
        }
    }

    @ViewBuilder
    private func headerActions(ordered: [CLICleanerAdapters.AdapterID]) -> some View {
        switch store.devMaintenanceTab {
        case .ai:
            let bytes = ScanStore.cleanupSum(selectedAICleanable)
            if bytes > 0 {
                Button {
                    store.reviewCleanup(only: Set(selectedAICleanable.map(\.id)))
                } label: {
                    if store.isCleaning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("正在清理…")
                        }
                    } else {
                        Text("释放已选缓存 \(ByteFormat.string(bytes))")
                    }
                }
                .buttonStyle(HeroButtonStyle())
                .disabled(store.isCleaning)
            } else {
                Button("全盘深度体检") { store.scanOverview() }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))
                    .disabled(store.isScanning || store.isCleaning)
            }
        case .projects:
            Button("更换文件夹…") { store.dev.chooseRoot() }
                .buttonStyle(ToolbarButtonStyle(tinted: false))
                .disabled(store.dev.isScanning || store.dev.isCleaning)
            Button { store.dev.scan() } label: {
                Label(store.dev.result == nil ? "开始扫描" : "重新扫描", systemImage: "arrow.clockwise")
            }
            .buttonStyle(ToolbarButtonStyle(tinted: true))
            .disabled(store.dev.isScanning || store.dev.isCleaning)
        case .cli:
            Button {
                storageTools.confirmation = .cliBatch(ordered)
            } label: {
                if storageTools.activity != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.white)
                        Text("正在清理…")
                    }
                } else {
                    Text(ordered.isEmpty ? "请先勾选工具" : "开始清理（\(ordered.count) 项）")
                }
            }
            .buttonStyle(HeroButtonStyle())
            .disabled(ordered.isEmpty || storageTools.activity != nil)
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            ForEach(DevMaintenanceTab.allCases) { tab in
                let active = store.devMaintenanceTab == tab
                Button {
                    store.devMaintenanceTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(active ? Theme.raised : .clear)
                                .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 2, y: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill(0.06)))
    }

    // MARK: - Tab 1: AI Coding, Video Render Caches & Local LLM Models (Unified Per-App Cards)

    private var aiToolsView: some View {
        let pickedCaches = selectedAICleanable
        let pickedDeep = selectedDeepFindings
        let totalPickedCount = pickedCaches.count + pickedDeep.count
        let totalPickedBytes = ScanStore.cleanupSum(pickedCaches) + pickedDeep.reduce(Int64(0)) { $0 + $1.bytes }

        return ZStack(alignment: .bottom) {
            ScrollView {
                GlassGroup {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            if store.devMaintenanceFocusUpdaterOnly {
                                Button {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        store.devMaintenanceFocusUpdaterOnly = false
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("仅查看：过期更新包")
                                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                                    }
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Theme.cyan))
                                }
                                .buttonStyle(.plain)
                                .help("点击返回全部软件")
                            }
                            if availableCategories.count > 2 {
                                ForEach(availableCategories) { category in
                                    let active = !store.devMaintenanceFocusUpdaterOnly && appCategoryFilter == category
                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            store.devMaintenanceFocusUpdaterOnly = false
                                            appCategoryFilter = category
                                        }
                                    } label: {
                                        Text(category.rawValue)
                                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                            .foregroundStyle(active ? .white : Theme.ink2)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(
                                                Capsule()
                                                    .fill(active ? Theme.blue : Theme.fill(0.06))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer()
                            Button {
                                store.refreshAIHiddenSpace()
                            } label: {
                                if store.isScanningAIHidden {
                                    HStack(spacing: 5) {
                                        ProgressView().controlSize(.small)
                                        Text("刷新中…")
                                    }
                                } else {
                                    Label("刷新缓存", systemImage: "arrow.clockwise")
                                }
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: false))
                            .disabled(store.isScanningAIHidden || store.isCleaningAIHidden)
                        }

                        if filteredBuckets.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: store.devMaintenanceFocusUpdaterOnly ? "checkmark.seal.fill" : "square.stack.3d.up")
                                    .font(.system(size: 28))
                                    .foregroundStyle(store.devMaintenanceFocusUpdaterOnly ? Theme.green : Theme.ink3)
                                Text(store.devMaintenanceFocusUpdaterOnly ? "当前没有独立的过期更新包" : "尚未扫描到应用缓存或深度空间占用")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(store.devMaintenanceFocusUpdaterOnly
                                     ? "点击下方按钮返回全部软件视图。"
                                     : "点击左侧「深度体检」执行全盘扫描，即可按软件查看微信、剪映、达芬奇、Adobe 及开发工具的缓存与空间占用。")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.ink2)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 520)
                                if store.devMaintenanceFocusUpdaterOnly {
                                    Button("显示全部软件") {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            store.devMaintenanceFocusUpdaterOnly = false
                                        }
                                    }
                                    .buttonStyle(ToolbarButtonStyle(tinted: true))
                                    .padding(.top, 4)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                            .glass(radius: 16)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 14, alignment: .top)], spacing: 14) {
                                ForEach(filteredBuckets) { bucket in
                                    aiBucketCard(bucket)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.top, 6)
                    .padding(.bottom, totalPickedCount > 0 ? 86 : 28)
                }
            }

            // DaisyDisk-style Floating Collector Bar when items are checked
            if totalPickedCount > 0 {
                HStack(spacing: 14) {
                    IconTile(symbol: "tray.full.fill", tint: Theme.blue, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("收集篮已选 \(totalPickedCount) 项")
                            .font(.system(size: 13, weight: .bold))
                        Text("预计释放 \(ByteFormat.string(totalPickedBytes))（移至废纸篓，随时可恢复）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("取消选择") {
                        selectedAIHiddenIDs.removeAll()
                        for item in pickedCaches { store.setCleanupSelected(item, selected: false) }
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: false))

                    Button("移到废纸篓（\(ByteFormat.string(totalPickedBytes))）") {
                        confirmTrashAIHidden = true
                    }
                    .buttonStyle(HeroButtonStyle())
                    .disabled(store.isCleaning || store.isCleaningAIHidden)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.blue.opacity(0.24), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
                .padding(.horizontal, 30)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: totalPickedCount > 0)
        .onAppear {
            if !AppHome.isDemo {
                installedEditorIDs = EditorAppSpace.installedIDs {
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
                }
            }
            store.refreshAIHiddenSpaceIfNeeded()
        }
        .onChange(of: EditorAppSpace.finalCutLibraries(from: store.shownItems)) {
            store.refreshAIHiddenSpaceIfNeeded()
        }
        .alert("将收集篮中的 \(totalPickedCount) 项移到废纸篓", isPresented: $confirmTrashAIHidden) {
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) {
                if !pickedDeep.isEmpty {
                    selectedAIHiddenIDs.removeAll()
                    store.trashAIHiddenFindings(pickedDeep)
                }
                if !pickedCaches.isEmpty {
                    store.reviewCleanup(only: Set(pickedCaches.map(\.id)))
                }
            }
        } message: {
            Text("将把 \(totalPickedCount) 项（约 \(ByteFormat.string(totalPickedBytes))）移到废纸篓，进行中项目的 memory、草稿工程与原始素材不会被修改。")
        }
    }

    private func aiBucketCard(_ bucket: AIBucket) -> some View {
        let bundleIcon: NSImage? = {
            if let chat = bucket.chatUsage,
               let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chat.id) {
                return NSWorkspace.shared.icon(forFile: appURL.path)
            }
            return bucket.app.flatMap { app in
                (app.iconApp.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                 ?? app.apps.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first)
                    .map { NSWorkspace.shared.icon(forFile: $0.path) }
            }
        }()
        let fallbackIcon = (bucket.cleanable.first ?? bucket.readOnly.first).flatMap { ItemPresentation.info(for: $0).icon }
        let icon = bundleIcon ?? fallbackIcon

        let historyFindings = bucket.deepFindings.filter { $0.tier == .staleSessionOrMedia }
        let actionableDeep = bucket.deepFindings.filter { $0.tier != .staleSessionOrMedia && $0.tier != .videoRenderCache }
        let isHistoryExpanded = expandedHistoryBuckets.contains(bucket.id)
        let isExtraExpanded = expandedExtraBuckets.contains(bucket.id)
        let visibleActionable = isExtraExpanded ? actionableDeep : Array(actionableDeep.prefix(3))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 30, height: 30)
                } else {
                    IconTile(symbol: bucket.symbol, tint: bucket.tint, size: 30)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket.title).font(.system(size: 14.5, weight: .bold))
                    Text(bucket.subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                Text(bucket.totalBytes > 0 ? ByteFormat.string(bucket.totalBytes) : "—")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }

            // 0) Social chat app breakdown (WeChat / Feishu / WeCom)
            if let chat = bucket.chatUsage {
                VStack(alignment: .leading, spacing: 8) {
                    if let parts = chat.parts, !parts.isEmpty {
                        VStack(spacing: 5) {
                            ForEach(parts.prefix(3)) { part in
                                let partName: String = switch part.kind {
                                case .cache: "应用临时缓存"
                                case .media: "图片、视频与接收文件"
                                case .records: "聊天记录数据库"
                                case .drive: "同步云盘文件"
                                case .other: "其他应用数据"
                                }
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill").font(.system(size: 10.5)).foregroundStyle(Theme.ink3)
                                    Text(partName).font(.system(size: 12)).foregroundStyle(Theme.ink2)
                                    Spacer()
                                    Text("约 \(ByteFormat.string(part.bytes))")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.ink2)
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill(0.03)))
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.ink3)
                            Text("聊天记录与媒体文件（小清不直接删除）")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.ink2)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.03)))
                    }

                    HStack {
                        Text("建议在软件「设置 → 储存空间」中按对话清理")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink3)
                        Spacer()
                        Button("打开 \(chat.name)") {
                            store.openApp(bundleID: chat.id)
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                    }
                }
            }

            // 1) Outer regenerable caches
            if !bucket.cleanable.isEmpty {
                VStack(spacing: 6) {
                    ForEach(bucket.cleanable) { item in
                        let picked = store.isPicked(item.id)
                        HStack(spacing: 8) {
                            ToolCheckbox(on: picked)
                            Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Spacer()
                            Text(ByteFormat.string(item.cleanupBytes))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.blue)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.05)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !store.isCleaning { store.toggleSelection(item) }
                        }
                    }
                }
            }

            // 2) Actionable deep reclaimable items (orphan logs, render caches, models, stale updaters)
            if !actionableDeep.isEmpty {
                VStack(spacing: 6) {
                    ForEach(visibleActionable) { item in
                        deepFindingRow(item)
                    }
                    if actionableDeep.count > 3 {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if isExtraExpanded { expandedExtraBuckets.remove(bucket.id) }
                                else { expandedExtraBuckets.insert(bucket.id) }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(isExtraExpanded ? "收起其余 \(actionableDeep.count - 3) 项" : "展开其余 \(actionableDeep.count - 3) 项")
                                Image(systemName: isExtraExpanded ? "chevron.up" : "chevron.down")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.blue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill(0.04)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 2b) Personal history / chat sessions (e.g. Codex monthly sessions): collapsed by default into 1 compact row
            if !historyFindings.isEmpty {
                let historyBytes = historyFindings.reduce(Int64(0)) { $0 + $1.bytes }
                let pickedHistoryCount = historyFindings.filter { selectedAIHiddenIDs.contains($0.id) }.count
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("历史对话记录（\(historyFindings.count) 项）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(pickedHistoryCount > 0 ? "已选 \(pickedHistoryCount) 项" : "个人数据 · 默认不选")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(pickedHistoryCount > 0 ? Theme.blue : Theme.amber)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill((pickedHistoryCount > 0 ? Theme.blue : Theme.amber).opacity(0.14)))
                            }
                            Text("删后无法在软件内回溯旧对话；点开可按需勾选或定位（移至废纸篓可恢复）。")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.ink2)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 6)
                        Text(ByteFormat.string(historyBytes))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Theme.amber)
                            .monospacedDigit()
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                if isHistoryExpanded { expandedHistoryBuckets.remove(bucket.id) }
                                else { expandedHistoryBuckets.insert(bucket.id) }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(isHistoryExpanded ? "收起" : "展开查看")
                                Image(systemName: isHistoryExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.raised))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.amber.opacity(0.08)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Theme.amber.opacity(0.22), lineWidth: 1)
                    )

                    if isHistoryExpanded {
                        VStack(spacing: 5) {
                            ForEach(historyFindings) { item in
                                deepFindingRow(item)
                            }
                        }
                        .padding(.leading, 8)
                    }
                }
            }

            // 3) Protected read-only data
            if bucket.isEditor {
                let rows = bucket.editorRows
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(rows.prefix(3)) { row in
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill").font(.system(size: 11))
                            Text(row.title).lineLimit(1)
                            Spacer()
                            let included = EditorAppSpace.isIncludedInLibrary(row, rows: rows)
                            Text((included ? "已计入资源库 · " : "") + ByteFormat.string(row.bytes))
                                .monospacedDigit()
                            Button("在访达中显示", systemImage: "folder") {
                                store.revealInFinder(row.url)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.03)))
                        .help(row.url.path)
                    }
                    if rows.count > 3 {
                        Text("另有 \(rows.count - 3) 项已计入占用。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink3)
                    }
                    if !rows.contains(where: \.isMedia) {
                        Text(store.isScanningAIHidden || store.aiHiddenReport == nil
                             ? "正在核对渲染缓存…"
                             : "本次扫描未发现需单独列出的渲染缓存。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink3)
                    }
                }
            } else if !bucket.readOnly.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(bucket.readOnly.prefix(3)) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.ink3)
                            Text(item.name).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1)
                            Spacer()
                            Text(ByteFormat.string(item.bytes))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.ink2)
                                .monospacedDigit()
                            Button("在访达中显示", systemImage: "folder") {
                                store.revealInFinder(item.url)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.ink3)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill(0.03)))
                        .help(item.url.path)
                    }
                    if bucket.readOnly.count > 3 {
                        Text("其余 \(bucket.readOnly.count - 3) 项请点上方文件夹图标在访达查看")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.ink3)
                            .padding(.horizontal, 4)
                    }
                }
            }

            Spacer(minLength: 0)

            if let how = bucket.app?.cleanHow {
                Text(how)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass(radius: 16)
    }

    private func deepFindingRow(_ item: AIHiddenSpaceScanner.Finding) -> some View {
        let isOn = selectedAIHiddenIDs.contains(item.id)
        let tierColor: Color = switch item.tier {
        case .orphanProjectLog: Theme.amber
        case .staleSessionOrMedia: Theme.amber
        case .localModel: Theme.violet
        case .videoRenderCache: Theme.pink
        case .staleUpdaterOrCloud: Theme.cyan
        }
        return HStack(spacing: 8) {
            if item.reviewOnly {
                Image(systemName: "lock.fill").foregroundStyle(Theme.ink3).help("仅显示占用，请在原应用中处理")
            } else {
            Button {
                if isOn { selectedAIHiddenIDs.remove(item.id) }
                else { selectedAIHiddenIDs.insert(item.id) }
            } label: {
                ToolCheckbox(on: isOn, amber: true)
                    .padding(2)
            }
            .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if let days = item.daysSinceModified, days >= 7 {
                        Text("\(days)天前")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.ink3)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.fill(0.07)))
                    }
                }
                Text(item.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(ByteFormat.string(item.bytes))
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(tierColor)
                .monospacedDigit()
            Button("在访达中显示", systemImage: "folder") {
                store.revealInFinder(item.url)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink3)
            .help(ToolText.short(item.url))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tierColor.opacity(0.06)))
    }

    // MARK: - Tab 3: Package Managers & Xcode Simulators

    @ViewBuilder
    private var statusBanner: some View {
        if store.isCleaning {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("正在清理（\(store.cleanedCount)/\(max(store.cleaningTotalCount, 1))）：\(store.cleaningCurrentItem.isEmpty ? "请稍候…" : store.cleaningCurrentItem)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 10)
                ScanProgressBar(fraction: store.cleaningTotalCount > 0 ? max(0.06, Double(store.cleanedCount) / Double(store.cleaningTotalCount)) : nil,
                                fill: Theme.accent, glow: Theme.cyan)
                    .frame(width: 120, height: 5)
            }
            .padding(12)
            .glass(radius: 12)
        } else if let activeText = storageTools.activity {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(activeText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.blue)
                Spacer(minLength: 10)
                ScanProgressBar(fraction: nil, fill: Theme.accent, glow: Theme.cyan)
                    .frame(width: 120, height: 5)
            }
            .padding(12)
            .glass(radius: 12)
        } else if let msg = storageTools.message {
            let isWarning = msg.contains("失败") || msg.contains("未能") || msg.contains("跳过") || msg.contains("未成功") || msg.contains("未移除")
            HStack(spacing: 10) {
                Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isWarning ? Theme.amber : Theme.green)
                Text(msg).font(.system(size: 13, weight: .medium))
                Spacer()
                Button { storageTools.clearMessage() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink3)
            }
            .padding(12)
            .glass(radius: 12)
        }
    }

    private var cliToolsView: some View {
        let probes = storageTools.cliProbes
        return ScrollView {
            GlassGroup {
                VStack(alignment: .leading, spacing: 18) {
                    if storageTools.isProbingCLI {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在检测本机已安装的开发工具…").font(.system(size: 13)).foregroundStyle(Theme.ink2)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glass(radius: 14)
                    } else if probes.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "terminal").font(.system(size: 26)).foregroundStyle(Theme.ink3)
                            Text("暂未发现可清理的开发工具缓存").font(.system(size: 14.5, weight: .semibold))
                            Button("重新检测") { storageTools.refreshCLIAdapters() }
                                .buttonStyle(ToolbarButtonStyle(tinted: true))
                        }
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .glass(radius: 16)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)], spacing: 14) {
                            ForEach(probes) { probe in
                                cliAdapterCard(probe)
                            }
                        }
                    }
                }
                .padding(.horizontal, 30)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .onAppear {
            if storageTools.cliProbes.isEmpty && !storageTools.isProbingCLI {
                storageTools.refreshCLIAdapters()
            }
        }
    }

    private func cliAdapterCard(_ probe: CLICleanerAdapters.ProbeResult) -> some View {
        let picked = storageTools.selectedCLIAdapters.contains(probe.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconTile(symbol: probe.id.symbol, tint: picked ? Theme.blue : Theme.ink3, size: 26)
                Text(probe.id.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .lineLimit(1)
                Spacer()
                ToolCheckbox(on: picked)
            }
            Text(probe.estimatedBytes.map(ByteFormat.string) ?? "可安全清理")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(picked ? Theme.blue : Theme.ink)
                .monospacedDigit()
            Text(probe.summary)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink2)
                .lineLimit(2, reservesSpace: true)
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(picked ? Theme.blue.opacity(0.08) : .clear)
        )
        .glass(radius: 15)
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(picked ? Theme.blue.opacity(0.5) : .clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onTapGesture {
            if storageTools.activity == nil {
                storageTools.toggleCLIAdapter(probe.id)
            }
        }
    }
}
