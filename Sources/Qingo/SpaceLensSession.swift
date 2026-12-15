import AppKit
import Darwin
import Foundation

/// This is a freshness signal, not authority to move an item. Use lstat on the live path:
/// resource values retained by an enumerated URL can belong to a different file.
struct LensChangeStamp: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t
    let sec: Int
    let ns: Int
    static func read(_ url: URL) -> Self? {
        var value = stat()
        guard lstat(url.path, &value) == 0 else { return nil }
        return Self(device: value.st_dev, inode: value.st_ino,
                    sec: value.st_ctimespec.tv_sec, ns: value.st_ctimespec.tv_nsec)
    }
}

/// One checkpoint per canonical directory. A cancelled worker cannot write into a resumed scan.
/// Save each completed sibling inside its bounded worker, before UI progress is coalesced.
final class LensScan: @unchecked Sendable {
    typealias Entry = FastSizeCalculator.ChildEntry
    struct Result: Sendable {
        let item: Entry
        let review: SpaceLensStore.RowReview?
        let eligible: Bool
        let stamp: LensChangeStamp?
    }
    let target: URL
    let identity: LensDirectoryIdentity
    let stamp: LensChangeStamp
    let initial: [Entry]
    let ignored: Set<String>?
    private let lock = NSLock()
    private var running: UUID?
    private var done = [URL: Result]()
    init(target: URL, identity: LensDirectoryIdentity, stamp: LensChangeStamp,
         initial: [Entry], ignored: Set<String>?) {
        self.target = target
        self.identity = identity
        self.stamp = stamp
        self.initial = initial
        self.ignored = ignored
    }
    func claim(_ id: UUID) { lock.withLock { running = id } }
    func stop() { lock.withLock { running = nil } }
    func record(_ value: Result, request: UUID) {
        lock.withLock {
            guard running == request, !Task.isCancelled else { return }
            done[value.item.id] = value
        }
    }
    var count: Int { lock.withLock { done.count } }
    var results: [URL: Result] { lock.withLock { done } }
    func pending() -> [Entry] {
        let saved = results
        return saved.isEmpty ? initial : initial.filter { saved[$0.id] == nil }
    }
    /// Use only stat information and a fresh identity. Never walk a directory when
    /// verifying a snapshot, even if a regular file became a directory in the meantime.
    static func rechecked(_ row: Entry, previous: Entry?, previousStamp: LensChangeStamp?) -> Entry {
        let url = row.url
        let before = SpaceLensIdentity.read(url, isDirectory: row.isDirectory)
        let oldID = previous?.trashIdentity
        // After a change, the previous pass revoked the trash identity. A matching local
        // inode can preserve the labelled *display* value across checks, never eligibility.
        let sameObject: Bool
        if let before, let oldID {
            sameObject = before.device == oldID.device && before.volumeUUID == oldID.volumeUUID && before.inode == oldID.inode
        } else if let before, let previousStamp {
            sameObject = before.device == previousStamp.device && before.inode == previousStamp.inode
        } else {
            sameObject = false
        }
        if let previous, let before, before == oldID {
            return previous
        }
        // New, stable regular files can be sized at this level. Never grant rights to
        // a replacement at the same path or infer the contents of a changed directory.
        if !row.isDirectory, previous == nil, let before {
            var value = stat()
            if lstat(url.path, &value) == 0, value.st_mode & S_IFMT == S_IFREG,
               before == SpaceLensIdentity.read(url, isDirectory: false) {
                return Entry(url: url, name: row.name, isDirectory: false,
                             bytes: max(0, Int64(value.st_blocks) * 512), trashIdentity: before)
            }
        }
        return Entry(url: url, name: row.name, isDirectory: row.isDirectory,
                     bytes: sameObject ? previous?.bytes ?? 0 : 0, trashIdentity: nil)
    }

    /// Reuse only after checking the parent (name changes) and completed immediate items
    /// (writes in place). Never walk a subtree to restore the list.
    func unchanged() -> Bool {
        guard LensChangeStamp.read(target) == stamp else { return false }
        for value in results.values {
            guard !Task.isCancelled, let old = value.stamp,
                  LensChangeStamp.read(value.item.url) == old else { return false }
        }
        return LensChangeStamp.read(target) == stamp
    }
}

/// A remount can reuse the same BSD device, inode and volume UUID.
final class LensVolumeMonitor {
    private var tokens: [NSObjectProtocol] = []
    init(change: @escaping @MainActor @Sendable (URL) -> Void) {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { notification in
                // Rename carries both old and new volume URLs.
                for case let url as URL in notification.userInfo?.values ?? [:].values where url.isFileURL {
                    Task { @MainActor in change(url) }
                }
            })
        }
    }
    deinit {
        for token in tokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }
}
