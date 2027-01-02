import QuillProviderCore

/// The two groups of every model list on the Mac, in order: what runs here,
/// then the cloud, as on the iPhone.
enum ModelListSection {
    static let inOrder = ["On This Mac", "Cloud"]
}

extension Array where Element == TranscriptionChoiceDisplay {
    /// One group's rows, the smallest download first.
    func inListOrder(section: String) -> [TranscriptionChoiceDisplay] {
        ModelListOrder.lightestFirst(filter { $0.section == section }) { display in
            switch display.choice {
            case .apiStandard, .apiRealtime, .appleLive: return 0
            case .nativeWhisper(let modelID):
                return NativeWhisperModelCatalog.all.first { $0.id == modelID }?.approximateBytes
            case .localAI(let modelID): return LocalAIModelCatalog.model(id: modelID)?.approximateBytes
            // Installed by an earlier version; no longer offered.
            case .legacyMlxWhisper: return nil
            }
        }
    }
}

extension Array where Element == AIProcessingChoiceDisplay {
    func inListOrder(section: String) -> [AIProcessingChoiceDisplay] {
        ModelListOrder.lightestFirst(filter { $0.section == section }) { display in
            switch display.choice {
            case .cloud: return 0
            case .localAI(let modelID): return LocalAIModelCatalog.model(id: modelID)?.approximateBytes
            }
        }
    }
}
