import Foundation

/// How a recording goes through the speaker models (#190), the same on the
/// Mac's helper and the iPhone: where it is cut for the word model, the
/// language passed to it, and whether enough words got times.
public enum SpeakerPipelineRules {
    public static let sampleRate = 16_000

    /// Cuts the recording into windows of at most two minutes, each ending at
    /// the quietest tenth of a second of its last ten, so no word is cut where
    /// it can be helped.
    public static func windows(_ audio: [Float], sampleRate: Int = sampleRate) -> [Range<Int>] {
        let longest = 120 * sampleRate, search = 10 * sampleRate, step = sampleRate / 10
        var result: [Range<Int>] = []
        var start = 0
        while audio.count - start > longest {
            var best = start + longest, quietest = Float.greatestFiniteMagnitude
            var at = start + longest - search
            while at + step <= start + longest {
                var energy: Float = 0
                for sample in audio[at..<(at + step)] { energy += sample * sample }
                if energy < quietest { quietest = energy; best = at + step / 2 }
                at += step
            }
            result.append(start..<best)
            start = best
        }
        if start < audio.count { result.append(start..<audio.count) }
        return result
    }

    /// Letters and digits, what is counted to compare recognized and timed text.
    public static func letters(_ text: String) -> Int { text.filter { $0.isLetter || $0.isNumber }.count }

    /// Words the aligner couldn't time don't fail it. With many of them
    /// missing, the text around would take the wrong speakers.
    public static func hasEnoughWordTimes(recognizedLetters: Int, timedLetters: Int) -> Bool {
        Double(timedLetters) >= 0.8 * Double(recognizedLetters)
    }

    /// The word model knows languages, not scripts or regions: "zh" for
    /// "zh-Hans". Nil lets it find the language itself.
    public static func modelLanguage(_ code: String?) -> String? {
        guard let primary = code?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased(),
              primary != "auto" else { return nil }
        return primary
    }

    /// What the word model knows. In any other language its words wouldn't
    /// match the transcript.
    static let languages: Set<String> = [
        "en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko",
    ]

    /// True when the language isn't known, so the model finds it itself.
    public static func supports(language code: String?) -> Bool {
        modelLanguage(code).map(languages.contains) ?? true
    }
}
