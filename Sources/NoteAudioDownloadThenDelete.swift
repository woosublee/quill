import QuillNoteSyncCore

/// The Mac's Turn Off and Delete keeping every recording: the shared run
/// (`NoteAudioDownloadRun`), whose failed delete leaves its reason in the
/// controller's `turnOffFailure`.
typealias NoteAudioDownloadThenDelete = NoteAudioDownloadRun<NoteAudioDeleteFailed>
