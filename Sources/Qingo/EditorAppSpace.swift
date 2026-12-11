import Foundation

/// Installation and measured disk usage are independent.
enum EditorAppSpace {
    static let editors: [CreativeApp] = [.finalCut, .davinci]
    static let ids = Set(editors.map(\.id))

    static func installedIDs(hasApplication: (String) -> Bool) -> Set<String> {
        Set(editors.filter { app in app.apps.filter { !$0.contains(" ") }.contains(where: hasApplication) }.map(\.id))
    }

    static func finalCutLibraries(from items: [ScanItem]) -> [URL] {
        items.filter { $0.kind == .project && $0.url.pathExtension.lowercased() == "fcpbundle" }.map(\.url).sorted { $0.path < $1.path }
    }

    struct Row: Identifiable {
        let url: URL
        let title: String
        let bytes: Int64
        let isMedia: Bool
        let isLibrary: Bool
        var id: String { url.standardizedFileURL.path }
    }

    static func rows(items: [ScanItem], findings: [AIHiddenSpaceScanner.Finding]) -> [Row] {
        var byPath: [String: Row] = [:]
        for item in items {
            let library = item.kind == .project && item.url.pathExtension.lowercased() == "fcpbundle"
            let media = CreativeApp.isReviewCache(item.url)
            let title = library ? "资源库 · " + item.url.deletingPathExtension().lastPathComponent
                      : media ? (item.name == "Render Files" ? "渲染文件" : "达芬奇渲染缓存") : item.name
            let row = Row(url: CanonicalPath.url(item.url), title: title, bytes: item.bytes, isMedia: media, isLibrary: library)
            byPath[row.id] = row
        }
        for finding in findings where finding.tier == .videoRenderCache {
            let url = CanonicalPath.url(finding.url)
            let bytes = byPath[url.path]?.bytes ?? finding.bytes
            let row = Row(url: url, title: finding.title, bytes: bytes, isMedia: true, isLibrary: false)
            byPath[row.id] = row
        }
        return byPath.values.sorted { lhs, rhs in
            if lhs.isLibrary != rhs.isLibrary { return lhs.isLibrary }
            return lhs.bytes != rhs.bytes ? lhs.bytes > rhs.bytes : lhs.id < rhs.id
        }
    }

    static func isIncludedInLibrary(_ row: Row, rows: [Row]) -> Bool {
        !row.isLibrary && rows.contains { $0.isLibrary && row.id.hasPrefix($0.id + "/") }
    }

    static func occupiedBytes(_ rows: [Row]) -> Int64 {
        rows.filter { !isIncludedInLibrary($0, rows: rows) }.reduce(0) { $0 + $1.bytes }
    }
}
