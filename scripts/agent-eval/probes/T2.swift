import XCTest

final class ZZProbeT2Tests: XCTestCase {
    func testZed() {
        XCTAssertTrue(TextInserter.prefersClipboardPaste(bundleID: "dev.zed.Zed", appName: "Zed"))
    }

    func testZedPreview() {
        XCTAssertTrue(TextInserter.prefersClipboardPaste(bundleID: "dev.zed.Zed-Preview", appName: "Zed Preview"))
    }

    func testNoFalsePositive() {
        XCTAssertFalse(TextInserter.prefersClipboardPaste(bundleID: "com.example.organizer", appName: "Organized"))
        XCTAssertFalse(TextInserter.prefersClipboardPaste(bundleID: "com.example.amazed", appName: "Amazed"))
        XCTAssertFalse(TextInserter.prefersClipboardPaste(bundleID: "com.apple.TextEdit", appName: "TextEdit"))
    }

    func testKind() {
        XCTAssertEqual(TargetAppContext.kind(bundleID: "dev.zed.Zed", name: "Zed"), .codeEditor)
    }
}
