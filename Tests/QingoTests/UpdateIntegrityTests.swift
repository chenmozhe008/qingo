import AppKit
import Foundation
import Testing
@testable import Qingo

@Suite("小清更新完整性")
struct UpdateIntegrityTests {
    private let page = "https://github.com/chenmozhe008/qingo/releases/tag/v1.26.9"
    private let name = "Qingo-1.26.9.zip"
    private let asset = "https://github.com/chenmozhe008/qingo/releases/download/v1.26.9/Qingo-1.26.9.zip"
    // SHA-256 of the offline fixture "abc".
    private let digest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private var good: [String: String] {
        ["name": name, "state": "uploaded", "browser_download_url": asset, "digest": digest]
    }

    private func data(_ assets: [[String: String]], fields: [String: Any] = [:]) throws -> Data {
        var feed: [String: Any] = [
            "tag_name": "v1.26.9", "html_url": page, "draft": false, "prerelease": false,
            "body": "## 更新内容\n- 模拟新版说明\n- 保护应用资料",
            "assets": assets
        ]
        for (key,value) in fields { feed[key] = value }
        return try JSONSerialization.data(withJSONObject: feed)
    }

    @Test func officialMetadataOnly() throws {
        let bytes = try data([good])
        func response(_ origin: String, _ status: Int) throws -> HTTPURLResponse {
            let url = try #require(URL(string: origin))
            return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        }
        let correct = UpdateChecker.latestAPI.absoluteString
        let release = try #require(UpdateChecker.releaseFromAPI(bytes, response: response(correct, 200)))
        #expect(release.asset?.absoluteString == asset && release.digest == digest)
        for (origin, code) in [(correct, 403), (correct, 429), (correct + "/other", 200),
                               ("https://example.com/releases/latest", 200)] {
            let result = try UpdateChecker.releaseFromAPI(bytes, response: response(origin, code))
            #expect(result == nil)
        }
        let badFields: [[String: Any]] = [
            ["draft": true], ["prerelease": true], ["tag_name": "v1.26.8"],
            ["html_url": page + "?record=1"], ["html_url": page.replacingOccurrences(of: "https:", with: "http:")],
            ["html_url": page.replacingOccurrences(of: "/qingo/", with: "/unrelated/")],
            ["html_url": page + "-rc1", "tag_name": "v1.26.9-rc1"]
        ]
        for fields in badFields {
            let result = try UpdateChecker.parse(data([good], fields: fields))
            #expect(result == nil)
        }
    }

    @Test func missingAmbiguousOrUntrustedAssetsAreNoticeOnly() throws {
        var choices: [[[String:String]]] = [[], [good, good]]
        for (key,value) in [
            ("name","Qingo-1.26.8.zip"), ("browser_download_url", "https://example.com/" + name),
            ("browser_download_url", asset + "?x=1"), ("browser_download_url", asset.replacingOccurrences(of: "/v1.26.9/", with: "/v1.26.8/")),
            ("state","pending"), ("digest",""), ("digest","sha256:abc"),
            ("digest",String(digest.dropLast())), ("digest",digest + "0"),
            ("digest",digest.replacingOccurrences(of: "sha256:", with: "sha512:")),
            ("digest","sha256:" + String(repeating: "z", count: 64))
        ] {
            var wrong = good; wrong[key] = value
            choices.append([wrong])
        }
        var missing = good; missing["digest"] = nil
        choices += [[missing], [missing,good]]
        for assets in choices {
            let notice = try #require(UpdateChecker.parse(data(assets)))
            #expect(notice.page.absoluteString == page && notice.version == "1.26.9")
            #expect(notice.asset == nil && notice.digest == nil)
            #expect(notice.notes == ["模拟新版说明", "保护应用资料"])
        }
    }

    @Test func oneExactAssetAndUppercaseHexStillWork() throws {
        var sample = good; sample["digest"] = "sha256:" + digest.dropFirst(7).uppercased()
        let release = try #require(UpdateChecker.parse(data([["name":"Other.txt"],sample])))
        #expect(release.asset?.absoluteString == asset && release.digest == digest)
    }

    @Test func onlyMatchingNewerBytesReachUnpack() throws {
        let folder = try IsolatedFixture.root().appendingPathComponent("qingo-integrity-\(UUID())")
        try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let current = folder.appendingPathComponent("原版.app")
        let zip = folder.appendingPathComponent(name)
        let contents = Data("原程序".utf8)
        try contents.write(to:current)
        let valid = try #require(UpdateChecker.parse(data([good])))
        let noHash = try #require(UpdateChecker.parse(data([])))
        let pageOnly = try #require(UpdateChecker.releaseFromPage(valid.page))
        var unpackCount = 0
        func accept(_ release: UpdateChecker.Release, _ version: String) throws {
            try UpdateChecker.withVerifiedDownload(zip, release: release, current: version) { unpackCount += 1 }
        }
        try Data("abc".utf8).write(to:zip)
        for (release, version) in [(pageOnly, "1.26.8"), (noHash, "1.26.8"), (valid, "1.26.9"), (valid, "1.27.0")] {
            #expect(throws: UpdateChecker.UpdateError.self) { try accept(release, version) }
        }
        for corrupted in ["ab", "abcd", "abd", ""] {
            try Data(corrupted.utf8).write(to:zip)
            #expect(throws: UpdateChecker.UpdateError.self) { try accept(valid,"1.26.8") }
        }
        #expect(unpackCount == 0)
        #expect(try Data(contentsOf:current) == contents)
        try Data("abc".utf8).write(to:zip)
        try accept(valid,"1.26.8")
        #expect(unpackCount == 1)
        #expect(try Data(contentsOf:current) == contents)
    }
}
