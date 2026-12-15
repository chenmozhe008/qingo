import SwiftUI

/// Only operate on the currently visible directory.
struct SpaceLensControls: View {
    @ObservedObject var lens: SpaceLensStore

    var body: some View {
        HStack(spacing: 8) {
            if !lens.showCategoryMap && !lens.collector.isEmpty {
                Button("取消勾选") { lens.clearCollector() }
                    .buttonStyle(ToolbarButtonStyle())
                    .help("清除当前目录的全部勾选")
            }
            if let label = lens.trashReviewTitle {
                Button(label) { lens.requestTrashReview() }
                    .buttonStyle(ToolbarButtonStyle(tinted: true))
                    .accessibilityHint("先核对已选项目，确认后才会移到废纸篓")
                    .help("先核对已选项目，确认后才会移到废纸篓")
            }
        }
        .background { LensSelectionKeys(lens: lens).accessibilityHidden(true) }
        .sheet(isPresented: Self.reviewVisibility(lens)) {
            SpaceLensCollectorSheet(lens: lens)
        }
    }

    /// A system dismissal must go through the same cancellation as the close and Escape buttons.
    static func reviewVisibility(_ lens: SpaceLensStore) -> Binding<Bool> {
        Binding(get: { lens.showingCollector }, set: { shown in
            if !shown { lens.cancelTrashReview() }
        })
    }
}

struct SpaceLensCollectorSheet: View {
    @ObservedObject var lens: SpaceLensStore

    var body: some View {
        let folders = lens.collector.lazy.filter(\.isDirectory).count
        let files = lens.collector.count - folders
        VStack(spacing: 0) {
            HStack {
                Text("确认移到废纸篓").font(.title2.bold())
                Spacer()
                Text("已选 \(lens.collector.count) 项 · 约 \(ByteFormat.string(lens.collectorBytes))")
                    .foregroundStyle(.secondary).monospacedDigit()
                Button("关闭并取消选择", systemImage: "xmark.circle.fill") { lens.cancelTrashReview() }
                    .buttonStyle(.plain).labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 17))
                    .help("关闭并取消全部选择")
            }
            .padding(20)
            if folders > 0 {
                let fileText = files > 0 ? "，另有 \(files) 个文件" : ""
                Text("已选 \(folders) 个文件夹，包含其中的全部内容\(fileText)。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 12)
            }
            Divider()
            if lens.collector.isEmpty {
                ContentUnavailableView("未选择项目", systemImage: "checklist",
                    description: Text("点按左侧方框可选择多项。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lens.collector) { item in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                                    .foregroundStyle(Theme.blue)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(item.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                                        Text(item.isDirectory ? "整个文件夹，含全部内容" : "文件")
                                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                                    }
                                    Text(verbatim: item.url.path)
                                        .font(.callout).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                        .accessibilityLabel(item.url.path)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(item.url.path)
                                Text(ByteFormat.string(item.bytes)).monospacedDigit().fixedSize()
                                Button("取消选择") { lens.toggleCollector(item) }
                                    .buttonStyle(.link).fixedSize()
                                    .help("只取消选择，不会移动文件")
                                    .accessibilityLabel("取消选择 \(item.url.path)")
                            }
                            .padding(.vertical, 13)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            Divider()
            if let message = lens.message, !lens.collector.isEmpty {
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 10)
            }
            HStack(spacing: 12) {
                Button("取消", role: .cancel) { lens.cancelTrashReview() }
                    .keyboardShortcut(.cancelAction)
                    .help("关闭并取消全部选择")
                Spacer()
                Text("可在访达中恢复。清空废纸篓后才会释放空间。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("移到废纸篓", role: .destructive) { lens.trashCollectorConfirmed() }
                    .foregroundStyle(.red)
                    .disabled(lens.collector.isEmpty || !lens.currentSnapshot)
            }
            .padding(20)
        }
        .frame(width: 600, height: 440)
    }
}

/// Kept outside the scrolling list. No invented denominator while reading a directory.
struct LensDirectoryStatus: View {
    @ObservedObject var lens: SpaceLensStore
    var body: some View {
        HStack(spacing: 12) {
            if lens.isLoading {
                if lens.progressTotal > 0 {
                    Text(lens.scanLabel).font(.body.weight(.semibold)).monospacedDigit().fixedSize()
                    ProgressView(value: Double(lens.progressCount), total: Double(lens.progressTotal))
                        .progressViewStyle(.linear)
                        .accessibilityLabel("当前文件夹统计进度")
                        .accessibilityValue(lens.scanLabel)
                } else {
                    if !lens.isPaused { ProgressView().controlSize(.small) }
                    Text(lens.scanLabel).font(.body.weight(.semibold))
                    Spacer(minLength: 0)
                }
                if lens.showingPrevious {
                    Text("下方为上次结果").foregroundStyle(.secondary).fixedSize()
                }
                Button(lens.isPaused ? "继续" : "暂停", systemImage: lens.isPaused ? "play.fill" : "pause.fill") {
                    if lens.isPaused { lens.resume() } else { lens.pause() }
                }
                .buttonStyle(.bordered).fixedSize()
            } else if let reason = lens.staleReason {
                if lens.isRechecking { ProgressView().controlSize(.small) }
                Text(reason == "上次统计" ? "正在核对上次统计" :
                     reason == "目录有变化" ? "文件夹有变化，正在核对" : reason)
                    .fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let date = lens.lastScanned {
                    Text(date.formatted(.dateTime.hour().minute().second())).monospacedDigit().foregroundStyle(.secondary)
                }
                if !lens.isRechecking { LensRefreshButton(lens: lens) }
            } else {
                LensItemButton(lens: lens, kind: .all, label: "全选",
                    help: "仅勾选本层可移到废纸篓的普通文件。跳过文件夹、同步目录和受保护的项目。再次点按取消全部勾选。",
                    checked: lens.selectionState == .all, mixed: lens.selectionState == .partial, enabled: lens.canSelectAll) { _ in
                    lens.toggleAll()
                }
                .frame(width: 54, height: 22, alignment: .leading)
                if lens.selectingAll { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                if let date = lens.lastScanned {
                    Text("\(lens.showingCheckedSizes ? "上次统计" : "统计于") \(date.formatted(.dateTime.hour().minute().second()))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text("\(lens.entries.count) 项 · \(ByteFormat.string(lens.totalBytes))")
                    .monospacedDigit().fontWeight(.medium)
                LensRefreshButton(lens: lens)
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill(0.05)))
    }
}

struct LensRefreshButton: View {
    let lens: SpaceLensStore
    var body: some View {
        Button("刷新统计", systemImage: "arrow.clockwise") { lens.refresh() }
            .buttonStyle(.bordered).fixedSize()
            .help("重新统计当前文件夹的占用空间")
            .accessibilityIdentifier("SpaceLens.Refresh")
    }
}
