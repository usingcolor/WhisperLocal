import XCTest

final class CorrectionLearningTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: - Diff

    func testEditsFindReplacedWordsIgnoringPunctuation() {
        let edits = CorrectionLearning.edits(
            pasted: "I pushed the run to wand b, then checked whisper kit.",
            corrected: "I pushed the run to wandb, then checked WhisperKit."
        )
        XCTAssertEqual(edits, [
            CorrectionEdit(from: "wand b", to: "wandb"),
            CorrectionEdit(from: "whisper kit", to: "WhisperKit"),
        ])
    }

    func testPunctuationOnlyChangeIsNoEdit() {
        XCTAssertEqual(CorrectionLearning.edits(pasted: "Hello there", corrected: "Hello, there."), [])
        XCTAssertFalse(CorrectionLearning.isFix(pasted: "Hello there", corrected: "Hello, there."))
    }

    func testRewriteIsNotAFix() {
        XCTAssertFalse(CorrectionLearning.isFix(
            pasted: "Let's meet tomorrow at noon to go over the plan",
            corrected: "Completely different words were written here instead"
        ))
    }

    // MARK: - Rule candidates

    func testTermShapedFixesAreRuleCandidates() {
        XCTAssertTrue(CorrectionLearning.isRuleCandidate(.init(from: "wand b", to: "wandb")))
        XCTAssertTrue(CorrectionLearning.isRuleCandidate(.init(from: "whisper kit", to: "WhisperKit")))
        XCTAssertTrue(CorrectionLearning.isRuleCandidate(.init(from: "gpt five", to: "GPT-5")))
        XCTAssertTrue(CorrectionLearning.isRuleCandidate(.init(from: "jay ko", to: "Jaeko")))
        XCTAssertTrue(CorrectionLearning.isRuleCandidate(.init(from: "macos", to: "macOS")))
    }

    func testOrdinaryWordSwapsAreNotRules() {
        XCTAssertFalse(CorrectionLearning.isRuleCandidate(.init(from: "there", to: "their")))
        XCTAssertFalse(CorrectionLearning.isRuleCandidate(.init(from: "hello", to: "Hello")))
        XCTAssertFalse(CorrectionLearning.isRuleCandidate(.init(from: "", to: "added")))
        XCTAssertFalse(CorrectionLearning.isRuleCandidate(.init(from: "removed", to: "")))
        XCTAssertFalse(CorrectionLearning.isRuleCandidate(
            .init(from: "one two three four", to: "OneTwoThreeFour")
        ))
    }

    // MARK: - Memory

    func testRuleNeedsTheSameFixInTwoTakes() {
        var memory = CorrectionMemory()
        let edit = CorrectionEdit(from: "wand b", to: "wandb")
        let take = UUID()
        XCTAssertTrue(memory.record([edit], takeID: take, at: now).isEmpty)
        // The same take again does not count twice.
        XCTAssertTrue(memory.record([edit], takeID: take, at: now).isEmpty)
        XCTAssertEqual(memory.pending.map(\.to), ["wandb"])
        let added = memory.record([edit], takeID: UUID(), at: now)
        XCTAssertEqual(added.map(\.to), ["wandb"])
        XCTAssertEqual(memory.rules.first?.takes, 2)
        XCTAssertTrue(memory.pending.isEmpty)
    }

    func testDismissedRuleStaysGone() {
        var memory = CorrectionMemory()
        let edit = CorrectionEdit(from: "wand b", to: "wandb")
        memory.record([edit], takeID: UUID(), at: now)
        memory.record([edit], takeID: UUID(), at: now)
        memory.dismiss(memory.rules[0])
        memory.record([edit], takeID: UUID(), at: now)
        XCTAssertTrue(memory.rules.isEmpty)
    }

    func testConfirmTurnsAPendingFixOn() {
        var memory = CorrectionMemory()
        memory.record([.init(from: "sue a", to: "Sua")], takeID: UUID(), at: now)
        memory.confirm(memory.pending[0], at: now)
        XCTAssertEqual(memory.rules.map(\.to), ["Sua"])
    }

    func testConflictingFixesKeepTheMoreUsedOne() {
        var memory = CorrectionMemory()
        for _ in 0..<3 { memory.record([.init(from: "jay ko", to: "Jaeko")], takeID: UUID(), at: now) }
        for _ in 0..<2 {
            memory.record([.init(from: "jay ko", to: "Jaeco")], takeID: UUID(), at: now.addingTimeInterval(60))
        }
        XCTAssertEqual(memory.rules.map(\.to), ["Jaeko"])
    }

    func testMemoryRoundTrips() throws {
        var memory = CorrectionMemory()
        memory.record([.init(from: "wand b", to: "wandb")], takeID: UUID(), at: now)
        memory.dismissed.insert("x")
        let decoded = try JSONDecoder().decode(CorrectionMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(decoded, memory)
    }

    // MARK: - Applying

    func testApplyReplacesWholeWordsCaseInsensitively() {
        let rules = [LearnedRule(from: "wand b", to: "wandb", takes: 2, lastSeen: now)]
        let result = CorrectionLearning.apply(rules, to: "Log it to Wand  B. Not wand bee.")
        XCTAssertEqual(result.text, "Log it to wandb. Not wand bee.")
        XCTAssertEqual(result.applied.count, 1)
    }

    func testApplyLeavesWordsInsideOtherWords() {
        let rules = [LearnedRule(from: "kit", to: "Kit", takes: 2, lastSeen: now)]
        XCTAssertEqual(CorrectionLearning.apply(rules, to: "toolkit kits").text, "toolkit kits")
    }

    func testApplyTemplateIsLiteral() {
        let rules = [LearnedRule(from: "dollar one", to: "$1 \\0", takes: 2, lastSeen: now)]
        XCTAssertEqual(CorrectionLearning.apply(rules, to: "pay dollar one").text, "pay $1 \\0")
    }

    func testLongerRuleWins() {
        let rules = [
            LearnedRule(from: "kit", to: "KIT", takes: 2, lastSeen: now),
            LearnedRule(from: "whisper kit", to: "WhisperKit", takes: 2, lastSeen: now),
        ]
        XCTAssertEqual(CorrectionLearning.apply(rules, to: "use whisper kit").text, "use WhisperKit")
    }

    // MARK: - Selection against a take

    func testWholeTakeSelected() throws {
        let fix = try XCTUnwrap(CorrectionLearning.fix(
            pasted: "Send the report to jay ko by Friday.",
            selection: "Send the report to Jaeko by Friday."
        ))
        XCTAssertEqual(fix.edits, [.init(from: "jay ko", to: "Jaeko")])
        XCTAssertEqual(fix.corrected, "Send the report to Jaeko by Friday.")
    }

    func testPartOfTakeSelected() throws {
        let pasted = "First sentence stays as it was. Then I opened whisper kit and ran it. Last bit here."
        let fix = try XCTUnwrap(CorrectionLearning.fix(
            pasted: pasted,
            selection: "Then I opened WhisperKit and ran it."
        ))
        XCTAssertEqual(fix.edits, [.init(from: "whisper kit", to: "WhisperKit")])
        XCTAssertEqual(
            fix.corrected,
            "First sentence stays as it was. Then I opened WhisperKit and ran it. Last bit here."
        )
    }

    func testFixAtTheEdgeOfAPartialSelection() throws {
        let fix = try XCTUnwrap(CorrectionLearning.fix(
            pasted: "We talked about it. wand b logging works now.",
            selection: "wandb logging works now."
        ))
        XCTAssertEqual(fix.edits, [.init(from: "wand b", to: "wandb")])
        XCTAssertEqual(fix.corrected, "We talked about it. wandb logging works now.")
    }

    func testUnrelatedSelectionIsNoFix() {
        XCTAssertNil(CorrectionLearning.fix(
            pasted: "Send the report by Friday.",
            selection: "Grocery list: apples, bread, milk"
        ))
        XCTAssertNil(CorrectionLearning.fix(pasted: "Same text.", selection: "Same text."))
    }

    // MARK: - Examples

    private func entry(_ polished: String, corrected: String? = nil, age: TimeInterval) -> DictationLogEntry {
        var entry = DictationLogEntry(
            id: UUID(), date: now.addingTimeInterval(-age), raw: polished, polished: polished,
            stages: [], cleanupNote: nil, appName: nil, insertMethod: nil, outcome: .success,
            errorMessage: nil, audioSeconds: nil
        )
        entry.corrected = corrected
        return entry
    }

    @MainActor
    func testRelevantCorrectedTakeReplacesOldestExample() {
        let recent = [entry("newest", age: 1), entry("middle", age: 2), entry("oldest", age: 3)]
        let fixed = entry("ask jay ko about it", corrected: "ask Jaeko about it", age: 500)
        let unrelated = entry("call mom", corrected: "call Mom later", age: 400)
        let chosen = CorrectionLearning.withCorrectedTakes(
            recent, corrected: [unrelated, fixed], raw: "remind jay ko tomorrow"
        )
        XCTAssertEqual(chosen.map(\.polished), ["newest", "middle", "ask jay ko about it"])
        XCTAssertEqual(DictationLogStore.example(chosen[2]).polished, "ask Jaeko about it")
    }

    func testNoRelevantCorrectionLeavesExamplesAlone() {
        let recent = [entry("a", age: 1), entry("b", age: 2)]
        let fixed = entry("ask jay ko", corrected: "ask Jaeko", age: 500)
        let chosen = CorrectionLearning.withCorrectedTakes(recent, corrected: [fixed], raw: "lunch plans")
        XCTAssertEqual(chosen.map(\.id), recent.map(\.id))
    }

    func testCorrectionDecodesFromOldLog() throws {
        let old = entry("x", age: 0)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "corrected")
        let decoded = try JSONDecoder().decode(
            DictationLogEntry.self, from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertNil(decoded.corrected)
        XCTAssertEqual(decoded.finalText, "x")
    }

    // MARK: - Shortcut

    func testLearnShortcutIsControlShiftL() {
        XCTAssertTrue(HotKeyManager.isLearnShortcut(keyCode: 0x25, flags: [.control, .shift]))
        XCTAssertFalse(HotKeyManager.isLearnShortcut(keyCode: 0x25, flags: [.control, .shift, .command]))
        XCTAssertFalse(HotKeyManager.isLearnShortcut(keyCode: 0x28, flags: [.control, .shift]))
    }
}
