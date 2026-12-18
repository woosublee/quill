import Foundation
import QuillNoteCore

extension DevelopmentModelSharing {
    /// Runs in Quill Dev only, before any model store looks at its folder.
    static func applyAtLaunch(defaults: UserDefaults = .standard) {
        guard AppBuild.isDevBundle, let production = productionFolder else { return }
        apply(
            production: production,
            development: AppName.applicationSupportDirectory,
            ignoresProduction: defaults.bool(forKey: ignoresProductionModelsKey),
            models: liveModels
        )
    }

    static var liveSharedModels: [String] {
        sharedModels(
            development: AppName.applicationSupportDirectory,
            speakerFolderName: SpeakerLabelModel.folderName
        )
    }

    private static var productionFolder: URL? {
        let development = AppName.applicationSupportDirectory
        let production = development.deletingLastPathComponent()
            .appendingPathComponent(productionAppName, isDirectory: true)
        return production.standardizedFileURL == development.standardizedFileURL ? nil : production
    }

    private static var liveModels: Models {
        Models(
            localAI: LocalAIModelCatalog.all.map { $0.artifacts.map(\.expectedFileName) },
            speakerFolderName: SpeakerLabelModel.folderName,
            speakerFiles: SpeakerLabelModel.files.map { ($0.path, $0.bytes) }
        )
    }
}
