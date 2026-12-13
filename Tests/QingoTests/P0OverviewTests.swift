import Foundation
import XCTest
import QingoContracts
@testable import Qingo

final class P0OverviewTests: XCTestCase {
    func testSavedOverviewAcrossTargets() throws {
        let home = URL(fileURLWithPath: "/synthetic")
        let file = home.appending(path: "demo.dmg")
        let item = ScanItem(id: file, url: file, kind: .largeFile, risk: .c, bytes: 2_147_483_648, note: "", canTrash: false,
                            identity: FileIdentity(device: 1, inode: 2))
        let date = Date(timeIntervalSinceReferenceDate: 2_000)
        let result = ScanResult(root: home, isQuickScan: false, items: [item], totalBytes: item.bytes, volumeTotalBytes: nil,
                                volumeFreeBytes: nil, skippedCount: 1, scannedCount: 2, scannedAt: date)
        let data = try JSONEncoder().encode(result)
        let view = try JSONDecoder().decode(Overview.Snapshot.self, from: data)
        XCTAssertTrue(view.isCurrent(home: home, now: date))
        XCTAssertFalse(view.isCurrent(home: home, now: date.addingTimeInterval(86_400)))
        XCTAssertFalse(view.isCurrent(home: home, now: date.addingTimeInterval(-1)))
        XCTAssertFalse(view.isCurrent(home: file, now: date))
        XCTAssertEqual(view.items.filter(\.isLarge).map(\.name), ["demo.dmg"])
        XCTAssertEqual(Overview.file(for: "overview", in: home).lastPathComponent, "b3ZlcnZpZXc=.json")
    }
}
