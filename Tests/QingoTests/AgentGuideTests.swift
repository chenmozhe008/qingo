import Foundation
import Testing
@testable import Qingo

struct AgentGuideTests {
    @Test func copyUsesOnlyTheSiblingToolAndPreservesQuotedPaths() throws {
        let base = try IsolatedFixture.root().appending(path: "测试 'abc' \"quoted\" \(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        try Self.exercise(base)
    }

    static func exercise(_ base: URL) throws {
        struct Rejected: Error { let message: String }
        func verify(_ ok: Bool, _ name: String) throws {
            guard ok else { throw Rejected(message: name) }
            print("PASS:", name)
        }
        let fm = FileManager.default
        let app = base.appending(path: "Qingo")
        let helper = base.appending(path: "qingo-mcp")
        try verify(QingoMCPSetup(executable: nil) == nil, "no main binary, no config")
        try verify(QingoMCPSetup(executable: app) == nil, "missing helper, no fallback")
        try Data().write(to: helper)
        try verify(QingoMCPSetup(executable: app) == nil, "non-executable helper unavailable")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        guard let setup = QingoMCPSetup(executable: app) else { throw Rejected(message: "setup") }
        let lines = setup.prompt.components(separatedBy: "\n")
        guard lines.count == 3, let data = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any] else {
            throw Rejected(message: "configuration")
        }
        try verify(Set(data.keys) == ["command", "args"] && data["command"] as? String == helper.path
            && (data["args"] as? [String]) == [], "exact path including spaces and quote marks")
        try verify(["qingo", "stdio", "合并", "不要覆盖", "get_disk_health", "不要清理"].allSatisfy { setup.prompt.contains($0) },
                   "merge, no overwrite, diagnosis only")
        try verify(!setup.prompt.contains("dry_run: false") && !setup.prompt.contains("mcp add"), "no writes in setup")
        let other = base.appending(path: "other")
        try fm.moveItem(at: helper, to: other)
        try fm.createSymbolicLink(at: helper, withDestinationURL: other)
        try verify(QingoMCPSetup(executable: app) == nil, "symlink helper not offered")
    }
}
