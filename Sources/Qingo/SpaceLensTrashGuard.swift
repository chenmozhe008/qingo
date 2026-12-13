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
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeURLKey]
        guard let values = try? target.resourceValues(forKeys: keys),
              values.volumeIsLocal == true, values.volumeIsReadOnly == false,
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
        let path = id.path.lowercased()
        return !ignored.contains { raw in
            guard raw.hasPrefix("/") else { return true }
            let item = URL(fileURLWithPath: raw, isDirectory: false).standardizedFileURL.path.lowercased()
            return item == "/" || path == item || path.hasPrefix(item + "/") || item.hasPrefix(path + "/")
        }
    }
}
