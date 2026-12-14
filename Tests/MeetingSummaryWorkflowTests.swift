import Foundation
import QuillUserIssueCore
import QuillAITextCore
import QuillSummaryFormatCore
import QuillSummaryGenerationCore
import QuillNoteCore

#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
struct MeetingSummaryWorkflowTests {
    static func main() async throws {
        try await testStateAndInvalidationCommands()
        try await testVerifiedSuccessPersistsBeforeEventAndPreservesCompletion()
        try await testUnverifiedSuccessPersistsWarningAndAttempt()
        try await testCloudFallbackOfLocalPrimaryRecordsItsHost()
        try await testCandidateSuccessSavesNothingUntilChosen()
        try await testSameTextCandidateIsSavedKeepingCurrentRows()
        try await testDifferentTextStillWaitsAsCandidate()
        try await testSpeakerNamesReachOnlyTheGenerator()
        try await testExplicitLanguageOverridesSpokenLanguage()
        try await testEngineDetectedLanguageRequiresNoPreliminaryWrite()
        try await testTranscriptInferredLanguagePersistsBeforeGeneration()
        try await testUnavailableLanguageReturnsExistingIssue()
        try await testGenerationFailurePersistsAttemptWithoutReplacingSummary()
        try await testInferredLanguagePersistenceFailureIsTyped()
        try await testFailedAttemptPersistenceFailureIsTyped()
        try await testSuccessfulSummaryPersistenceFailureIsTyped()
        try await testNonDurableHistoryRejectsBeforeGeneration()
        try await testStaleSuccessCompletionsAreRejected()
        try await testStaleFailureCompletionsAreRejected()
        try await testStaleGenerationCannotClearNewerGenerationState()
        try await testMissingDurableStartRejectsCompletionAfterGeneratorRuns()
        try await testStoredRecordsStayFixed()
        try await testSharedRecordBuilderBranches()
        print("MeetingSummaryWorkflowTests passed")
    }

    @MainActor
    private static func testStateAndInvalidationCommands() async throws {
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        throw MeetingSummaryError.invalidInput
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        let noteID = UUID()
        var states: [MeetingSummaryWorkflowState] = []
        workflow.onEvent = { event in
            if case .stateChanged(let state) = event {
                states.append(state)
            }
        }

        workflow.invalidate(noteID: noteID)
        workflow.forget(noteID: noteID)
        workflow.forgetAll()

        try expect(
            workflow.state.generatingNoteIDs.isEmpty,
            "no generation is active"
        )
        try expect(
            workflow.state.pendingRevealNoteIDs.isEmpty,
            "no reveal is pending"
        )
        try expect(
            !states.isEmpty,
            "state commands emit complete snapshots"
        )
        try expect(
            !workflow.consumePendingReveal(noteID: noteID),
            "missing reveal is not consumed"
        )
    }

    @MainActor
    private static func
        testVerifiedSuccessPersistsBeforeEventAndPreservesCompletion() async throws
    {
        let actionID = UUID()
        let initial = makeWorkflowItem().withMeetingSummary(
            makeWorkflowEnvelope(actionID: actionID, completed: true)
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult(actionID: actionID)
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )

        try expect(isVerifiedSuccess(outcome), "verified success is typed")
        try expect(
            history.storedItem?.meetingSummary?
                .content.actionItems.first?.isCompleted == true,
            "successful generation preserves action completion"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt?.outcome == .succeeded,
            "successful generation persists a succeeded attempt"
        )
        try expect(
            eventRecorder.itemEventsObservedAfterPersistence,
            "item events follow durable persistence"
        )
        try expect(
            workflow.consumePendingReveal(noteID: initial.id),
            "success creates pending reveal"
        )
        try expect(
            !workflow.consumePendingReveal(noteID: initial.id),
            "pending reveal is consumed once"
        )
    }

    /// #262: a summary made to compare with an edited one waits as a
    /// candidate; nothing is saved, and invalidating the note drops it.
    @MainActor
    private static func testCandidateSuccessSavesNothingUntilChosen() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }
        var request = makeWorkflowRequest(item: initial)
        request.deliversCandidate = true

        let outcome = await workflow.generate(request: request, history: history.access)

        try expect(isVerifiedSuccess(outcome), "candidate success is typed")
        try expect(history.storedItem?.meetingSummary == nil, "the candidate summary is not saved")
        try expect(history.storedItem?.meetingSummaryAttempt == nil, "the candidate attempt is not saved")
        try expect(eventRecorder.persistedItems.isEmpty, "no item is persisted")
        let candidate = workflow.state.candidates[initial.id]
        try expect(candidate?.attempt.outcome == .succeeded, "the candidate waits with its attempt")
        try expect(candidate?.envelope.content.overview.text.isEmpty == false, "the candidate has content")
        try expect(!workflow.state.generatingNoteIDs.contains(initial.id), "generation finished")
        try expect(!workflow.state.pendingRevealNoteIDs.contains(initial.id), "no reveal for a candidate")

        workflow.invalidate(noteID: initial.id)
        try expect(workflow.state.candidates[initial.id] == nil, "invalidating the note drops its candidate")
    }

    /// A new summary with the same text as the saved one leaves nothing to
    /// choose: it is saved directly, keeping the rows and completion on
    /// screen, and the note says the summary didn't change. Text matching
    /// what Quill made now is no longer an edit.
    @MainActor
    private static func testSameTextCandidateIsSavedKeepingCurrentRows() async throws {
        let actionID = UUID()
        var current = makeWorkflowEnvelope(actionID: actionID, completed: true)
        current.editedAt = Date(timeIntervalSince1970: 1_800)
        current.originalContent = current.content
        let initial = makeWorkflowItem().withMeetingSummary(current)
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }
        var request = makeWorkflowRequest(item: initial)
        request.deliversCandidate = true

        let outcome = await workflow.generate(request: request, history: history.access)

        try expect(isVerifiedSuccess(outcome), "same-text success is typed")
        try expect(workflow.state.candidates[initial.id] == nil, "nothing waits to be chosen")
        let saved = history.storedItem?.meetingSummary
        try expect(saved?.content.actionItems.map(\.id) == [actionID], "the current action row is kept")
        try expect(saved?.content.actionItems.first?.isCompleted == true, "completion is kept")
        try expect(saved?.isEdited == false, "text matching the new summary is no edit")
        try expect(saved?.originalContent == nil, "there is nothing to revert to")
        try expect(saved?.generatedAt == Date(timeIntervalSince1970: 2_000), "the new run is recorded")
        try expect(saved?.sourceFingerprint != current.sourceFingerprint, "the summary matches the transcript now")
        try expect(history.storedItem?.meetingSummaryAttempt?.outcome == .succeeded, "the attempt is saved")
        try expect(eventRecorder.persistedItems.count == 1, "the item is persisted")
        try expect(workflow.state.unchangedSummaries[initial.id] == saved?.generatedAt, "the note can say nothing changed")
        try expect(!workflow.state.pendingRevealNoteIDs.contains(initial.id), "no reveal for an unchanged summary")

        workflow.dismissUnchangedSummary(noteID: initial.id)
        try expect(workflow.state.unchangedSummaries[initial.id] == nil, "dismissing hides the note")
    }

    @MainActor
    private static func testDifferentTextStillWaitsAsCandidate() async throws {
        var current = makeWorkflowEnvelope(actionID: UUID(), completed: false)
        current.content.overview.text = "Earlier review"
        let initial = makeWorkflowItem().withMeetingSummary(current)
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        var request = makeWorkflowRequest(item: initial)
        request.deliversCandidate = true

        _ = await workflow.generate(request: request, history: history.access)

        try expect(workflow.state.candidates[initial.id] != nil, "a different summary waits to be chosen")
        try expect(history.storedItem?.meetingSummary == current, "the saved summary is unchanged")
        try expect(workflow.state.unchangedSummaries[initial.id] == nil, "no unchanged note")
    }

    /// The generator reads who says what (#190); the saved summary's quotes
    /// and fingerprint stay the plain transcript's, which other devices have.
    @MainActor
    private static func testSpeakerNamesReachOnlyTheGenerator() async throws {
        let transcript = "We ship Friday.\n\nI write the release notes."
        var words: [SpeakerTimeline.Word] = []
        for word in transcript.split(whereSeparator: \.isWhitespace) {
            let start = Double(words.count) * 2
            words.append(.init(text: String(word), start: start, end: start + 1.5))
        }
        let timeline = SpeakerTimeline(duration: 20, segments: [
            .init(start: 0, end: 5.8, speaker: 0), .init(start: 6, end: 20, speaker: 1),
        ], words: words)
        guard case .labels(var labels) = NoteSpeakerLabels.make(transcript: transcript, timeline: timeline) else {
            return try expect(false, "two speakers")
        }
        labels.rename(2, to: "Mina")

        let initial = makeWorkflowItem(transcript: transcript)
        for (usedLabels, isCurrent) in [(labels, true), (labels.fitted(to: transcript + " And more.")!, false)] {
            let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
            let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
            let workflow = MeetingSummaryWorkflow(
                dependencies: .init(
                    makeGenerator: { _ in
                        MeetingSummaryWorkflowGeneratorStub { source in
                            await sourceRecorder.record(source)
                            return makeWorkflowGenerationResult().replacingSourceQuotes { _ in
                                isCurrent ? "We ship Friday.\nMina: I write" : "I write"
                            }
                        }
                    },
                    now: { Date(timeIntervalSince1970: 2_000) }
                )
            )
            var request = makeWorkflowRequest(item: initial)
            request.speakerLabels = { usedLabels }
            _ = await workflow.generate(request: request, history: history.access)

            let read = await sourceRecorder.latest()?.transcript
            try expect(read?.contains("Mina: I write the release notes.") == isCurrent, "names go to the generator: \(read ?? "")")
            let saved = history.storedItem?.meetingSummary
            let quote = saved?.content.actionItems.first?.sourceQuote
            try expect(quote == (isCurrent ? "We ship Friday.\n\nI write" : "I write"), "quotes are the transcript's own: \(quote ?? "")")
            try expect(
                saved?.sourceFingerprint == MeetingSummaryWorkflow.availabilitySource(for: initial).fingerprint,
                "the summary isn't stale on a device without labels")
        }

        // A quote from elsewhere stays, and a name nobody said is no evidence.
        let source = MeetingSummaryWorkflow.availabilitySource(for: initial)
        let speakers = MeetingSummarySpeakers(labels: labels, source: source) { $0?.name ?? "Speaker" }
        for (quote, kept, isVerified) in [
            ("Mina: Planning", "Mina: Planning", true), ("Mina:", "Mina:", false), ("Mina: I write", "I write", true),
        ] {
            let result = speakers?.plainQuotes(makeWorkflowGenerationResult().replacingSourceQuotes { _ in quote })
            try expect(result?.draft.actionItems.first?.sourceQuote == kept, "\(quote) reads \(kept)")
            try expect(result?.evidenceVerification == (isVerified ? .verified : .unverified), "\(quote) as evidence")
        }
        // The event's title, though someone else says its last word.
        let withEvent = MeetingSummarySource(
            transcript: transcript,
            calendar: .init(title: "Mina: Friday", start: Date(), end: Date(), attendees: []),
            languageContext: source.languageContext)
        let eventQuote = MeetingSummarySpeakers(labels: labels, source: withEvent) { $0?.name ?? "Speaker" }?
            .plainQuotes(makeWorkflowGenerationResult().replacingSourceQuotes { _ in "Mina: Friday" })
        try expect(eventQuote?.draft.actionItems.first?.sourceQuote == "Mina: Friday", "an event's title stays whole")
    }

    /// A local primary that fell back to the cloud records the host the
    /// fallback used (#580).
    @MainActor
    private static func testCloudFallbackOfLocalPrimaryRecordsItsHost() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        var result = makeWorkflowGenerationResult()
                        result.providerHost = "fallback.example.com"
                        return result
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        var request = makeWorkflowRequest(item: initial)
        request = MeetingSummaryWorkflowRequest(
            noteID: request.noteID,
            initialItem: request.initialItem,
            requestedOutputLanguage: request.requestedOutputLanguage,
            configuredBackendKind: .local,
            configuredModelID: "local-model",
            providerHost: nil,
            generatorConfiguration: request.generatorConfiguration
        )

        _ = await workflow.generate(request: request, history: history.access)

        try expect(
            history.storedItem?.meetingSummaryAttempt?.providerHost == "fallback.example.com",
            "the cloud fallback's host is recorded"
        )
    }

    @MainActor
    private static func testUnverifiedSuccessPersistsWarningAndAttempt() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult(
                            evidenceVerification: .unverified
                        )
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )

        try expect(
            isUnverifiedSuccess(outcome),
            "unverified success is typed"
        )
        try expect(
            history.storedItem?.meetingSummary?
                .effectiveEvidenceVerification == .unverified,
            "unverified evidence state is persisted"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt?.outcome == .succeeded,
            "unverified success persists a succeeded attempt"
        )
        try expect(
            eventRecorder.persistedItems.count == 1,
            "unverified success emits one persisted item"
        )
    }

    @MainActor
    private static func testExplicitLanguageOverridesSpokenLanguage() async throws {
        let initial = makeWorkflowItem(
            spokenLanguageCode: "ko",
            spokenLanguageResolution: .engineDetected
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { source in
                        await sourceRecorder.record(source)
                        return makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(
                item: initial,
                requestedOutputLanguage: "English"
            ),
            history: history.access
        )
        let source = await sourceRecorder.latest()

        try expect(isVerifiedSuccess(outcome), "explicit language succeeds")
        try expect(
            source?.languageContext.appliedLanguageCode == "en",
            "explicit output language overrides spoken language"
        )
        try expect(
            source?.languageContext.resolutionSource == .configured,
            "explicit output language records configured resolution"
        )
        try expect(
            history.persistedItems.count == 1,
            "explicit language requires only the Summary write"
        )
    }

    @MainActor
    private static func
        testEngineDetectedLanguageRequiresNoPreliminaryWrite() async throws
    {
        let initial = makeWorkflowItem(
            spokenLanguageCode: "ko",
            spokenLanguageResolution: .engineDetected
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { source in
                        await sourceRecorder.record(source)
                        return makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(
                item: initial,
                requestedOutputLanguage: ""
            ),
            history: history.access
        )
        let source = await sourceRecorder.latest()

        try expect(isVerifiedSuccess(outcome), "detected language succeeds")
        try expect(
            source?.languageContext.appliedLanguageCode == "ko",
            "engine-detected language is applied"
        )
        try expect(
            source?.languageContext.resolutionSource == .engineDetected,
            "engine-detected source is preserved"
        )
        try expect(
            history.persistedItems.count == 1,
            "engine-detected language requires no preliminary write"
        )
    }

    @MainActor
    private static func
        testTranscriptInferredLanguagePersistsBeforeGeneration() async throws
    {
        let transcript = "회의에서 다음 주 화요일에 출시하기로 결정했습니다."
        let initial = makeWorkflowItem(
            transcript: transcript,
            spokenLanguageCode: nil,
            spokenLanguageResolution: nil
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { source in
                        await sourceRecorder.record(source)
                        return makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(
                item: initial,
                requestedOutputLanguage: ""
            ),
            history: history.access
        )
        let source = await sourceRecorder.latest()

        try expect(isVerifiedSuccess(outcome), "inferred language succeeds")
        try expect(
            history.persistedItems.first?.spokenLanguage
                == SpokenLanguageResolution(
                    languageCode: "ko",
                    source: .transcriptInferred
                ),
            "inferred Korean is durably saved first"
        )
        try expect(
            source?.languageContext.appliedLanguageCode == "ko",
            "generator receives the inferred Korean language"
        )
        try expect(
            source?.languageContext.resolutionSource == .transcriptInferred,
            "generator receives transcript-inferred resolution"
        )
        try expect(
            history.operations == ["persist-1", "persist-2"],
            "language metadata is saved before the Summary"
        )
        try expect(
            eventRecorder.persistedItems.count == 2,
            "each durable write emits one item event"
        )
    }

    @MainActor
    private static func testUnavailableLanguageReturnsExistingIssue() async throws {
        let initial = makeWorkflowItem(
            transcript: "",
            spokenLanguageCode: nil,
            spokenLanguageResolution: nil
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(
                item: initial,
                requestedOutputLanguage: ""
            ),
            history: history.access
        )

        guard case .generationFailed(let error) = outcome,
              let issue = error as? QuillUserIssueError else {
            throw MeetingSummaryWorkflowTestFailure(
                description: "language failure preserves its user issue"
            )
        }
        try expect(
            issue.record.code == .meetingSummaryLanguageUnavailable,
            "unavailable language uses the existing issue code"
        )
    }

    @MainActor
    private static func
        testGenerationFailurePersistsAttemptWithoutReplacingSummary() async throws
    {
        let actionID = UUID()
        let existing = makeWorkflowEnvelope(actionID: actionID, completed: true)
        let initial = makeWorkflowItem().withMeetingSummary(existing)
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let failure = MeetingSummaryError.outputRejected(
            .languageMismatch,
            modelID: "fallback/model"
        )
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        throw failure
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )

        try expect(
            isGenerationFailure(outcome, matching: failure),
            "generation failure is typed"
        )
        try expect(
            history.storedItem?.meetingSummary == existing,
            "failure preserves the existing Summary"
        )
        try expect(
            history.storedItem?.meetingSummary?
                .content.actionItems.first?.isCompleted == true,
            "failure preserves action completion"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt?.outcome == .failed,
            "failure persists a failed attempt"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt?.modelID
                == "fallback/model",
            "failure records the effective model"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt?.providerHost
                == "api.example.com",
            "failure records the captured provider host"
        )
    }

    @MainActor
    private static func testInferredLanguagePersistenceFailureIsTyped() async throws {
        let initial = makeWorkflowItem(
            transcript: "회의에서 다음 주 화요일에 출시하기로 결정했습니다.",
            spokenLanguageCode: nil,
            spokenLanguageResolution: nil
        )
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        history.failingPersistCalls = [1]
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(
                item: initial,
                requestedOutputLanguage: ""
            ),
            history: history.access
        )

        try expect(
            isPersistenceFailure(outcome),
            "language persistence failure is typed"
        )
        try expect(
            eventRecorder.persistedItems.isEmpty,
            "failed language persistence emits no item event"
        )
        try expect(
            !workflow.consumePendingReveal(noteID: initial.id),
            "failed language persistence creates no pending reveal"
        )
    }

    @MainActor
    private static func testFailedAttemptPersistenceFailureIsTyped() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        history.failingPersistCalls = [1]
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        throw MeetingSummaryError.outputRejected(
                            .languageMismatch,
                            modelID: "fallback/model"
                        )
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )

        try expect(
            isPersistenceFailure(outcome),
            "failed-attempt persistence failure is typed"
        )
        try expect(
            eventRecorder.persistedItems.isEmpty,
            "failed-attempt write emits no item event"
        )
        try expect(
            history.storedItem?.meetingSummaryAttempt == nil,
            "failed-attempt write does not mutate durable state"
        )
        try expect(
            !workflow.consumePendingReveal(noteID: initial.id),
            "failed attempt creates no pending reveal"
        )
    }

    @MainActor
    private static func testSuccessfulSummaryPersistenceFailureIsTyped() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        history.failingPersistCalls = [1]
        let eventRecorder = MeetingSummaryWorkflowEventRecorder(history: history)
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { _ in
                        makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        workflow.onEvent = { eventRecorder.record($0) }

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )

        try expect(
            isPersistenceFailure(outcome),
            "successful Summary persistence failure is typed"
        )
        try expect(
            eventRecorder.persistedItems.isEmpty,
            "failed Summary write emits no item event"
        )
        try expect(
            history.storedItem?.meetingSummary == nil,
            "failed Summary write does not mutate durable state"
        )
        try expect(
            !workflow.consumePendingReveal(noteID: initial.id),
            "failed Summary write creates no pending reveal"
        )
    }

    @MainActor
    private static func testNonDurableHistoryRejectsBeforeGeneration() async throws {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        history.durabilityValue = .inMemory
        let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { source in
                        await sourceRecorder.record(source)
                        return makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )
        let source = await sourceRecorder.latest()

        try expect(
            isPersistenceFailure(outcome),
            "non-durable history is rejected as persistence failure"
        )
        try expect(
            source == nil,
            "non-durable history is rejected before generator creation"
        )
        try expect(
            history.persistedItems.isEmpty,
            "non-durable history receives no writes"
        )
        try expect(
            workflow.state == .initial,
            "non-durable rejection does not mutate workflow state"
        )
    }

    @MainActor
    private static func testStaleSuccessCompletionsAreRejected() async throws {
        for mutation in MeetingSummaryWorkflowStaleMutation.allCases {
            let initial = makeWorkflowItem()
            let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
            let generator = MeetingSummaryWorkflowControlledGenerator()
            let workflow = MeetingSummaryWorkflow(
                dependencies: .init(
                    makeGenerator: { _ in generator },
                    now: { Date(timeIntervalSince1970: 2_000) }
                )
            )
            let task = Task {
                await workflow.generate(
                    request: makeWorkflowRequest(item: initial),
                    history: history.access
                )
            }
            await generator.waitUntilStarted()

            mutation.apply(
                initialItem: initial,
                history: history,
                workflow: workflow
            )
            generator.complete(
                with: .success(makeWorkflowGenerationResult())
            )
            let outcome = await task.value

            try expect(
                isSourceChanged(outcome),
                "stale success is rejected after \(mutation.label)"
            )
            try expect(
                history.persistedItems.isEmpty,
                "stale success is not persisted after \(mutation.label)"
            )
            try expect(
                !workflow.state.generatingNoteIDs.contains(initial.id),
                "stale success finishes generation after \(mutation.label)"
            )
        }
    }

    @MainActor
    private static func testStaleFailureCompletionsAreRejected() async throws {
        for mutation in [
            MeetingSummaryWorkflowStaleMutation.replaceTranscript,
            .removeStoredNote
        ] {
            let previousAttempt = makeWorkflowAttempt(
                outcome: .succeeded,
                modelID: "previous/model"
            )
            let initial = makeWorkflowItem()
                .withMeetingSummaryAttempt(previousAttempt)
            let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
            let generator = MeetingSummaryWorkflowControlledGenerator()
            let workflow = MeetingSummaryWorkflow(
                dependencies: .init(
                    makeGenerator: { _ in generator },
                    now: { Date(timeIntervalSince1970: 2_000) }
                )
            )
            let task = Task {
                await workflow.generate(
                    request: makeWorkflowRequest(item: initial),
                    history: history.access
                )
            }
            await generator.waitUntilStarted()

            mutation.apply(
                initialItem: initial,
                history: history,
                workflow: workflow
            )
            generator.complete(
                with: .failure(
                    MeetingSummaryError.outputRejected(
                        .languageMismatch,
                        modelID: "failed/model"
                    )
                )
            )
            let outcome = await task.value

            try expect(
                isSourceChanged(outcome),
                "stale failure is rejected after \(mutation.label)"
            )
            try expect(
                history.persistedItems.isEmpty,
                "stale failure writes no attempt after \(mutation.label)"
            )
            if mutation == .replaceTranscript {
                try expect(
                    history.storedItem?.meetingSummaryAttempt
                        == previousAttempt,
                    "stale failure preserves the previous attempt"
                )
            }
            try expect(
                !workflow.state.generatingNoteIDs.contains(initial.id),
                "stale failure finishes generation after \(mutation.label)"
            )
        }
    }

    @MainActor
    private static func
        testStaleGenerationCannotClearNewerGenerationState() async throws
    {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
        let firstGenerator = MeetingSummaryWorkflowControlledGenerator()
        let secondGenerator = MeetingSummaryWorkflowControlledGenerator()
        var generators: [any MeetingSummaryGenerating] = [
            firstGenerator,
            secondGenerator
        ]
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in generators.removeFirst() },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )
        let firstTask = Task {
            await workflow.generate(
                request: makeWorkflowRequest(item: initial),
                history: history.access
            )
        }
        await firstGenerator.waitUntilStarted()
        workflow.invalidate(noteID: initial.id)
        let secondTask = Task {
            await workflow.generate(
                request: makeWorkflowRequest(item: initial),
                history: history.access
            )
        }
        await secondGenerator.waitUntilStarted()

        firstGenerator.complete(
            with: .success(makeWorkflowGenerationResult())
        )
        let firstOutcome = await firstTask.value

        try expect(
            isSourceChanged(firstOutcome),
            "invalidated generation is stale"
        )
        try expect(
            workflow.state.generatingNoteIDs.contains(initial.id),
            "stale completion does not clear newer generation state"
        )

        secondGenerator.complete(
            with: .success(makeWorkflowGenerationResult())
        )
        let secondOutcome = await secondTask.value

        try expect(
            isVerifiedSuccess(secondOutcome),
            "newer generation still completes"
        )
        try expect(
            !workflow.state.generatingNoteIDs.contains(initial.id),
            "newer generation clears its own state"
        )
    }

    @MainActor
    private static func
        testMissingDurableStartRejectsCompletionAfterGeneratorRuns() async throws
    {
        let initial = makeWorkflowItem()
        let history = MeetingSummaryWorkflowHistoryRecorder(item: nil)
        let sourceRecorder = MeetingSummaryWorkflowSourceRecorder()
        let workflow = MeetingSummaryWorkflow(
            dependencies: .init(
                makeGenerator: { _ in
                    MeetingSummaryWorkflowGeneratorStub { source in
                        await sourceRecorder.record(source)
                        return makeWorkflowGenerationResult()
                    }
                },
                now: { Date(timeIntervalSince1970: 2_000) }
            )
        )

        let outcome = await workflow.generate(
            request: makeWorkflowRequest(item: initial),
            history: history.access
        )
        let source = await sourceRecorder.latest()

        try expect(
            source != nil,
            "the captured start item reaches the generator"
        )
        try expect(
            isSourceChanged(outcome),
            "a missing durable completion target is source changed"
        )
        try expect(
            history.persistedItems.isEmpty,
            "a missing durable target receives no write"
        )
    }
}

@MainActor
extension MeetingSummaryWorkflowTests {
    /// Branches of the shared record builder that the Mac workflow doesn't
    /// reach: the language error the iPhone passes as it is, and an explicit
    /// severity.
    static func testSharedRecordBuilderBranches() throws {
        let now = Date(timeIntervalSince1970: 2_000)
        func attempt(
            _ error: Error,
            issue: QuillUserIssueRecord? = nil,
            backend: MeetingSummaryBackendKind = .cloud,
            severity: QuillUserIssueSeverity? = nil
        ) -> MeetingSummaryAttempt {
            MeetingSummaryRecordBuilder.failureAttempt(
                error: error,
                issue: issue,
                backendKind: backend,
                configuredModelID: "configured/model",
                configuredProviderHost: "api.example.com",
                languageContext: nil,
                sourceFingerprint: "fingerprint",
                occurredAt: now,
                severity: severity
            )
        }

        let language = attempt(MeetingSummaryLanguageError.unavailable)
        try expect(language.issue == QuillUserIssueError.meetingSummaryLanguageUnavailable().record,
                   "the shared language error stores the Mac's record")
        try expect(language.providerHost == "api.example.com", "a cloud failure keeps the host")
        try expect(attempt(MeetingSummaryLanguageError.unavailable, backend: .local).providerHost == nil,
                   "a local failure has no host")

        let summaryError = MeetingSummaryError.requestFailed(statusCode: 503, providerCode: nil)
        try expect(attempt(summaryError).issue?.severity == .warning, "the default severity")
        try expect(attempt(summaryError, severity: .error).issue?.severity == .error,
                   "an explicit severity wins for a summary error")
        try expect(attempt(CocoaError(.fileReadUnknown), severity: .error).issue?.severity == .error,
                   "an explicit severity wins for another error")
        try expect(attempt(MeetingSummaryLanguageError.unavailable, severity: .warning).issue?.severity == .warning,
                   "an explicit severity wins for the language error")
        let ownIssue = QuillUserIssueRecord(code: .meetingSummaryUnavailable, severity: .warning)
        try expect(attempt(summaryError, issue: ownIssue, severity: .error).issue == ownIssue,
                   "a passed issue is stored as it is")

        try expect(MeetingSummarySource.transcript(raw: "raw", edited: "  edited \n") == "edited",
                   "the edited transcript without surrounding whitespace")
        try expect(MeetingSummarySource.transcript(raw: "raw", edited: " \n ") == "raw",
                   "a blank edit falls back to the raw transcript")
        try expect(MeetingSummaryCalendarContext.attendeeLabel(displayName: " ", email: " a@example.com ") == "a@example.com",
                   "a blank name falls back to the email")
        try expect(MeetingSummaryCalendarContext.attendeeLabel(displayName: nil, email: "") == nil,
                   "an attendee with neither is left out")

        let match = CalendarEventMatch(
            calendarID: "calendar-1",
            eventID: "event-1",
            title: "Synthetic sync",
            start: Date(timeIntervalSince1970: 60),
            end: Date(timeIntervalSince1970: 1_860),
            attendees: [
                CalendarEventAttendee(displayName: " Alex ", email: "alex@example.com"),
                CalendarEventAttendee(displayName: " ", email: "sam@example.com"),
                CalendarEventAttendee(),
            ],
            matchSource: .overlapSuggestion,
            titleState: .suggested
        )
        let english = MeetingSummaryLanguageContext(
            requestedOutputLanguage: "English", appliedLanguageCode: "en", resolutionSource: .configured
        )
        let source = MeetingSummarySource(transcript: "Decision: ship.", calendarMatch: match, languageContext: english)
        try expect(source.calendar == MeetingSummaryCalendarContext(
            title: "Synthetic sync",
            start: Date(timeIntervalSince1970: 60),
            end: Date(timeIntervalSince1970: 1_860),
            attendees: ["Alex", "sam@example.com"]
        ), "a matched event gives its title, times, and attendee labels")
        try expect(MeetingSummarySource(transcript: "Decision: ship.", calendarMatch: nil, languageContext: english).calendar == nil,
                   "no matched event, no calendar context")
    }
}

extension MeetingSummaryWorkflowTests {
    /// The summary source each case hands the generator and the summary,
    /// attempt, and spoken language each case stores. The expected lines were
    /// generated from `MeetingSummaryWorkflow` before its source, language, and
    /// record code moved to the shared core (#634).
    @MainActor
    static func testStoredRecordsStayFixed() async throws {
        let actionID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
        let noteID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let calendar = CalendarEventMatch(
            accountID: nil,
            calendarID: "calendar-1",
            eventID: "event-1",
            title: "Synthetic review",
            start: Date(timeIntervalSince1970: 900),
            end: Date(timeIntervalSince1970: 2_700),
            attendees: [
                CalendarEventAttendee(displayName: " Alex ", email: "alex@example.com"),
                CalendarEventAttendee(displayName: "  ", email: " sam@example.com "),
                CalendarEventAttendee(displayName: nil, email: nil),
                CalendarEventAttendee(displayName: nil, email: "kim@example.com"),
            ],
            matchSource: .overlapSuggestion,
            titleState: .applied,
            provider: .google
        )
        func item(
            transcript: String = "Decision: ship Friday.",
            edited: String? = nil,
            spokenLanguageCode: String? = "en",
            resolution: SpokenLanguageResolutionSource? = .engineDetected,
            calendarMatch: CalendarEventMatch? = nil
        ) -> PipelineHistoryItem {
            PipelineHistoryItem(
                id: noteID,
                timestamp: Date(timeIntervalSince1970: 1_000),
                calendarMatch: calendarMatch,
                rawTranscript: transcript,
                postProcessedTranscript: edited ?? transcript,
                postProcessingPrompt: nil,
                contextSummary: "Excluded context",
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: "Post-processing succeeded",
                debugStatus: "Done",
                customVocabulary: "",
                usedPostProcessing: false,
                transcriptionLanguageCode: "auto",
                spokenLanguageCode: spokenLanguageCode,
                spokenLanguageResolution: resolution
            )
        }
        let unresolved = MeetingSummaryLanguageContext(
            requestedOutputLanguage: "", appliedLanguageCode: "", resolutionSource: .unavailable
        )
        for availabilityItem in [item(calendarMatch: calendar), item(edited: "  Decision: ship Monday.\n", calendarMatch: calendar), item()] {
            try expect(MeetingSummaryWorkflow.availabilitySource(for: availabilityItem).fingerprint
                       == MeetingSummaryWorkflow.source(for: availabilityItem, languageContext: unresolved).fingerprint,
                       "the availability source is the note's source without a language")
        }
        func request(
            _ item: PipelineHistoryItem,
            language: String = "English",
            backend: MeetingSummaryBackendKind = .cloud,
            host: String? = "api.example.com"
        ) -> MeetingSummaryWorkflowRequest {
            MeetingSummaryWorkflowRequest(
                noteID: item.id,
                initialItem: item,
                requestedOutputLanguage: language,
                configuredBackendKind: backend,
                configuredModelID: "configured/model",
                providerHost: host,
                generatorConfiguration: makeWorkflowGeneratorConfiguration()
            )
        }
        func result(
            backend: MeetingSummaryBackendKind = .cloud,
            host: String? = nil,
            evidence: MeetingSummaryEvidenceVerification = .verified
        ) -> MeetingSummaryGenerationResult {
            let base = makeWorkflowGenerationResult(actionID: actionID, evidenceVerification: evidence)
            return MeetingSummaryGenerationResult(
                draft: base.draft,
                promptVersion: base.promptVersion,
                modelID: backend == .local ? "local/model" : base.modelID,
                backendKind: backend,
                evidenceVerification: evidence,
                providerHost: host
            )
        }
        func returning(
            _ result: MeetingSummaryGenerationResult
        ) -> @Sendable (MeetingSummarySource) throws -> MeetingSummaryGenerationResult {
            { _ in result }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func text(_ value: some Encodable) -> String {
            (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "unencodable"
        }

        let cases: [(String, PipelineHistoryItem, MeetingSummaryWorkflowRequest, @Sendable (MeetingSummarySource) throws -> MeetingSummaryGenerationResult)] = {
            let calendarItem = item(calendarMatch: calendar)
            let completed = item().withMeetingSummary(makeWorkflowEnvelope(actionID: actionID, completed: true))
            let local = item()
            let spoken = item(spokenLanguageCode: "ko", resolution: .engineDetected)
            let inferred = item(transcript: "결정: 금요일에 출시합니다.", spokenLanguageCode: nil, resolution: nil)
            let reinfer = item(transcript: "결정: 금요일에 출시합니다.", spokenLanguageCode: "en", resolution: .transcriptInferred)
            let whitespaceEdit = item(edited: "   ")
            let paddedEdit = item(edited: "  Decision: ship Monday.\n")
            let unknown = item(transcript: "1234 5678", spokenLanguageCode: nil, resolution: nil)
            return [
                ("cloud calendar", calendarItem, request(calendarItem), returning(result())),
                ("keeps completion", completed, request(completed), returning(result())),
                ("unverified", local, request(local), returning(result(evidence: .unverified))),
                ("local", local, request(local, backend: .local, host: nil), returning(result(backend: .local))),
                ("local to cloud", local, request(local, backend: .local, host: nil),
                 returning(result(backend: .cloud, host: "fallback.example.com"))),
                ("cloud host from result", local, request(local), returning(result(host: "used.example.com"))),
                ("spoken language", spoken, request(spoken, language: ""), returning(result())),
                ("inferred language", inferred, request(inferred, language: " "), returning(result())),
                ("re-inferred language", reinfer, request(reinfer, language: "Auto"), returning(result())),
                ("whitespace edit", whitespaceEdit, request(whitespaceEdit), returning(result())),
                ("padded edit", paddedEdit, request(paddedEdit), returning(result())),
                ("rate limited", local, request(local),
                 { _ in throw MeetingSummaryError.rateLimited(model: "limited/model", retryAfter: 30, providerCode: "rate_limit_exceeded") }),
                ("request failed", local, request(local),
                 { _ in throw MeetingSummaryError.requestFailed(statusCode: 503, providerCode: nil) }),
                ("invalid response local", local, request(local, backend: .local, host: nil),
                 { _ in throw MeetingSummaryError.invalidResponse(.jsonSchema, modelID: "local/model") }),
                ("timed out", local, request(local), { _ in throw MeetingSummaryError.requestTimedOut(120) }),
                ("cooling down", local, request(local), { _ in throw MeetingSummaryError.allModelsCoolingDown }),
                ("other error cloud", local, request(local), { _ in throw CocoaError(.fileReadUnknown) }),
                ("other error local", local, request(local, backend: .local, host: nil),
                 { _ in throw CocoaError(.fileReadUnknown) }),
                ("unknown language", unknown, request(unknown, language: ""), returning(result())),
            ]
        }()

        var lines: [String] = []
        for (label, initial, request, generate) in cases {
            let history = MeetingSummaryWorkflowHistoryRecorder(item: initial)
            let sources = MeetingSummaryWorkflowSourceRecorder()
            let workflow = MeetingSummaryWorkflow(
                dependencies: .init(
                    makeGenerator: { _ in
                        MeetingSummaryWorkflowGeneratorStub { source in
                            await sources.record(source)
                            return try generate(source)
                        }
                    },
                    now: { Date(timeIntervalSince1970: 2_000) }
                )
            )
            _ = await workflow.generate(request: request, history: history.access)
            let stored = history.storedItem
            let source = await sources.latest().map { source in
                "transcript=\(source.transcript) calendar=\(source.calendar.map(text) ?? "nil")"
                    + " language=\(text(source.languageContext)) fingerprint=\(source.fingerprint)"
            } ?? "none"
            lines.append("\(label): source \(source)")
            // The stored bytes come from JSONEncoder() without sorted keys,
            // so their key order isn't fixed; the values are compared.
            let summary = stored?.meetingSummaryJSON
                .flatMap { try? JSONSerialization.jsonObject(with: $0) }
                .flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
                .map { String(decoding: $0, as: UTF8.self) }
            lines.append("\(label): summary \(summary ?? "nil")")
            lines.append("\(label): attempt \(stored?.meetingSummaryAttempt.map(text) ?? "nil")")
            lines.append("\(label): spoken \(stored?.spokenLanguageCode ?? "nil") \(stored?.spokenLanguageResolution?.rawValue ?? "nil")")
        }
        let expected: [String] = [
            "cloud calendar: source transcript=Decision: ship Friday. calendar={\"attendees\":[\"Alex\",\"sam@example.com\",\"kim@example.com\"],\"end\":-978304500,\"start\":-978306300,\"title\":\"Synthetic review\"} language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=0a4ae59546108163a423599c9cb7c11f11e76f37ad1317a8b2385350179c0340",
            "cloud calendar: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"0a4ae59546108163a423599c9cb7c11f11e76f37ad1317a8b2385350179c0340\"}",
            "cloud calendar: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"0a4ae59546108163a423599c9cb7c11f11e76f37ad1317a8b2385350179c0340\"}",
            "cloud calendar: spoken en engineDetected",
            "keeps completion: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "keeps completion: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":true,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "keeps completion: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "keeps completion: spoken en engineDetected",
            "unverified: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "unverified: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"evidenceVerification\":\"unverified\",\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "unverified: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "unverified: spoken en engineDetected",
            "local: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "local: summary {\"backendKind\":\"local\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"local\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "local: attempt {\"backendKind\":\"local\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"local\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "local: spoken en engineDetected",
            "local to cloud: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "local to cloud: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "local to cloud: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"fallback.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "local to cloud: spoken en engineDetected",
            "cloud host from result: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "cloud host from result: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "cloud host from result: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"used.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "cloud host from result: spoken en engineDetected",
            "spoken language: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"engineDetected\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "spoken language: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"engineDetected\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "spoken language: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"engineDetected\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "spoken language: spoken ko engineDetected",
            "inferred language: source transcript=결정: 금요일에 출시합니다. calendar=nil language={\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"} fingerprint=5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7",
            "inferred language: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7\"}",
            "inferred language: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7\"}",
            "inferred language: spoken ko transcriptInferred",
            "re-inferred language: source transcript=결정: 금요일에 출시합니다. calendar=nil language={\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"} fingerprint=5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7",
            "re-inferred language: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7\"}",
            "re-inferred language: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"ko\",\"requestedOutputLanguage\":\"\",\"resolutionSource\":\"transcriptInferred\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"5251ab945499f3f032afa281b16aefee49befc04455c54371907c325461f7ad7\"}",
            "re-inferred language: spoken ko transcriptInferred",
            "whitespace edit: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "whitespace edit: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "whitespace edit: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "whitespace edit: spoken en engineDetected",
            "padded edit: source transcript=Decision: ship Monday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=5040e66036d1a8bc8469d9f8c6e7d73ec177bd6a34fb62a7a0b081b9ee8639e7",
            "padded edit: summary {\"backendKind\":\"cloud\",\"content\":{\"actionItems\":[{\"id\":\"00000000-0000-0000-0000-0000000000A1\",\"isCompleted\":false,\"sourceQuote\":\"Decision: ship Friday.\",\"task\":\"Write release notes\"}],\"decisions\":[],\"keyPoints\":[],\"openQuestions\":[],\"overview\":{\"sourceQuotes\":[\"Decision: ship Friday.\"],\"text\":\"Release review\"}},\"generatedAt\":-978305200,\"languageContext\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"promptVersion\":1,\"schemaVersion\":4,\"sourceFingerprint\":\"5040e66036d1a8bc8469d9f8c6e7d73ec177bd6a34fb62a7a0b081b9ee8639e7\"}",
            "padded edit: attempt {\"backendKind\":\"cloud\",\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"summary\\/model\",\"occurredAt\":-978305200,\"outcome\":\"succeeded\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"5040e66036d1a8bc8469d9f8c6e7d73ec177bd6a34fb62a7a0b081b9ee8639e7\"}",
            "padded edit: spoken en engineDetected",
            "rate limited: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "rate limited: summary nil",
            "rate limited: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"httpStatus\":429,\"modelID\":\"limited\\/model\",\"providerCode\":\"rate_limit_exceeded\",\"providerHost\":\"api.example.com\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"limited\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "rate limited: spoken en engineDetected",
            "request failed: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "request failed: summary nil",
            "request failed: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"httpStatus\":503,\"modelID\":\"configured\\/model\",\"providerHost\":\"api.example.com\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "request failed: spoken en engineDetected",
            "invalid response local: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "invalid response local: summary nil",
            "invalid response local: attempt {\"backendKind\":\"local\",\"issue\":{\"code\":\"meeting-summary-invalid-response\",\"context\":{\"localBackend\":\"Local AI\",\"meetingSummaryFailureSubtype\":\"jsonSchema\",\"modelID\":\"local\\/model\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"local\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "invalid response local: spoken en engineDetected",
            "timed out: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "timed out: summary nil",
            "timed out: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"modelID\":\"configured\\/model\",\"providerHost\":\"api.example.com\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "timed out: spoken en engineDetected",
            "cooling down: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "cooling down: summary nil",
            "cooling down: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"httpStatus\":429,\"modelID\":\"configured\\/model\",\"providerHost\":\"api.example.com\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "cooling down: spoken en engineDetected",
            "other error cloud: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "other error cloud: summary nil",
            "other error cloud: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"modelID\":\"configured\\/model\",\"providerHost\":\"api.example.com\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "other error cloud: spoken en engineDetected",
            "other error local: source transcript=Decision: ship Friday. calendar=nil language={\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"} fingerprint=45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1",
            "other error local: summary nil",
            "other error local: attempt {\"backendKind\":\"local\",\"issue\":{\"code\":\"meeting-summary-unavailable\",\"context\":{\"localBackend\":\"Local AI\",\"modelID\":\"configured\\/model\"},\"schemaVersion\":1,\"severity\":\"warning\"},\"language\":{\"appliedLanguageCode\":\"en\",\"requestedOutputLanguage\":\"English\",\"resolutionSource\":\"configured\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"sourceFingerprint\":\"45c3e77fbbc28e66c15892258c69898a084a15e20dce9ca0187d12a43d50fdb1\"}",
            "other error local: spoken en engineDetected",
            "unknown language: source none",
            "unknown language: summary nil",
            "unknown language: attempt {\"backendKind\":\"cloud\",\"issue\":{\"code\":\"meeting-summary-language-unavailable\",\"context\":{},\"schemaVersion\":1,\"severity\":\"error\"},\"modelID\":\"configured\\/model\",\"occurredAt\":-978305200,\"outcome\":\"failed\",\"providerHost\":\"api.example.com\",\"sourceFingerprint\":\"c4e559c077da22dd26a1bac942a0d118812f5509cfc74b11593b885027fc555e\"}",
            "unknown language: spoken nil nil",
        ]
        guard lines == expected else {
            let firstDifference = lines.indices.first { $0 >= expected.count || lines[$0] != expected[$0] }
                ?? lines.count
            throw MeetingSummaryWorkflowTestFailure(
                description: "stored records changed at line \(firstDifference); got:\n"
                    + lines.joined(separator: "\n")
            )
        }
    }
}

private final class MeetingSummaryWorkflowHistoryRecorder {
    var storedItem: PipelineHistoryItem?
    var durabilityValue: PipelineHistoryDurability = .durable
    var failingPersistCalls = Set<Int>()
    private var persistCallCount = 0
    private(set) var persistedItems: [PipelineHistoryItem] = []
    private(set) var operations: [String] = []

    init(item: PipelineHistoryItem?) {
        storedItem = item
    }

    var access: MeetingSummaryHistoryAccess {
        MeetingSummaryHistoryAccess(
            durability: { [weak self] in
                self?.durabilityValue ?? .inMemory
            },
            item: { [weak self] id in
                guard self?.storedItem?.id == id else { return nil }
                return self?.storedItem
            },
            persist: { [weak self] item, requiresDurableStore in
                guard let self else { return }
                persistCallCount += 1
                operations.append("persist-\(persistCallCount)")
                if failingPersistCalls.contains(persistCallCount) {
                    throw MeetingSummaryWorkflowTestFailure(
                        description: "intentional persistence failure"
                    )
                }
                if requiresDurableStore,
                   durabilityValue != .durable {
                    throw MeetingSummaryWorkflowTestFailure(
                        description: "durable store required"
                    )
                }
                storedItem = item
                persistedItems.append(item)
            }
        )
    }
}

@MainActor
private final class MeetingSummaryWorkflowEventRecorder {
    private let history: MeetingSummaryWorkflowHistoryRecorder
    private(set) var persistedItems: [PipelineHistoryItem] = []
    private(set) var itemEventsObservedAfterPersistence = true

    init(history: MeetingSummaryWorkflowHistoryRecorder) {
        self.history = history
    }

    func record(_ event: MeetingSummaryWorkflowEvent) {
        guard case .itemPersisted(let item) = event else { return }
        if history.persistedItems.last?.id != item.id {
            itemEventsObservedAfterPersistence = false
        }
        persistedItems.append(item)
    }
}

private actor MeetingSummaryWorkflowSourceRecorder {
    private var sources: [MeetingSummarySource] = []

    func record(_ source: MeetingSummarySource) {
        sources.append(source)
    }

    func latest() -> MeetingSummarySource? {
        sources.last
    }
}

private enum MeetingSummaryWorkflowStaleMutation:
    CaseIterable,
    Equatable
{
    case replaceTranscript
    case removeStoredNote
    case invalidate
    case forget
    case forgetAll

    var label: String {
        switch self {
        case .replaceTranscript:
            "transcript replacement"
        case .removeStoredNote:
            "note removal"
        case .invalidate:
            "invalidation"
        case .forget:
            "note forgetting"
        case .forgetAll:
            "full forgetting"
        }
    }

    @MainActor
    func apply(
        initialItem: PipelineHistoryItem,
        history: MeetingSummaryWorkflowHistoryRecorder,
        workflow: MeetingSummaryWorkflow
    ) {
        switch self {
        case .replaceTranscript:
            history.storedItem = makeWorkflowItem(
                id: initialItem.id,
                transcript: "Changed transcript."
            )
            .withMeetingSummary(initialItem.meetingSummary)
            .withMeetingSummaryAttempt(initialItem.meetingSummaryAttempt)
        case .removeStoredNote:
            history.storedItem = nil
        case .invalidate:
            workflow.invalidate(noteID: initialItem.id)
        case .forget:
            workflow.forget(noteID: initialItem.id)
        case .forgetAll:
            workflow.forgetAll()
        }
    }
}

private func makeWorkflowItem(
    id: UUID = UUID(),
    transcript: String = "Decision: ship Friday.",
    spokenLanguageCode: String? = "en",
    spokenLanguageResolution:
        SpokenLanguageResolutionSource? = .engineDetected
) -> PipelineHistoryItem {
    PipelineHistoryItem(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_000),
        rawTranscript: transcript,
        postProcessedTranscript: transcript,
        postProcessingPrompt: nil,
        contextSummary: "Excluded context",
        contextPrompt: nil,
        contextScreenshotDataURL: nil,
        contextScreenshotStatus: "No screenshot",
        postProcessingStatus: "Post-processing succeeded",
        debugStatus: "Done",
        customVocabulary: "",
        usedPostProcessing: false,
        transcriptionLanguageCode: "auto",
        spokenLanguageCode: spokenLanguageCode,
        spokenLanguageResolution: spokenLanguageResolution
    )
}

private func makeWorkflowEnvelope(
    actionID: UUID,
    completed: Bool
) -> MeetingSummaryEnvelope {
    MeetingSummaryEnvelope(
        schemaVersion: MeetingSummaryEnvelope.currentSchemaVersion,
        promptVersion: 1,
        generatedAt: Date(timeIntervalSince1970: 1_500),
        sourceFingerprint: String(repeating: "c", count: 64),
        modelID: "summary/model",
        backendKind: .cloud,
        content: MeetingSummaryContent(
            overview: MeetingSummaryEvidenceText(
                text: "Release review",
                sourceQuotes: ["Decision: ship Friday."]
            ),
            keyPoints: [],
            decisions: [],
            actionItems: [
                MeetingSummaryActionItem(
                    id: actionID,
                    task: "Write release notes",
                    owner: nil,
                    dueDate: nil,
                    sourceQuote: "Decision: ship Friday.",
                    isCompleted: completed
                )
            ],
            openQuestions: []
        )
    )
}

private func makeWorkflowGenerationResult(
    actionID: UUID = UUID(),
    evidenceVerification:
        MeetingSummaryEvidenceVerification = .verified
) -> MeetingSummaryGenerationResult {
    MeetingSummaryGenerationResult(
        draft: MeetingSummaryDraftContentV2(
            overview: MeetingSummaryEvidenceText(
                text: "Release review",
                sourceQuotes: ["Decision: ship Friday."]
            ),
            keyPoints: [],
            decisions: [],
            actionItems: [
                MeetingSummaryActionItem(
                    id: actionID,
                    task: "Write release notes",
                    owner: nil,
                    dueDate: nil,
                    sourceQuote: "Decision: ship Friday.",
                    isCompleted: false
                )
            ],
            openQuestions: []
        ),
        promptVersion: 1,
        modelID: "summary/model",
        backendKind: .cloud,
        evidenceVerification: evidenceVerification
    )
}

private func makeWorkflowAttempt(
    outcome: MeetingSummaryAttemptOutcome,
    modelID: String
) -> MeetingSummaryAttempt {
    MeetingSummaryAttempt(
        occurredAt: Date(timeIntervalSince1970: 1_750),
        outcome: outcome,
        backendKind: .cloud,
        modelID: modelID,
        providerHost: "api.example.com",
        language: MeetingSummaryLanguageContext(
            requestedOutputLanguage: "English",
            appliedLanguageCode: "en",
            resolutionSource: .configured
        ),
        issue: nil,
        sourceFingerprint: String(repeating: "d", count: 64)
    )
}

private func makeWorkflowGeneratorConfiguration()
    -> MeetingSummaryGeneratorConfiguration
{
    let primary = AIProcessingBackendExecutor(
        choice: .cloud(modelID: "summary/model"),
        cloudBaseURL: "https://api.example.com/openai/v1",
        cloudAPIKey: "test-key"
    )
    return MeetingSummaryGeneratorConfiguration(
        backendExecutor: primary,
        fallbackExecutor: primary.replacingChoice(.cloud(modelID: "summary/fallback"))
    )
}

private func makeWorkflowRequest(
    item: PipelineHistoryItem,
    requestedOutputLanguage: String = "English"
) -> MeetingSummaryWorkflowRequest {
    MeetingSummaryWorkflowRequest(
        noteID: item.id,
        initialItem: item,
        requestedOutputLanguage: requestedOutputLanguage,
        configuredBackendKind: .cloud,
        configuredModelID: "summary/model",
        providerHost: "api.example.com",
        generatorConfiguration: makeWorkflowGeneratorConfiguration()
    )
}

private func isVerifiedSuccess(_ outcome: MeetingSummaryWorkflowOutcome) -> Bool {
    if case .verifiedSuccess = outcome { return true }
    return false
}

private func isUnverifiedSuccess(_ outcome: MeetingSummaryWorkflowOutcome) -> Bool {
    if case .unverifiedSuccess = outcome { return true }
    return false
}

private func isGenerationFailure(
    _ outcome: MeetingSummaryWorkflowOutcome,
    matching expected: MeetingSummaryError
) -> Bool {
    guard case .generationFailed(let error) = outcome,
          let summaryError = error as? MeetingSummaryError else {
        return false
    }
    return summaryError == expected
}

private func isPersistenceFailure(
    _ outcome: MeetingSummaryWorkflowOutcome
) -> Bool {
    if case .persistenceFailed = outcome { return true }
    return false
}

private func isSourceChanged(
    _ outcome: MeetingSummaryWorkflowOutcome
) -> Bool {
    if case .sourceChanged = outcome { return true }
    return false
}

private final class MeetingSummaryWorkflowGeneratorStub:
    MeetingSummaryGenerating,
    @unchecked Sendable
{
    typealias Operation = @Sendable (
        MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult

    private let operation: Operation

    init(operation: @escaping Operation) {
        self.operation = operation
    }

    func generate(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult {
        try await operation(source)
    }
}

private final class MeetingSummaryWorkflowControlledGenerator:
    MeetingSummaryGenerating,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var continuation:
        CheckedContinuation<MeetingSummaryGenerationResult, Error>?
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    private var hasStarted = false

    func generate(
        source: MeetingSummarySource
    ) async throws -> MeetingSummaryGenerationResult {
        try await withCheckedThrowingContinuation { continuation in
            let waiters = lock.withLock {
                self.continuation = continuation
                hasStarted = true
                let values = startedWaiters
                startedWaiters.removeAll()
                return values
            }
            waiters.forEach { $0.resume() }
        }
    }

    func waitUntilStarted() async {
        if lock.withLock({ hasStarted }) { return }
        await withCheckedContinuation { continuation in
            let shouldResume = lock.withLock {
                if hasStarted { return true }
                startedWaiters.append(continuation)
                return false
            }
            if shouldResume { continuation.resume() }
        }
    }

    func complete(
        with result: Result<MeetingSummaryGenerationResult, Error>
    ) {
        let continuation = lock.withLock {
            let value = self.continuation
            self.continuation = nil
            return value
        }
        continuation?.resume(with: result)
    }
}

private extension NSLock {
    func withLock<Value>(
        _ body: () throws -> Value
    ) rethrows -> Value {
        lock()
        defer { unlock() }
        return try body()
    }
}

private struct MeetingSummaryWorkflowTestFailure:
    Error,
    CustomStringConvertible
{
    let description: String
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ description: String
) throws {
    guard condition() else {
        throw MeetingSummaryWorkflowTestFailure(
            description: description
        )
    }
}
