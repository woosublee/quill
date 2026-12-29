import Foundation

public enum AIValidationFailure: Error, Codable, Equatable, Sendable {
    case nonFillerEmpty
    case languageMismatch
    case languageUncertain
    case protectedAtomMissing
    case promptLeak
    case instructionExecution
    case disproportionateCollapse
}

public enum AIProcessingOutcome: Codable, Equatable, Sendable {
    case succeeded
    case rawFallback(reason: AIValidationFailure)
    case failed(reason: String)
}

public struct PostProcessingOutputValidator {
    public init() {}

    /// The longest text a leak check looks for, in words: a signature or a
    /// copied passage.
    static let longestLeakWordCount = max(
        copiedPassageWordCount,
        normalizedDataEnvelopePromptLeakSignatures.map(plainWordCount).max() ?? 0
    )

    /// How many words a leak check reads in the text.
    static func plainWordCount(_ text: String) -> Int {
        normalizedPromptLeakText(text).split(separator: " ").count
    }

    private static let normalizedDataEnvelopePromptLeakSignatures =
        PostProcessingPromptPolicy.leakSignatures.map(normalizedPromptLeakText)

    public static func containsPostProcessingPromptLeak(
        output: String,
        source: String
    ) -> Bool {
        if output.contains("<<<RAW_TRANSCRIPTION") {
            return true
        }

        let normalizedOutput = normalizedPromptLeakText(output)
        let normalizedSource = normalizedPromptLeakText(source)
        return normalizedDataEnvelopePromptLeakSignatures.contains { signature in
            normalizedOutput.contains(signature)
                && !normalizedSource.contains(signature)
        }
    }

    /// How many words in a row make a copied passage, and how many of them in
    /// the same order say it was dictated after all.
    private static let copiedPassageWordCount = 12
    private static let dictatedPassageWordCount = 8

    /// Whether the reply holds a passage of the request (the instructions or
    /// the screen context) that wasn't dictated. Case, punctuation, and line
    /// breaks are ignored. A passage read aloud from the screen isn't a copy,
    /// even when cleanup took out a filler or fixed a misheard word in it.
    /// Shorter or reworded copies pass, and so does text written without
    /// spaces between words.
    public static func copiesPromptPassage(
        output: String,
        source: String,
        promptParts: [String]
    ) -> Bool {
        let known = promptParts.reduce(into: Set<[Substring]>()) { $0.formUnion(passages(in: $1)) }
        guard !known.isEmpty else { return false }
        // Cleanup may restore accents the transcript left out.
        let sourceWords = withoutAccents(normalizedPromptLeakText(source)).split(separator: " ")
        return passages(in: output).contains { passage in
            known.contains(passage)
                && !wasDictated(passage.map { withoutAccents(String($0))[...] }, in: sourceWords)
        }
    }

    private static func withoutAccents(_ value: String) -> String {
        value.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func passages(in value: String) -> [[Substring]] {
        let words = normalizedPromptLeakText(value).split(separator: " ")
        guard words.count >= copiedPassageWordCount else { return [] }
        return (0...(words.count - copiedPassageWordCount)).map {
            Array(words[$0..<($0 + copiedPassageWordCount)])
        }
    }

    /// Looks at stretches of twice the passage's length, so common words
    /// scattered over a long dictation don't add up to a passage.
    private static func wasDictated(_ passage: [Substring], in source: [Substring]) -> Bool {
        let window = copiedPassageWordCount * 2
        var start = 0
        repeat {
            let stretch = source[start..<min(start + window, source.count)]
            if sharedWordsInOrder(passage, stretch) >= dictatedPassageWordCount { return true }
            start += copiedPassageWordCount / 2
        } while start + copiedPassageWordCount / 2 < source.count
        return false
    }

    /// The length of the longest common subsequence.
    private static func sharedWordsInOrder(_ first: [Substring], _ second: ArraySlice<Substring>) -> Int {
        var row = [Int](repeating: 0, count: first.count + 1)
        for word in second {
            var diagonal = 0
            for index in first.indices {
                let above = row[index + 1]
                row[index + 1] = first[index] == word ? diagonal + 1 : max(above, row[index])
                diagonal = above
            }
        }
        return row[first.count]
    }

    private static func normalizedPromptLeakText(_ value: String) -> String {
        let alphanumericText = value.lowercased().unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? String(scalar) : " "
        }.joined()
        return alphanumericText
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// The numbers, identifiers, and vocabulary terms of `source` that
    /// `output` lost, for asking about them again. A misheard form the person
    /// asked to correct isn't one.
    public static func missingProtectedAtoms(
        source: String,
        output: String,
        vocabulary: [String],
        correctionHeardForms: [String]
    ) -> [String] {
        ProtectedAtomScanner.missingAtoms(
            from: source,
            in: output,
            vocabulary: vocabulary,
            exempting: Set(correctionHeardForms.map { $0.lowercased() })
        )
    }

    public func validate(
        source: String,
        output: String,
        outputLanguage: String,
        expectedSourceLanguage: String? = nil,
        vocabulary: [String],
        correctionHeardForms: [String] = []
    ) -> Result<String, AIValidationFailure> {
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedOutput.isEmpty || trimmedOutput == "EMPTY" {
            return isMeaningful(source) ? .failure(.nonFillerEmpty) : .success("")
        }
        if Self.containsPostProcessingPromptLeak(
            output: trimmedOutput,
            source: source
        ) {
            return .failure(.promptLeak)
        }
        // A reply that only repeats itself has left the rest out, like an empty
        // one. A transcript that already repeats itself may stay as it is.
        if RepeatedText.collapsed(trimmedOutput) != nil,
           RepeatedText.collapsed(source) == nil || Self.proseCharacterCount(in: trimmedOutput) > Self.proseCharacterCount(in: source) {
            return .failure(.nonFillerEmpty)
        }

        // A misheard form the user asked to correct (for example
        // `quill_app -> Quill`) is meant to change, so that exact atom isn't
        // protected. Other atoms, including ones inside a heard form such as
        // the `42` in `v42`, are still checked.
        let heardForms = Set(correctionHeardForms.map { $0.lowercased() })
        let sourceProtectedAtoms = ProtectedAtomScanner.atoms(
            from: source,
            vocabulary: vocabulary
        ).filter { !heardForms.contains($0.lowercased()) }
        guard Self.missingProtectedAtoms(
            source: source,
            output: trimmedOutput,
            vocabulary: vocabulary,
            correctionHeardForms: correctionHeardForms
        ).isEmpty else {
            return .failure(.protectedAtomMissing)
        }

        let sourceProse = ProtectedAtomScanner.removingAtoms(
            from: source,
            atoms: sourceProtectedAtoms
        )
        if sourceProse.rangeOfCharacter(from: .letters) != nil {
            switch AIOutputLanguageValidator(
                outputLanguage: outputLanguage,
                expectedSourceLanguage: expectedSourceLanguage
            ).validate(generatedProse: trimmedOutput) {
            case .mismatch:
                return .failure(.languageMismatch)
            case .uncertain:
                return .failure(.languageUncertain)
            case .accepted, .notRequested:
                break
            }
        }

        if Self.isDisproportionatelyCollapsed(source: source, output: trimmedOutput) {
            return .failure(.disproportionateCollapse)
        }
        return .success(trimmedOutput)
    }

    /// Minimum transcript length, counted without whitespace or punctuation,
    /// before an empty or `EMPTY` cleanup reply is worth asking about again.
    public static let emptyReplyReaskMinimumCharacterCount = 40

    /// Decides whether an empty or `EMPTY` cleanup reply should be re-asked once.
    /// Only non-filler transcripts with at least
    /// `emptyReplyReaskMinimumCharacterCount` characters, ignoring whitespace
    /// and punctuation, qualify.
    public static func shouldReaskAfterEmptyReply(source: String) -> Bool {
        guard isMeaningful(source) else { return false }
        let ignored = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let count = source.reduce(into: 0) { count, character in
            if !character.unicodeScalars.allSatisfy({ ignored.contains($0) }) {
                count += 1
            }
        }
        return count >= emptyReplyReaskMinimumCharacterCount
    }

    private func isMeaningful(_ source: String) -> Bool {
        Self.isMeaningful(source)
    }

    private static func isMeaningful(_ source: String) -> Bool {
        let withoutFillers = source.replacingOccurrences(
            of: #"(?i)\b(?:um+|uh+|erm|er|ah+|eh+|yeah|yep|well|okay|ok|so)\b|(?:음+|어+|저기)"#,
            with: " ",
            options: .regularExpression
        )
        return withoutFillers.rangeOfCharacter(
            from: CharacterSet.letters.union(.decimalDigits)
        ) != nil
    }

    /// Whether the text is long enough to tell a collapsed output from a
    /// transcript that was mostly filler.
    static func isLongEnoughToJudgeCollapse(_ source: String) -> Bool {
        proseCharacterCount(in: source) >= 240
    }

    static func isDisproportionatelyCollapsed(source: String, output: String) -> Bool {
        isLongEnoughToJudgeCollapse(source)
            && proseCharacterCount(in: output) * 6 < proseCharacterCount(in: source)
    }

    private static func proseCharacterCount(in text: String) -> Int {
        text.unicodeScalars.reduce(into: 0) { count, scalar in
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                count += 1
            }
        }
    }
}

extension AIProcessingOutcome {
    public var pipelineHistoryStatus: String {
        switch self {
        case .succeeded:
            return "succeeded"
        case .rawFallback(let reason):
            return "raw-fallback:\(String(describing: reason))"
        case .failed(let reason):
            return "failed:\(reason)"
        }
    }
}
