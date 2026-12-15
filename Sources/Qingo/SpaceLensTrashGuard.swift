import Darwin
import Foundation

/// A measured row is a snapshot, never permission to trash the next object at that path.
struct SpaceLensIdentity: Equatable, Sendable {
    let path: String
    let volumeUUID: String
    let device: dev_t
    let inode: ino_t
    let parentInode: ino_t
    let changedSeconds: Int
    let changedNanos: Int
    let isDirectory: Bool

    static func read(_ url: URL, isDirectory: Bool) -> Self? {
        guard CanonicalPath.isDirect(url) else { return nil }
        let target = URL(fileURLWithPath: url.path, isDirectory: isDirectory)
        let parent = target.deletingLastPathComponent()
        var file = stat(), container = stat()
        guard lstat(target.path, &file) == 0, lstat(parent.path, &container) == 0,
              file.st_mode & S_IFMT == (isDirectory ? S_IFDIR : S_IFREG),
              file.st_dev == container.st_dev, file.st_ino != 0, container.st_ino != 0,
              access(target.path, isDirectory ? R_OK | X_OK : R_OK) == 0,
              access(parent.path, W_OK | X_OK) == 0 else { return nil }
        // Use a fresh URL, not resource values cached by directory enumeration.
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeURLKey, .isUbiquitousItemKey, .isAliasFileKey]
        guard let values = try? target.resourceValues(forKeys: keys),
              values.volumeIsLocal == true, values.volumeIsReadOnly == false,
              values.isUbiquitousItem != true, values.isAliasFile != true,
              let mount = values.volume, mount.path != target.path,
              let uuid = values.volumeUUIDString, !uuid.isEmpty else { return nil }
        return Self(path: target.path, volumeUUID: uuid, device: file.st_dev,
                    inode: file.st_ino, parentInode: container.st_ino,
                    changedSeconds: file.st_ctimespec.tv_sec, changedNanos: file.st_ctimespec.tv_nsec,
                    isDirectory: isDirectory)
    }
}

enum SpaceLensTrashGuard {
    static func allows(_ entry: FastSizeCalculator.ChildEntry, protected: Bool, ignored: Set<String>?) -> Bool {
        guard !entry.isMeasuring, entry.bytes > 0, !protected, let ignored,
              let id = entry.trashIdentity, id.path == entry.url.path,
              id.isDirectory == entry.isDirectory else { return false }
        // Whole components only: ignoring /clips does not exclude /clips-old or a sibling.
        let path = comparisonPath(id.path)
        return !ignored.contains { raw in
            guard raw.hasPrefix("/") else { return true }
            let url = URL(fileURLWithPath: raw, isDirectory: false)
            // Compare both the saved location and its target. A missing ignored file retains
            // its saved exclusion; an existing renamed alias cannot weaken the protection.
            let locations = [comparisonPath(url.standardizedFileURL.path),
                             comparisonPath(CanonicalPath.url(url).path)]
            return locations.contains { item in
                item == "/" || path == item || path.hasPrefix(item + "/") || item.hasPrefix(path + "/")
            }
        }
    }

    fileprivate static func comparisonPath(_ raw: String) -> String {
        let path = raw.lowercased()
        // Foundation and realpath can disagree about these standard macOS aliases.
        for alias in ["/var", "/tmp", "/etc"] where path == alias || path.hasPrefix(alias + "/") {
            return "/private" + path
        }
        return path
    }
}

/// Space Lens only. Match complete paths, not display names anywhere on the disk.
/// Keep both the configured location and its actual destination if a home shortcut is redirected.
struct LensSyncScope: Sendable {
    private let roots: Set<String>

    init(home: URL) {
        var result = Set<String>()
        for name in ["Library/CloudStorage", "Library/Mobile Documents", "同步空间",
                     "Dropbox", "OneDrive", "Google Drive", "iCloud Drive"] {
            let known = home.appending(path: name, directoryHint: .isDirectory)
            result.insert(SpaceLensTrashGuard.comparisonPath(known.path))
            let real = CanonicalPath.url(known)
            result.insert(SpaceLensTrashGuard.comparisonPath(real.path))
        }
        roots = result
    }

    func protects(_ url: URL) -> Bool {
        let path = SpaceLensTrashGuard.comparisonPath(url.standardizedFileURL.path)
        return roots.contains { root in
            root == "/" || path == root || path.hasPrefix(root + "/") || root.hasPrefix(path + "/")
        }
    }
}
