/// What Cohere Transcribe 2 expects (#918), for every app that runs it on
/// the device. The Mac sends it to `llama-server`; the iPhone runs the model
/// in the app.
public enum CohereTranscribeRequest {
    /// The longest clip one request takes, 30 s at 16 kHz.
    public static let maximumFrameCount: UInt64 = 480_000
    /// The shortest, 20 ms: the engine refuses a clip under two of its audio
    /// frames, and no word fits in one.
    public static let minimumFrameCount: UInt64 = 320
    /// How far back from that end to look for a quiet place to cut: 12 s, so
    /// most pieces still end in a pause without getting too short.
    public static let silenceSearchFrameCount: UInt64 = 192_000

    /// The languages it was trained on.
    public static let languageCodes: Set<String> = [
        "ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "vi", "zh"
    ]

    /// The system turn before the audio: every word as spoken, in the chosen
    /// language. For Auto or a language it doesn't know, it detects one.
    public static func systemText(languageCode: String?) -> String {
        let language = languageCode.flatMap { languageCodes.contains($0) ? $0 : nil } ?? "unklang"
        return "<|verbatim|><|\(language)|>"
    }
}
