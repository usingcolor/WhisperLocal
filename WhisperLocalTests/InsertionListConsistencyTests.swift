import XCTest

/// TextInserter keeps two hand-written lists: apps that need a clipboard paste,
/// and the app kind sent to polish. An app added to the first and forgotten in
/// the second is pasted correctly but described to polish as "Other".
final class InsertionListConsistencyTests: XCTestCase {
    func testEveryClipboardFirstAppHasAKind() {
        for id in TextInserter.clipboardFirstBundleIDs.sorted() {
            XCTAssertNotEqual(TargetAppContext.kind(bundleID: id, name: nil), .other,
                              "\(id) routes to the clipboard but has no app kind; add it to TargetAppContext.kind")
        }
    }
}
