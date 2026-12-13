import Foundation

enum ScanKind: String, Codable, Sendable {
    // rawValue is persisted in saved results; change `label` for wording, not the cases.
    case cache = "可再生缓存"
    case project = "项目或资源库"
    case largeFile = "大文件"
    case review = "在原软件处理"
    case folder = "文件夹"

    var label: String {
        switch self {
        case .cache: "可自动重建的缓存"
        case .project: "项目或资源库"
        case .largeFile: "大文件"
        case .review: "需在原应用中处理"
        case .folder: "文件夹"
        }
    }
}

enum ScanRisk: String, Codable, Sendable {
    case a = "A · 可再生缓存"
    case b = "B · 应用缓存"
    case c = "C · 人工判断"
}

struct ScanItem: Identifiable, Codable, Sendable {
    let id: URL
    let url: URL
    let kind: ScanKind
    let risk: ScanRisk
    let bytes: Int64
    let note: String
    let canTrash: Bool
    let identity: FileIdentity
    /// Last change of the item itself, shown as "N 个月未修改" on rows the user decides about. Absent in older saved results.
    var modified: Date? = nil
    /// The file system’s block count, when recorded. Shared APFS extents can still overlap.
    var allocatedBytes: Int64? = nil
    /// Only a measured SwiftPM module leaf can be reviewed for a reversible move.
    var swiftModuleStamp: String? = nil

    var cleanupBytes: Int64 { allocatedBytes ?? bytes }
    var name: String { url.lastPathComponent }
}

struct FileIdentity: Equatable, Hashable, Codable, Sendable {
    let device: UInt64
    let inode: UInt64
}

struct ScanResult: Codable, Sendable {
    let root: URL
    let isQuickScan: Bool
    let items: [ScanItem]
    let totalBytes: Int64
    let volumeTotalBytes: Int64?
    let volumeFreeBytes: Int64?
    let skippedCount: Int
    let scannedCount: Int
    let scannedAt: Date
    /// WeChat / WeCom data size, measured read-only and never offered for cleanup.
    var chatApps: [ChatAppUsage] = []
    /// Free space as Finder shows it (includes purgeable), the figure the dial and the low-space alert use.
    /// Absent in results saved before 1.11.
    var availableBytes: Int64? = nil
}

struct ChatAppUsage: Codable, Sendable, Identifiable {
    let id: String
    let name: String
    /// nil when macOS denied reading the app's data (needs Full Disk Access).
    let bytes: Int64?
    /// Where the space goes, estimated from the app's own folder layout; nil in older results or when unreadable.
    var parts: [ChatPart]? = nil
}

/// One share of a chat app's data. Estimated from folder names inside the app's container, so shown as "大约".
struct ChatPart: Codable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        /// Cleaned by the app's own "清理缓存", without touching chats.
        case cache
        /// Pictures, videos and files sent in chats: only the user can pick what goes.
        case media
        /// The chat history database.
        case records
        /// WeCom's WeDrive: the user's own synced files.
        case drive
        case other
    }

    let kind: Kind
    let bytes: Int64
    var id: String { kind.rawValue }
}

struct CleanupReport: Sendable {
    struct Failure: Sendable, Identifiable {
        let id: URL
        let name: String
        let reason: String
    }

    let movedCount: Int
    let movedBytes: Int64
    let failures: [Failure]
    /// Apps that may regenerate caches while still open.
    var openApps: [String] = []
    var recreatedCount = 0
    var alreadyGoneCount = 0
    /// Pure caches purged directly without going through Trash (immediately freeing APFS space).
    var purgedCount: Int = 0
    var purgedBytes: Int64 = 0
    var volumeReadings: [CleanupVolumeReading] = []

    var actionSummary: String {
        var parts: [String] = []
        if purgedCount > 0 { parts.append("已清理 \(purgedCount) 项缓存（约 \(ByteFormat.string(purgedBytes))）") }
        if movedCount > 0 { parts.append("已移到废纸篓 \(movedCount) 项（约 \(ByteFormat.string(movedBytes))）") }
        return parts.isEmpty ? "未能清理所选项目" : parts.joined(separator: "；")
    }

    struct MeasuredSpaceChange: Identifiable {
        let id: String
        let text: String
    }

    var measuredSpaceChanges: [MeasuredSpaceChange] {
        volumeReadings.compactMap { volume in
            guard let after = volume.afterMove, let delta = after.change(since: volume.before) else { return nil }
            let change = delta == 0 ? "无变化"
                : (delta > 0 ? "增加 " : "减少 ") + ByteFormat.string(abs(delta))
            return MeasuredSpaceChange(id: volume.id, text: "\(volume.before.label)可用空间：\(change)")
        }
    }

    var totalClearedCount: Int { movedCount + purgedCount }
    var totalClearedBytes: Int64 {
        let add = movedBytes.addingReportingOverflow(purgedBytes)
        return add.overflow ? Int64.max : add.partialValue
    }
}

struct ScanProgress: Sendable {
    let scannedCount: Int
    let currentFolder: String
    var stage: String? = nil

    init(scannedCount: Int, currentFolder: String, stage: String? = nil) {
        self.scannedCount = scannedCount
        self.currentFolder = currentFolder
        self.stage = stage
    }
}

struct ScanModuleProgress: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case waiting
        case running(String)
        case done(String, accent: Bool)
    }

    let id: String
    let title: String
    let symbol: String
    var status: Status
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        if bytes == 0 { return "0 B" }
        if bytes < 1_000 { return "< 1 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
