import XCTest

final class ZZProbeT1Tests: XCTestCase {
    func testReleaseCap() {
        XCTAssertFalse(AppIdentity.isDevBuild)
        XCTAssertEqual(DictationLogStore.maxEntries, 200)
    }
}
