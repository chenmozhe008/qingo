import Foundation
import CryptoKit
import Darwin

/// Detect SwiftPM --scratch-path outside normal projects. Never target the scratch root,
/// its build products, package checkouts, documentation, sources or index.
struct SwiftModuleProbe: Sendable {
    struct Finding: Sendable {
        let url: URL
        let identity: FileIdentity
        let stamp: String
        let logical: Int64
        let allocated: Int64
        let latest: Date
        let files: Int
        let canMove: Bool
    }

    let policy: SafetyPolicy
    let temporaryRoots: [URL]
    let now: Date
    static let quietPeriod: TimeInterval = 14 * 86_400
    static let architectures = ["arm64-apple-macosx", "x86_64-apple-macosx", "arm64e-apple-macosx"]

    init(policy: SafetyPolicy, temporaryRoots: [URL]? = nil, now: Date = Date()) {
        self.policy = policy
        self.now = now
        if let temporaryRoots {
            self.temporaryRoots = temporaryRoots
        } else if !AppHome.isDemo && policy.home.path == CanonicalPath.url(FileManager.default.homeDirectoryForCurrentUser).path {
            self.temporaryRoots = [URL(fileURLWithPath: "/private/tmp", isDirectory: true),
                                   CanonicalPath.url(FileManager.default.temporaryDirectory)]
        } else {
            self.temporaryRoots = []
        }
    }

    /// Only the direct children of system temp, current user's temp and the developer
    /// folder already selected in Qingo. Never recurse over /Volumes or another account.
    func scan(reviewRoot: URL? = nil) -> [Finding] {
        var found = [Finding](), seen = Set<String>(), visited = Set<String>()
        let start = ProcessInfo.processInfo.systemUptime
        for root in temporaryRoots + [reviewRoot].compactMap({ $0 }) {
            guard CanonicalPath.isDirect(root), root.path != "/", root.path != "/Volumes",
                  !policy.isProtected(root), visited.insert(root.path).inserted,
                  let list = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                          options: [.skipsHiddenFiles]) else { continue }
            for candidate in ([root] + list).prefix(2048) {
                guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime - start < 4 else { return found }
                var meta = stat()
                guard lstat(candidate.path, &meta) == 0, meta.st_uid == getuid(),
                      meta.st_mode & S_IFMT == S_IFDIR, CanonicalPath.isDirect(candidate),
                      !policy.isProtected(candidate), !policy.isProject(candidate),
                      FileManager.default.fileExists(atPath: candidate.appending(path: "build.db").path) else { continue }
                for arch in Self.architectures {
                    for mode in ["debug","release"] {
                        let url = candidate.appending(path: "\(arch)/\(mode)/ModuleCache", directoryHint: .isDirectory)
                        if seen.insert(url.path).inserted, let row = inspect(url) { found.append(row) }
                    }
                }
            }
        }
        return found
    }

    /// Rebuilt rows, vanished disks and unknown usage never inherit the old permission.
    func verify(_ url: URL, stamp: String, identity: FileIdentity,
                ensureUnused: (URL) throws -> Void = { try TrashService.ensureUnused($0) }) throws {
        guard let prior = inspect(url), prior.canMove, prior.identity == identity, prior.stamp == stamp else {
            throw TrashError.changed
        }
        try ensureUnused(url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        guard let after = inspect(url), after.canMove, after.identity == identity, after.stamp == stamp else {
            throw TrashError.changed
        }
    }

    func inspect(_ url: URL) -> Finding? {
        let config = url.deletingLastPathComponent()
        let arch = config.deletingLastPathComponent()
        let scratch = arch.deletingLastPathComponent()
        let parent = scratch.deletingLastPathComponent()
        guard url.lastPathComponent == "ModuleCache", ["debug","release"].contains(config.lastPathComponent),
              Self.architectures.contains(arch.lastPathComponent), !scratch.lastPathComponent.hasPrefix("."),
              !policy.isProject(scratch), CanonicalPath.isDirect(url),
              !policy.isProtected(url), !policy.hasProtectedDescendant(url),
              !FileManager.default.fileExists(atPath: scratch.appending(path:"Package.swift").path),
              let volume = try? url.resourceValues(forKeys:[.volumeUUIDStringKey, .volumeIsLocalKey, .volumeIsReadOnlyKey]),
              volume.volumeIsLocal == true, let uuid = volume.volumeUUIDString, !uuid.isEmpty else { return nil }
        var folder = stat(), base = stat(), home = stat()
        guard lstat(url.path,&folder) == 0, lstat(parent.path,&base) == 0, base.st_dev == folder.st_dev,
              lstat(policy.home.path,&home) == 0 else { return nil }
        let temporary = temporaryRoots.contains { $0.path == parent.path && CanonicalPath.isDirect($0) }
        let local = temporary && home.st_dev == folder.st_dev && volume.volumeIsReadOnly == false
            && access(config.path, W_OK | X_OK) == 0
        var bytes: Int64 = 0, allocated: Int64 = 0, files = 0, dirs = 0
        var latest = Date.distantPast, digest = SHA256()
        digest.update(data: Data((uuid + ":" + url.path).utf8))
        func check(_ path: URL, directory: Bool, count: Bool = false) -> Bool {
            var info = stat()
            guard !Task.isCancelled, lstat(path.path, &info) == 0, info.st_uid == getuid(),
                  info.st_dev == folder.st_dev, info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
                  info.st_flags & UInt32(SF_DATALESS) == 0, directory || info.st_nlink == 1,
                  access(path.path, directory ? R_OK | X_OK : R_OK) == 0 else { return false }
            let change = info.st_ctimespec, edit = info.st_mtimespec
            latest = max(latest, Date(timeIntervalSince1970: Double(max(change.tv_sec, edit.tv_sec))))
            let record = "\(path.path.utf8.count):\(path.path):\(info.st_dev):\(info.st_ino):\(change.tv_sec):\(change.tv_nsec):\(edit.tv_sec):\(edit.tv_nsec):\(info.st_size):\(info.st_blocks)\n"
            digest.update(data: Data(record.utf8))
            if count {
                guard info.st_size >= 0, info.st_blocks >= 0, info.st_size <= Int64.max - bytes,
                      info.st_blocks <= (Int64.max - allocated) / 512 else { return false }
                bytes += info.st_size
                allocated += info.st_blocks * 512
                files += 1
            }
            return true
        }
        for node in [scratch, arch, config, url] where !check(node,directory:true) { return nil }
        for name in ["build.db", "workspace-state.json", config.lastPathComponent + ".yaml"] {
            guard check(scratch.appending(path: name), directory:false) else { return nil }
        }
        // SwiftPM can leave its lockfile behind. A lock is never authority to act:
        // still report disk use, but provide no cleanup candidate while it is present.
        let lockURL = scratch.appending(path:".lock")
        var lockInfo = stat()
        let hasLock = lstat(lockURL.path, &lockInfo) == 0
        guard hasLock ? check(lockURL,directory:false) : errno == ENOENT else { return nil }
        for name in ["build.db-wal","build.db-journal","build.db-shm","Package.resolved"] {
            var marker = stat()
            guard lstat(scratch.appending(path:name).path, &marker) != 0 && errno == ENOENT else { return nil }
        }
        func identifier(_ s: String) -> Bool {
            (5...32).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
        }
        var folders = [url]
        while let dir = folders.popLast() {
            guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys:nil),
                  contents.count <= 8192 else { return nil }
            for p in contents.sorted(by: { $0.path < $1.path }) {
                if dir == url, identifier(p.lastPathComponent) {
                    dirs += 1
                    guard dirs <= 128, check(p,directory:true) else { return nil }
                    folders.append(p)
                } else if dir == url && p.lastPathComponent == "modules.timestamp" {
                    guard check(p,directory:false) else { return nil }
                } else {
                    let name = p.deletingPathExtension().lastPathComponent
                    guard files < 8192, ["pcm","swiftmodule"].contains(p.pathExtension),
                          let dash = name.lastIndex(of:"-"), dash != name.startIndex,
                          identifier(String(name[name.index(after:dash)...])),
                          check(p,directory:false,count:true) else { return nil }
                }
            }
        }
        guard files > 0, allocated >= 1_000_000, check(url,directory:true) else { return nil }
        let stamp = Data(digest.finalize()).base64EncodedString()
        return Finding(url:url, identity:FileIdentity(device:UInt64(folder.st_dev), inode:UInt64(folder.st_ino)),
                       stamp:stamp, logical:bytes, allocated:allocated, latest:latest, files:files,
                       canMove:local && !hasLock && now.timeIntervalSince(latest) >= Self.quietPeriod)
    }
}
