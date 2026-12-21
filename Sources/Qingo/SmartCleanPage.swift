import AppKit
import SwiftUI

/// Primary scan & cleanup stage serving both 「快速清理」 (.quick) and 「深度体检」 (.deep).
struct SmartCleanPage: View {
    enum StageMode {
        case quick
        case deep
    }

    @ObservedObject var store: ScanStore
    var mode: StageMode = .quick

    var body: some View {
        if store.isScanning {
            SmartScanningView(store: store)
        } else if store.isCleaning {
            SmartCleaningView(store: store)
        } else if store.showingSmartCleanDetail, let result = store.result {
            UnifiedCleanListView(store: store, result: result)
        } else if mode == .deep {
            if let result = store.result, !result.isQuickScan {
                SmartCleanHomeView(store: store, result: result)
            } else {
                DeepCheckReadyView(store: store)
            }
        } else if let result = store.result, result.isQuickScan {
            SmartCleanHomeView(store: store, result: result)
        } else {
            SmartCleanEmptyView(store: store)
        }
    }
}

// MARK: - 1. Scanning View (Dual-Column Ring + Live Discovery Feed)

struct SmartScanningView: View {
    @ObservedObject var store: ScanStore

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 740
            let cacheBytes = store.liveCacheBytes
            let creativeBytes = store.liveCreativeBytes
            let largeBytes = store.liveLargeBytes
            let totalLive = cacheBytes + creativeBytes + largeBytes
            let ringSize: CGFloat = compact ? 208 : 268

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Label(store.progress.stage ?? store.scanningTitle, systemImage: "sparkles")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Theme.blue)
                        Spacer()
                        Text(calmPlaceLabel(store.progress.currentFolder))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink3)
                            .lineLimit(1)
                    }

                    if compact {
                        VStack(spacing: 22) {
                            scanningLeft(ringSize: ringSize, totalLive: totalLive)
                            scanningRight
                        }
                    } else {
                        HStack(alignment: .center, spacing: 36) {
                            scanningLeft(ringSize: ringSize, totalLive: totalLive)
                                .frame(width: 320)
                            scanningRight
                                .frame(maxWidth: .infinity)
                        }
                        .frame(maxWidth: 1020)
                    }
                }
                .frame(maxWidth: 1020)
                .padding(.horizontal, compact ? 24 : 38)
                .padding(.top, 24)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private func scanningLeft(ringSize: CGFloat, totalLive: Int64) -> some View {
        VStack(spacing: 0) {
            ZStack {
                ScanningRing()
                    .frame(width: ringSize, height: ringSize)
                VStack(spacing: 4) {
                    if totalLive > 0 {
                        Text("已发现可释放空间")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.blue)
                        Text(ByteFormat.string(totalLive))
                            .font(.system(size: ringSize < 220 ? 26 : 33, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("已检查 \(store.progress.scannedCount.formatted()) 项")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                    } else {
                        Text(store.progress.scannedCount.formatted())
                            .font(.system(size: ringSize < 220 ? 26 : 33, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("已检查项目")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink2)
                    }
                }
            }

            Text(store.scanningTitle)
                .font(.system(size: 18, weight: .bold))
                .padding(.top, 16)

            Text("扫描过程不会修改任何文件")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink2)
                .padding(.top, 6)

            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                ScanProgressBar(fraction: store.estimatedProgress, fill: Theme.accent, glow: Theme.cyan)
                    .frame(width: 260, height: 6)
            }
            .padding(.top, 14)

            Button { store.cancelScan() } label: {
                Label("停止扫描", systemImage: "stop.circle.fill")
            }
            .buttonStyle(ToolbarButtonStyle(tinted: true))
            .keyboardShortcut(.cancelAction)
            .padding(.top, 20)
        }
    }

    private var scanningRight: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Card 1: Multi-module live checklist (always structured and full!)
            VStack(alignment: .leading, spacing: 8) {
                Text("体检模块实时进度")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                    .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    ForEach(Array(store.scanModules.enumerated()), id: \.element.id) { idx, module in
                        if idx > 0 { InsetHairlineDivider(leading: 48) }
                        moduleRow(module)
                    }
                }
                .appleGroupedCard(radius: 16)
            }

            // Card 2: Compact recent discoveries (no oversized empty void)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("实时发现的大项（≥ 5 MB）")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.ink2)
                    Spacer()
                    if store.liveNotableCount > 0 {
                        Text("已命中 \(store.liveNotableCount) 项")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.ink3)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    if store.liveRecentItems.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkle.magnifyingglass")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.ink3)
                            Text("正在检索大体积缓存、工程构建与安装包…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.ink2)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 58)
                    } else {
                        ForEach(Array(store.liveRecentItems.prefix(4).enumerated()), id: \.element.id) { index, item in
                            if index > 0 { InsetHairlineDivider(leading: 52) }
                            liveFeedRow(item)
                        }
                    }
                }
                .appleGroupedCard(radius: 14)
            }
        }
    }

    private func moduleRow(_ module: ScanModuleProgress) -> some View {
        HStack(spacing: 12) {
            Group {
                switch module.status {
                case .waiting:
                    Image(systemName: "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink3.opacity(0.6))
                case .running:
                    ProgressView().controlSize(.small)
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.green)
                }
            }
            .frame(width: 20, height: 20)

            IconTile(symbol: module.symbol, tint: moduleTint(module), size: 24)

            Text(module.title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isWaiting(module.status) ? Theme.ink2 : Theme.ink)
                .lineLimit(1)

            Spacer(minLength: 10)

            switch module.status {
            case .waiting:
                Text("等待检查")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink3)
            case .running(let detail):
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.blue)
                    .lineLimit(1)
            case .done(let summary, let accent):
                Text(summary)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent ? Theme.blue : Theme.ink2)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func isWaiting(_ status: ScanModuleProgress.Status) -> Bool {
        if case .waiting = status { return true }
        return false
    }

    private func moduleTint(_ module: ScanModuleProgress) -> Color {
        switch module.status {
        case .waiting: Theme.slate
        case .running: Theme.blue
        case .done(_, let accent): accent ? Theme.blue : Theme.green
        }
    }

    private func liveFeedRow(_ item: ScanItem) -> some View {
        let info = ItemPresentation.info(for: item)
        let tag: (String, Color) = switch item.kind {
        case .cache: ("应用缓存", Theme.blue)
        case .review: ("应用数据", Theme.indigo)
        case .largeFile, .project, .folder: ("大文件", Theme.amber)
        }
        return HStack(spacing: 12) {
            if let icon = info.icon {
                Image(nsImage: icon).resizable().frame(width: 28, height: 28)
            } else {
                IconTile(symbol: info.symbol, tint: tag.1, size: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(item.note).font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            ToolTag(text: tag.0, tint: tag.1)
            Text(ByteFormat.string(item.bytes))
                .font(.system(size: 13.5, weight: .bold))
                .monospacedDigit()
                .frame(minWidth: 68, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func liveSummaryTile(title: String, bytes: Int64, color: Color, placeholder: String = "扫描中…") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            Text(bytes > 0 ? ByteFormat.string(bytes) : placeholder)
                .font(.system(size: bytes > 0 ? 18 : 15, weight: bytes > 0 ? .bold : .medium, design: .rounded))
                .foregroundStyle(bytes > 0 ? color : Theme.ink3)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glass(radius: 14)
    }

    private func calmPlaceLabel(_ rawPath: String) -> String {
        guard !rawPath.isEmpty else { return "准备就绪" }
        let short = ToolText.short(URL(fileURLWithPath: rawPath))
        let parts = short.split(separator: "/").prefix(3)
        return parts.isEmpty ? short : parts.joined(separator: "/")
    }
}

// MARK: - 1.5 Cleaning Progress View (Centered Determinate Card, Distinct From Scanning)

struct SmartCleaningView: View {
    @ObservedObject var store: ScanStore

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 700
            let total = max(store.cleaningTotalCount, 1)
            let done = min(store.cleanedCount, total)
            let fraction = store.cleaningTotalCount > 0
                ? min(max(Double(done) / Double(total), 0.04), 1.0)
                : 0.08
            let percent = Int((Double(done) / Double(total)) * 100)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    cleaningCard(compact: compact, fraction: fraction, percent: percent, done: done, total: total)
                        .frame(maxWidth: 640)
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, compact ? 20 : 38)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private func cleaningCard(compact: Bool, fraction: Double, percent: Int, done: Int, total: Int) -> some View {
        let greenGradient = LinearGradient(
            colors: [Theme.green, Color(red: 0.36, green: 0.77, blue: 0.47)],
            startPoint: .leading,
            endPoint: .trailing
        )
        return VStack(alignment: .leading, spacing: 0) {
            // Top live status pill (green semantic, completely distinct from blue scanning ring)
            HStack(spacing: 7) {
                Circle()
                    .fill(Theme.green)
                    .frame(width: 8, height: 8)
                    .shadow(color: Theme.green.opacity(0.45), radius: 4)
                Text("正在释放磁盘空间")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.green)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.green.opacity(0.12)))

            // Hero released counter + determinate percentage
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("本次已释放")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.ink2)
                    BigBytes(bytes: store.cleanedBytes, size: compact ? 38 : 48, color: Theme.green)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(percent)%")
                        .font(.system(size: compact ? 21 : 25, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .monospacedDigit()
                    Text("已完成 \(done) / \(total) 项")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink3)
                        .monospacedDigit()
                }
            }
            .padding(.top, 16)

            // Determinate green horizontal bar (only element with smooth fill animation)
            GeometryReader { bar in
                let width = max(bar.size.width * fraction, 14)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.green.opacity(0.13))
                    Capsule()
                        .fill(greenGradient)
                        .frame(width: width)
                        .shadow(color: Theme.green.opacity(0.28), radius: 5, y: 1)
                        .animation(.easeOut(duration: 0.16), value: fraction)
                }
            }
            .frame(height: 11)
            .padding(.top, 20)

            // Currently processing item (fixed height, crisp text, zero overlapping transition)
            HStack(spacing: 10) {
                Text("正在清理")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.green.opacity(0.14)))
                    .fixedSize()
                Text(store.cleaningCurrentItem.isEmpty ? "准备清理队列…" : store.cleaningCurrentItem)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if store.cleaningCurrentBytes > 0 {
                    Text(ByteFormat.string(store.cleaningCurrentBytes))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink2)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.green.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.green.opacity(0.16), lineWidth: 1)
                    )
            )
            .padding(.top, 18)
            .transaction { $0.animation = nil }

            // Recently finished items: fixed 3-slot stable area, no sliding overlap or ghosting
            VStack(alignment: .leading, spacing: 8) {
                Text("刚刚清理完成")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                    .padding(.bottom, 2)

                let visible = Array(store.recentCleanedItems.prefix(3))
                if visible.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink3)
                        Text("正在依次处理所选项目…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink3)
                        Spacer()
                    }
                    .frame(height: 22)
                } else {
                    ForEach(0..<visible.count, id: \.self) { idx in
                        let entry = visible[idx]
                        HStack(spacing: 9) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14.5))
                                .foregroundStyle(Theme.green)
                            Text(entry.movedToTrash ? "\(entry.name)（已移至废纸篓）" : entry.name)
                                .font(.system(size: 13))
                                .foregroundStyle(idx == 0 ? Theme.ink : Theme.ink2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            if entry.bytes > 0 {
                                Text("+\(ByteFormat.string(entry.bytes))")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.green)
                                    .monospacedDigit()
                                    .fixedSize()
                            }
                        }
                        .frame(height: 22)
                    }
                }
            }
            .frame(minHeight: 106, alignment: .top)
            .padding(.top, 16)
            .overlay(alignment: .top) {
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            .padding(.top, 16)
            .clipped()
            .transaction { $0.animation = nil }

            Text("纯缓存直接释放磁盘空间；构建产物与软件残留移到废纸篓，需要时可随时恢复。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink3)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
                .padding(.top, 18)
        }
        .padding(compact ? 24 : 32)
        .appleGroupedCard(radius: 20)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Theme.green.opacity(0.18), lineWidth: 1)
        )
    }
}

// MARK: - 2. Quick Clean Empty Launch State

struct SmartCleanEmptyView: View {
    @ObservedObject var store: ScanStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Spacer(minLength: 36)
                SidebarBrandMark(size: 120)
                    .shadow(color: Theme.blue.opacity(0.32), radius: 24, y: 12)
                Text("快速清理你的 Mac 空间")
                    .font(.system(size: 30, weight: .bold))
                    .padding(.top, 18)
                Text("3–5 秒检查应用、浏览器与 AI 软件常规缓存，立即释放空间，扫描过程不修改任何文件。")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .padding(.top, 10)

                Button { store.scanKnownCaches() } label: {
                    Label("开始快速扫描", systemImage: "bolt.fill")
                }
                .buttonStyle(HeroButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 24)

                Button { store.navigate(to: .deepCheck) } label: {
                    Text("想排查大文件、开发缓存与系统隐藏空间？前往「深度体检」›")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.indigo)
                }
                .buttonStyle(.plain)
                .padding(.top, 14)

                Spacer(minLength: 28)

                let volumes = [store.policy.home] + store.externalVolumes
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14)], spacing: 14) {
                    ForEach(volumes, id: \.self) { vol in
                        welcomeDiskCard(vol)
                    }
                }
                .frame(maxWidth: 860)
                .padding(.horizontal, 34)
                .padding(.bottom, 26)
            }
            .frame(maxWidth: .infinity, minHeight: 580)
        }
    }

    @ViewBuilder
    private func welcomeDiskCard(_ url: URL) -> some View {
        let isHome = url.path == store.policy.home.path
        let cap = store.volumeCapacity(for: url)
        let total = max(cap?.total ?? 0, 1)
        let free = cap?.free ?? 0
        let low = free < MainView.lowSpaceBytes
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label(isHome ? "Mac 内置盘" : url.lastPathComponent, systemImage: isHome ? "laptopcomputer" : "externaldrive.fill")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                if let cap, cap.total > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ByteFormat.string(free))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(low ? Theme.amber : Theme.ink)
                            .monospacedDigit()
                        Text("可用 / 共 \(ByteFormat.string(total))")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink3)
                    }
                    GlowBar(fraction: Double(total - free) / Double(total),
                            fill: low ? Theme.warning : Theme.accent, glow: low ? Theme.orange : Theme.cyan)
                        .frame(height: 6)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            Button(isHome ? "扫描" : "透视") {
                if isHome { store.scanKnownCaches() }
                else {
                    store.spaceLens.showCategoryMap = false
                    store.navigate(to: .spaceLens)
                    store.spaceLens.navigate(to: url)
                }
            }
            .buttonStyle(ToolbarButtonStyle(tinted: isHome))
        }
        .padding(16)
        .glass(radius: 16)
    }
}

// MARK: - 2.5 Deep Check Ready Stage (Before First Deep Scan)

struct DeepCheckReadyView: View {
    @ObservedObject var store: ScanStore

    private struct ScopePreview: Identifiable {
        let id: String
        let symbol: String
        let tint: Color
        let title: String
        let desc: String
    }

    private let scopes: [ScopePreview] = [
        ScopePreview(id: "large", symbol: "doc.on.doc.fill", tint: Theme.violet,
                     title: "大文件与重复副本", desc: "自动筛出 100 MB 以上大文件、旧 DMG 安装包与重复文件。"),
        ScopePreview(id: "dev", symbol: "terminal.fill", tint: Theme.amber,
                     title: "开发构建与包缓存", desc: "排查 Xcode、Homebrew、pnpm、uv 及闲置代码工程构建产物。"),
        ScopePreview(id: "chat", symbol: "message.fill", tint: Theme.green,
                     title: "聊天记录与本地模型", desc: "只读盘点微信、企微、飞书及本地 AI 模型占用，提供瘦身指引。"),
        ScopePreview(id: "sys", symbol: "trash.fill", tint: Theme.orange,
                     title: "残留、快照与隐藏空间", desc: "检查废纸篓积压、时间机器本地快照、卸载残留与搜索索引。")
    ]

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 760
            let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: compact ? 2 : 4)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 36)
                    IconTile(symbol: "scope", tint: Theme.indigo, size: 80)
                        .shadow(color: Theme.indigo.opacity(0.30), radius: 22, y: 10)

                    Text("全盘深度体检")
                        .font(.system(size: 28, weight: .bold))
                        .padding(.top, 20)

                    Text("一次性扫描整台 Mac 的安全缓存、大文件与重复副本、开发构建产物、微信/飞书占用、卸载残留及系统隐藏空间。扫描只读，不会修改任何文件。")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                        .padding(.top, 10)

                    Button {
                        store.scanOverview()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "scope")
                                .font(.system(size: 14, weight: .bold))
                            Text("开始深度扫描（约 1 分钟）")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [Theme.indigo, Theme.indigo.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .shadow(color: Theme.indigo.opacity(0.30), radius: 14, y: 6)
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 24)

                    Text("扫完后按类别直观展示占用，你只需勾选确认即可释放")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink3)
                        .padding(.top, 10)

                    VStack(spacing: 12) {
                        Text("深度体检会帮你自动排查以下 4 大专项空间")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.ink3)

                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(scopes) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    IconTile(symbol: item.symbol, tint: item.tint, size: 30)
                                    Text(item.title)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Theme.ink)
                                    Text(item.desc)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.ink2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(15)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .appleGroupedCard(radius: 14)
                            }
                        }
                    }
                    .frame(maxWidth: 940)
                    .padding(.top, 38)

                    Spacer(minLength: 28)
                }
                .padding(.horizontal, compact ? 24 : 38)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }
}

// MARK: - 3. Spacious Hero Home Stage

struct SmartCleanHomeView: View {
    @ObservedObject var store: ScanStore
    @ObservedObject private var reconciler: ReconcilerStore
    @ObservedObject private var storageTools: StorageToolsStore
    @ObservedObject private var dev: DevStore
    let result: ScanResult
    @State private var expandActiveTaskDrawer = false
    @State private var confirmMacRestart = false
    @State private var showSwapDetails = false
    @State private var quittingGhostIDs: Set<String> = []
    @State private var ghostQuitNotes: [String: String] = [:]

    init(store: ScanStore, result: ScanResult) {
        self.store = store
        self.reconciler = store.reconciler
        self.storageTools = store.storageTools
        self.dev = store.dev
        self.result = result
    }

    private enum FindingAction {
        case reconciler(StorageReconciler.Finding)
        case cliTools
        case devIdle
        case orphans
        case reveal(URL)
        case trashScanItem(ScanItem)
        case openClutter
    }

    private struct CompactFinding: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let symbol: String
        let tint: Color
        let actionLabel: String
        let prominentPill: Bool
        let action: FindingAction
    }

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 660
            let compact = proxy.size.width < 760
            let margin: CGFloat = compact ? 24 : 36
            let safe = store.eligibleItems

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    // Clean dedicated header: Quick Clean or Deep Check each has its own single rescan action
                    HStack(alignment: .center, spacing: 12) {
                        IconTile(
                            symbol: result.isQuickScan ? "bolt.fill" : "scope",
                            tint: result.isQuickScan ? Theme.blue : Theme.indigo,
                            size: 38
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.isQuickScan ? "快速清理" : "深度体检")
                                .font(.system(size: 21, weight: .bold))
                            Text(result.isQuickScan
                                 ? "上次扫描：\(MainView.ago(result.scannedAt)) · 3–5 秒检查了 \(result.scannedCount.formatted()) 项日常安全缓存"
                                 : "上次扫描：\(MainView.ago(result.scannedAt)) · 已全面检查 \(result.scannedCount.formatted()) 项文件与系统目录")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.ink2)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        Spacer(minLength: 8)

                        Button {
                            if result.isQuickScan { store.scanKnownCaches() }
                            else { store.scanOverview() }
                        } label: {
                            Label(result.isQuickScan ? "重新扫描" : "重新深度扫描", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: true))
                        .disabled(store.isCleaning)

                        UpdateButton(checker: store.updates, busy: store.isCleaning)
                    }

                    statusBanners

                    // Hero Summary Card: Full-width balanced card with generous breathing room
                    let ringSize: CGFloat = compact ? 168 : 186
                    Group {
                        if narrow {
                            VStack(alignment: .leading, spacing: 20) {
                                heroRing(size: ringSize)
                                heroRight(compact: compact, safe: safe)
                            }
                        } else {
                            HStack(alignment: .center, spacing: compact ? 24 : 34) {
                                heroRing(size: ringSize)
                                heroRight(compact: compact, safe: safe)
                            }
                        }
                    }
                    .padding(compact ? 22 : 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appleGroupedCard(radius: 18)

                    // Runtime Space Diagnostics: Swap Restart Reminder + Unlinked Ghost File Holders
                    runtimeSpaceBanners

                    // Zone 1: One-Click Safe Junk Cleanup belongs strictly to 「快速清理」;
                    // 「深度体检」 goes straight from Hero overview into the 4 deep specialty cards.
                    if result.isQuickScan && (!safe.isEmpty || !store.safeOrphanGroups.isEmpty) {
                        zoneOneSafeCleanup(safe: safe, compact: compact)
                    }

                    // Failed/blocked items from the last cleanup are surfaced calmly in BOTH Quick Clean and Deep Check,
                    // separated from the one-click total so users never get stuck in a retry loop.
                    if !store.failedCacheItems.isEmpty || !store.deferredOrphanFailures.isEmpty {
                        failedItemsSection
                    }

                    // Zone 2: Quick Scan shows quiet Deep Check guide; Deep Scan shows horizontal lightweight specialty cards
                    if result.isQuickScan {
                        quickToDeepUpgradeCard
                    } else {
                        zoneTwoDeepRelease(compact: compact)
                    }

                    // Quiet 1-line permission / deep-probe footer
                    overviewFooter
                }
                .frame(maxWidth: 980)
                .padding(.horizontal, margin)
                .padding(.top, 22)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            if store.reconciler.report == nil && !store.reconciler.isScanning {
                store.reconciler.refreshUserBlackHoles()
            }
            if store.storageTools.snapshots == nil { store.storageTools.refreshSnapshots() }
            if store.storageTools.cliProbes.isEmpty { store.storageTools.refreshCLIAdapters() }
            store.refreshRuntimeSpace(includeGhosts: !result.isQuickScan)
            if !result.isQuickScan && store.aiHiddenReport == nil {
                store.refreshAIHiddenSpace()
            }
        }
        // Attach each alert to its own background host so SwiftUI macOS never drops sibling alerts.
        .background {
            Color.clear
                .alert("重启 Mac？", isPresented: $confirmMacRestart) {
                    Button("取消", role: .cancel) {}
                    Button("立即重启 Mac", role: .destructive) {
                        _ = RuntimeSpaceDiagnostics.requestGracefulMacRestart()
                    }
                } message: {
                    Text("重启可暂时腾出交换空间。macOS 会在恢复工作后按需重新使用这部分空间。请先保存正在编辑的文件。")
                }
        }
        .background {
            Color.clear
                .alert(reconciler.pendingFinding?.actionLabel ?? "", isPresented: Binding(
                    get: { reconciler.pendingFinding != nil },
                    set: { if !$0 { reconciler.pendingFinding = nil } }
                ), presenting: reconciler.pendingFinding) { finding in
                    Button("取消", role: .cancel) {}
                    Button(finding.actionLabel, role: .destructive) { reconciler.executeConfirmed(finding) }
                } message: { finding in
                    Text(ReconcilerStore.confirmDetail(for: finding))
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
        .background {
            Color.clear
                .alert("清理闲置开发构建缓存", isPresented: $store.confirmDevIdle) {
                    Button("取消", role: .cancel) {}
                    Button("移到废纸篓", role: .destructive) {
                        dev.purgeIdleArtifacts(olderThanDays: 14) {
                            store.refreshDisplayVolumes()
                        }
                    }
                } message: {
                    let projects = dev.idleProjects(olderThanDays: 14)
                    Text("将把 \(projects.count) 个超过 14 天未修改项目的构建产物（约 \(ByteFormat.string(dev.idleArtifactsBytes))）移到废纸篓，源代码保持不动。")
                }
        }
    }

    private func heroRing(size: CGFloat) -> some View {
        Button { store.openFromOverview(.spaceLens) } label: {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let live = store.volumeCapacity(for: result.root)
                let free = live?.free ?? result.volumeFreeBytes ?? 0
                let total = live?.total ?? result.volumeTotalBytes ?? 0
                SpaceRing(total: total, free: free, low: free < MainView.lowSpaceBytes)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("点击查看空间透视")
    }

    // MARK: Hero Right Column

    private func heroRight(compact: Bool, safe: [ScanItem]) -> some View {
        let selected = store.smartCleanTotalSelectedBytes
        let orphanGroups = store.safeOrphanGroups
        let hasAnythingSafe = selected > 0 || !safe.isEmpty || !orphanGroups.isEmpty
        let liveFree = store.volumeCapacity(for: result.root)?.free ?? result.volumeFreeBytes ?? 0
        let lowSpace = liveFree > 0 && liveFree < MainView.lowSpaceBytes
        let cliBytes = storageTools.cliProbes.compactMap(\.estimatedBytes).reduce(Int64(0), +)
        let chatAI = unifiedChatAndAIBytes
        let aiHiddenBytes = chatAI.aiHidden
        let largeBytes = store.largeFileSummary?.bytes ?? 0
        let discretionaryBytes = largeBytes + cliBytes + (reconciler.report?.totalBytes ?? 0) + chatAI.chat + max(chatAI.readOnlyAI, aiHiddenBytes)

        return VStack(alignment: .leading, spacing: 0) {
            if !result.isQuickScan && selected == 0 {
                // Deep Check with clean caches: show total discovered space across the Mac + real actionable primary CTA
                HStack(spacing: 6) {
                    Image(systemName: discretionaryBytes > 0 ? "scope" : "checkmark.seal.fill")
                        .font(.system(size: 12))
                    Text(discretionaryBytes > 0 ? "分类占用概览" : "常规缓存与专项均已清爽")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(discretionaryBytes > 0 ? Theme.indigo : Theme.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill((discretionaryBytes > 0 ? Theme.indigo : Theme.green).opacity(0.12)))

                if discretionaryBytes > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        BigBytes(bytes: discretionaryBytes, size: compact ? 38 : 46)
                        Text("暂无可自动清理的缓存")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.green)
                    }
                    .padding(.top, 8)
                } else {
                    Text("当前没有可自动清理的缓存")
                        .font(.system(size: compact ? 20 : 23, weight: .bold))
                        .padding(.top, 10)
                }

                if discretionaryBytes > 0 {
                    Text("包含个人文件和应用数据，不会自动删除。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .padding(.top, 6)
                }

                if let bar = deepBreakdownSegments(safeBytes: 0) {
                    deepBreakdownBar(segments: bar)
                        .padding(.top, 10)
                } else {
                    Text("个人大文件、聊天记录与软件历史数据不会自动删除，可在下方按分类逐项处理。")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !store.deferredBrowsers.isEmpty {
                    browserNoticeRow.padding(.top, 10)
                }

            } else if !hasAnythingSafe {
                let failedCaches = store.failedCacheItems
                let failedCount = failedCaches.count + store.deferredOrphanFailures.count
                let failedBytes = ScanStore.cleanupSum(failedCaches)
                let isWarning = lowSpace || failedCount > 0
                let badgeText: String = {
                    if failedCount > 0 { return "常规缓存已处理 · \(failedCount) 项待处理" }
                    return lowSpace ? "磁盘剩余空间较少" : "常规缓存已清理"
                }()
                HStack(spacing: 6) {
                    Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 12))
                    Text(badgeText)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(isWarning ? Theme.amber : Theme.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill((isWarning ? Theme.amber : Theme.green).opacity(0.12)))

                Text(failedCount > 0
                     ? (failedBytes > 0
                        ? "其余缓存已清完，另有 \(failedCount) 项（约 \(ByteFormat.string(failedBytes))）未自动清理"
                        : "其余缓存已清完，另有 \(failedCount) 项未自动清理")
                     : (discretionaryBytes > 0
                        ? "另有 \(ByteFormat.string(discretionaryBytes)) 专项空间可按需释放"
                        : "当前没有可自动清理的缓存"))
                    .font(.system(size: compact ? 20 : 23, weight: .bold))
                    .padding(.top, 10)

                Text(failedCount > 0
                     ? "已自动取消勾选并移至下方「暂未清理的项目」，避免重复失败；可查看原因后重试、在访达查看或选择忽略。"
                     : "个人大文件、安装包、开发工具缓存与聊天记录不会自动删除，可在下方逐项处理。")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)

                if !store.deferredBrowsers.isEmpty {
                    browserNoticeRow.padding(.top, 10)
                }

                HStack(spacing: 12) {
                    if result.isQuickScan {
                        Button { store.scanOverview() } label: {
                            Label("开始深度扫描", systemImage: "scope")
                        }
                        .buttonStyle(HeroButtonStyle())
                        .disabled(store.isCleaning)

                        Button("查看空间透视") { store.openFromOverview(.spaceLens) }
                            .buttonStyle(ToolbarButtonStyle(large: true, tinted: true))
                    } else if let large = store.largeFileSummary, large.bytes > 0 {
                        Button("整理大文件与安装包（\(ByteFormat.string(large.bytes))）") {
                            store.openFromOverview(.clutter)
                        }
                        .buttonStyle(HeroButtonStyle())

                        Button("查看空间透视") { store.openFromOverview(.spaceLens) }
                            .buttonStyle(ToolbarButtonStyle(large: true, tinted: true))
                    } else {
                        Button("查看空间透视") { store.openFromOverview(.spaceLens) }
                            .buttonStyle(HeroButtonStyle())

                        Button("应用与系统维护") { store.openFromOverview(.apps) }
                            .buttonStyle(ToolbarButtonStyle(large: true, tinted: true))
                    }
                }
                .padding(.top, 16)
            } else {
                Text("可一键安全清理")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.blue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Theme.blue.opacity(0.12)))

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    BigBytes(bytes: selected, size: compact ? 38 : 46)
                    if selected > 0 {
                        let countSummary = !orphanGroups.isEmpty && store.includeOrphansInSmartClean
                            ? "\(store.selectedCacheItems.count) 项缓存与 \(orphanGroups.count) 款残留"
                            : "\(store.selectedCacheItems.count) 项常规缓存"
                        Text(countSummary)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                    }
                }
                .padding(.top, 8)

                if !result.isQuickScan, let bar = deepBreakdownSegments(safeBytes: selected) {
                    deepBreakdownBar(segments: bar)
                        .padding(.top, 10)
                } else {
                    Text(selected > 0
                         ? "应用、浏览器与 AI 软件运行产生的临时缓存，清理后立即释放空间，不影响账号和个人文件。"
                         : "在下方勾选需要清理的分类，即可一键清理。")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink2)
                        .padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !store.deferredBrowsers.isEmpty {
                    browserNoticeRow.padding(.top, 10)
                }

                HStack(spacing: 12) {
                    Button { store.triggerSmartClean() } label: {
                        Text(selected > 0 ? "立即一键清理 \(ByteFormat.string(selected))" : "立即一键清理")
                    }
                    .buttonStyle(HeroButtonStyle())
                    .disabled(selected == 0 || store.isCleaning || store.uninstaller.isWorking)
                    .keyboardShortcut(.defaultAction)

                    Button("查看分类明细 ›") {
                        withAnimation(.easeOut(duration: 0.15)) { store.showingSmartCleanDetail = true }
                    }
                    .buttonStyle(ToolbarButtonStyle(large: true, tinted: true))
                }
                .padding(.top, 16)

            }
            runtimeSpaceDetails
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    nonisolated static func showsSwapDetails(_ used: Int64) -> Bool {
        used >= 5_000_000_000
    }

    @ViewBuilder
    private var runtimeSpaceDetails: some View {
        if let snap = store.runtimeSpace,
           snap.purgeableBytes >= 500_000_000 || Self.showsSwapDetails(snap.swapUsedBytes) {
            HStack(spacing: 12) {
                if snap.purgeableBytes >= 500_000_000 {
                    Text("含 macOS 自动回收空间 \(ByteFormat.string(snap.purgeableBytes))（无需手动清理）")
                        .help("这部分空间已计入左侧「现在可用」中，磁盘空间紧张时 macOS 会自动回收，无需手动处理。")
                }
                if Self.showsSwapDetails(snap.swapUsedBytes) {
                    Button("交换空间详情") { showSwapDetails.toggle() }
                        .buttonStyle(.link)
                        .onDisappear { showSwapDetails = false }
                        .popover(isPresented: $showSwapDetails) {
                            let free = store.volumeCapacity(for: result.root)?.free ?? result.volumeFreeBytes ?? 0
                            VStack(alignment: .leading, spacing: 8) {
                                Text("交换空间（Swap）").font(.headline)
                                Text("当前已用 \(ByteFormat.string(snap.swapUsedBytes))").monospacedDigit()
                                Text("macOS 按负载使用启动盘存放部分内存数据。")
                                    .foregroundStyle(Theme.ink2)
                                if snap.shouldRecommendRestart(freeBytes: free) {
                                    Button("重启 Mac…") {
                                        showSwapDetails = false
                                        confirmMacRestart = true
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                            .padding(14)
                        }
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.ink3)
            .monospacedDigit()
            .padding(.top, 10)
        }
    }

    @ViewBuilder
    private var runtimeSpaceBanners: some View {
        if let ghosts = store.runtimeSpace?.ghostHolders, !ghosts.isEmpty {
            VStack(spacing: 10) {
                ForEach(ghosts.prefix(2)) { holder in
                    let app = holder.canQuitGracefully ? NSRunningApplication(processIdentifier: holder.pid) : nil
                    let mayQuit = app?.activationPolicy == .regular && app?.isTerminated == false
                    HStack(spacing: 12) {
                        IconTile(symbol: mayQuit ? "app.badge.checkmark" : "externaldrive.badge.timemachine", tint: Theme.indigo, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mayQuit
                                 ? "「\(holder.processName)」仍在使用已删除的文件"
                                 : "约 \(ByteFormat.string(holder.bytes)) 暂未释放")
                                .font(.system(size: 13, weight: .semibold))
                            if let note = ghostQuitNotes[holder.id] {
                                Text(note)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.amber)
                            } else if mayQuit {
                                Text("约 \(ByteFormat.string(holder.bytes)) 暂未释放。退出应用后，小清会重新检查。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.ink2)
                            } else {
                                Text("后台程序仍在使用这些已删除的文件。使用结束后，macOS 会自动释放空间，无需操作。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.ink2)
                            }
                        }
                        Spacer(minLength: 8)
                        if mayQuit {
                            Button(quittingGhostIDs.contains(holder.id) ? "正在退出…" : "退出应用") {
                                let sent = app?.terminate() ?? false
                                if !sent {
                                    ghostQuitNotes[holder.id] = "未能自动退出「\(holder.processName)」，请手动按 ⌘Q 彻底退出。"
                                } else {
                                    quittingGhostIDs.insert(holder.id)
                                    ghostQuitNotes[holder.id] = nil
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        quittingGhostIDs.remove(holder.id)
                                        store.refreshRuntimeSpace(includeGhosts: true)
                                        store.refreshDisplayVolumes()
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                            if store.runtimeSpace?.ghostHolders.contains(where: { $0.id == holder.id }) == true {
                                                ghostQuitNotes[holder.id] = "已发送退出请求，若仍未释放请检查「\(holder.processName)」是否有未保存或关闭确认弹窗。"
                                            }
                                        }
                                    }
                                }
                            }
                            .buttonStyle(ToolbarButtonStyle(tinted: false))
                            .disabled(quittingGhostIDs.contains(holder.id))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .appleGroupedCard(radius: 13)
                }
            }
        }
    }

    private struct SpaceSegment: Identifiable {
        let id: String
        let label: String
        let bytes: Int64
        let color: Color
    }

    private var unifiedChatAndAIBytes: (chat: Int64, readOnlyAI: Int64, aiHidden: Int64) {
        let chatBytes = result.chatApps.compactMap(\.bytes).reduce(0, +)
        let readOnlyAIBytes = store.shownItems.filter { item in
            guard item.kind == .review, !store.isDecidable(item), !CreativeApp.isReviewCache(item.url) else { return false }
            guard let app = CreativeApp.of(item) else { return false }
            return [.aiCode, .aiChat, .aiCreate, .localModel].contains(app.group)
        }.reduce(Int64(0)) { $0 + $1.bytes }
        let aiHiddenBytes = store.aiHiddenReport?.totalBytes ?? 0
        return (chatBytes, readOnlyAIBytes, aiHiddenBytes)
    }

    private func deepBreakdownSegments(safeBytes: Int64) -> [SpaceSegment]? {
        let largeBytes = store.largeFileSummary?.bytes ?? 0
        let cliBytes = storageTools.cliProbes.compactMap(\.estimatedBytes).reduce(Int64(0), +)
        let recBytes = reconciler.report?.totalBytes ?? 0
        let chatAI = unifiedChatAndAIBytes
        let chatAITotal = chatAI.chat + max(chatAI.readOnlyAI, chatAI.aiHidden)
        let extra = largeBytes + cliBytes + recBytes + chatAITotal
        guard extra > 0 else { return nil }
        var list: [SpaceSegment] = []
        if safeBytes > 0 { list.append(SpaceSegment(id: "safe", label: "安全缓存", bytes: safeBytes, color: Theme.blue)) }
        if largeBytes > 0 { list.append(SpaceSegment(id: "large", label: "大文件/重复", bytes: largeBytes, color: Theme.violet)) }
        if cliBytes + recBytes > 0 { list.append(SpaceSegment(id: "dev", label: "开发/系统", bytes: cliBytes + recBytes, color: Theme.amber)) }
        if chatAITotal > 0 { list.append(SpaceSegment(id: "chat", label: "应用空间", bytes: chatAITotal, color: Theme.green)) }
        return list.count >= 2 ? list : nil
    }

    private func deepBreakdownBar(segments: [SpaceSegment]) -> some View {
        let total = max(segments.reduce(Int64(0)) { $0 + $1.bytes }, 1)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let gap: CGFloat = 2
                let usable = max(geo.size.width - gap * CGFloat(max(segments.count - 1, 0)), 1)
                HStack(spacing: gap) {
                    ForEach(segments) { seg in
                        let w = max(usable * CGFloat(Double(seg.bytes) / Double(total)), 6)
                        Rectangle()
                            .fill(seg.color)
                            .frame(width: w)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)

            HStack(spacing: 10) {
                ForEach(segments) { seg in
                    HStack(spacing: 5) {
                        Circle().fill(seg.color).frame(width: 7, height: 7)
                        Text("\(seg.label) \(ByteFormat.string(seg.bytes))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.indigo.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Theme.indigo.opacity(0.13), lineWidth: 1)
                )
        )
    }

    // MARK: Zone 1 — Compact 2-Column Safe Cleanup Grid

    private func zoneOneSafeCleanup(safe: [ScanItem], compact: Bool) -> some View {
        let grouped = JunkCategory.allCases.compactMap { category -> (category: JunkCategory, items: [ScanItem])? in
            let items = safe.filter { JunkCategory.classify($0, home: store.policy.home) == category }
            return items.isEmpty ? nil : (category, items)
        }
        let orphans = store.safeOrphanGroups
        let columns = compact
            ? [GridItem(.flexible(), spacing: 10)]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("一键安全清理项")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                Spacer()
                Button("查看全部子项 ›") {
                    withAnimation(.easeOut(duration: 0.15)) { store.showingSmartCleanDetail = true }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.blue)
            }
            .padding(.horizontal, 2)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(grouped, id: \.category.id) { group in
                    let pickedItems = group.items.filter { store.isPicked($0.id) }
                    let allOn = pickedItems.count == group.items.count
                    let bytes = ScanStore.cleanupSum(group.items)
                    HStack(spacing: 11) {
                        Button {
                            guard !store.isCleaning else { return }
                            let next = !allOn
                            for item in group.items {
                                store.setCleanupSelected(item, selected: next)
                            }
                        } label: {
                            ToolCheckbox(on: allOn)
                                .padding(4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.expandedJunkCategories.insert(group.category.id)
                            withAnimation(.easeOut(duration: 0.15)) { store.showingSmartCleanDetail = true }
                        } label: {
                            HStack(spacing: 11) {
                                IconTile(symbol: group.category.symbol, tint: group.category.tint, size: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.category.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                    Text("\(group.items.count) 项 · \(group.category.shortHint)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.ink3)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(ByteFormat.string(bytes))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(pickedItems.isEmpty ? Theme.ink3 : Theme.ink)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .appleGroupedCard(radius: 13)
                }

                if !orphans.isEmpty {
                    let orphanBytes = store.safeOrphanBytes
                    HStack(spacing: 11) {
                        Button {
                            guard !store.isCleaning else { return }
                            store.includeOrphansInSmartClean.toggle()
                        } label: {
                            ToolCheckbox(on: store.includeOrphansInSmartClean)
                                .padding(4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.appsSystemTab = .leftovers
                            store.openFromOverview(.apps)
                        } label: {
                            HStack(spacing: 11) {
                                IconTile(symbol: "archivebox.fill", tint: Theme.orange, size: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("已卸载应用遗留文件")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                    Text("\(orphans.count) 款 · 移至废纸篓可恢复")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.ink3)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(ByteFormat.string(orphanBytes))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(store.includeOrphansInSmartClean ? Theme.ink : Theme.ink3)
                                    .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .appleGroupedCard(radius: 13)
                }
            }
        }
    }

    // MARK: Zone 1.5 — Failed / Deferred Items (Separated From One-Click Total)

    private var failedItemsSection: some View {
        let failedCaches = store.failedCacheItems
        let orphanFailures = store.deferredOrphanFailures
        let totalCount = failedCaches.count + orphanFailures.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.amber)
                Text("暂未清理的项目（\(totalCount) 项）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("已自动取消勾选，不计入上方可一键清理空间")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(failedCaches.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 { InsetHairlineDivider(leading: 54) }
                    let info = ItemPresentation.info(for: item)
                    let reason = store.failureReasons[item.id] ?? "未能清理"
                    HStack(spacing: 11) {
                        if let icon = info.icon {
                            Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                        } else {
                            IconTile(symbol: info.symbol, tint: Theme.amber, size: 28)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Text("未清理：\(reason)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.amber)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Text(ByteFormat.string(item.cleanupBytes))
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                        Button("重试") {
                            store.retryFailedCacheItem(item)
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: true))
                        .disabled(store.isCleaning)
                        Button("在访达中显示", systemImage: "folder") {
                            store.revealInFinder(item.url)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.ink2)
                        .help("在访达中显示")
                        Button("忽略") {
                            store.ignore([item])
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                        .disabled(store.isCleaning)
                        .help("不再将此项纳入扫描与清理")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }

                ForEach(Array(orphanFailures.enumerated()), id: \.element.id) { idx, failure in
                    if idx > 0 || !failedCaches.isEmpty { InsetHairlineDivider(leading: 54) }
                    HStack(spacing: 11) {
                        IconTile(symbol: "archivebox.fill", tint: Theme.amber, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failure.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Text("未清理：\(failure.reason)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.amber)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button("在访达中显示", systemImage: "folder") {
                            store.revealInFinder(failure.id)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.ink2)
                        .help("在访达中显示")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
            .appleGroupedCard(radius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.amber.opacity(0.22), lineWidth: 1)
            )
        }
    }

    // MARK: Zone 2A — Quiet Deep Check Guide Strip for Quick Clean

    private var quickToDeepUpgradeCard: some View {
        Button {
            store.navigate(to: .deepCheck)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "scope")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.indigo)
                Text("想释放更多空间？切换到左侧「深度体检」，一次性排查大文件、开发缓存、微信/飞书与系统隐藏空间。")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 10)
                Text("去深度体检 ›")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.indigo)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.indigo.opacity(0.065))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.indigo.opacity(0.15), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(store.isCleaning)
    }

    // MARK: Zone 2B — Deep Scan Horizontal Lightweight Specialty Cards

    private struct SpecialtyCardItem: Identifiable {
        let id: String
        let symbol: String
        let tint: Color
        let value: String
        let title: String
        let subtitle: String
        let isBusy: Bool
        let quickActionLabel: String?
        let quickAction: (() -> Void)?
        let action: () -> Void
    }

    private func zoneTwoDeepRelease(compact: Bool) -> some View {
        let largeBytes = store.largeFileSummary?.bytes ?? 0
        let largeCount = store.largeFileSummary?.count ?? 0
        let dupGroups = store.storageTools.results?.groups.count ?? 0
        let cliProbes = store.storageTools.cliProbes
        let cliBytes = cliProbes.compactMap(\.estimatedBytes).reduce(Int64(0), +)
        let snapCount = store.storageTools.snapshots?.count ?? 0
        let chatAI = unifiedChatAndAIBytes
        let chatBytes = chatAI.chat
        let aiHiddenBytes = chatAI.aiHidden
        let aiHiddenCount = store.aiHiddenReport?.findings.count ?? 0

        var cards: [SpecialtyCardItem] = []

        // 1) Large files & duplicates (pure navigation — never blocked by background CLI tasks)
        let largeSub = [
            largeCount > 0 ? "\(largeCount) 个大文件" : nil,
            dupGroups > 0 ? "\(dupGroups) 组重复" : nil
        ].compactMap { $0 }.joined(separator: " · ")
        // 1) App Space Cleanup (Unified per-app view: WeChat/Feishu, video/design, dev/AI tools)
        let appSpaceTotal = chatBytes + aiHiddenBytes + chatAI.readOnlyAI
        if appSpaceTotal > 0 || !result.chatApps.isEmpty {
            let sub: String = {
                if aiHiddenCount > 0 && chatBytes > 0 {
                    return "按软件归类 · 含 \(aiHiddenCount) 项软件数据与社交空间"
                } else if aiHiddenCount > 0 {
                    return "按软件归类 · \(aiHiddenCount) 项缓存与软件数据"
                } else {
                    return "微信、剪映与常用软件 · 缓存与数据已分层"
                }
            }()
            cards.append(SpecialtyCardItem(
                id: "app-space",
                symbol: "square.stack.3d.up.fill",
                tint: Theme.blue,
                value: appSpaceTotal > 0 ? ByteFormat.string(appSpaceTotal) : "按软件查看",
                title: "应用空间清理",
                subtitle: sub,
                isBusy: store.isCleaningAIHidden,
                quickActionLabel: nil,
                quickAction: nil,
                action: {
                    store.devMaintenanceTab = .ai
                    store.openFromOverview(.devMaintenance)
                }
            ))
        }

        // 2) Large Files & Duplicates (direct jump to the dedicated Clutter page)
        cards.append(SpecialtyCardItem(
            id: "large",
            symbol: "doc.on.doc.fill",
            tint: Theme.violet,
            value: largeBytes > 0 ? ByteFormat.string(largeBytes) : "查看整理",
            title: "大文件与重复项",
            subtitle: largeSub.isEmpty ? "100 MB 以上大文件与安装包" : largeSub,
            isBusy: false,
            quickActionLabel: nil,
            quickAction: nil,
            action: { store.openFromOverview(.clutter) }
        ))

        // 3) System & Pro Tools (only shown when pro tools or snapshots exist on this Mac)
        if !cliProbes.isEmpty || snapCount > 0 {
            let sub = [
                cliProbes.isEmpty ? nil : "\(cliProbes.count) 项专业工具缓存",
                snapCount > 0 ? "\(snapCount) 份本地快照" : nil
            ].compactMap { $0 }.joined(separator: " · ")
            let cliBusy = storageTools.activity != nil
            cards.append(SpecialtyCardItem(
                id: "cli",
                symbol: "gearshape.2.fill",
                tint: Theme.amber,
                value: cliBytes > 0 ? ByteFormat.string(cliBytes) : (snapCount > 0 ? "\(snapCount) 份快照" : "按需维护"),
                title: "系统与专业工具",
                subtitle: cliBusy ? "正在后台清理中…" : sub,
                isBusy: false,
                quickActionLabel: nil,
                quickAction: nil,
                action: {
                    if !cliProbes.isEmpty {
                        store.devMaintenanceTab = .cli
                        store.openFromOverview(.devMaintenance)
                    } else {
                        store.appsSystemTab = .system
                        store.openFromOverview(.apps)
                    }
                }
            ))
        }

        // 4) Uninstalled App Leftovers (always navigates straight to Apps -> Leftovers)
        let leftoverBytes = store.safeOrphanBytes
        if leftoverBytes > 0 {
            let orphanCount = store.safeOrphanGroups.count
            cards.append(SpecialtyCardItem(
                id: "leftovers",
                symbol: "archivebox.fill",
                tint: Theme.indigo,
                value: ByteFormat.string(leftoverBytes),
                title: "已卸载软件残留",
                subtitle: orphanCount > 0 ? "\(orphanCount) 款已删软件的遗留文件" : "已删软件残留，移至废纸篓可恢复",
                isBusy: false,
                quickActionLabel: nil,
                quickAction: nil,
                action: {
                    store.appsSystemTab = .leftovers
                    store.openFromOverview(.apps)
                }
            ))
        }

        // 5) Ungrouped Stale Updaters (exclude paths already shown read-only inside an app card like Codex)
        let coveredAppReadOnlyPaths = Set(
            store.shownItems
                .filter { $0.kind == .review && CreativeApp.of($0) != nil }
                .map { CanonicalPath.url($0.url).path }
        )
        let ungroupedUpdaters = (store.aiHiddenReport?.findings ?? []).filter {
            $0.toolID == "updater" && !coveredAppReadOnlyPaths.contains(CanonicalPath.url($0.url).path)
        }
        let ungroupedUpdaterBytes = ungroupedUpdaters.reduce(Int64(0)) { $0 + $1.bytes }
        if ungroupedUpdaterBytes > 0 {
            cards.append(SpecialtyCardItem(
                id: "stale-updaters",
                symbol: "arrow.down.circle.fill",
                tint: Theme.cyan,
                value: ByteFormat.string(ungroupedUpdaterBytes),
                title: "过期更新包（仅查看）",
                subtitle: "\(ungroupedUpdaters.count) 项 · 超 7 天未安装",
                isBusy: false,
                quickActionLabel: nil,
                quickAction: nil,
                action: {
                    store.devMaintenanceTab = .ai
                    store.devMaintenanceFocusUpdaterOnly = true
                    store.openFromOverview(.devMaintenance)
                }
            ))
        }

        // 5) Top system/reconciler finding (e.g. Trash bloat, Spotlight bloat, APFS gap)
        for finding in reconcilerFindingsList.prefix(2) {
            cards.append(SpecialtyCardItem(
                id: finding.id,
                symbol: finding.symbol,
                tint: finding.tint,
                value: finding.bytes > 0 ? ByteFormat.string(finding.bytes) : finding.actionLabel,
                title: finding.title,
                subtitle: "点击\(finding.actionLabel)",
                isBusy: reconciler.activeTaskLabel != nil,
                quickActionLabel: nil,
                quickAction: nil,
                action: { trigger(finding.action) }
            ))
        }

        let colCount = compact ? 2 : min(max(cards.count, 2), 4)
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: 10), count: colCount)

        return VStack(alignment: .leading, spacing: 10) {
            Text("深入清理空间（按类别查看，由你决定清理什么）")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink2)
                .padding(.horizontal, 2)

            LazyVGrid(columns: gridCols, spacing: 10) {
                ForEach(cards) { card in
                    Button(action: card.action) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                IconTile(symbol: card.symbol, tint: card.tint, size: 28)
                                Spacer()
                                if card.quickActionLabel == nil {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.ink3)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.value)
                                    .font(.system(size: 17, weight: .bold, design: .rounded))
                                    .foregroundStyle(Theme.ink)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                Text(card.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                Text(card.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.ink3)
                                    .lineLimit(1)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .appleGroupedCard(radius: 14)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        if let qLabel = card.quickActionLabel, let qAction = card.quickAction {
                            Button(qLabel, action: qAction)
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(card.tint)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(card.tint.opacity(0.14)))
                                .padding(.top, 13)
                                .padding(.trailing, 13)
                        }
                    }
                    .opacity(card.isBusy ? 0.55 : 1)
                    .disabled(card.isBusy || store.isCleaning)
                }
            }
        }
    }

    private func zoneTwoNavigationRow(
        leadingDivider: Bool,
        symbol: String,
        tint: Color,
        title: String,
        subtitle: String,
        value: String,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            if leadingDivider { InsetHairlineDivider(leading: 54) }
            HStack(spacing: 12) {
                IconTile(symbol: symbol, tint: tint, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineLimit(1)
                }
                Spacer(minLength: 10)
                Text(value)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .monospacedDigit()
                Button(buttonTitle, action: action)
                    .buttonStyle(ToolbarButtonStyle(tinted: false))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private var reconcilerFindingsList: [CompactFinding] {
        var rows: [CompactFinding] = []
        let minShowBytes: Int64 = 200_000_000
        var findings = store.reconciler.report?.findings ?? []
        if let map = store.spaceMap,
           let gap = StorageReconciler.apfsUnaccountedGapFinding(
                spaceMap: map,
                cleanableBytes: ScanStore.cleanupSum(store.eligibleItems),
                adminProbed: store.reconciler.report?.adminProbed ?? false
           ) {
            findings.append(gap)
        }
        for item in findings where item.bytes >= minShowBytes || item.kind == .localSnapshots {
            let shortTitle: String
            switch item.kind {
            case .unaccountedGap: shortTitle = "系统隐藏空间偏大（搜索索引或系统日志）"
            case .spotlightIndex: shortTitle = "系统搜索索引（Spotlight）占用过大"
            case .trashBloat: shortTitle = "废纸篓尚有已删除文件未清空"
            default: shortTitle = item.title
            }
            rows.append(CompactFinding(
                id: "rec-\(item.id)",
                title: shortTitle,
                bytes: item.bytes,
                symbol: item.symbol,
                tint: item.kind == .unaccountedGap || item.kind == .spotlightIndex ? Theme.amber : Theme.green,
                actionLabel: item.actionLabel,
                prominentPill: item.kind == .unaccountedGap || item.kind == .spotlightIndex || item.kind == .trashBloat,
                action: .reconciler(item)
            ))
        }
        return rows.sorted { $0.bytes > $1.bytes }
    }

    private var overviewFooter: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            if !store.hasFullDiskAccess {
                Button {
                    store.openFullDiskAccessSettings()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.system(size: 10.5))
                        Text("未开启完全磁盘访问权限，点击前往授权以解锁微信与 Safari 扫描 ›")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink3)
            } else if reconciler.isProbingAdmin {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在核查 /Library 深层系统目录（搜索索引、系统日志、系统缓存）…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.blue)
                }
            } else if let rep = reconciler.report, rep.adminProbed {
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.green)
                        let sp = rep.systemSpotlightBytes.map(ByteFormat.string) ?? "正常"
                        let lg = rep.systemLogsBytes.map(ByteFormat.string) ?? "正常"
                        let cc = rep.systemCachesBytes.map(ByteFormat.string) ?? "正常"
                        Text("深层系统核查完成：搜索索引 \(sp) · 系统日志 \(lg) · 系统缓存 \(cc)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink2)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Button("再次核查") {
                        reconciler.probeAdminHiddenSpace()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.ink3)
                    .help("重新统计 /Library 隐藏占用（需再次输入管理员密码）")
                    .disabled(reconciler.activeTaskLabel != nil)
                }
            } else {
                Button {
                    reconciler.probeAdminHiddenSpace()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.shield").font(.system(size: 11))
                        Text("核查 /Library 深层系统目录（需输入一次管理员密码，7 天内免重复授权）…")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink3)
                .disabled(reconciler.activeTaskLabel != nil)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    private var browserNoticeRow: some View {
        HStack(spacing: 10) {
            Text("退出运行中的浏览器可额外清理 \(ByteFormat.string(store.deferredBrowserBytes))")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.amber)
            Button(store.isQuittingBrowsers ? "正在退出…" : "退出浏览器后确认清理") {
                store.quitBlockedBrowsersAndClean()
            }
            .buttonStyle(ResultActionButtonStyle())
            .disabled(store.isQuittingBrowsers || store.isCleaning)
        }
    }

    // MARK: Status Banners (Shown Only During Active Events)

    @ViewBuilder
    private var statusBanners: some View {
        if let activeTask = reconciler.activeTaskLabel ?? (reconciler.isProbingAdmin ? "正在核查深层系统目录…" : nil) ?? storageTools.activity {
            let isCLITask = storageTools.activity != nil && !storageTools.activeCLISteps.isEmpty
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(activeTask)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                    if isCLITask {
                        Button(expandActiveTaskDrawer ? "收起详情" : "查看进度") {
                            withAnimation(.easeOut(duration: 0.16)) { expandActiveTaskDrawer.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.blue)

                        Button("取消") {
                            storageTools.cancelCLIActivity()
                            expandActiveTaskDrawer = false
                        }
                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                    } else {
                        ToolTag(text: "处理中", tint: Theme.blue)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if isCLITask {
                        withAnimation(.easeOut(duration: 0.16)) { expandActiveTaskDrawer.toggle() }
                    }
                }

                if isCLITask && expandActiveTaskDrawer {
                    VStack(alignment: .leading, spacing: 6) {
                        Divider()
                        ForEach(storageTools.activeCLISteps) { step in
                            HStack(spacing: 8) {
                                switch step.status {
                                case .waiting:
                                    Image(systemName: "circle").font(.system(size: 11)).foregroundStyle(Theme.ink3)
                                case .running:
                                    ProgressView().controlSize(.mini)
                                case .done(let ok, _):
                                    Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(ok ? Theme.green : Theme.amber)
                                case .cancelled:
                                    Image(systemName: "xmark.circle").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                                }
                                Text(step.id.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.ink)
                                Spacer()
                                switch step.status {
                                case .running:
                                    Text("并发清理中…").font(.system(size: 11.5)).foregroundStyle(Theme.blue)
                                case .done(let ok, let msg):
                                    Text(ok ? "已完成" : msg).font(.system(size: 11.5)).foregroundStyle(ok ? Theme.green : Theme.amber).lineLimit(1)
                                case .cancelled:
                                    Text("已取消").font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                                case .waiting:
                                    Text("等待中").font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
            .appleGroupedCard(radius: 12)
        } else if let alert = store.sentinelAlert {
            HStack(spacing: 10) {
                IconTile(symbol: "trash.fill", tint: Theme.amber, size: 22)
                Text("检测到「\(alert.appName)」已移到废纸篓，还有 \(alert.traceCount) 项残留（约 \(ByteFormat.string(alert.traceBytes))）。")
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
                Button("清理残留") { store.openSentinelOrphans() }
                    .buttonStyle(ResultActionButtonStyle())
                Button { store.sentinelAlert = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.ink3)
            }
            .padding(11)
            .appleGroupedCard(radius: 12)
        } else if let report = store.cleanupReport {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    let ok = report.totalClearedCount > 0
                    Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(ok ? Theme.green : Theme.amber)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(report.actionSummary)
                            .font(.system(size: 13, weight: .semibold))
                        if report.movedCount > 0 {
                            Text("移到废纸篓的文件仍占用磁盘空间。")
                                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                        ForEach(report.measuredSpaceChanges, id: \.id) { reading in
                            Text(reading.text)
                                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                        if report.recreatedCount > 0 {
                            Text("\(report.recreatedCount) 项的原位置已生成新缓存。")
                                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        } else if !report.openApps.isEmpty {
                            Text("运行中的应用可能重新生成缓存。")
                                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                        if report.alreadyGoneCount > 0 {
                            Text("\(report.alreadyGoneCount) 项已不存在，已更新扫描结果。")
                                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                    }
                    Spacer()
                    if report.movedCount > 0 {
                        Button("打开废纸篓") { store.openTrash() }.buttonStyle(ResultActionButtonStyle())
                    }
                    if !store.undoable.isEmpty {
                        Button(store.isPurging ? "正在删除…" : "永久删除本次项目") { store.purgeLastTrashed() }
                            .buttonStyle(ResultActionButtonStyle())
                            .disabled(store.isRestoring || store.isPurging)
                        Button(store.isRestoring ? "正在恢复…" : "撤销") { store.undoLastCleanup() }
                            .buttonStyle(ToolbarButtonStyle(tinted: false))
                            .disabled(store.isRestoring || store.isPurging)
                    }
                    Button { store.cleanupReport = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.ink3)
                }

                if !report.failures.isEmpty {
                    let grouped = Dictionary(grouping: report.failures, by: \.reason)
                        .sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(grouped, id: \.key) { reason, items in
                            let previewNames = items.prefix(3).map(\.name).joined(separator: "、")
                            let suffix = items.count > 3 ? " 等" : ""
                            Text("\(items.count) 项未清理：\(reason)（\(previewNames)\(suffix)）")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.amber)
                                .lineLimit(2)
                        }
                    }
                    .padding(.leading, 26)
                }
            }
            .padding(12)
            .appleGroupedCard(radius: 12)
        } else if let msg = reconciler.message ?? storageTools.message ?? store.message {
            let isWarning = msg.contains("失败") || msg.contains("未能") || msg.contains("取消") || msg.contains("未获得")
            HStack(spacing: 10) {
                Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isWarning ? Theme.amber : Theme.green)
                Text(msg)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button {
                    reconciler.clearMessage()
                    store.message = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink3)
            }
            .padding(11)
            .appleGroupedCard(radius: 12)
        }
    }

    // MARK: Compact Row Builder

    private func compactFindingRow(_ row: CompactFinding) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: row.symbol, tint: row.tint, size: 24)
            Text(row.title)
                .font(.system(size: 13.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 10)
            if row.bytes > 0 {
                Text(ByteFormat.string(row.bytes))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(row.bytes >= 10_000_000_000 ? Theme.amber : Theme.ink)
                    .monospacedDigit()
            }
            if row.actionLabel == "整理 ›" {
                Button(row.actionLabel) { trigger(row.action) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.blue)
            } else {
                let rowBusy = row.id == "rec-\(reconciler.activeFindingID ?? "")"
                Button {
                    trigger(row.action)
                } label: {
                    if rowBusy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("处理中…")
                        }
                    } else {
                        Text(row.actionLabel)
                    }
                }
                .buttonStyle(ToolbarButtonStyle(tinted: row.prominentPill))
                .disabled(reconciler.activeTaskLabel != nil || storageTools.activity != nil || store.isCleaning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var cliToolsDrawer: some View {
        let probes = store.storageTools.cliProbes
        let ordered = probes.map(\.id).filter { store.storageTools.selectedCLIAdapters.contains($0) }
        return VStack(alignment: .leading, spacing: 6) {
            InsetHairlineDivider(leading: 48)
            ForEach(probes) { probe in
                let picked = store.storageTools.selectedCLIAdapters.contains(probe.id)
                HStack(spacing: 8) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(picked ? Theme.blue : Theme.ink3)
                        .font(.system(size: 13.5))
                    Text(probe.id.title).font(.system(size: 12.5, weight: .medium))
                    Text(probe.summary).font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture { store.storageTools.toggleCLIAdapter(probe.id) }
            }
            HStack {
                Spacer()
                Button("执行清理（\(ordered.count) 项）") {
                    store.storageTools.confirmation = .cliBatch(ordered)
                }
                .buttonStyle(ToolbarButtonStyle(tinted: true))
                .disabled(ordered.isEmpty || store.storageTools.activity != nil)
            }
            .padding(.top, 2)
        }
        .padding(.leading, 48)
        .padding(.trailing, 14)
        .padding(.bottom, 10)
    }

    private func trigger(_ action: FindingAction) {
        switch action {
        case .reconciler(let finding):
            if case .probeAdmin = finding.action {
                store.reconciler.probeAdminHiddenSpace()
            } else {
                store.reconciler.pendingFinding = finding
            }
        case .cliTools:
            withAnimation(.easeOut(duration: 0.16)) { store.expandCLITools.toggle() }
        case .devIdle:
            store.openTool(.dev)
        case .orphans:
            store.navigate(to: .apps)
            store.uninstaller.selectOrphans()
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .trashScanItem(let item):
            store.setCleanupSelected(item, selected: true)
            store.reviewCleanup(only: [item.id])
        case .openClutter:
            store.navigate(to: .clutter)
        }
    }
}

// MARK: - 4. Categorized Junk Cleanup Workbench

enum JunkCategory: String, CaseIterable, Identifiable {
    case appCache
    case browserCache
    case aiCreative
    case devBuild
    case logsLeftovers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appCache: "应用与系统缓存"
        case .browserCache: "浏览器网页缓存"
        case .aiCreative: "AI 与创作软件缓存"
        case .devBuild: "开发编译与工具缓存"
        case .logsLeftovers: "诊断日志与旧版残留"
        }
    }

    var shortHint: String {
        switch self {
        case .appCache: "自动重建"
        case .browserCache: "不删书签账号"
        case .aiCreative: "剪映 / Cursor 等"
        case .devBuild: "移至废纸篓可恢复"
        case .logsLeftovers: "30 天前诊断日志"
        }
    }

    var plainSubtitle: String {
        switch self {
        case .appCache: "常用软件运行产生的临时缓存与系统升级包，下次打开会自动重建"
        case .browserCache: "Chrome、Edge、Safari 等浏览器网页与图片缓存，不删除书签和账号"
        case .aiCreative: "剪映、Adobe、Cursor、Codex 等 AI 与创作软件的外围缓存"
        case .devBuild: "Xcode、Swift、Rust、Node、Python 等编译构建与包下载缓存"
        case .logsLeftovers: "30 天前的软件崩溃日志及旧版本工具遗留文件"
        }
    }

    var symbol: String {
        switch self {
        case .appCache: "sparkles"
        case .browserCache: "globe"
        case .aiCreative: "wand.and.stars"
        case .devBuild: "hammer.fill"
        case .logsLeftovers: "doc.text.fill"
        }
    }

    var tint: Color {
        switch self {
        case .appCache: Theme.blue
        case .browserCache: Theme.cyan
        case .aiCreative: Theme.pink
        case .devBuild: Theme.indigo
        case .logsLeftovers: Theme.amber
        }
    }

    static func classify(_ item: ScanItem, home: URL) -> JunkCategory {
        if DiagnosticJunk.recognizes(item.url, home: home)
            || ToolVersions(home: home).tool(for: item.url) != nil
            || Leftovers.note(for: item.url) != nil
            || item.url.path.hasSuffix("/CoreSimulator/Logs") {
            return .logsLeftovers
        }
        if BrowserCaches.owner(of: item.url, home: home) != nil {
            return .browserCache
        }
        if CreativeApp.of(item) != nil
            || item.url.path.contains("/Application Support/Codex/")
            || item.url.path.contains("/Application Support/Notion/") {
            return .aiCreative
        }
        let name = item.url.lastPathComponent
        if item.swiftModuleStamp != nil || DeveloperCaches.match(for: item.url, home: home) != nil
            || [".build", "target", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".gradle"].contains(name)
            || SafetyPolicy.frontEndCaches[name] != nil
            || (name == "cache" && item.url.deletingLastPathComponent().lastPathComponent == ".next")
            || item.url.path.contains("/Library/Developer/")
            || item.url.path.hasSuffix("/.cache/pip")
            || item.url.path.hasSuffix("/.npm/_cacache")
            || item.url.path.hasSuffix("/Library/Caches/Homebrew") {
            return .devBuild
        }
        return .appCache
    }

    static func breakdown(for items: [ScanItem], home: URL) -> [(category: JunkCategory, bytes: Int64)] {
        var totals: [JunkCategory: Int64] = [:]
        for item in items {
            let cat = classify(item, home: home)
            totals[cat, default: 0] += item.cleanupBytes
        }
        return Self.allCases.compactMap { cat in
            guard let bytes = totals[cat], bytes > 0 else { return nil }
            return (cat, bytes)
        }
        .sorted { $0.bytes > $1.bytes }
    }
}

struct UnifiedCleanListView: View {
    @ObservedObject var store: ScanStore
    let result: ScanResult

    private var allCleanable: [ScanItem] {
        store.shownItems.filter { $0.kind == .cache && $0.canTrash }
            .sorted { $0.cleanupBytes > $1.cleanupBytes }
    }

    private var categorizedGroups: [(category: JunkCategory, items: [ScanItem])] {
        var map: [JunkCategory: [ScanItem]] = [:]
        for item in allCleanable {
            let cat = JunkCategory.classify(item, home: store.policy.home)
            map[cat, default: []].append(item)
        }
        return JunkCategory.allCases.compactMap { cat in
            guard let list = map[cat], !list.isEmpty else { return nil }
            return (cat, list.sorted { $0.cleanupBytes > $1.cleanupBytes })
        }
    }

    private var redundantInstallers: [ScanItem] {
        store.largeAndInstallerItems.filter {
            ["dmg", "pkg"].contains($0.url.pathExtension.lowercased()) && store.isSelectable($0)
        }
    }

    private var cleanableSelectable: [ScanItem] {
        allCleanable.filter { store.isSelectable($0) && store.failureReasons[$0.id] == nil }
    }

    private var allSafePicked: Bool {
        !cleanableSelectable.isEmpty && cleanableSelectable.allSatisfy { store.isPicked($0.id) }
    }

    private var selectedOnPage: [ScanItem] {
        (allCleanable + redundantInstallers).filter { store.isSelectable($0) && store.isPicked($0.id) }
    }

    var body: some View {
        let pickedItems = selectedOnPage
        let pickedBytes = ScanStore.cleanupSum(pickedItems)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { store.showingSmartCleanDetail = false }
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                .buttonStyle(ToolbarButtonStyle(tinted: false))

                VStack(alignment: .leading, spacing: 2) {
                    Text("垃圾清理分类明细").font(.system(size: 18, weight: .bold))
                    Text("按应用、浏览器、AI 工具、开发缓存与日志归类；勾选即可一键清理，取消勾选即可跳过。")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                }
                Spacer()
                if !cleanableSelectable.isEmpty {
                    Button(allSafePicked ? "取消全选" : "全选安全缓存") {
                        let next = !allSafePicked
                        for item in cleanableSelectable {
                            store.setCleanupSelected(item, selected: next)
                        }
                    }
                    .buttonStyle(ToolbarButtonStyle(tinted: false))
                    .disabled(store.isCleaning)
                }
                Button(pickedBytes > 0 ? "立即清理 \(ByteFormat.string(pickedBytes))" : "立即清理") {
                    store.reviewCleanup(only: Set(pickedItems.map(\.id)))
                }
                .buttonStyle(HeroButtonStyle())
                .disabled(pickedItems.isEmpty || store.isCleaning)
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 12)

            ScrollView {
                GlassGroup {
                    VStack(alignment: .leading, spacing: 14) {
                        if allCleanable.isEmpty && redundantInstallers.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 28))
                                    .foregroundStyle(Theme.green)
                                Text("当前没有可清理的缓存项").font(.system(size: 15, weight: .semibold))
                                Text("可返回智能体检进行全盘深度扫描，或前往「文件整理」清理大文件与重复副本。")
                                    .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 220)
                            .appleGroupedCard(radius: 14)
                        } else {
                            ForEach(categorizedGroups, id: \.category.id) { group in
                                categoryCard(group.category, items: group.items)
                            }

                            if !redundantInstallers.isEmpty {
                                installersCard
                            }
                        }

                        if !result.chatApps.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("通讯与办公数据（聊天记录受保护，展开查看原应用清理指引）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.ink2)
                                VStack(spacing: 0) {
                                    ForEach(Array(result.chatApps.enumerated()), id: \.element.id) { index, app in
                                        if index > 0 { InsetHairlineDivider(leading: 48) }
                                        DisclosureGroup {
                                            VStack(alignment: .leading, spacing: 8) {
                                                if let parts = app.parts, !parts.isEmpty {
                                                    HStack(spacing: 12) {
                                                        ForEach(parts) { part in
                                                            let label: String = switch part.kind {
                                                            case .cache: "缓存"
                                                            case .media: "图片视频与文件"
                                                            case .records: "聊天记录"
                                                            case .drive: "微盘"
                                                            case .other: "其他"
                                                            }
                                                            Text("\(label) \(ByteFormat.string(part.bytes))")
                                                                .font(.system(size: 11.5))
                                                                .foregroundStyle(Theme.ink2)
                                                                .monospacedDigit()
                                                        }
                                                    }
                                                }
                                                let path = ChatGuide.path(for: app.id).joined(separator: " → ")
                                                Text("应用内路径：\(path)")
                                                    .font(.system(size: 12, weight: .medium))
                                                    .foregroundStyle(Theme.blue)
                                                ForEach(ChatGuide.steps(for: app.id), id: \.title) { step in
                                                    Text("· \(step.title)：\(step.text)")
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(Theme.ink2)
                                                        .fixedSize(horizontal: false, vertical: true)
                                                }
                                                HStack {
                                                    Spacer()
                                                    Button("打开 \(app.name)") { store.openApp(bundleID: app.id) }
                                                        .buttonStyle(ToolbarButtonStyle(tinted: false))
                                                }
                                            }
                                            .padding(.top, 8)
                                            .padding(.bottom, 4)
                                        } label: {
                                            HStack {
                                                IconTile(symbol: "message.fill", tint: Theme.green, size: 24)
                                                Text(app.name).font(.system(size: 13.5, weight: .medium))
                                                Spacer()
                                                Text(app.bytes.map(ByteFormat.string) ?? "需完全磁盘访问")
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(app.bytes == nil ? Theme.amber : Theme.ink)
                                                    .monospacedDigit()
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                    }
                                }
                                .appleGroupedCard(radius: 14)
                            }
                        }

                        let readOnlyData = store.shownItems.filter {
                            $0.kind == .review && !store.isDecidable($0) && !CreativeApp.isReviewCache($0.url) && ($0.bytes >= 100_000_000 || $0.swiftModuleStamp != nil)
                        }.sorted { $0.bytes > $1.bytes }
                        if !readOnlyData.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("AI 与软件本地保留数据（仅供空间参考，小清不会自动删除）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.ink2)
                                VStack(spacing: 0) {
                                    ForEach(Array(readOnlyData.enumerated()), id: \.element.id) { index, item in
                                        if index > 0 { InsetHairlineDivider(leading: 48) }
                                        let info = ItemPresentation.info(for: item)
                                        HStack(spacing: 10) {
                                            IconTile(symbol: info.symbol, tint: Theme.ink3, size: 24)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(info.title).font(.system(size: 13, weight: .medium))
                                                Text(item.note).font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineLimit(1)
                                            }
                                            Spacer()
                                            Text(ByteFormat.string(item.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                            Button("在访达中显示", systemImage: "folder") {
                                                store.revealInFinder(item.url)
                                            }
                                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.ink2)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                    }
                                }
                                .appleGroupedCard(radius: 14)
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 26)
                }
            }
        }
    }

    private func categoryCard(_ category: JunkCategory, items: [ScanItem]) -> some View {
        let selectable = items.filter { store.isSelectable($0) && store.failureReasons[$0.id] == nil }
        let picked = selectable.filter { store.isPicked($0.id) }
        let allOn = !selectable.isEmpty && picked.count == selectable.count
        let expanded = store.expandedJunkCategories.contains(category.id)
        let totalBytes = ScanStore.cleanupSum(items)
        let pickedBytes = ScanStore.cleanupSum(picked)
        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                ToolCheckbox(on: allOn)
                    .opacity(selectable.isEmpty ? 0.35 : 1)
                    .onTapGesture {
                        guard !selectable.isEmpty, !store.isCleaning else { return }
                        let next = !allOn
                        for item in selectable { store.setCleanupSelected(item, selected: next) }
                    }
                IconTile(symbol: category.symbol, tint: category.tint, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(category.title).font(.system(size: 14, weight: .bold))
                        Text("\(items.count) 项")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.ink3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.fill(0.06)))
                    }
                    if pickedBytes > 0 && pickedBytes < totalBytes {
                        Text("已选 \(ByteFormat.string(pickedBytes)) / 共 \(ByteFormat.string(totalBytes))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.blue)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 10)
                Text(ByteFormat.string(totalBytes))
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(picked.isEmpty ? Theme.ink3 : Theme.ink)
                    .monospacedDigit()
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                    .frame(width: 18)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.fill(0.02))
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.16)) {
                    if expanded {
                        store.expandedJunkCategories.remove(category.id)
                    } else {
                        store.expandedJunkCategories.insert(category.id)
                    }
                }
            }

            if expanded {
                ForEach(items) { item in
                    InsetHairlineDivider(leading: 54)
                    cacheRow(item)
                }
            }
        }
        .appleGroupedCard(radius: 14)
    }

    private var installersCard: some View {
        let total = ScanStore.cleanupSum(redundantInstallers)
        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                IconTile(symbol: "shippingbox.fill", tint: Theme.violet, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("磁盘中的软件安装包（DMG / PKG）")
                        .font(.system(size: 14, weight: .bold))
                    Text("默认不勾选；勾选后将与以上缓存一并移到废纸篓（可在访达恢复）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink2)
                }
                Spacer(minLength: 10)
                Text(ByteFormat.string(total))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.ink2)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.fill(0.02))

            ForEach(redundantInstallers) { item in
                InsetHairlineDivider(leading: 54)
                let picked = store.isPicked(item.id)
                HStack(spacing: 11) {
                    ToolCheckbox(on: picked, amber: true)
                        .onTapGesture { store.toggleSelection(item) }
                    Image(nsImage: ItemPresentation.icon(forPath: item.url.path))
                        .resizable()
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            if item.note.hasPrefix("已安装") {
                                ToolTag(text: "已安装", tint: Theme.green)
                            }
                        }
                        Text(item.note)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 10)
                    Text(ByteFormat.string(item.bytes))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                    Button("在访达中显示", systemImage: "folder") {
                        store.revealInFinder(item.url)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink2)
                    .help("在访达中显示")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .onTapGesture { store.toggleSelection(item) }
            }
        }
        .appleGroupedCard(radius: 14)
    }

    private func cacheRow(_ item: ScanItem) -> some View {
        let blocked = store.deferredBrowsers[item.id]
        let failure = store.failureReasons[item.id]
        let picked = store.isPicked(item.id)
        let info = ItemPresentation.info(for: item)
        return HStack(spacing: 11) {
            if let _ = failure {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.amber)
                    .frame(width: 18)
            } else if blocked == nil {
                ToolCheckbox(on: picked)
                    .onTapGesture { store.toggleSelection(item) }
            } else {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(Theme.amber)
                    .frame(width: 18)
            }
            if let icon = info.icon {
                Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            } else {
                IconTile(symbol: info.symbol, tint: failure != nil ? Theme.amber : Theme.blue, size: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(failure.map { "未清理：\($0)" } ?? blocked.map { "退出 \($0) 后可释放" } ?? item.note)
                    .font(.system(size: 12))
                    .foregroundStyle((failure != nil || blocked != nil) ? Theme.amber : Theme.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            Text(ByteFormat.string(item.cleanupBytes))
                .font(.system(size: 13.5, weight: .semibold))
                .monospacedDigit()
            if failure != nil {
                Button("重试") {
                    store.retryFailedCacheItem(item)
                }
                .buttonStyle(ToolbarButtonStyle(tinted: true))
                .disabled(store.isCleaning)
            }
            Button("在访达中显示", systemImage: "folder") {
                store.revealInFinder(item.url)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink2)
            .help("在访达中显示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            if blocked == nil && failure == nil { store.toggleSelection(item) }
        }
        .contextMenu {
            if failure != nil {
                Button("重试清理") { store.retryFailedCacheItem(item) }
            }
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("不再清理此项") { store.ignore([item]) }
        }
    }
}
