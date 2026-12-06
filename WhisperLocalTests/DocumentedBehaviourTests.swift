import XCTest

/// The README and release notes quote numbers and defaults that live in code.
/// Each test pins one quoted claim to the constant it describes, so changing
/// either side without the other fails here instead of drifting in public.
final class DocumentedBehaviourTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func word(_ n: Int) -> String {
        ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"][n]
    }

    private func assertQuoted(_ phrase: String, in path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let document = try text(path)
        XCTAssertTrue(document.contains(phrase),
                      "\(path) no longer says “\(phrase)”. Update the document or the constant it describes.",
                      file: file, line: line)
    }

    func testAutomaticContextLimitsMatchTheReadme() throws {
        let minutes = Int(SessionContext.idleExpiry / 60)
        try assertQuoted("keeps up to \(word(AutoContext.maxTopics)) short topics", in: "README.md")
        try assertQuoted("fade after more than \(AutoContext.fadeAfterTakes) unused takes or \(minutes) minutes", in: "README.md")
        try assertQuoted("keep up to \(word(AutoContext.maxUserTopics)) typed or corrected topics", in: "README.md")
        try assertQuoted("Shift context clears after \(minutes) minutes", in: "README.md")
        try assertQuoted("fade after \(AutoContext.fadeAfterTakes) unused takes or \(minutes) minutes", in: ".github/release-notes.md")
    }

    func testCloudDefaultsMatchTheReadme() throws {
        let openAI = try XCTUnwrap(CloudModelCatalog.openAIRecommended.first { $0.id == CloudModelCatalog.openAIDefault })
        let anthropic = try XCTUnwrap(CloudModelCatalog.anthropicRecommended.first { $0.id == CloudModelCatalog.anthropicDefault })
        XCTAssertEqual(CloudModelCatalog.openAIRecommended.first?.id, CloudModelCatalog.openAIDefault,
                       "the OpenAI default leads its picker")
        XCTAssertEqual(CloudModelCatalog.anthropicRecommended.first?.id, CloudModelCatalog.anthropicDefault,
                       "the Anthropic default leads its picker")
        try assertQuoted("New OpenAI selections default to \(openAI.displayName), and Anthropic selections to \(anthropic.displayName)",
                         in: "README.md")
        try assertQuoted("**\(openAI.displayName)** — the OpenAI API default", in: "README.md")
        try assertQuoted("**\(anthropic.displayName)** — the Anthropic API default", in: "README.md")
    }

    func testReleaseLogCapAndBundleIDsMatchTheReadme() throws {
        // The test bundle is not the Dev bundle, so it sees the Release cap.
        XCTAssertFalse(AppIdentity.isDevBuild)
        try assertQuoted("keeps up to \(DictationLogStore.maxEntries) entries", in: "README.md")
        try assertQuoted("(`\(AppIdentity.publicBundleID)`)", in: "README.md")
        try assertQuoted("(`\(AppIdentity.devBundleID)`)", in: "README.md")
    }

    func testDevOnlyCaptureStaysOutOfThePublicApp() throws {
        XCTAssertFalse(FocusedWindowTitle.isEnabled, "window-title capture is Dev-only")
        XCTAssertFalse(DataSharing.isEnabled(bundleID: AppIdentity.publicBundleID), "volunteer sharing is Dev-only")
        try assertQuoted("The public app does not include volunteer log submissions or window-title capture", in: "README.md")
    }
}
