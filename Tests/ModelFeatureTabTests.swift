import Foundation
import QuillProviderCore

@main
struct ModelFeatureTabTests {
    static func main() throws {
        precondition(ModelFeatureTab.available(supportsSpeakers: true)
            == [.transcription, .postProcessing, .meetingSummary, .speakers])
        precondition(ModelFeatureTab.available(supportsSpeakers: false)
            == [.transcription, .postProcessing, .meetingSummary])

        func note(_ tab: ModelFeatureTab, on: Bool, choice: Bool = false, stt: Bool = true, locked: Bool = false) -> String? {
            tab.noteKey(isOn: on, needsModelChoice: choice, isTranscriptionOn: stt, isLocked: locked)
        }
        for tab in ModelFeatureTab.allCases {
            precondition(note(tab, on: true) == nil)
            precondition(note(tab, on: false) == nil, "off alone isn't explained")
            precondition(note(tab, on: false, choice: true) == "Choose a model to turn this on.")
            // The iPhone keeps the switch on while it waits for a model.
            precondition(note(tab, on: true, choice: true) == "Choose a model to turn this on.")
        }
        // Cleanup waits for a transcript; the others don't say so.
        precondition(note(.postProcessing, on: true, stt: false) == "Applies to recordings when Transcription is enabled.")
        precondition(note(.postProcessing, on: false, stt: false) == nil)
        precondition(note(.meetingSummary, on: true, stt: false) == nil)
        precondition(note(.transcription, on: true, locked: true) == "Can't be changed while recording or transcribing.")

        // Every key is in the Mac's catalog, in both languages.
        let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/Localization/Localizable.xcstrings"))
        let strings = (try JSONSerialization.jsonObject(with: data) as! [String: Any])["strings"] as! [String: Any]
        let keys = ModelFeatureTab.allCases.flatMap { [$0.titleKey, $0.tabTitleKey, $0.descriptionKey] } + [
            ModelFeatureTab.transcriptionOffKey,
            note(.transcription, on: true, locked: true)!,
            note(.transcription, on: false, choice: true)!,
            note(.postProcessing, on: true, stt: false)!,
        ]
        for key in keys {
            let entry = strings[key] as? [String: Any]
            let languages = entry?["localizations"] as? [String: Any]
            precondition(languages?["ko"] != nil && languages?["en"] != nil, "missing copy: \(key)")
        }
        print("ModelFeatureTabTests passed")
    }
}
