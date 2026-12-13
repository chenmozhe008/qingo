import Foundation

/// One path contract and a narrow read-only projection of ScanResult; no directory creation in the MCP reader.
package enum Overview {
    package static func file(for key: String, in directory: URL) -> URL {
        let name = Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return directory.appending(path: "\(name).json")
    }

    package struct Snapshot: Decodable {
        package let scannedAt: Date
        package let skippedCount: Int
        package let items: [Item]
        package let chatApps: [Chat]
        package let root: URL
        package let isQuickScan: Bool

        package func isCurrent(home: URL, now: Date = Date()) -> Bool {
            let age = now.timeIntervalSince(scannedAt)
            return root.standardizedFileURL.path == home.standardizedFileURL.path
                && !isQuickScan && age >= 0 && age < 86_400
        }
    }
    package struct Item: Decodable {
        package let kind: String
        package let url: URL
        package let bytes: Int64
        package var isLarge: Bool { kind == "大文件" || kind == "largeFile" }
        package var name: String { url.lastPathComponent }
    }
    package struct Chat: Decodable {
        package let name: String
        package let bytes: Int64?
    }
}
