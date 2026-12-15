import AppKit
import SwiftUI

/// Interactive Space Lens drill-down store powered by `FastSizeCalculator`.
/// Lets users explore any folder layer-by-layer with semantic labels and safe contextual actions.
@MainActor
final class SpaceLensStore: ObservableObject {
    @Published var isPresented = false
    @Published var showCategoryMap = false {
        didSet {
            guard oldValue != showCategoryMap else { return }
            if showCategoryMap { leaveDirectoryPage() }
            else { enterDirectoryPage() }
        }
    }
    @Published private(set) var currentDirectory: URL
    @Published private(set) var breadcrumbs: [URL] = []
    // Publish one consistent snapshot. Neither hover nor row rendering should touch the disk.
    struct RowReview: Sendable {
        enum Badge: Sendable { case cache, chat, protected, ignored, sync, snapshot }
        let explanation: EntryExplanation?
        let badge: Badge?
        let protected: Bool
    }

    private struct Listing: Sendable {
        let entries: [FastSizeCalculator.ChildEntry]
        let reviews: [URL: RowReview]
        let total: Int64
        let eligible: Set<URL>
        let bulkFiles: Set<URL>
        let ignored: Set<String>?
        let identities: [URL: SpaceLensIdentity]

        init(_ entries: [FastSizeCalculator.ChildEntry] = [], reviews: [URL: RowReview] = [:],
             eligible: Set<URL> = [], ignored: Set<String>? = nil) {
            self.eligible = eligible
            self.bulkFiles = Set(entries.lazy.filter { !$0.isDirectory && eligible.contains($0.id) }.map(\.id))
            self.ignored = ignored
            self.identities = Dictionary(uniqueKeysWithValues: entries.compactMap { item in item.trashIdentity.map { (item.id, $0) } })
            self.entries = entries
            self.reviews = reviews
            self.total = entries.reduce(0) { sum, child in
                let result = sum.addingReportingOverflow(child.bytes)
                return result.overflow ? Int64.max : result.partialValue
            }
        }

        func excluding(_ ids: Set<URL>) -> Self {
            guard !ids.isEmpty else { return self }
            return Self(entries.filter { !ids.contains($0.id) }, reviews: reviews.filter { !ids.contains($0.key) },
                        eligible: eligible.subtracting(ids), ignored: ignored)
        }
    }

    @Published private var listing = Listing()
    var entries: [FastSizeCalculator.ChildEntry] { listing.entries }
    var totalBytes: Int64 { listing.total }
    private var directoryID: LensDirectoryIdentity?
    @Published private var deferredSort: Listing?
    @Published private(set) var progressCount = 0
    @Published private(set) var progressTotal = 0
    @Published private(set) var selectingAll = false
    private var selectionTask: Task<Void, Never>?
    var showingPrevious: Bool { isLoading && directoryID != nil }
    var sortDeferred: Bool { deferredSort != nil }
    var canSelectAll: Bool {
        currentSnapshot && !showingCollector && !showCategoryMap && !selectingAll &&
            !listing.bulkFiles.isEmpty && listing.ignored == ignoredPaths()
    }
    var scanLabel: String {
        if progressTotal == 0 { return isPaused ? "已暂停读取" : "正在读取目录…" }
        let state = isPaused ? "已暂停" : showingPrevious ? "正在更新" : "正在统计"
        return "\(state)  \(progressCount) / \(progressTotal) 项"
    }

    private func cancelSelectAll() {
        selectionTask?.cancel()
        selectionTask = nil
        if selectingAll { selectingAll = false }
    }

    // Keep a plain click distinct from an explicit checkbox. The last eligible interaction
    // anchors a range by identity, not index. Highlight and Quick Look never check a row.
    private var browseAnchor: URL?
    private var rangeAnchor: URL?
    private var activeSelectionAnchor: URL? {
        if let browseAnchor, listing.bulkFiles.contains(browseAnchor) { return browseAnchor }
        guard let rangeAnchor, selectedIDs.contains(rangeAnchor), listing.bulkFiles.contains(rangeAnchor) else { return nil }
        return rangeAnchor
    }

    func selectCurrentDirectory() {
        guard canSelectAll else { return }
        browseAnchor = nil
        rangeAnchor = nil
        highlightedURL = nil
        resolveSelection()
    }

    private func selectRange(to item: FastSizeCalculator.ChildEntry, adding: Bool) {
        guard !showingCollector, !showCategoryMap, !item.isDirectory, isSelectable(item) else { return }
        cancelSelectAll()
        let origin = activeSelectionAnchor
        browseAnchor = nil
        guard let anchor = origin else {
            // Shift without an anchor starts at the clicked row; it never selects from row zero.
            rangeAnchor = item.id
            resolveSelection(range: (item.id, item.id), adding: adding)
            return
        }
        rangeAnchor = anchor
        resolveSelection(range: (anchor, item.id), adding: adding)
    }

    /// Resolve against a frozen copy of the displayed order, not a newly sorted list.
    /// Recheck IDs and exclusions off the UI thread; a later click/navigation supersedes the request.
    private func resolveSelection(range: (URL, URL)? = nil, adding: Bool = false) {
        guard canSelectAll, let identity = directoryID else { return }
        let snapshot = listing, request = requestID, directory = currentDirectory
        let retained = adding ? selectedIDs : Set<URL>()
        selectingAll = true
        selectionTask = Task.detached(priority: .userInitiated) { [weak self] in
            var chosen = [FastSizeCalculator.ChildEntry]()
            let bounds: ClosedRange<Int>?
            if let (start, end) = range {
                guard let a = snapshot.entries.firstIndex(where: { $0.id == start }),
                      let b = snapshot.entries.firstIndex(where: { $0.id == end }) else {
                    await self?.applySelection([], request: request, valid: false)
                    return
                }
                bounds = min(a, b)...max(a, b)
            } else {
                bounds = nil
            }
            for (index, item) in snapshot.entries.enumerated() {
                guard !Task.isCancelled else { return }
                guard bounds?.contains(index) != false || retained.contains(item.id),
                      snapshot.bulkFiles.contains(item.id), !item.isDirectory else { continue }
                guard SpaceLensTrashGuard.allows(item, protected: snapshot.reviews[item.id]?.protected ?? true,
                                                 ignored: snapshot.ignored),
                      let checked = SpaceLensIdentity.read(item.url, isDirectory: item.isDirectory),
                      checked == item.trashIdentity else { continue }
                chosen.append(item)
            }
            guard !Task.isCancelled else { return }
            if let (start, end) = range,
               !chosen.contains(where: { $0.id == start }) || !chosen.contains(where: { $0.id == end }) {
                await self?.applySelection([], request: request, valid: false)
                return
            }
            await self?.applySelection(chosen, request: request, valid: identity.matches(directory))
        }
    }

    private func applySelection(_ chosen: [FastSizeCalculator.ChildEntry], request: UUID, valid: Bool) {
        guard !Task.isCancelled, requestID == request else { return }
        selectingAll = false
        guard valid, canSelectAll else {
            clearCollector()
            message = "项目已变化，请重新统计后再选。"
            return
        }
        message = nil
        collector = chosen
    }

    // A plain click, including Cmd-click, is browse-only. Shift is a separate user action.
    @Published private(set) var highlightedURL: URL?
    var previewItem: @MainActor (URL) -> Void = { QuickLookPreviewController.shared.preview($0) }

    @discardableResult
    func previewHighlighted(_ entry: FastSizeCalculator.ChildEntry) -> Bool {
        highlightedURL == entry.id && preview(entry)
    }

    @discardableResult
    func preview(_ entry: FastSizeCalculator.ChildEntry) -> Bool {
        guard !showingCollector, !showCategoryMap, !isStale,
              listing.entries.contains(entry) else { return false }
        previewItem(entry.url)
        return true
    }

    func click(_ entry: FastSizeCalculator.ChildEntry, count: Int, modifiers: NSEvent.ModifierFlags) {
        guard !showingCollector, !showCategoryMap, listing.entries.contains(entry) else { return }
        if count == 1 {
            if modifiers.contains(.shift) {
                if let anchor = activeSelectionAnchor, anchor != entry.id, !entry.isDirectory, isSelectable(entry) {
                    check(entry, modifiers: modifiers)
                    return
                }
            } else {
                if modifiers.contains(.command) { cancelSelectAll() } else { clearCollector() }
                rangeAnchor = nil
                browseAnchor = !entry.isDirectory && isSelectable(entry) ? entry.id : nil
            }
            highlightedURL = entry.id
        } else if count == 2 {
            if entry.isDirectory {
                navigate(to: entry.url)
            } else {
                highlightedURL = entry.id
                previewHighlighted(entry)
            }
        }
    }

    @Published private(set) var showingCollector = false
    private var requestID = UUID()
    private var selectedIDs: Set<URL> = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    @Published private(set) var collector: [FastSizeCalculator.ChildEntry] = [] {
        didSet {
            selectedIDs = Set(collector.map(\.id))
            if let anchor = rangeAnchor, !selectedIDs.contains(anchor) { rangeAnchor = nil }
            if collector.isEmpty, let sorted = deferredSort {
                listing = sorted
                deferredSort = nil
            }
        }
    }
    var trashReviewTitle: String? {
        !currentSnapshot || collector.isEmpty || selectingAll ? nil : "查看已选（\(collector.count)）"
    }

    func requestTrashReview() {
        guard trashReviewTitle != nil, !showCategoryMap, directoryID != nil else { return }
        message = nil
        showingCollector = true
    }

    func cancelTrashReview() {
        // Repeated system dismiss notifications must not clear a later, unrelated selection.
        guard showingCollector else { return }
        clearCollector()
    }

    func check(_ item: FastSizeCalculator.ChildEntry, modifiers: NSEvent.ModifierFlags = []) {
        guard !showingCollector, !showCategoryMap, isSelectable(item) else { return }
        // Whole folders require a separate checkbox press, never a range gesture.
        if modifiers.contains(.shift) && item.isDirectory { return }
        highlightedURL = nil
        if modifiers.contains(.shift) {
            selectRange(to: item, adding: modifiers.contains(.command))
        } else {
            toggleCollector(item)
        }
    }
    @Published private(set) var currentDiff: SpaceLensHistory.DirectoryDiff?

    var collectorBytes: Int64 {
        collector.reduce(0) { sum, item in
            let add = sum.addingReportingOverflow(item.bytes)
            return add.overflow ? Int64.max : add.partialValue
        }
    }

    func isInCollector(_ entry: FastSizeCalculator.ChildEntry) -> Bool {
        selectedIDs.contains(entry.id)
    }

    func toggleCollector(_ entry: FastSizeCalculator.ChildEntry) {
        cancelSelectAll()
        browseAnchor = nil
        if let idx = collector.firstIndex(where: { $0.id == entry.id }) {
            collector.remove(at: idx)
            if collector.isEmpty { cancelTrashReview() }
            return
        }
        guard !isLoading, !showingCollector, !entry.isMeasuring, !showCategoryMap else { return }
        guard directoryID == nil ? canOfferTrash(for: entry) : isSelectable(entry) else { return }
        message = nil
        let candidatePath = entry.url.path
        if collector.contains(where: { candidatePath.hasPrefix($0.url.path + "/") }) {
            message = "「\(entry.name)」的上级文件夹已选中。"
            return
        }
        collector.removeAll { $0.url.path.hasPrefix(candidatePath + "/") }
        collector.append(entry)
        rangeAnchor = entry.id
    }

    func clearOnBlankClick() {
        guard !showingCollector, !showCategoryMap else { return }
        clearCollector()
    }

    func clearCollector() {
        cancelSelectAll()
        highlightedURL = nil
        browseAnchor = nil
        rangeAnchor = nil
        collector.removeAll()
        showingCollector = false
    }

    private var localEditStamp: LensChangeStamp?
    // Root-level changes invalidate the entire confirmation, even if a selected item
    // happened to survive unchanged. Subsequent batches use the post-move timestamp.
    func reviewStillCurrent() -> Bool {
        guard showingCollector, !showCategoryMap, !collector.isEmpty, currentSnapshot,
              let identity = directoryID, identity.matches(currentDirectory),
              let expected = active?.stamp ?? localEditStamp,
              LensChangeStamp.read(currentDirectory) == expected, listing.ignored == ignoredPaths()
        else { return false }
        return true
    }

    func trashCollectorConfirmed() {
        guard showingCollector, !showCategoryMap else { return }
        expireIfNeeded()
        guard reviewStillCurrent() else {
            if !isStale { markStale("目录有变化") }
            return
        }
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
        removeRows(removedIDs)
        collector.removeAll { removedIDs.contains($0.id) }
        if !movedLog.isEmpty {
            // No other cached folder (including an ancestor) may retain a stale total after a move.
            sessions.removeAll()
            recent.removeAll()
            active = nil
            localEditStamp = LensChangeStamp.read(currentDirectory)
            CleanupLog.record("空间透视批量清理", moved: movedLog, failedCount: failed)
        }
        if collector.isEmpty { showingCollector = false }
        let freed = movedLog.reduce(Int64(0)) { $0 > Int64.max - $1.bytes ? Int64.max : $0 + $1.bytes }
        if failed > 0 || localEditStamp == nil { markStale("目录有变化") }
        message = failed == 0
            ? "已将选中的 \(movedLog.count) 项（约 \(ByteFormat.string(freed))）移到废纸篓。"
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

    private func removeRows(_ ids: Set<URL>) {
        deferredSort = deferredSort?.excluding(ids)
        listing = listing.excluding(ids)
        if let highlightedURL, ids.contains(highlightedURL) { self.highlightedURL = nil }
    }

    func dismissMessage() { message = nil }

    func open(at directory: URL? = nil) {
        let target = CanonicalPath.url(directory ?? rootHome)
        isPresented = true
        navigate(to: target)
    }

    // Session cache is memory-only. Path selects a candidate; identity, mount and timestamps
    // are checked off the main thread before any rows become actionable.
    private struct Saved: Sendable {
        let scan: LensScan
        var final: Listing?
        var completed: Date?
        var verified: Date?
        var diff: SpaceLensHistory.DirectoryDiff?
        var previous: Listing?
        var previousDate: Date?
        var changed = false
    }
    private var sessions: [String: Saved] = [:]
    private var recent = [String]()
    private var volumeMonitor: LensVolumeMonitor?
    private var active: LensScan?
    private var expiry: Task<Void, Never>?
    private var refreshRequested = false
    private var leftPage = false
    private var suspendedBySwitch = false
    @Published private(set) var isPaused = false
    @Published private(set) var lastScanned: Date?
    @Published private(set) var staleReason: String?
    @Published private(set) var isRechecking = false
    private var lastVerified: Date?
    private(set) var verificationCount = 0
    var showingCheckedSizes: Bool { lastVerified != nil }
    var now: @MainActor () -> Date = { Date() }
    var maxWorkers = 6
    var siblingFinished: (@Sendable (URL) -> Void)?
    var cachedDirectoryCount: Int { sessions.count }
    var isStale: Bool { staleReason != nil }
    var hasStarted: Bool { isLoading || active != nil || staleReason != nil }
    var currentSnapshot: Bool {
        !isLoading && !isPaused && !isStale && (lastVerified ?? lastScanned).map { age($0) < 300 } == true
    }
    private func age(_ date: Date) -> TimeInterval {
        let dt = now().timeIntervalSince(date)
        return dt < 0 ? .infinity : dt
    }

    enum SelectionState { case none, partial, all }
    var selectionState: SelectionState {
        let count = collector.lazy.filter { !$0.isDirectory }.count
        guard count > 0 else { return .none }
        return listing.bulkFiles.count == count ? .all : .partial
    }
    func toggleAll() {
        guard canSelectAll else { return }
        if selectionState == .all { clearCollector() }
        else { selectCurrentDirectory() }
    }

    private func remember(_ saved: Saved) {
        let key = saved.scan.target.path
        recent.removeAll { $0 == key }
        recent.append(key)
        sessions[key] = saved
        // The active folder is never truncated. Limit other sessions by both count and rows.
        while recent.count > 1 && (recent.count > 8 || sessions.values.reduce(0, { $0 + $1.scan.initial.count }) > 20_000) {
            sessions.removeValue(forKey: recent.removeFirst())?.scan.stop()
        }
    }

    private func discard(_ path: String) {
        recent.removeAll { $0 == path }
        sessions.removeValue(forKey: path)?.scan.stop()
    }

    func volumeChanged(_ root: URL) {
        let path = root.path
        func includes(_ name: String) -> Bool { path == "/" || name == path || name.hasPrefix(path + "/") }
        for key in recent where includes(key) { discard(key) }
        if includes(currentDirectory.path) { invalidate(requestID) }
    }

    private func stopWork() {
        active?.stop()
        loadTask?.cancel()
        loadTask = nil
        isRechecking = false
        expiry?.cancel()
        expiry = nil
        cancelSelectAll()
        requestID = UUID()
    }

    func pause() {
        guard isLoading, !isPaused else { return }
        stopWork()
        if let active { progressCount = active.count }
        isPaused = true
    }

    func resume() {
        guard isPaused, !showCategoryMap else { return }
        suspendedBySwitch = false
        start(currentDirectory, refreshing: refreshRequested)
    }

    func leaveDirectoryPage() {
        guard !leftPage else { return }
        leftPage = true
        if isRechecking { stopWork() }
        clearCollector()
        highlightedURL = nil
        if isLoading && !isPaused {
            suspendedBySwitch = true
            pause()
        }
    }

    func enterDirectoryPage() {
        guard !showCategoryMap else { return }
        let returning = leftPage
        leftPage = false
        if isPaused && suspendedBySwitch { resume() }
        else if !hasStarted || (returning && !isLoading && active != nil) {
            start(currentDirectory, refreshing: false)
        } else {
            expireIfNeeded()
        }
    }

    func navigate(to directory: URL) {
        if directory.path == currentDirectory.path && hasStarted {
            expireIfNeeded()
            return
        }
        start(directory, refreshing: false)
    }

    func refresh() {
        guard !isLoading || isPaused else { return }
        start(currentDirectory, refreshing: true)
    }

    private func start(_ directory: URL, refreshing: Bool) {
        refreshRequested = refreshing
        lastVerified = nil
        localEditStamp = nil
        let same = currentDirectory.path == directory.path
        let oldIdentity = same ? directoryID : nil
        stopWork()
        active = nil
        leftPage = false
        suspendedBySwitch = false
        isPaused = false
        staleReason = nil
        browseAnchor = nil
        rangeAnchor = nil
        highlightedURL = nil
        cancelTrashReview()
        if oldIdentity == nil {
            clearCollector()
            listing = Listing()
            directoryID = nil
            lastScanned = nil
        }
        deferredSort = nil
        currentDirectory = directory
        breadcrumbs = buildBreadcrumbs(for: directory)
        message = nil
        currentDiff = nil
        isLoading = true
        progressCount = 0
        progressTotal = 0
        let request = requestID, policy = self.policy, home = rootHome, exclusions = ignoredPaths()
        let workers = max(1, min(maxWorkers, 6)), measured = siblingFinished
        if volumeMonitor == nil {
            volumeMonitor = LensVolumeMonitor { [weak self] url in self?.volumeChanged(url) }
        }
        loadTask = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            let target = CanonicalPath.url(directory)
            guard let identity = LensDirectoryIdentity.read(target), let stamp = LensChangeStamp.read(target) else {
                await self?.invalidate(request)
                return
            }
            let scan: LensScan
            if !refreshing, let saved = await self?.sessions[target.path] {
                guard saved.scan.identity == identity, saved.scan.target.path == target.path else {
                    await self?.invalidate(request)
                    return
                }
                let unchanged = !saved.changed && saved.scan.ignored == exclusions && saved.scan.unchanged()
                guard !Task.isCancelled else { return }
                guard identity.matches(target) else { await self?.invalidate(request); return }
                guard await self?.restore(saved, unchanged: unchanged, request: request) == true else { return }
                scan = saved.scan
            } else {
                guard let initial = try? FastSizeCalculator.readImmediateChildren(of: target) else {
                    await self?.invalidate(request)
                    return
                }
                guard !Task.isCancelled else { return }
                guard identity.matches(target) else { await self?.invalidate(request); return }
                scan = LensScan(target: target, identity: identity, stamp: stamp, initial: initial, ignored: exclusions)
                guard await self?.begin(scan, names: Listing(initial), request: request,
                                        keep: identity == oldIdentity) == true else { return }
            }
            let ticker = Task.detached(priority: .utility) { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(240)) } catch { break }
                    guard identity.matches(target) else { await self?.invalidate(request); return }
                    await self?.report(scan.count, request: request)
                }
            }
            defer { ticker.cancel() }
            let sync = LensSyncScope(home: home)
            let stream = FastSizeCalculator.childrenSizeStream(of: target, entries: scan.pending(), maxConcurrent: workers) { item in
                var metadata = item.bytes > 0 ? Self.review(item, home: home, policy: policy, sync: sync) : nil
                let eligible = metadata.map {
                    SpaceLensTrashGuard.allows(item, protected: $0.protected, ignored: exclusions)
                } ?? false
                if !eligible, let review = metadata, let exclusions, !exclusions.isEmpty,
                   exclusions.allSatisfy({ $0.hasPrefix("/") }),
                   SpaceLensTrashGuard.allows(item, protected: review.protected, ignored: []) {
                    metadata = RowReview(explanation: review.explanation, badge: .ignored, protected: review.protected)
                }
                scan.record(.init(item: item, review: metadata, eligible: eligible,
                                  stamp: LensChangeStamp.read(item.url)), request: request)
                measured?(item.url)
            }
            for await _ in stream {
                guard !Task.isCancelled else { return }
            }
            guard !Task.isCancelled, scan.count == scan.initial.count else { return }
            guard identity.matches(target) else { await self?.invalidate(request); return }
            let results = scan.results.values
            let final = Listing(Self.sortedEntries(results.map(\.item)),
                reviews: scan.results.compactMapValues(\.review),
                eligible: Set(results.filter(\.eligible).map { $0.item.id }), ignored: exclusions)
            let stable = scan.ignored == exclusions && scan.unchanged()
            guard !Task.isCancelled else { return }
            let diff = stable ? await LensHistoryWriter.shared.record(target, entries: final.entries, identity: identity) : nil
            guard !Task.isCancelled else { return }
            guard identity.matches(target) else { await self?.invalidate(request); return }
            await self?.complete(scan, final: final, diff: diff, request: request,
                                 changed: !stable || LensChangeStamp.read(target) != scan.stamp)
        }
    }

    private func begin(_ scan: LensScan, names: Listing, request: UUID, keep: Bool) -> Bool {
        guard requestID == request, !Task.isCancelled else { return false }
        refreshRequested = false
        let saved = Saved(scan: scan, previous: keep ? listing : nil, previousDate: keep ? lastScanned : nil)
        return restore(saved, unchanged: true, request: request, names: names)
    }

    @discardableResult
    private func restore(_ saved: Saved, unchanged: Bool, request: UUID, names: Listing? = nil) -> Bool {
        guard requestID == request, !Task.isCancelled else { return false }
        let scan = saved.scan
        active = scan
        remember(saved)
        if currentDirectory != scan.target {
            currentDirectory = scan.target
            breadcrumbs = buildBreadcrumbs(for: scan.target)
        }
        progressTotal = scan.initial.count
        progressCount = scan.count
        if let final = saved.final, let date = saved.completed {
            lastScanned = date
            lastVerified = saved.verified
            finish(final, identity: scan.identity, diff: saved.diff, request: request)
            if unchanged { armExpiry() } else { markStale("目录有变化") }
            return false
        }
        if let previous = saved.previous {
            directoryID = scan.identity
            listing = previous
            lastScanned = saved.previousDate
        } else {
            directoryID = nil
            lastScanned = nil
            collector = []
            listing = names ?? Listing(scan.initial)
        }
        // A checkpoint may still contain name-only rows. Continue its remaining work
        // even when another sibling changed; completion verifies affected rows once.
        scan.claim(request)
        return true
    }

    private func complete(_ scan: LensScan, final: Listing, diff: SpaceLensHistory.DirectoryDiff?,
                          request: UUID, changed: Bool) {
        guard requestID == request, !Task.isCancelled, active === scan else { return }
        scan.stop()
        let date = now()
        remember(Saved(scan: scan, final: final, completed: date, diff: diff, changed: changed))
        lastScanned = date
        finish(final, identity: scan.identity, diff: diff, request: request)
        if changed || scan.ignored != ignoredPaths() { markStale("目录有变化") } else { armExpiry() }
    }

    private func markStale(_ reason: String) {
        stopWork()
        if reason == "目录有变化", let active { sessions[active.target.path]?.changed = true }
        clearCollector()
        staleReason = reason
        isLoading = false
        isPaused = false
        verifyVisibleLevel(reason)
    }

    /// A change to one sibling does not invalidate every measured size. Verify the visible
    /// level once, in place. Never descend into subfolders or perform a second full scan.
    private func verifyVisibleLevel(_ reason: String) {
        guard !leftPage, !showCategoryMap, let identity = directoryID, let date = lastScanned else { return }
        let target = currentDirectory, request = requestID, old = listing, previousScan = active
        let policy = self.policy, home = rootHome, exclusions = ignoredPaths()
        isRechecking = true
        loadTask = Task.detached(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .milliseconds(reason == "目录有变化" ? 280 : 100)) }
            catch { return }
            guard CanonicalPath.isDirect(target), identity.matches(target),
                  let names = try? FastSizeCalculator.readImmediateChildren(of: target) else {
                await self?.invalidate(request)
                return
            }
            let priorResults = previousScan?.results
            let previous = Dictionary(uniqueKeysWithValues: old.entries.map { ($0.id, $0) })
            let present = Set(names.map(\.id))
            let ordered = old.entries.filter { present.contains($0.id) } + names.filter { previous[$0.id] == nil }
            let sync = LensSyncScope(home: home)
            var rows = [LensScan.Result]()
            rows.reserveCapacity(ordered.count)
            for row in ordered {
                guard !Task.isCancelled else { return }
                let existing = previous[row.id]
                let value = LensScan.rechecked(row, previous: existing, previousStamp: priorResults?[row.id]?.stamp)
                let checked = Self.review(value, home: home, policy: policy, sync: sync)
                let eligible = SpaceLensTrashGuard.allows(value, protected: checked.protected, ignored: exclusions)
                let review: RowReview
                if checked.protected { review = checked }
                else if value.trashIdentity == nil {
                    review = RowReview(explanation: nil, badge: .snapshot, protected: true)
                } else if !eligible, value.bytes > 0, let exclusions, !exclusions.isEmpty,
                          SpaceLensTrashGuard.allows(value, protected: false, ignored: []) {
                    review = RowReview(explanation: checked.explanation, badge: .ignored, protected: false)
                } else { review = checked }
                rows.append(.init(item: value, review: review, eligible: eligible, stamp: LensChangeStamp.read(value.url)))
            }
            guard !Task.isCancelled else { return }
            guard identity.matches(target), CanonicalPath.isDirect(target), let stamp = LensChangeStamp.read(target) else {
                await self?.invalidate(request)
                return
            }
            let scan = LensScan(target: target, identity: identity, stamp: stamp, initial: names, ignored: exclusions)
            scan.claim(request)
            for row in rows { scan.record(row, request: request) }
            scan.stop()
            let listing = Listing(rows.map(\.item), reviews: scan.results.compactMapValues(\.review),
                                  eligible: Set(rows.filter(\.eligible).map { $0.item.id }), ignored: exclusions)
            await self?.publishVerified(scan, listing: listing, measurement: date, request: request)
        }
    }

    private func publishVerified(_ scan: LensScan, listing: Listing, measurement: Date, request: UUID) {
        guard !Task.isCancelled, requestID == request, !leftPage, isRechecking else { return }
        isRechecking = false
        guard scan.ignored == ignoredPaths() else { staleReason = "保护设置有变化"; return }
        let verified = now()
        lastVerified = verified
        verificationCount += 1
        active = scan
        localEditStamp = nil
        staleReason = nil
        progressTotal = listing.entries.count
        remember(Saved(scan: scan, final: listing, completed: measurement, verified: verified))
        finish(listing, identity: scan.identity, diff: nil, request: request)
        armExpiry()
    }

    func expireIfNeeded() {
        guard !isLoading, !isStale, let date = lastVerified ?? lastScanned, age(date) >= 300 else { return }
        markStale("上次统计")
    }

    private func armExpiry() {
        expireIfNeeded()
        guard !isStale, let date = lastVerified ?? lastScanned else { return }
        let remaining = max(0, 300 - age(date))
        let request = requestID
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            guard let self, self.requestID == request else { return }
            self.expireIfNeeded()
        }
    }

    private func report(_ count: Int, request: UUID) {
        guard requestID == request, isLoading, !isPaused, count != progressCount else { return }
        progressCount = count
    }

    private func invalidate(_ request: UUID) {
        guard request == requestID else { return }
        stopWork()
        discard(currentDirectory.path)
        active = nil
        highlightedURL = nil
        clearCollector()
        directoryID = nil
        lastScanned = nil
        progressCount = 0
        progressTotal = 0
        listing = Listing()
        isLoading = false
        isPaused = false
        staleReason = "目录不可用"
        message = "暂时无法读取，请检查磁盘连接和文件夹访问权限。"
    }

    private func finish(_ final: Listing, identity: LensDirectoryIdentity, diff: SpaceLensHistory.DirectoryDiff?, request: UUID) {
        guard requestID == request, !Task.isCancelled else { return }
        directoryID = identity
        if let highlightedURL, !final.entries.contains(where: { $0.id == highlightedURL }) { self.highlightedURL = nil }
        if !collector.isEmpty {
            // Hold row positions through refresh only for selections which still refer to the same file.
            let old = Dictionary(uniqueKeysWithValues: collector.map { ($0.id, $0) })
            collector = final.entries.filter {
                final.eligible.contains($0.id) && old[$0.id]?.trashIdentity == $0.trashIdentity
                    && final.ignored == ignoredPaths()
            }
        }
        if collector.isEmpty {
            listing = final
        } else {
            let order = Dictionary(uniqueKeysWithValues: listing.entries.enumerated().map { ($0.element.id, $0.offset) })
            let stable = final.entries.sorted { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
            if stable.map(\.id) != final.entries.map(\.id) { deferredSort = final }
            listing = Listing(stable, reviews: final.reviews, eligible: final.eligible, ignored: final.ignored)
        }
        progressCount = progressTotal
        currentDiff = diff
        isLoading = false
    }

    func pinCurrentAsBaseline() {
        guard currentSnapshot, !entries.isEmpty, let identity = directoryID else { return }
        let target = currentDirectory, snapshot = entries
        Task { await LensHistoryWriter.shared.pin(target, entries: snapshot, identity: identity) }
        currentDiff = nil
        message = "已将当前统计结果设为「\(Self.semanticTitle(for: currentDirectory, home: rootHome))」的对比基线。"
    }

    nonisolated private static func sortedEntries(_ items: [FastSizeCalculator.ChildEntry]) -> [FastSizeCalculator.ChildEntry] {
        items.sorted { lhs, rhs in
            if lhs.isMeasuring != rhs.isMeasuring { return !lhs.isMeasuring }
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func reviewForDisplay(_ entry: FastSizeCalculator.ChildEntry) -> RowReview? {
        listing.reviews[entry.id]
    }

    // The display cache never authorizes moving a file. Re-evaluate the live exclusions on every action.
    func isSelectable(_ entry: FastSizeCalculator.ChildEntry) -> Bool {
        currentSnapshot && directoryID != nil && listing.eligible.contains(entry.id) &&
            listing.identities[entry.id] == entry.trashIdentity && listing.ignored == ignoredPaths()
    }

    func canOfferTrash(for entry: FastSizeCalculator.ChildEntry) -> Bool {
        guard !isLoading, !isStale, !entry.isMeasuring, entry.trashIdentity != nil else { return false }
        let checked = Self.review(entry, home: rootHome, policy: policy, sync: LensSyncScope(home: rootHome))
        return SpaceLensTrashGuard.allows(entry, protected: checked.protected, ignored: ignoredPaths())
    }

    nonisolated private static func review(_ entry: FastSizeCalculator.ChildEntry, home: URL, policy: SafetyPolicy, sync: LensSyncScope) -> RowReview {
        if sync.protects(entry.url) {
            return RowReview(explanation: EntryExplanation(title: entry.name, safety: .protect,
                purpose: "位于同步空间或包含同步目录。", impact: "为避免其他设备或云端的文件也被移除，小清只允许在此浏览。"),
                badge: .sync, protected: true)
        }
        let cache = policy.cacheDescription(for: entry.url, isDirectory: entry.isDirectory)
        let explanation = explanation(for: entry, home: home, policy: policy, cache: cache)
        let path = entry.url.path
        // Never allow trashing top-level system or home-critical directories directly from Space Lens.
        let forbidden = [
            home.path,
            home.appending(path: "Library").path,
            home.appending(path: "Applications").path,
            "/", "/Applications", "/Library", "/System", "/Users", "/Volumes"
        ]
        let protected = forbidden.contains(where: { $0.caseInsensitiveCompare(path) == .orderedSame }) || policy.isProtected(entry.url)
            || policy.hasProtectedDescendant(entry.url) || explanation?.safety == .protect
        let badge: RowReview.Badge?
        if !entry.isDirectory { badge = nil }
        else if entry.name.contains("xinWeChat") || entry.name.contains("WeWorkMac") { badge = .chat }
        else if protected { badge = .protected }
        else if cache != nil { badge = .cache }
        else { badge = nil }
        return RowReview(explanation: explanation, badge: badge, protected: protected)
    }

    /// Revalidate each checked item again immediately before moving, including individual selections.
    func validatedTrashTarget(_ entry: FastSizeCalculator.ChildEntry) -> URL? {
        if let identity = directoryID {
            guard identity.matches(currentDirectory), entry.url.deletingLastPathComponent().path == currentDirectory.path,
                  isSelectable(entry) else { return nil }
        }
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
        guard directoryID != nil, !showCategoryMap, let target = validatedTrashTarget(entry) else { throw ReviewError.unavailable }
        try FileManager.default.trashItem(at: target, resultingItemURL: nil)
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

    nonisolated static func semanticTitle(for url: URL, home: URL) -> String {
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
    nonisolated static func explanation(for entry: FastSizeCalculator.ChildEntry, home: URL, policy: SafetyPolicy) -> EntryExplanation? {
        explanation(for: entry, home: home, policy: policy,
                    cache: policy.cacheDescription(for: entry.url, isDirectory: entry.isDirectory))
    }

    nonisolated private static func explanation(for entry: FastSizeCalculator.ChildEntry, home: URL,
                                               policy: SafetyPolicy, cache: String?) -> EntryExplanation? {
        if let cacheNote = cache {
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

/// A readable directory may be a mount root, read-only, or not deletable. Trash eligibility is separate.
struct LensDirectoryIdentity: Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    private let volume: String?
    private let created: Int
    private let createdNanos: Int

    static func read(_ url: URL) -> Self? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        let uuid = try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        return Self(device: info.st_dev, inode: info.st_ino, volume: uuid,
                    created: info.st_birthtimespec.tv_sec, createdNanos: info.st_birthtimespec.tv_nsec)
    }

    func matches(_ url: URL) -> Bool { Self.read(url) == self }
}

private actor LensHistoryWriter {
    static let shared = LensHistoryWriter()
    func record(_ target: URL, entries: [FastSizeCalculator.ChildEntry], identity: LensDirectoryIdentity) -> SpaceLensHistory.DirectoryDiff? {
        guard !Task.isCancelled else { return nil }
        return SpaceLensHistory.recordAndCompare(directory: target, entries: entries, identity: identity)
    }
    func pin(_ target: URL, entries: [FastSizeCalculator.ChildEntry], identity: LensDirectoryIdentity) {
        SpaceLensHistory.pinBaseline(directory: target, entries: entries, identity: identity)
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
        fileURL: URL? = nil,
        identity: LensDirectoryIdentity? = nil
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
        guard !Task.isCancelled, identity?.matches(directory) != false else { return nil }
        saveAll(all, to: url)
        return resultDiff
    }

    static func pinBaseline(
        directory: URL,
        entries: [FastSizeCalculator.ChildEntry],
        now: Date = Date(),
        fileURL: URL? = nil,
        identity: LensDirectoryIdentity? = nil
    ) {
        let url = fileURL ?? storeURL
        let key = CanonicalPath.url(directory).path
        let current = makeSnapshot(entries: entries, now: now)
        var all = loadAll(from: url)
        all[key] = DirectoryRecord(baseline: current, latest: current)
        guard !Task.isCancelled, identity?.matches(directory) != false else { return }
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
                if store.currentSnapshot && !store.entries.isEmpty {
                    Button("设为对比基线") {
                        store.pinCurrentAsBaseline()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.ink3)
                    .help("记录当前目录各子项大小，后续重新统计时自动对比涨跌")
                }
            }

            if store.sortDeferred {
                Text("已更新大小，取消选择后按大小排序。").font(.callout).foregroundStyle(.secondary)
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

            if store.entries.isEmpty {
                VStack(spacing: 10) {
                    if store.isLoading || store.isRechecking {
                        Text(store.isPaused ? "点「继续」读取文件夹。" : "正在读取文件夹内容…")
                    } else {
                        if store.isStale {
                            Text("暂时无法读取").font(.headline)
                            Text("请检查磁盘连接和文件夹的访问权限。")
                        } else {
                            Text("这个文件夹里没有可统计的项目。")
                        }
                        LensRefreshButton(lens: store)
                    }
                }
                .foregroundStyle(Theme.ink2)
                .frame(maxWidth: .infinity, minHeight: 340, alignment: .center)
            } else {
                let total = max(store.totalBytes, 1)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(store.entries) { entry in
                        VStack(spacing: 0) {
                            if entry.id != store.entries.first?.id {
                                InsetHairlineDivider(leading: 72)
                            }
                            SpaceLensRow(store: store, entry: entry,
                                share: entry.isMeasuring ? 0 : min(max(Double(entry.bytes) / Double(total), 0.01), 1),
                                review: store.reviewForDisplay(entry),
                                delta: store.currentDiff?.childDeltas[entry.name],
                                inBasket: store.isInCollector(entry),
                                highlighted: store.highlightedURL == entry.id,
                                canTrash: store.isSelectable(entry))
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 340, alignment: .top)
                .background { LensBlankTarget(lens: store).accessibilityHidden(true) }
            }
        }
        .padding(16)
        .appleGroupedCard(radius: 14)
    }
}

private struct SpaceLensRow: View {
    let store: SpaceLensStore
    let entry: FastSizeCalculator.ChildEntry
    let share: Double
    let review: SpaceLensStore.RowReview?
    let delta: Int64?
    let inBasket: Bool
    let highlighted: Bool
    let canTrash: Bool
    @State private var hovered = false
    @State private var showingInfo = false

    private var clickTarget: some View {
        LensClickTarget(perform: { clicks, flags in store.click(entry, count: clicks, modifiers: flags) },
                        preview: { store.previewHighlighted(entry) })
            .accessibilityHidden(true)
    }
    private var measuredSize: String {
        if review?.badge == .snapshot && entry.bytes == 0 { return "—" }
        return entry.bytes == 0 && entry.trashIdentity == nil ? "无法核实" : ByteFormat.string(entry.bytes)
    }
    private var title: String { SpaceLensStore.semanticTitle(for: entry.url, home: store.rootHome) }
    private var restriction: String {
        if store.isRechecking { return "正在核对" }
        if store.isStale { return "暂时无法核实" }
        if store.isPaused { return "已暂停" }
        if entry.isMeasuring { return "正在统计" }
        if store.isLoading { return "正在更新" }
        if review?.badge == .sync { return "同步目录" }
        if review?.protected == true { return "受保护" }
        if entry.trashIdentity == nil { return "无法核实" }
        if entry.bytes == 0 { return "未占用空间" }
        if review?.badge == .ignored { return "已忽略或含忽略项" }
        return "无法核实"
    }
    private var interactionHelp: String {
        let scope = canTrash ? (entry.isDirectory ? "文件夹须单独勾选。" : "点名称清除旧勾选，按住 ⇧ 点另一项可连选文件。") : restriction + "，仅供浏览。"
        return scope + (entry.isDirectory ? "双击打开文件夹，点眼睛预览。" : "点眼睛或双击预览。")
    }
    private var accessibilityStatus: String {
        var parts = [entry.isMeasuring ? "正在统计" : measuredSize]
        if !canTrash { parts.append("仅供浏览") }
        if let badge { parts.append(badge.label) }
        if highlighted { parts.append("已高亮") }
        if inBasket { parts.append("已勾选") }
        return parts.joined(separator: "，")
    }

    private var badge: (label: String, tint: Color)? {
        switch review?.badge {
        case .cache: ("可清理缓存", Theme.blue)
        case .chat: ("聊天受保护", Theme.green)
        case .sync: ("同步保护", Theme.ink3)
        case .snapshot: (entry.bytes > 0 ? "上次大小" : "未核实", Theme.ink3)
        case .protected: ("受保护", Theme.ink3)
        case .ignored: ("已忽略或含忽略项", Theme.ink3)
        case nil: !canTrash && !store.isLoading && !store.isStale ? (restriction, Theme.ink3) : nil
        }
    }

    @ViewBuilder
    private var selectionControl: some View {
        if canTrash || inBasket {
            let scope = entry.isDirectory ? "整个文件夹（含全部内容）" : "文件"
            LensItemButton(lens: store, kind: .check, label: "\(title)，\(scope)",
                           help: canTrash ? (inBasket ? "取消选择" : "选择\(scope)") + (entry.isDirectory ? "，须单独勾选" : "，按住 ⇧ 可连选文件") : interactionHelp,
                           checked: inBasket, enabled: canTrash) { store.check(entry, modifiers: $0) }
                .frame(width: 18, height: 20)
        } else {
            Image(systemName: store.isLoading || store.isRechecking ? "clock" : "lock.fill")
                .foregroundStyle(Theme.ink3)
                .frame(width: 18, height: 20)
                .accessibilityHidden(true)
                .help(interactionHelp)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            selectionControl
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
                    Spacer(minLength: 0)
                }
                GeometryReader { geo in
                    if !entry.isMeasuring && entry.bytes > 0 {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(Theme.blue.opacity(0.32))
                            .frame(width: max(5, geo.size.width * share), height: 4)
                    }
                }
                .frame(height: 4)
            }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .overlay { clickTarget }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SpaceLensStore.semanticTitle(for: entry.url, home: store.rootHome))
            .accessibilityValue(accessibilityStatus)
            .accessibilityAddTraits(highlighted ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(interactionHelp)
            .accessibilityAction { store.click(entry, count: 1, modifiers: []) }
            .accessibilityAction(named: Text("快速预览")) {
                store.preview(entry)
            }
            .help(interactionHelp)

            HStack(spacing: 6) {
                if let explanation = review?.explanation {
                    Button("用途与风险说明", systemImage: "info.circle") { showingInfo.toggle() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(showingInfo ? Theme.blue : Theme.ink2)
                        .frame(width: 18, height: 18)
                        .opacity(hovered || showingInfo ? 1 : 0)
                        .allowsHitTesting(hovered || showingInfo)
                        .help("查看此目录的用途与清理风险说明")
                        .popover(isPresented: $showingInfo) { explanationPopover(explanation) }
                }
                LensItemButton(lens: store, kind: .preview, label: "预览「\(title)」",
                               help: "快速预览", enabled: !store.isStale) { _ in
                    store.preview(entry)
                }
                .frame(width: 22, height: 22)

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
            }
            .frame(width: 68, height: 22, alignment: .trailing)

            Group {
                if entry.isMeasuring {
                    Text("—").accessibilityLabel("正在统计")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink3)
                } else {
                    Text(measuredSize)
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .frame(width: 80, alignment: .trailing)
            .padding(.vertical, 10)
            .overlay { clickTarget }

            if entry.isDirectory {
                LensItemButton(lens: store, kind: .browse, label: "打开文件夹「\(title)」", help: "查看文件夹内容") { _ in
                    store.click(entry, count: 2, modifiers: [])
                }
                .frame(width: 22, height: 26)
            } else {
                Color.clear.frame(width: 22, height: 26).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(inBasket ? Theme.selection : (highlighted ? Color.accentColor.opacity(0.09) :
                   (hovered ? Theme.selection.opacity(0.45) : .clear))))
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu {
            if !store.isStale {
                Button("快速预览") { store.preview(entry) }
            }
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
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
}
