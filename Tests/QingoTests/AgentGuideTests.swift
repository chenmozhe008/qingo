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
        guard let setup = QingoMCPSetup(executable: app),
              let json = setup.snippet(.json), let payload = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: [String: Any]]],
              let data = payload["mcpServers"]?["qingo"] else { throw Rejected(message: "setup") }
        try verify(data["command"] as? String == helper.path && (data["args"] as? [String]) == [], "JSON exact command with spaces and quote marks")
        let quoted = "'" + helper.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let cmd = setup.snippet(.codex) ?? ""
        try verify(cmd.contains("codex mcp get qingo --json") && cmd.contains("codex mcp add qingo -- " + quoted) && cmd.contains("未更改"), "Codex named service guard and quoted path")
        try verify(setup.snippet(.claude) == "claude mcp add --transport stdio --scope user qingo -- " + quoted, "Claude command quoted")
        try verify(["合并", "不要覆盖", "get_disk_health", "不要清理", helper.path].allSatisfy { setup.prompt.contains($0) }, "merge, diagnosis only")
        let other = base.appending(path: "other")
        try fm.moveItem(at: helper, to: other)
        try fm.createSymbolicLink(at: helper, withDestinationURL: other)
        try verify(QingoMCPSetup(executable: app) == nil, "symlink helper not offered")
    }
}
