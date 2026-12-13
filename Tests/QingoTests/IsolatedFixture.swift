import Foundation
@testable import Qingo

/// XCTest may replace TMPDIR with a macOS /var alias. Keep all these tests on the requested volume,
/// and compare identities through the canonical path, whether or not a custom directory was supplied.
enum IsolatedFixture {
    static func root() throws -> URL {
        let fm = FileManager.default
        guard let override = ProcessInfo.processInfo.environment["QINGO_TEST_TMPDIR"] else {
            return CanonicalPath.url(fm.temporaryDirectory)
        }
        guard override.hasPrefix("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let base = URL(fileURLWithPath: override, isDirectory: true)
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: base.path, isDirectory: &directory), directory.boolValue,
              CanonicalPath.isDirect(base) else { throw CocoaError(.fileNoSuchFile) }
        return CanonicalPath.url(base)
    }
}
