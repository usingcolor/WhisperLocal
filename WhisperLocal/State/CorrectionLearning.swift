import Foundation

/// One change between what was pasted and what the speaker turned it into,
/// in words with the punctuation around them stripped.
struct CorrectionEdit: Equatable, Codable, Sendable {
    var from: String
    var to: String
}

/// A fix seen often enough to apply without asking the model: every `from`
/// becomes `to`, before polish (so the model sees the right word) and after it
/// (so the model cannot undo it).
struct LearnedRule: Equatable, Codable, Sendable, Identifiable {
    var from: String
    var to: String
    /// How many different takes the speaker made this same fix in.
    var takes: Int
    var lastSeen: Date

    var id: String { CorrectionLearning.key(from: from, to: to) }
}

/// Learning from the fixes a speaker makes to pasted text. Dev only while it is
/// tried. Pure: no app state, so all of it is unit-tested.
///
/// What it learns, and from what:
/// - a misheard name or term, fixed the same way in two takes, becomes a
///   find-and-replace rule, because a rule is applied in code and the model
///   only mostly follows the dictionary;
/// - everything else (wording the cleanup got wrong) is kept with the take,
///   so polish is shown "you heard this, they wanted that" as an example.
enum CorrectionLearning {
    /// Dev only while the trial runs.
    static let isEnabled = AppIdentity.isDevBuild

    /// Same fix in this many different takes before it becomes a rule. Once
    /// could be a one-off rewrite; twice is a pattern.
    static let takesForRule = 2
    /// A selection that changes more than this share of the take's words is a
    /// rewrite, or a different piece of text, rather than a fix.
    static let maxChangedFraction = 0.5
    /// The word diff is quadratic; past this many word pairs, give up rather
    /// than stall the main thread on a whole document.
    static let maxDiffCells = 1_000_000

    static func key(from: String, to: String) -> String {
        from.lowercased() + "\u{1F}" + to
    }

    // MARK: - Words

    /// Words, with the punctuation around each stripped. "wandb," and "wandb"
    /// are the same word; a fix that only moves a comma is not a word fix.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Diff

    /// The word-level changes from `pasted` to `corrected`, in order. Nil when
    /// either side is empty or the texts are too long to compare.
    static func edits(pasted: String, corrected: String) -> [CorrectionEdit]? {
        let a = words(pasted)
        let b = words(corrected)
        guard !a.isEmpty, !b.isEmpty, a.count * b.count <= maxDiffCells else { return nil }
        return hunks(a, b)
    }

    /// Share of words that differ: 0 is identical, 1 shares nothing.
    static func changedFraction(pasted: String, corrected: String) -> Double? {
        let a = words(pasted)
        let b = words(corrected)
        guard !a.isEmpty, !b.isEmpty, a.count * b.count <= maxDiffCells else { return nil }
        let common = lcsTable(a, b)[0][0]
        return 1 - Double(common) / Double(max(a.count, b.count))
    }

    /// Whether `corrected` reads as a fixed copy of `pasted`, rather than other
    /// text that happened to be selected or a rewrite from scratch.
    static func isFix(pasted: String, corrected: String) -> Bool {
        guard let fraction = changedFraction(pasted: pasted, corrected: corrected) else { return false }
        return fraction > 0 && fraction <= maxChangedFraction
    }

    private static func lcsTable(_ a: [String], _ b: [String]) -> [[Int]] {
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }
        return table
    }

    /// Walk the LCS table and group each run of non-matching words on either
    /// side into one edit. Case counts: "whisperkit" → "WhisperKit" is a fix.
    private static func hunks(_ a: [String], _ b: [String]) -> [CorrectionEdit] {
        let table = lcsTable(a, b)
        var edits: [CorrectionEdit] = []
        var from: [String] = []
        var to: [String] = []
        func flush() {
            if !from.isEmpty || !to.isEmpty {
                edits.append(CorrectionEdit(from: from.joined(separator: " "), to: to.joined(separator: " ")))
            }
            from = []
            to = []
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                flush()
                i += 1
                j += 1
            } else if j < b.count, i == a.count || table[i][j + 1] >= table[i + 1][j] {
                to.append(b[j])
                j += 1
            } else {
                from.append(a[i])
                i += 1
            }
        }
        flush()
        return edits
    }

    // MARK: - A selection against a take

    struct Fix: Equatable {
        /// The word changes, without the parts of the take left unselected.
        var edits: [CorrectionEdit]
        /// The whole take with the selection's part replaced by the fix.
        var corrected: String
        /// Share of the selected part's words that changed.
        var changedFraction: Double
    }

    /// Read a selection as a fixed copy of all or part of `pasted`. The
    /// selection may cover only a sentence of the take: words of the take
    /// before its first match and after its last are treated as unselected,
    /// unless they look replaced (a change at the selection's edge).
    /// Nil when nothing changed, nothing matches, or too much changed.
    static func fix(pasted: String, selection: String) -> Fix? {
        let tokens = wordRanges(pasted)
        let a = tokens.map(\.word)
        let b = words(selection)
        guard !a.isEmpty, !b.isEmpty, a.count * b.count <= maxDiffCells else { return nil }

        let table = lcsTable(a, b)
        let common = table[0][0]
        guard common > 0 else { return nil }

        // Alignment as (a index?, b index?) steps.
        var steps: [(Int?, Int?)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                steps.append((i, j)); i += 1; j += 1
            } else if j < b.count, i == a.count || table[i][j + 1] >= table[i + 1][j] {
                steps.append((nil, j)); j += 1
            } else {
                steps.append((i, nil)); i += 1
            }
        }
        guard let firstMatch = steps.firstIndex(where: { $0.0 != nil && $0.1 != nil }),
              let lastMatch = steps.lastIndex(where: { $0.0 != nil && $0.1 != nil }) else { return nil }

        // Before the first match: take words with no selection word against
        // them are unselected, except as many as the selection has words there
        // (plus one, for a split such as "wand b" → "wandb").
        let leadingInserted = steps[..<firstMatch].filter { $0.1 != nil }.count
        let leadingDeleted = steps[..<firstMatch].compactMap(\.0)
        let keepLeading = leadingInserted == 0 ? 0 : min(leadingDeleted.count, leadingInserted + 1)
        let startA = steps[firstMatch].0! - keepLeading

        let trailingInserted = steps[(lastMatch + 1)...].filter { $0.1 != nil }.count
        let trailingDeleted = steps[(lastMatch + 1)...].compactMap(\.0)
        let keepTrailing = trailingInserted == 0 ? 0 : min(trailingDeleted.count, trailingInserted + 1)
        let lastMatchedA = steps[lastMatch].0!
        let endA = lastMatchedA + keepTrailing  // inclusive

        let spanA = Array(a[startA...endA])
        let spanTable = lcsTable(spanA, b)
        let fraction = 1 - Double(spanTable[0][0]) / Double(max(spanA.count, b.count))
        guard fraction > 0, fraction <= maxChangedFraction else { return nil }

        let edits = hunks(spanA, b)
        guard !edits.isEmpty else { return nil }

        let lower = tokens[startA].range.lowerBound
        let upper = tokens[endA].range.upperBound
        // The span runs word to word, so the take keeps the punctuation around
        // it; the selection's own edge punctuation would double it.
        let corrected: String
        if startA == 0 && endA == a.count - 1 {
            corrected = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let inner = selection.trimmingCharacters(
                in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
            )
            corrected = String(pasted[..<lower]) + inner + String(pasted[upper...])
        }
        return Fix(edits: edits, corrected: corrected, changedFraction: fraction)
    }

    /// Words as `words(_:)` gives them, with where each sits in `text`.
    static func wordRanges(_ text: String) -> [(word: String, range: Range<String.Index>)] {
        var result: [(String, Range<String.Index>)] = []
        let trim = CharacterSet.punctuationCharacters.union(.symbols)
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace || text[index].isNewline { index = text.index(after: index) }
            guard index < text.endIndex else { break }
            var end = index
            while end < text.endIndex, !(text[end].isWhitespace || text[end].isNewline) { end = text.index(after: end) }
            var lo = index, hi = end
            while lo < hi, text[lo].unicodeScalars.allSatisfy(trim.contains) { lo = text.index(after: lo) }
            while hi > lo, text[text.index(before: hi)].unicodeScalars.allSatisfy(trim.contains) { hi = text.index(before: hi) }
            if lo < hi { result.append((String(text[lo..<hi]), lo..<hi)) }
            index = end
        }
        return result
    }

    // MARK: - Which fixes may become rules

    /// Whether an edit is safe to apply everywhere without the model.
    ///
    /// Only fixes that look like a name or term: the result has a capital past
    /// its first letter or a digit or a `-._`, or words were joined or split
    /// ("wand b" → "wandb"). A plain lowercase swap such as "there" → "their"
    /// depends on the sentence, so it is left to the examples, never a rule.
    /// Short: one to three words a side.
    static func isRuleCandidate(_ edit: CorrectionEdit) -> Bool {
        let fromWords = words(edit.from)
        let toWords = words(edit.to)
        guard (1...3).contains(fromWords.count), (1...3).contains(toWords.count) else { return false }
        guard edit.from != edit.to, edit.from.contains(where: \.isLetter) else { return false }

        let joinedOrSplit = fromWords.count != toWords.count
        let termShaped = edit.to.dropFirst().contains(where: \.isUppercase)
            || toWords.contains { word in word.first?.isUppercase == true && word.dropFirst().contains(where: \.isUppercase) }
            || edit.to.contains(where: \.isNumber)
            || edit.to.contains(where: { "-._".contains($0) })

        // A sentence-start capital ("hello" → "Hello") is not a term.
        if edit.from.lowercased() == edit.to.lowercased() {
            return edit.to.dropFirst().contains(where: \.isUppercase)
        }
        // A proper name typed with a capital: "sue a" → "Sua", "jay ko" → "Jaeko".
        let capitalisedName = edit.to.first?.isUppercase == true
            && edit.from.first?.isLowercase == true
        return joinedOrSplit || termShaped || capitalisedName
    }

    // MARK: - Applying rules

    /// Replace every learned `from` with its `to`, longest first so a
    /// three-word rule wins over a one-word rule inside it. Whole words only,
    /// case-insensitive, any whitespace between words.
    static func apply(_ rules: [LearnedRule], to text: String) -> (text: String, applied: [LearnedRule]) {
        var result = text
        var applied: [LearnedRule] = []
        for rule in rules.sorted(by: { $0.from.count > $1.from.count }) {
            guard let regex = regex(for: rule.from) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            guard regex.firstMatch(in: result, range: range) != nil else { continue }
            let replaced = regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: rule.to)
            )
            if replaced != result {
                result = replaced
                applied.append(rule)
            }
        }
        return (result, applied)
    }

    private static func regex(for phrase: String) -> NSRegularExpression? {
        let parts = words(phrase).map(NSRegularExpression.escapedPattern(for:))
        guard !parts.isEmpty else { return nil }
        let pattern = #"(?<![\p{L}\p{N}])"# + parts.joined(separator: #"\s+"#) + #"(?![\p{L}\p{N}])"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // MARK: - Relevance

    /// Whether an earlier corrected take is worth showing polish for `raw`:
    /// the new take uses one of the words that take's fixes changed.
    static func isRelevant(edits: [CorrectionEdit], to raw: String) -> Bool {
        let rawWords = Set(words(raw).map { $0.lowercased() })
        for edit in edits {
            for word in words(edit.from) + words(edit.to) {
                let lower = word.lowercased()
                if lower.count >= 3, !stopwords.contains(lower), rawWords.contains(lower) {
                    return true
                }
            }
        }
        return false
    }

    /// Polish examples with up to `slots` earlier corrected takes in them:
    /// ones whose fixes touch words this take uses, newest first, in place of
    /// the oldest uncorrected examples. Corrected takes already chosen stay.
    static func withCorrectedTakes(
        _ chosen: [DictationLogEntry],
        corrected: [DictationLogEntry],
        raw: String,
        slots: Int = 2
    ) -> [DictationLogEntry] {
        guard !chosen.isEmpty, slots > 0 else { return chosen }
        let present = Set(chosen.map(\.id))
        let alreadyCorrected = chosen.filter { $0.corrected != nil }.count
        let room = min(slots - min(slots, alreadyCorrected), chosen.count - alreadyCorrected)
        guard room > 0 else { return chosen }
        let picks = corrected.lazy
            .filter { !present.contains($0.id) }
            .filter { entry in
                guard let fixed = entry.corrected,
                      let edits = edits(pasted: entry.polished, corrected: fixed) else { return false }
                return isRelevant(edits: edits, to: raw)
            }
            .prefix(room)
        guard !picks.isEmpty else { return chosen }
        // Drop the oldest uncorrected ones to make room.
        var dropping = Set(chosen.filter { $0.corrected == nil }
            .sorted { $0.date < $1.date }
            .prefix(picks.count)
            .map(\.id))
        var kept = chosen.filter { entry in
            if dropping.contains(entry.id) { dropping.remove(entry.id); return false }
            return true
        }
        kept.append(contentsOf: picks)
        return kept.sorted { $0.date > $1.date }
    }

    static let stopwords: Set<String> = [
        "the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her",
        "was", "one", "our", "out", "has", "him", "his", "how", "its", "may", "new", "now",
        "old", "see", "two", "way", "who", "did", "get", "let", "put", "say", "she", "too",
        "use", "that", "this", "with", "have", "from", "they", "will", "would", "there",
        "their", "what", "about", "which", "when", "make", "like", "just", "than", "then",
        "them", "these", "some", "into", "your", "were", "been", "also", "more", "very"
    ]
}

/// The fixes seen so far, and which of them are rules. Codable as a whole.
struct CorrectionMemory: Codable, Equatable, Sendable {
    struct Observation: Codable, Equatable, Sendable {
        var from: String
        var to: String
        var takeIDs: [UUID]
        var lastSeen: Date
    }

    var observations: [String: Observation] = [:]
    /// Rules the speaker removed. Kept so the same fix does not come back.
    var dismissed: Set<String> = []

    /// Count each rule-shaped edit once per take. Returns the rules this take
    /// just turned on.
    @discardableResult
    mutating func record(_ edits: [CorrectionEdit], takeID: UUID, at date: Date = Date()) -> [LearnedRule] {
        let before = Set(rules.map(\.id))
        for edit in edits where CorrectionLearning.isRuleCandidate(edit) {
            let key = CorrectionLearning.key(from: edit.from, to: edit.to)
            var observation = observations[key] ?? Observation(from: edit.from, to: edit.to, takeIDs: [], lastSeen: date)
            if !observation.takeIDs.contains(takeID) {
                observation.takeIDs.append(takeID)
            }
            observation.lastSeen = date
            observations[key] = observation
        }
        return rules.filter { !before.contains($0.id) }
    }

    /// One rule per `from`: when the same words were fixed two different ways,
    /// the way used in more takes wins, then the more recent.
    var rules: [LearnedRule] {
        var best: [String: Observation] = [:]
        for (key, observation) in observations {
            guard observation.takeIDs.count >= CorrectionLearning.takesForRule, !dismissed.contains(key) else { continue }
            let fromKey = observation.from.lowercased()
            if let current = best[fromKey] {
                let wins = observation.takeIDs.count > current.takeIDs.count
                    || (observation.takeIDs.count == current.takeIDs.count && observation.lastSeen > current.lastSeen)
                if !wins { continue }
            }
            best[fromKey] = observation
        }
        return best.values
            .map { LearnedRule(from: $0.from, to: $0.to, takes: $0.takeIDs.count, lastSeen: $0.lastSeen) }
            .sorted { $0.lastSeen > $1.lastSeen }
    }

    /// Fixes seen once: shown so the speaker can see what is about to be learned.
    var pending: [LearnedRule] {
        observations
            .filter { $0.value.takeIDs.count < CorrectionLearning.takesForRule && !dismissed.contains($0.key) }
            .map { LearnedRule(from: $0.value.from, to: $0.value.to, takes: $0.value.takeIDs.count, lastSeen: $0.value.lastSeen) }
            .sorted { $0.lastSeen > $1.lastSeen }
    }

    mutating func dismiss(_ rule: LearnedRule) {
        dismissed.insert(rule.id)
    }

    /// Turn a rule on now, without waiting for a second take.
    mutating func confirm(_ rule: LearnedRule, at date: Date = Date()) {
        guard var observation = observations[rule.id] else { return }
        while observation.takeIDs.count < CorrectionLearning.takesForRule {
            observation.takeIDs.append(UUID())
        }
        observation.lastSeen = date
        observations[rule.id] = observation
    }
}

/// What was learned, saved beside the dictation log in `corrections.json`
/// (0600). Dev only while the trial runs.
@MainActor
final class CorrectionStore: ObservableObject {
    static let shared = CorrectionStore()

    @Published private(set) var memory: CorrectionMemory

    private let fileURL: URL

    init(fileURL suppliedURL: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = suppliedURL?.deletingLastPathComponent()
            ?? dir.appendingPathComponent(AppIdentity.supportFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = suppliedURL ?? folder.appendingPathComponent("corrections.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(CorrectionMemory.self, from: data) {
            memory = decoded
        } else {
            memory = CorrectionMemory()
        }
    }

    var rules: [LearnedRule] { memory.rules }
    var pending: [LearnedRule] { memory.pending }

    /// Learn from one corrected take. Returns the rules it turned on.
    @discardableResult
    func record(_ edits: [CorrectionEdit], takeID: UUID) -> [LearnedRule] {
        let added = memory.record(edits, takeID: takeID)
        persist()
        return added
    }

    func remove(_ rule: LearnedRule) {
        memory.dismiss(rule)
        persist()
    }

    func confirm(_ rule: LearnedRule) {
        memory.confirm(rule)
        persist()
    }

    func reset() {
        memory = CorrectionMemory()
        persist()
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(memory)
            try data.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Losing a learned rule is not worth interrupting a dictation for.
        }
    }
}
