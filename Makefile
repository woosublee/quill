-include version.mk

APP_NAME ?= Quill
BUNDLE_ID ?= com.woosublee.quill
DEV_APP_NAME ?= Quill Dev
DEV_BUNDLE_ID ?= com.woosublee.quill.dev
# Design screenshots (#697): only a build with this bundle identifier
# compiles Sources/DesignSceneFixture.swift's scenes (AGENTS.md).
SHOTS_BUNDLE_ID = com.woosublee.quill.shots
APP_SWIFT_DEFINES = $(if $(filter $(SHOTS_BUNDLE_ID),$(BUNDLE_ID)),-D QUILL_DESIGN_SHOTS)
BUILD_DIR = build
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
# Local builds sign with the first valid Developer ID Application identity in
# the keychain, by SHA-1: a partial name is ambiguous while an old and a renewed
# certificate both exist. Pass CODESIGN_IDENTITY=<hash> to pick another one.
ifeq ($(origin CODESIGN_IDENTITY),undefined)
CODESIGN_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application: / { print $$2; exit }')
endif
# Set to --timestamp for Developer ID builds that will be notarized.
CODESIGN_TIMESTAMP ?=
# iCloud note sync. With PROVISIONING_PROFILE the app embeds the profile and
# gets the iCloud entitlements it allows; without one it signs with
# Quill.entitlements as before. Developer ID profiles allow only Production, so
# `make run` signs Quill Dev with the development profile below, when present,
# to keep test notes in the Development environment.
PROVISIONING_PROFILE ?=
ICLOUD_CONTAINER ?= iCloud.com.woosublee.quill
ICLOUD_ENVIRONMENT ?= Production
DEV_PROVISIONING_PROFILE ?= $(wildcard $(HOME)/.config/quill/profiles/Quill_Dev_macOS_Development.provisionprofile)
PROVISIONING_SCRIPT = BuildSupport/Signing/provisioning.sh
# The keychain identity whose certificate the development profile lists.
DEV_CODESIGN_IDENTITY = $(or $(shell bash $(PROVISIONING_SCRIPT) identity "$(DEV_PROVISIONING_PROFILE)"),$(error No keychain signing identity matches $(DEV_PROVISIONING_PROFILE)))
GIT_RELEASE_TAG := $(shell git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null)
GIT_SHORT_SHA := $(shell git rev-parse --short HEAD 2>/dev/null)
APP_VERSION ?= $(patsubst v%,%,$(if $(GIT_RELEASE_TAG),$(GIT_RELEASE_TAG),v0.0.1))
BUILD_NUMBER ?= 1
BUILD_TAG ?= $(if $(GIT_SHORT_SHA),local-$(GIT_SHORT_SHA),local-unknown)
GOOGLE_CALENDAR_OAUTH_CLIENT_ID ?=
GOOGLE_CALENDAR_OAUTH_CLIENT_SECRET ?=
-include $(HOME)/.config/quill/oauth.env
-include .env
CONTENTS = $(APP_BUNDLE)/Contents
MACOS_DIR = $(CONTENTS)/MacOS
FRAMEWORKS = $(CONTENTS)/Frameworks
BUILD_SETTINGS = $(BUILD_DIR)/.build-settings
SIGNING_ENTITLEMENTS = $(if $(PROVISIONING_PROFILE),$(BUILD_DIR)/signing.entitlements,Quill.entitlements)
SPARKLE_STAMP = $(BUILD_DIR)/.sparkle-framework
SPARKLE_VERSION ?= 2.9.2
SPARKLE_FRAMEWORK_FIND = find .build/artifacts -path '*/Sparkle.framework' -type d -print -quit
WHISPER_CPP_VERSION ?= v1.9.6
# The commit the tag points to (#919). The build fails if the fetched tag
# names another commit; change both together.
WHISPER_CPP_COMMIT ?= 96ec4d9823e9d0211944172da35f9f29134af990
WHISPER_CPP_REPO ?= https://github.com/ggml-org/whisper.cpp.git
WHISPER_CPP_DIR = .build/checkouts/whisper.cpp
WHISPER_HELPER = $(WHISPER_CPP_DIR)/build/bin/whisper-cli
WHISPER_STAMP = $(BUILD_DIR)/.whisper-helper
WHISPER_BUILD_SETTINGS = $(BUILD_DIR)/.whisper-build-settings
WHISPER_VERIFY_SCRIPT = BuildSupport/WhisperRuntime/verify-whisper-helper.sh
LLAMA_CPP_VERSION ?= v1.3.0
# The commit the tag points to (#919); change both together.
LLAMA_CPP_COMMIT ?= f1abd29bce8675f9c57a8d970e8a520b37f87b2a
LLAMA_CPP_REPO ?= https://github.com/ggml-org/llama.cpp.git
LLAMA_CPP_DIR = .build/checkouts/llama.cpp
LLAMA_HELPER = $(LLAMA_CPP_DIR)/build/bin/llama-server
LLAMA_STAMP = $(BUILD_DIR)/.llama-server-helper
LLAMA_BUILD_SETTINGS = $(BUILD_DIR)/.llama-build-settings
LLAMA_VERIFY_SCRIPT = BuildSupport/LlamaRuntime/verify-llama-server.sh
# The speaker-label helper (#190), a Swift package of its own because
# FluidAudio needs macOS 14. SPEAKER_LABELS=0 leaves it out of the app, which
# then has no speaker button; use a new BUILD_DIR when switching.
SPEAKER_LABELS ?= 1
SPEAKER_PACKAGE_DIR = Helpers/QuillSpeakers
SPEAKER_BUILD_SCRIPT = BuildSupport/SpeakerRuntime/build-speaker-helper.sh
SPEAKER_SCRATCH_DIR = $(BUILD_DIR)/speaker-helper
SPEAKER_STAMP = $(if $(filter 1,$(SPEAKER_LABELS)),$(BUILD_DIR)/.speaker-helper)
# The helper builds QuillSpeakerPipeline and the modules it imports from the
# root package.
SPEAKER_SOURCES = $(shell find $(SPEAKER_PACKAGE_DIR)/Sources Packages/QuillSpeakerPipeline/Sources Packages/QuillNoteCore/Sources Packages/QuillUserIssueCore/Sources -name '*.swift' -type f | LC_ALL=C sort) Package.swift
empty :=
space := $(empty) $(empty)
APP_EXECUTABLE = $(MACOS_DIR)/$(APP_NAME)
APP_EXECUTABLE_TARGET := $(subst $(space),\ ,$(APP_EXECUTABLE))

SOURCES = $(shell find Sources -name '*.swift' -type f | LC_ALL=C sort)
# The app's source list, rewritten only when it changes. Make rebuilds a
# target only when a listed file is newer, so removing a file from Sources/
# (or moving it into Packages/) changes nothing else; this stamp does (#828).
APP_SOURCES_STAMP = $(BUILD_DIR)/.app-sources
SHELL_SCRIPTS = $(shell git ls-files '*.sh' | LC_ALL=C sort)
YAML_FILES = $(shell git ls-files '*.yml' '*.yaml' | LC_ALL=C sort)
PIPELINE_HISTORY_LANGUAGE_SOURCES = Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/MeetingSummaryModels.swift Sources/NoteFieldClock.swift Sources/NoteSyncRecord.swift Sources/NoteAudioSync.swift
# Modules in Packages/ are shared with the iPhone app (#634). Each is built as
# its own Swift 6 module, per architecture, before the app and every test
# executable, which all see every shared module.
# Adding a module here also needs its *_SOURCES variable and a lib<Module>.a
# rule below; the build fails with "No rule to make target" until then.
# Listed in link order, each module before the ones it imports. Build order
# comes from the prerequisites of each lib<Module>.a rule, not from this list.
SHARED_CORE_MODULES = QuillNoteSyncCore QuillSummaryGenerationCore QuillSummaryFormatCore QuillAITextCore QuillNoteCore QuillUserIssueCore QuillProviderCore QuillAudioLevelCore QuillAudioFormatCore QuillNoteUI QuillDesignTokens
NOTE_SYNC_CORE_SOURCES = $(shell find Packages/QuillNoteSyncCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
AI_TEXT_CORE_SOURCES = $(shell find Packages/QuillAITextCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
USER_ISSUE_CORE_SOURCES = $(shell find Packages/QuillUserIssueCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
SUMMARY_FORMAT_CORE_SOURCES = $(shell find Packages/QuillSummaryFormatCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
SUMMARY_GENERATION_CORE_SOURCES = $(shell find Packages/QuillSummaryGenerationCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
PROVIDER_CORE_SOURCES = $(shell find Packages/QuillProviderCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
AUDIO_LEVEL_CORE_SOURCES = $(shell find Packages/QuillAudioLevelCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
NOTE_CORE_SOURCES = $(shell find Packages/QuillNoteCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
NOTE_UI_SOURCES = $(shell find Packages/QuillNoteUI/Sources -name '*.swift' -type f | LC_ALL=C sort)
DESIGN_TOKENS_SOURCES = $(shell find Packages/QuillDesignTokens/Sources -name '*.swift' -type f | LC_ALL=C sort)
AUDIO_FORMAT_CORE_SOURCES = $(shell find Packages/QuillAudioFormatCore/Sources -name '*.swift' -type f | LC_ALL=C sort)
SHARED_CORE_BUILD_DIR = $(BUILD_DIR)/shared-core
# Every architecture the app or a test executable can build for.
SHARED_CORE_ARCHS = arm64 x86_64
HOST_ARCH := $(shell uname -m)
shared_core_lib = $(foreach module,$(SHARED_CORE_MODULES),$(SHARED_CORE_BUILD_DIR)/$(1)/lib$(module).a)
shared_core_flags = -I $(SHARED_CORE_BUILD_DIR)/$(1) -L $(SHARED_CORE_BUILD_DIR)/$(1) $(foreach module,$(SHARED_CORE_MODULES),-l$(module))
# Standalone test executables build for the app's minimum macOS, so they see
# the same API availability as the app (#638). check-test-wiring enforces it.
MACOS_DEPLOYMENT_TARGET := 13.0
STANDALONE_TEST_TARGET = -target $(HOST_ARCH)-apple-macosx$(MACOS_DEPLOYMENT_TARGET)
# Records the compiler and SDK, so a toolchain update rebuilds the module.
SHARED_CORE_TOOLCHAIN = $(SHARED_CORE_BUILD_DIR)/.toolchain
# Records the shared modules' source files, so a source added, removed, or
# moved between modules rebuilds them: a file's date alone misses a removed
# file (#812). Any change rebuilds every module; it's rare.
SHARED_CORE_SOURCES_STAMP = $(SHARED_CORE_BUILD_DIR)/.sources
SHARED_CORE_SOURCE_LIST = $(NOTE_SYNC_CORE_SOURCES) $(AI_TEXT_CORE_SOURCES) $(USER_ISSUE_CORE_SOURCES) $(SUMMARY_FORMAT_CORE_SOURCES) $(SUMMARY_GENERATION_CORE_SOURCES) $(PROVIDER_CORE_SOURCES) $(AUDIO_LEVEL_CORE_SOURCES) $(NOTE_CORE_SOURCES) $(NOTE_UI_SOURCES) $(DESIGN_TOKENS_SOURCES) $(AUDIO_FORMAT_CORE_SOURCES)
RESOURCES = $(CONTENTS)/Resources
LOCALIZATION_CATALOG = Resources/Localization/Localizable.xcstrings
LOCALIZATION_INFO_DIR = Resources/Localization
LOCALIZATION_BUILD_DIR = $(BUILD_DIR)/localization
# Tests read the compiled strings from here, so a custom BUILD_DIR works (#823).
export QUILL_LOCALIZATION_DIR = $(if $(filter /%,$(LOCALIZATION_BUILD_DIR)),$(LOCALIZATION_BUILD_DIR),$(CURDIR)/$(LOCALIZATION_BUILD_DIR))
LOCALIZATION_STAMP = $(LOCALIZATION_BUILD_DIR)/.compiled
TEST_BUILD_DIR = $(BUILD_DIR)/tests
LOCAL_AI_INTEGRATION_MODEL_DIR ?= $(HOME)/Library/Application Support/Quill/LocalAI/Models
LOCAL_AI_INTEGRATION_SHARD_ONE = qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf
LOCAL_AI_INTEGRATION_SHARD_TWO = qwen2.5-7b-instruct-q4_k_m-00002-of-00002.gguf
LOCAL_AI_INTEGRATION_SHARD_ONE_SHA256 = dfce12e3862a5283ccfb88221b48480e58745165de856439950d0f22590580db
LOCAL_AI_INTEGRATION_SHARD_TWO_SHA256 = 539cf93f78e887edea1c04e2d7d8cdaca9d01dae9c9025bcb8accbe29df3d72a
LOCAL_ASR_INTEGRATION_MODEL = gemma-4-E4B-it-Q4_K_M.gguf
LOCAL_ASR_INTEGRATION_PROJECTOR = gemma-4-e4b-it-mmproj-BF16.gguf
LOCAL_ASR_INTEGRATION_MODEL_SHA256 = 85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87
LOCAL_ASR_INTEGRATION_PROJECTOR_SHA256 = ee01cba03fd9c71ea2ea722225d24a84f72e7197714367e550ef705ef8851bc6
FULL_SOURCE_TRANSCRIPTION_TESTS = \
	Tests/AppleSpeechEngineSelectionTests.swift \
	Tests/AppleSpeechUtteranceTranscriptTests.swift \
	Tests/CloudTranscriptionHistoryLifecycleTests.swift \
	Tests/TranscriptionServiceCloudChunkingTests.swift \
	Tests/TranscriptionServiceLocalIssueTests.swift \
	Tests/TranscriptionServiceLocalAITests.swift \
	Tests/PostProcessingUserIssueTests.swift \
	Tests/PostProcessingBackendTests.swift \
	Tests/PostProcessingOutputValidatorTests.swift \
	Tests/PostProcessingChunkingTests.swift \
	Tests/AppContextBackendTests.swift \
	Tests/MeetingSummaryOutputValidatorTests.swift \
	Tests/MeetingSummaryEditingTests.swift \
	Tests/MeetingSummaryServiceTests.swift
FULL_SOURCE_APP_STATE_TESTS = \
	Tests/AudioImportFileCopyTests.swift \
	Tests/LatestValueProgressCoalescerTests.swift \
	Tests/AppStateTestStorage.swift \
	Tests/AppStateNoteWorkTests.swift \
	Tests/AppStateDependenciesTests.swift \
	Tests/NoteAssetStoreTests.swift \
	Tests/CredentialStoreTests.swift \
	Tests/HistoryArchiveRecoveryWorkflowTests.swift \
	Tests/TranscriptionRetryWorkflowTests.swift \
	Tests/NativeWhisperModelWorkflowTests.swift \
	Tests/LocalAIModelWorkflowTests.swift \
	Tests/AppStateStorageSafetyTests.swift \
	Tests/CombinedCaptureDegradationTests.swift \
	Tests/AppStateHistoryProtectionSourceTests.swift \
	Tests/AppStateTranscriptionConfigurationTests.swift \
	Tests/AppStateAIProcessingBackendTests.swift \
	Tests/MeetingSummaryWorkflowTests.swift \
	Tests/MeetingSummaryAppStateTests.swift \
	Tests/AppStateNoteSyncTests.swift \
	Tests/AppStateCalendarMatchTests.swift \
	Tests/SetupControllerTests.swift \
	Tests/SyncTurnOnTests.swift \
	Tests/TranscriptEditorEndTests.swift
GROUPED_TEST_SOURCES = $(FULL_SOURCE_TRANSCRIPTION_TESTS) $(FULL_SOURCE_APP_STATE_TESTS)
GROUPED_RUNNER_SOURCES = Tests/FullSourceTranscriptionTestRunner.swift Tests/FullSourceAppStateTestRunner.swift
FULL_SOURCE_TRANSCRIPTION_RUNNER = $(TEST_BUILD_DIR)/FullSourceTranscriptionTestRunner
FULL_SOURCE_APP_STATE_RUNNER = $(TEST_BUILD_DIR)/FullSourceAppStateTestRunner
FULL_SOURCE_RUNNER_ARCH_STAMP = $(TEST_BUILD_DIR)/.full-source-runner-arch
RUN_TIMED_TARGET = start=$$(date +%s); status=0; $(MAKE) --no-print-directory $(1) || status=$$?; end=$$(date +%s); printf '[timing] shard=%s seconds=%s status=%s\n' "$(2)" "$$((end - start))" "$$status"; exit "$$status"
ARCH ?= $(shell uname -m)
TEST_ARCH = $(if $(filter universal,$(ARCH)),$(shell uname -m),$(ARCH))

# Pick the icon source based on which bundle we are building. Dev builds get
# a distinct hammer-on-waveform icon so a developer's dock shows at a glance
# which Quill build they are running when both are installed side by side.
ifeq ($(APP_NAME),Quill Dev)
ICON_SOURCE = Resources/AppIcon-Dev-Source.png
ICON_ICNS = Resources/AppIcon-Dev.icns
else
ICON_SOURCE = Resources/AppIcon-Source.png
ICON_ICNS = Resources/AppIcon.icns
endif

# Usage: make install (signs with the Developer ID identity resolved above; this
# is a local, un-notarized build that macOS treats as the same app as releases)
.PHONY: all check clean run icon dmg codesign-dmg notarize install reset-permissions install-and-run check-test-wiring test test-core test-recording test-transcription test-app-state test-local-ai-integration test-local-asr-integration _test-core _test-recording _test-transcription _test-app-state localization-bundle-test native-whisper-helper-test llama-server-helper-test print-app-version print-build-number print-build-tag print-version-metadata validate FORCE

all: $(APP_EXECUTABLE_TARGET)

$(BUILD_SETTINGS): FORCE
	@mkdir -p "$(BUILD_DIR)"
	@printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "$(ARCH)" "$(APP_NAME)" "$(BUNDLE_ID)" "$(APP_VERSION)" "$(BUILD_NUMBER)" "$(BUILD_TAG)" "$(GOOGLE_CALENDAR_OAUTH_CLIENT_ID)" "$(GOOGLE_CALENDAR_OAUTH_CLIENT_SECRET)" "$(CODESIGN_IDENTITY)" "$(CODESIGN_TIMESTAMP)" "$(SPEAKER_LABELS)" "$(PROVISIONING_PROFILE)" "$(ICLOUD_CONTAINER)" "$(ICLOUD_ENVIRONMENT)" > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then \
		rm -f "$(APP_EXECUTABLE)"; \
		mv "$@.tmp" "$@"; \
	else rm "$@.tmp"; fi

$(SPARKLE_STAMP): Package.swift BuildSupport/SparkleResolver/main.swift
	@swift build --product SparkleResolver >/dev/null
	@mkdir -p "$(BUILD_DIR)"
	@framework="$$($(SPARKLE_FRAMEWORK_FIND))"; \
		if [ -z "$$framework" ]; then \
			echo "Missing Sparkle.framework artifact after swift build." >&2; \
			exit 1; \
		fi; \
		printf '%s\n' "$$framework" > "$@"

$(WHISPER_BUILD_SETTINGS): FORCE
	@mkdir -p "$(BUILD_DIR)"
	@case "$(WHISPER_CPP_DIR)" in /*) checkout="$(WHISPER_CPP_DIR)" ;; *) checkout="$(CURDIR)/$(WHISPER_CPP_DIR)" ;; esac; \
		printf '%s\n%s\n%s\n%s\n%s\n' "$(WHISPER_CPP_REPO)" "$(WHISPER_CPP_VERSION)" "$(WHISPER_CPP_COMMIT)" "$(ARCH)" "$$checkout" > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then mv "$@.tmp" "$@"; else rm "$@.tmp"; fi

$(WHISPER_STAMP): BuildSupport/WhisperRuntime/build-whisper.cpp.sh $(WHISPER_VERIFY_SCRIPT) $(WHISPER_BUILD_SETTINGS)
	@BuildSupport/WhisperRuntime/build-whisper.cpp.sh "$(WHISPER_CPP_REPO)" "$(WHISPER_CPP_VERSION)" "$(WHISPER_CPP_DIR)" "$(ARCH)" "$(WHISPER_CPP_COMMIT)"
	@mkdir -p "$(BUILD_DIR)"
	@case "$(WHISPER_HELPER)" in /*) helper="$(WHISPER_HELPER)" ;; *) helper="$(CURDIR)/$(WHISPER_HELPER)" ;; esac; \
		printf '%s\n' "$$helper" > "$@"

$(BUILD_DIR)/.speaker-helper: $(SPEAKER_BUILD_SCRIPT) $(SPEAKER_PACKAGE_DIR)/Package.swift $(SPEAKER_PACKAGE_DIR)/Package.resolved $(SPEAKER_SOURCES)
	@mkdir -p "$(BUILD_DIR)"
	@case "$(SPEAKER_SCRATCH_DIR)" in /*) scratch="$(SPEAKER_SCRATCH_DIR)" ;; *) scratch="$(CURDIR)/$(SPEAKER_SCRATCH_DIR)" ;; esac; \
		helper="$$(bash $(SPEAKER_BUILD_SCRIPT) "$(SPEAKER_PACKAGE_DIR)" "$$scratch")" && printf '%s\n' "$$helper" > "$@"

native-whisper-helper-test: $(WHISPER_STAMP)
	@helper="$$(cat "$(WHISPER_STAMP)")"; \
		$(WHISPER_VERIFY_SCRIPT) "$$helper" "$(ARCH)"

$(LLAMA_BUILD_SETTINGS): FORCE
	@mkdir -p "$(BUILD_DIR)"
	@case "$(LLAMA_CPP_DIR)" in /*) checkout="$(LLAMA_CPP_DIR)" ;; *) checkout="$(CURDIR)/$(LLAMA_CPP_DIR)" ;; esac; \
		printf '%s\n%s\n%s\n%s\n%s\n' "$(LLAMA_CPP_REPO)" "$(LLAMA_CPP_VERSION)" "$(LLAMA_CPP_COMMIT)" "$(ARCH)" "$$checkout" > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then mv "$@.tmp" "$@"; else rm "$@.tmp"; fi

$(LLAMA_STAMP): BuildSupport/LlamaRuntime/build-llama.cpp.sh $(LLAMA_VERIFY_SCRIPT) $(LLAMA_BUILD_SETTINGS)
	@BuildSupport/LlamaRuntime/build-llama.cpp.sh "$(LLAMA_CPP_REPO)" "$(LLAMA_CPP_VERSION)" "$(LLAMA_CPP_DIR)" "$(ARCH)" "$(LLAMA_CPP_COMMIT)"
	@mkdir -p "$(BUILD_DIR)"
	@case "$(LLAMA_HELPER)" in /*) helper="$(LLAMA_HELPER)" ;; *) helper="$(CURDIR)/$(LLAMA_HELPER)" ;; esac; \
		printf '%s\n' "$$helper" > "$@"

llama-server-helper-test: $(LLAMA_STAMP)
	@helper="$$(cat "$(LLAMA_STAMP)")"; \
		$(LLAMA_VERIFY_SCRIPT) "$$helper" "$(ARCH)"

$(LOCALIZATION_STAMP): $(LOCALIZATION_CATALOG) $(LOCALIZATION_INFO_DIR)/en.lproj/InfoPlist.strings $(LOCALIZATION_INFO_DIR)/ko.lproj/InfoPlist.strings
	@rm -rf "$(LOCALIZATION_BUILD_DIR)"
	@mkdir -p "$(LOCALIZATION_BUILD_DIR)"
	@xcrun xcstringstool compile "$(LOCALIZATION_CATALOG)" \
		--output-directory "$(LOCALIZATION_BUILD_DIR)" \
		-l en -l ko \
		--serialization-format text
	@for language in en ko; do \
		test -f "$(LOCALIZATION_BUILD_DIR)/$$language.lproj/Localizable.strings"; \
		cp "$(LOCALIZATION_INFO_DIR)/$$language.lproj/InfoPlist.strings" \
			"$(LOCALIZATION_BUILD_DIR)/$$language.lproj/InfoPlist.strings"; \
	done
	@touch "$@"

$(SHARED_CORE_TOOLCHAIN): FORCE
	@mkdir -p "$(@D)"
	@{ swiftc --version 2>&1; xcrun --sdk macosx --show-sdk-path; } > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then mv "$@.tmp" "$@"; else rm "$@.tmp"; fi

$(APP_SOURCES_STAMP): FORCE
	@mkdir -p "$(@D)"
	@printf '%s\n' $(SOURCES) > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then \
		rm -f "$(APP_EXECUTABLE)" "$(FULL_SOURCE_TRANSCRIPTION_RUNNER)" "$(FULL_SOURCE_APP_STATE_RUNNER)"; \
		mv "$@.tmp" "$@"; \
	else rm "$@.tmp"; fi

$(FULL_SOURCE_RUNNER_ARCH_STAMP): FORCE
	@mkdir -p "$(@D)"
	@printf '%s\n' "$(TEST_ARCH)" > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then \
		rm -f "$(FULL_SOURCE_TRANSCRIPTION_RUNNER)" "$(FULL_SOURCE_APP_STATE_RUNNER)"; \
		mv "$@.tmp" "$@"; \
	else rm "$@.tmp"; fi

$(SHARED_CORE_SOURCES_STAMP): FORCE
	@mkdir -p "$(@D)"
	@printf '%s\n' $(SHARED_CORE_SOURCE_LIST) > "$@.tmp"
	@if [ ! -f "$@" ] || ! cmp -s "$@.tmp" "$@"; then mv "$@.tmp" "$@"; else rm "$@.tmp"; fi

# $(1): module name, $(2): its sources, $(3): extra flags. Runs in a rule
# whose stem is the arch.
shared_core_compile = swiftc \
		-parse-as-library \
		-swift-version 6 \
		-module-name $(1) \
		$(3) \
		-emit-module \
		-emit-module-path "$(@D)/$(1).swiftmodule" \
		-emit-library \
		-static \
		-o "$@" \
		-sdk $(shell xcrun --sdk macosx --show-sdk-path) \
		-target $*-apple-macosx13.0 \
		$(2)

# Imports QuillNoteCore (the speaker labels it merges).
$(SHARED_CORE_BUILD_DIR)/%/libQuillNoteSyncCore.a: $(NOTE_SYNC_CORE_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillNoteCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillNoteSyncCore,$(NOTE_SYNC_CORE_SOURCES),-I "$(@D)")

# Imports QuillUserIssueCore (the cleanup issue record).
$(SHARED_CORE_BUILD_DIR)/%/libQuillAITextCore.a: $(AI_TEXT_CORE_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillUserIssueCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillAITextCore,$(AI_TEXT_CORE_SOURCES),-I "$(@D)")

$(SHARED_CORE_BUILD_DIR)/%/libQuillUserIssueCore.a: $(USER_ISSUE_CORE_SOURCES) Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillUserIssueCore,$(USER_ISSUE_CORE_SOURCES))

$(SHARED_CORE_BUILD_DIR)/%/libQuillProviderCore.a: $(PROVIDER_CORE_SOURCES) Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillProviderCore,$(PROVIDER_CORE_SOURCES))

$(SHARED_CORE_BUILD_DIR)/%/libQuillAudioLevelCore.a: $(AUDIO_LEVEL_CORE_SOURCES) Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillAudioLevelCore,$(AUDIO_LEVEL_CORE_SOURCES))

# Imports QuillUserIssueCore (a failed note's stored issue).
$(SHARED_CORE_BUILD_DIR)/%/libQuillNoteCore.a: $(NOTE_CORE_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillUserIssueCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillNoteCore,$(NOTE_CORE_SOURCES),-I "$(@D)")

# SwiftUI views shared with the iPhone app (#697). Imports QuillDesignTokens and QuillAudioLevelCore.
$(SHARED_CORE_BUILD_DIR)/%/libQuillNoteUI.a: $(NOTE_UI_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillDesignTokens.a $(SHARED_CORE_BUILD_DIR)/%/libQuillAudioLevelCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillNoteUI,$(NOTE_UI_SOURCES),-I "$(@D)")

# Design tokens shared with the iPhone app (#623).
$(SHARED_CORE_BUILD_DIR)/%/libQuillDesignTokens.a: $(DESIGN_TOKENS_SOURCES) Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillDesignTokens,$(DESIGN_TOKENS_SOURCES))

$(SHARED_CORE_BUILD_DIR)/%/libQuillAudioFormatCore.a: $(AUDIO_FORMAT_CORE_SOURCES) Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillAudioFormatCore,$(AUDIO_FORMAT_CORE_SOURCES))

# Keep every shared library. A target that names only some of them, such as
# one module's library, reaches the rest through pattern rules alone, and make
# would delete those afterwards as intermediate files.
.SECONDARY: $(foreach arch,$(SHARED_CORE_ARCHS),$(call shared_core_lib,$(arch)))

# Imports QuillAITextCore, QuillUserIssueCore, and QuillNoteCore, so those are built first.
# Only a module that imports other shared modules gets the search path to
# their interfaces.
$(SHARED_CORE_BUILD_DIR)/%/libQuillSummaryFormatCore.a: $(SUMMARY_FORMAT_CORE_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillAITextCore.a $(SHARED_CORE_BUILD_DIR)/%/libQuillUserIssueCore.a $(SHARED_CORE_BUILD_DIR)/%/libQuillNoteCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillSummaryFormatCore,$(SUMMARY_FORMAT_CORE_SOURCES),-I "$(@D)")

# Imports QuillAITextCore, QuillUserIssueCore, and QuillSummaryFormatCore.
$(SHARED_CORE_BUILD_DIR)/%/libQuillSummaryGenerationCore.a: $(SUMMARY_GENERATION_CORE_SOURCES) $(SHARED_CORE_BUILD_DIR)/%/libQuillAITextCore.a $(SHARED_CORE_BUILD_DIR)/%/libQuillUserIssueCore.a $(SHARED_CORE_BUILD_DIR)/%/libQuillSummaryFormatCore.a Makefile $(SHARED_CORE_TOOLCHAIN) $(SHARED_CORE_SOURCES_STAMP)
	@mkdir -p "$(@D)"
	$(call shared_core_compile,QuillSummaryGenerationCore,$(SUMMARY_GENERATION_CORE_SOURCES),-I "$(@D)")

$(APP_EXECUTABLE_TARGET): $(SOURCES) Info.plist $(ICON_ICNS) $(BUILD_SETTINGS) $(SPARKLE_STAMP) $(WHISPER_STAMP) $(LLAMA_STAMP) $(LOCALIZATION_STAMP) $(APP_SOURCES_STAMP) $(SPEAKER_STAMP) ThirdPartyNotices.md Quill.entitlements $(PROVISIONING_SCRIPT) $(PROVISIONING_PROFILE) $(if $(filter universal,$(ARCH)),$(foreach arch,$(SHARED_CORE_ARCHS),$(call shared_core_lib,$(arch))),$(call shared_core_lib,$(ARCH)))
	@mkdir -p "$(MACOS_DIR)" "$(RESOURCES)" "$(FRAMEWORKS)"
	@framework="$$(cat "$(SPARKLE_STAMP)" 2>/dev/null)"; \
		if [ -z "$$framework" ] || [ ! -d "$$framework" ]; then \
			echo "Missing Sparkle.framework artifact. Run swift package resolve first." >&2; \
			exit 1; \
		fi; \
		rm -rf "$(FRAMEWORKS)/Sparkle.framework"; \
		ditto --norsrc --noextattr "$$framework" "$(FRAMEWORKS)/Sparkle.framework"
ifeq ($(ARCH),universal)
	@framework="$$(cat "$(SPARKLE_STAMP)" 2>/dev/null)"; framework_parent="$$(dirname "$$framework")"; \
	swiftc \
		-parse-as-library \
		-F "$$framework_parent" \
		-framework Sparkle \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-o "$(MACOS_DIR)/$(APP_NAME)-arm64" \
		-sdk $(shell xcrun --sdk macosx --show-sdk-path) \
		-target arm64-apple-macosx13.0 \
		$(call shared_core_flags,arm64) \
		$(APP_SWIFT_DEFINES) \
		$(SOURCES)
	@framework="$$(cat "$(SPARKLE_STAMP)" 2>/dev/null)"; framework_parent="$$(dirname "$$framework")"; \
	swiftc \
		-parse-as-library \
		-F "$$framework_parent" \
		-framework Sparkle \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-o "$(MACOS_DIR)/$(APP_NAME)-x86_64" \
		-sdk $(shell xcrun --sdk macosx --show-sdk-path) \
		-target x86_64-apple-macosx13.0 \
		$(call shared_core_flags,x86_64) \
		$(APP_SWIFT_DEFINES) \
		$(SOURCES)
	lipo -create -output "$(MACOS_DIR)/$(APP_NAME)" \
		"$(MACOS_DIR)/$(APP_NAME)-arm64" \
		"$(MACOS_DIR)/$(APP_NAME)-x86_64"
	@rm "$(MACOS_DIR)/$(APP_NAME)-arm64" "$(MACOS_DIR)/$(APP_NAME)-x86_64"
else
	@framework="$$(cat "$(SPARKLE_STAMP)" 2>/dev/null)"; framework_parent="$$(dirname "$$framework")"; \
	swiftc \
		-parse-as-library \
		-F "$$framework_parent" \
		-framework Sparkle \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		-o "$(MACOS_DIR)/$(APP_NAME)" \
		-sdk $(shell xcrun --sdk macosx --show-sdk-path) \
		-target $(ARCH)-apple-macosx13.0 \
		$(call shared_core_flags,$(ARCH)) \
		$(APP_SWIFT_DEFINES) \
		$(SOURCES)
endif
	@cp Info.plist "$(CONTENTS)/"
	@plutil -replace CFBundleName -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleDisplayName -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleExecutable -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleIdentifier -string "$(BUNDLE_ID)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleShortVersionString -string "$(APP_VERSION)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleVersion -string "$(BUILD_NUMBER)" "$(CONTENTS)/Info.plist"
	@plutil -replace QuillBuildTag -string "$(BUILD_TAG)" "$(CONTENTS)/Info.plist"
	@plutil -replace GoogleCalendarOAuthClientID -string "$(GOOGLE_CALENDAR_OAUTH_CLIENT_ID)" "$(CONTENTS)/Info.plist"
	@plutil -replace GoogleCalendarOAuthClientSecret -string "$(GOOGLE_CALENDAR_OAUTH_CLIENT_SECRET)" "$(CONTENTS)/Info.plist"
	@cp $(ICON_ICNS) "$(RESOURCES)/AppIcon.icns"
	@cp ThirdPartyNotices.md "$(RESOURCES)/ThirdPartyNotices.md"
	@rm -rf "$(RESOURCES)/en.lproj" "$(RESOURCES)/ko.lproj"
	@ditto --norsrc --noextattr "$(LOCALIZATION_BUILD_DIR)/en.lproj" "$(RESOURCES)/en.lproj"
	@ditto --norsrc --noextattr "$(LOCALIZATION_BUILD_DIR)/ko.lproj" "$(RESOURCES)/ko.lproj"
	@mkdir -p "$(RESOURCES)/whisper"
	@whisper_helper="$$(cat "$(WHISPER_STAMP)")"; \
		if [ -z "$$whisper_helper" ] || [ ! -x "$$whisper_helper" ]; then \
			echo "Missing whisper.cpp helper at $$whisper_helper" >&2; \
			exit 1; \
		fi; \
		cp "$$whisper_helper" "$(RESOURCES)/whisper/whisper-cli"; \
		chmod 755 "$(RESOURCES)/whisper/whisper-cli"
	@mkdir -p "$(RESOURCES)/llama"
	@llama_helper="$$(cat "$(LLAMA_STAMP)")"; \
		llama_license="$(LLAMA_CPP_DIR)/LICENSE"; \
		if [ -z "$$llama_helper" ] || [ ! -x "$$llama_helper" ]; then \
			echo "Missing llama.cpp helper at $$llama_helper" >&2; \
			exit 1; \
		fi; \
		if [ ! -s "$$llama_license" ]; then \
			echo "Missing or empty llama.cpp LICENSE at $$llama_license" >&2; \
			exit 1; \
		fi; \
		cp "$$llama_helper" "$(RESOURCES)/llama/llama-server"; \
		chmod 755 "$(RESOURCES)/llama/llama-server"; \
		cp "$$llama_license" "$(RESOURCES)/llama/LICENSE"; \
		test -s "$(RESOURCES)/llama/LICENSE"
ifeq ($(SPEAKER_LABELS),1)
	@mkdir -p "$(RESOURCES)/speakers"
	@set -e; speaker_helper="$$(cat "$(SPEAKER_STAMP)")"; \
		speaker_licenses="$(SPEAKER_SCRATCH_DIR)/checkouts/FluidAudio"; \
		cp "$$speaker_helper" "$(RESOURCES)/speakers/quill-speakers"; \
		chmod 755 "$(RESOURCES)/speakers/quill-speakers"; \
		cp "$$speaker_licenses/LICENSE" "$(RESOURCES)/speakers/LICENSE"; \
		ditto --norsrc --noextattr "$$speaker_licenses/ThirdPartyLicenses" "$(RESOURCES)/speakers/ThirdPartyLicenses"; \
		chmod -R u+w "$(RESOURCES)/speakers"; \
		test -s "$(RESOURCES)/speakers/LICENSE"
endif
	@xattr -cr "$(APP_BUNDLE)"
	@rm -rf "$(BUILD_DIR)/codesign-staging"
	@mkdir -p "$(BUILD_DIR)/codesign-staging"
	@ditto --norsrc --noextattr "$(APP_BUNDLE)" "$(BUILD_DIR)/codesign-staging/$(APP_NAME).app"
	@xattr -cr "$(BUILD_DIR)/codesign-staging/$(APP_NAME).app"
	@staged_framework="$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/Frameworks/Sparkle.framework"; \
		if [ -d "$$staged_framework/Versions/Current/XPCServices" ]; then \
			find -L "$$staged_framework/Versions/Current/XPCServices" -maxdepth 1 -name '*.xpc' -type d -exec codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" {} \; ; \
		fi; \
		if [ -d "$$staged_framework/Versions/Current/Updater.app" ]; then \
			codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$staged_framework/Versions/Current/Updater.app"; \
		fi; \
		if [ -x "$$staged_framework/Versions/Current/Autoupdate" ]; then \
			codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$staged_framework/Versions/Current/Autoupdate"; \
		fi; \
		codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$staged_framework"
	@helper="$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/Resources/whisper/whisper-cli"; \
		if [ -x "$$helper" ]; then \
			codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$helper"; \
		else \
			echo "Missing bundled whisper helper in staging app." >&2; \
			exit 1; \
		fi
	@llama_helper="$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/Resources/llama/llama-server"; \
		if [ -x "$$llama_helper" ]; then \
			codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$llama_helper"; \
		else \
			echo "Missing bundled llama-server helper in staging app." >&2; \
			exit 1; \
		fi
ifeq ($(SPEAKER_LABELS),1)
	@codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/Resources/speakers/quill-speakers"
endif
	@staged_profile="$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/embedded.provisionprofile"; \
		if [ -n "$(PROVISIONING_PROFILE)" ]; then \
			rm -f "$(SIGNING_ENTITLEMENTS)"; \
			bash $(PROVISIONING_SCRIPT) entitlements "$(PROVISIONING_PROFILE)" "$(BUNDLE_ID)" "$(ICLOUD_ENVIRONMENT)" "$(ICLOUD_CONTAINER)" "$(CODESIGN_IDENTITY)" Quill.entitlements "$(SIGNING_ENTITLEMENTS)" || exit 1; \
			cp "$(PROVISIONING_PROFILE)" "$$staged_profile" || exit 1; \
		else \
			rm -f "$$staged_profile"; \
		fi
	@codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" --entitlements "$(SIGNING_ENTITLEMENTS)" "$(BUILD_DIR)/codesign-staging/$(APP_NAME).app"
	@rm -rf "$(APP_BUNDLE)"
	@ditto --norsrc --noextattr "$(BUILD_DIR)/codesign-staging/$(APP_NAME).app" "$(APP_BUNDLE)"
	@xattr -cr "$(APP_BUNDLE)"
	@rm -rf "$(BUILD_DIR)/codesign-staging"
	@echo "Built $(APP_BUNDLE)"

icon: $(ICON_ICNS)

$(ICON_ICNS): $(ICON_SOURCE)
	@mkdir -p $(BUILD_DIR)/AppIcon.iconset
	@sips -z 16 16 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_16x16.png > /dev/null
	@sips -z 32 32 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_16x16@2x.png > /dev/null
	@sips -z 32 32 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_32x32.png > /dev/null
	@sips -z 64 64 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_32x32@2x.png > /dev/null
	@sips -z 128 128 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_128x128.png > /dev/null
	@sips -z 256 256 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_128x128@2x.png > /dev/null
	@sips -z 256 256 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_256x256.png > /dev/null
	@sips -z 512 512 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_256x256@2x.png > /dev/null
	@sips -z 512 512 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_512x512.png > /dev/null
	@sips -z 1024 1024 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_512x512@2x.png > /dev/null
	@iconutil -c icns -o $@ $(BUILD_DIR)/AppIcon.iconset
	@rm -rf $(BUILD_DIR)/AppIcon.iconset
	@echo "Generated $@"

dmg: all
	@rm -f "$(BUILD_DIR)/$(APP_NAME).dmg" "$(BUILD_DIR)/$(APP_NAME)-rw.dmg"
	@rm -rf "$(BUILD_DIR)/dmg-mount"
	@mkdir -p "$(BUILD_DIR)/dmg-mount"
	@echo "Creating DMG..."
	@set -e; \
		mount_dir="$(BUILD_DIR)/dmg-mount"; \
		rw_dmg="$(BUILD_DIR)/$(APP_NAME)-rw.dmg"; \
		dmg_size_mb=$$(($$(du -sm "$(APP_BUNDLE)" | cut -f1) + 64)); \
		xattr -cr "$(APP_BUNDLE)"; \
		hdiutil create -size "$${dmg_size_mb}m" -fs HFS+ -volname "$(APP_NAME)" -ov "$$rw_dmg" >/dev/null; \
		hdiutil attach "$$rw_dmg" -nobrowse -mountpoint "$$mount_dir" >/dev/null; \
		trap 'hdiutil detach "$$mount_dir" >/dev/null 2>&1 || true; rm -f "$$rw_dmg"; rm -rf "$$mount_dir"' EXIT; \
		ditto --norsrc --noextattr "$(APP_BUNDLE)" "$$mount_dir/$(APP_NAME).app"; \
		ln -s /Applications "$$mount_dir/Applications"; \
		xattr -cr "$$mount_dir/$(APP_NAME).app"; \
		codesign --verify --deep --strict --verbose=2 "$$mount_dir/$(APP_NAME).app" >/dev/null; \
		hdiutil detach "$$mount_dir" >/dev/null; \
		hdiutil convert "$$rw_dmg" -format UDZO -o "$(BUILD_DIR)/$(APP_NAME).dmg" >/dev/null; \
		rm -f "$$rw_dmg"; \
		rm -rf "$$mount_dir"; \
		trap - EXIT
	@xattr -cr "$(APP_BUNDLE)"
	@echo "Created $(BUILD_DIR)/$(APP_NAME).dmg"

codesign-dmg: dmg
	codesign --force $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$(BUILD_DIR)/$(APP_NAME).dmg"

# Local notarized build, in the same order as release.yml: build with a
# secure timestamp, notarize and staple the app, then sign, notarize and
# staple the DMG built around it, and check both with Gatekeeper. Needs a
# notarytool profile in the login keychain, made once with
#   xcrun notarytool store-credentials <name>
# and passed as NOTARIZE_PROFILE=<name>. It builds with the settings given
# to it, not those an earlier `make dmg` used: for a build like the
# release, also pass ARCH=universal, APP_VERSION, BUILD_NUMBER and the
# PROVISIONING_PROFILE you would give `make`, or the app is signed without
# iCloud. The release's own profile and entitlement checks are not repeated.
NOTARIZE_PROFILE ?=
notarize:
	@if [ -z "$(NOTARIZE_PROFILE)" ]; then \
		echo "Set NOTARIZE_PROFILE to a notarytool keychain profile (create one with: xcrun notarytool store-credentials <name>)." >&2; \
		exit 1; \
	fi
	@identity="$(CODESIGN_IDENTITY)"; \
	if [ -z "$$identity" ] || ! security find-identity -v -p codesigning 2>/dev/null | grep -F -- "$$identity" | grep -q '"Developer ID Application: '; then \
		echo "make notarize needs a Developer ID Application identity; CODESIGN_IDENTITY is \"$$identity\"." >&2; \
		exit 1; \
	fi
	@if [ -z "$(PROVISIONING_PROFILE)" ]; then \
		echo "warning: no PROVISIONING_PROFILE, so this notarized app is signed without iCloud note sync." >&2; \
	fi
	$(MAKE) all CODESIGN_TIMESTAMP=--timestamp
	@set -e; \
		zip="$(BUILD_DIR)/$(APP_NAME)-notarize.zip"; \
		trap 'rm -f "$$zip"' EXIT; \
		rm -f "$$zip"; \
		ditto -c -k --keepParent "$(APP_BUNDLE)" "$$zip"; \
		env -u KEYCHAIN_PATH NOTARIZE_PROFILE="$(NOTARIZE_PROFILE)" scripts/notarize.sh "$$zip"
	xcrun stapler staple "$(APP_BUNDLE)"
	xcrun stapler validate "$(APP_BUNDLE)"
	$(MAKE) codesign-dmg CODESIGN_TIMESTAMP=--timestamp
	@xcrun stapler validate "$(APP_BUNDLE)" || { echo "make dmg rebuilt the notarized app; run make notarize with the same settings again." >&2; exit 1; }
	env -u KEYCHAIN_PATH NOTARIZE_PROFILE="$(NOTARIZE_PROFILE)" scripts/notarize.sh "$(BUILD_DIR)/$(APP_NAME).dmg"
	xcrun stapler staple "$(BUILD_DIR)/$(APP_NAME).dmg"
	xcrun stapler validate "$(BUILD_DIR)/$(APP_NAME).dmg"
	spctl -a -vv -t open --context context:primary-signature "$(BUILD_DIR)/$(APP_NAME).dmg"
	@set -e; \
		mount_dir="$$(mktemp -d)"; \
		trap 'hdiutil detach "$$mount_dir" >/dev/null 2>&1 || true; rmdir "$$mount_dir" 2>/dev/null || true' EXIT; \
		hdiutil attach "$(BUILD_DIR)/$(APP_NAME).dmg" -nobrowse -readonly -mountpoint "$$mount_dir" >/dev/null; \
		xcrun stapler validate "$$mount_dir/$(APP_NAME).app"; \
		spctl -a -vv -t exec "$$mount_dir/$(APP_NAME).app"
	@echo "Notarized $(BUILD_DIR)/$(APP_NAME).dmg"

clean:
	rm -rf $(BUILD_DIR)

# Overwrite the installed app in place so macOS app permissions are preserved.
install: all
	@mkdir -p "/Applications/$(APP_NAME).app"
	@ditto "$(APP_BUNDLE)" "/Applications/$(APP_NAME).app"
	@echo "Installed $(APP_NAME).app to /Applications"

reset-permissions:
	tccutil reset All "$(BUNDLE_ID)"

install-and-run: install
	@if pgrep -fl "/Applications/$(APP_NAME).app|$(APP_NAME)" >/dev/null; then \
		pkill -f "/Applications/$(APP_NAME).app|$(APP_NAME)"; \
		sleep 1; \
	fi
	@open "/Applications/$(APP_NAME).app"

run:
	$(MAKE) all APP_NAME="$(DEV_APP_NAME)" BUNDLE_ID="$(DEV_BUNDLE_ID)"$(if $(DEV_PROVISIONING_PROFILE), PROVISIONING_PROFILE="$(DEV_PROVISIONING_PROFILE)" ICLOUD_ENVIRONMENT=Development CODESIGN_IDENTITY="$(DEV_CODESIGN_IDENTITY)")
	open "$(BUILD_DIR)/$(DEV_APP_NAME).app"

print-app-version:
	@printf '%s\n' "$(APP_VERSION)"

print-build-number:
	@printf '%s\n' "$(BUILD_NUMBER)"

print-build-tag:
	@printf '%s\n' "$(BUILD_TAG)"

print-version-metadata:
	@printf 'app_version=%s\nbuild_number=%s\nbuild_tag=%s\n' "$(APP_VERSION)" "$(BUILD_NUMBER)" "$(BUILD_TAG)"

FORCE:

check-test-wiring:
	@plan_file="$$(mktemp -t quill-test-plan)"; \
		trap 'rm -f "$$plan_file"' EXIT; \
		$(MAKE) -Bn --no-print-directory _test-core _test-recording _test-transcription _test-app-state test-local-ai-integration test-local-asr-integration > "$$plan_file"; \
		grouped_sources=" $(GROUPED_TEST_SOURCES) $(GROUPED_RUNNER_SOURCES) "; \
		for test_file in Tests/*.swift; do \
			compile_count="$$(grep -F -- "$$test_file" "$$plan_file" | grep -c 'swiftc ' || true)"; \
			if [ "$$compile_count" -ne 1 ]; then \
				echo "Test file must be compiled exactly once: $$test_file (found $$compile_count)" >&2; \
				exit 1; \
			fi; \
			case "$$grouped_sources" in \
				*" $$test_file "*) continue ;; \
			esac; \
			test_name="$${test_file##*/}"; \
			test_name="$${test_name%.swift}"; \
			if ! grep -Fv 'swiftc ' "$$plan_file" | grep -Eq "(^|[[:space:]])$(TEST_BUILD_DIR)/$$test_name([[:space:];]|$$)"; then \
				echo "Test executable is not run: $(TEST_BUILD_DIR)/$$test_name" >&2; \
				exit 1; \
			fi; \
		done; \
		untargeted="$$(grep -F 'swiftc -parse-as-library' "$$plan_file" | grep -Fv -- '-apple-macosx$(MACOS_DEPLOYMENT_TARGET)' || true)"; \
		if [ -n "$$untargeted" ]; then \
			echo "Test compile must target macOS $(MACOS_DEPLOYMENT_TARGET):" >&2; \
			echo "$$untargeted" | cut -c1-200 >&2; \
			exit 1; \
		fi; \
		for runner in $(FULL_SOURCE_TRANSCRIPTION_RUNNER) $(FULL_SOURCE_APP_STATE_RUNNER); do \
			runner_references="$$(grep -F -- "$$runner" "$$plan_file" | grep -Fv 'swiftc ' | grep -Fv 'rm -f ' | wc -l | tr -d ' ')"; \
			if [ "$$runner_references" -lt 1 ]; then \
				echo "Grouped test runner is not executed: $$runner" >&2; \
				exit 1; \
			fi; \
		done

$(TEST_BUILD_DIR):
	@mkdir -p "$@"

$(TEST_BUILD_DIR)/UpdateSnapshotStoreTests: Sources/UpdateSnapshotStore.swift Tests/UpdateSnapshotStoreTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/UpdateSnapshotStore.swift Tests/UpdateSnapshotStoreTests.swift -o "$@"

$(TEST_BUILD_DIR)/MeetingSummaryModelsTests: Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift Sources/MeetingSummaryModels.swift Tests/MeetingSummaryModelsTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift Sources/MeetingSummaryModels.swift Tests/MeetingSummaryModelsTests.swift -o "$@"

$(TEST_BUILD_DIR)/MeetingSummaryTextChunkerTests: Tests/MeetingSummaryTextChunkerTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/MeetingSummaryTextChunkerTests.swift -o "$@"

$(TEST_BUILD_DIR)/SpokenLanguageResolutionTests: Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Tests/SpokenLanguageResolutionTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Tests/SpokenLanguageResolutionTests.swift -o "$@"

$(TEST_BUILD_DIR)/PipelineHistoryMeetingSummaryTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryMeetingSummaryTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryMeetingSummaryTests.swift -o "$@"

$(TEST_BUILD_DIR)/PipelineHistoryRecentlyDeletedStoreTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryRecentlyDeletedStoreTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryRecentlyDeletedStoreTests.swift -o "$@"

$(TEST_BUILD_DIR)/PipelineHistorySyncStoreTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistorySyncStoreTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistorySyncStoreTests.swift -o "$@"
$(TEST_BUILD_DIR)/PipelineHistoryStoreAudioLastUsedTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryStoreAudioLastUsedTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryStoreAudioLastUsedTests.swift -o "$@"

$(TEST_BUILD_DIR)/NoteSyncCoordinatorTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Tests/NoteSyncCoordinatorTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Tests/NoteSyncCoordinatorTests.swift -o "$@"

$(TEST_BUILD_DIR)/NoteSyncControllerTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Sources/NoteSyncAvailability.swift Sources/NoteSyncController.swift Sources/NoteAudioDownloader.swift Tests/NoteSyncControllerTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Sources/NoteSyncAvailability.swift Sources/NoteSyncController.swift Sources/NoteAudioDownloader.swift Tests/NoteSyncControllerTests.swift -o "$@"

$(TEST_BUILD_DIR)/NoteSyncDriveEngineTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Sources/NoteSyncAvailability.swift Sources/NoteSyncController.swift Sources/NoteAudioDownloader.swift Sources/NoteSyncDriveEngine+Mac.swift Tests/NoteSyncDriveEngineTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Sources/NoteSyncAvailability.swift Sources/NoteSyncController.swift Sources/NoteAudioDownloader.swift Sources/NoteSyncDriveEngine+Mac.swift Tests/NoteSyncDriveEngineTests.swift -o "$@"

$(TEST_BUILD_DIR)/NoteSyncCloudRecordTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Tests/NoteSyncCloudRecordTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/NoteSyncCoordinator.swift Tests/NoteSyncCloudRecordTests.swift -o "$@"

$(TEST_BUILD_DIR)/PipelineHistoryStoreRecoveryTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryStoreRecoveryTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryStoreRecoveryTests.swift -o "$@"

$(TEST_BUILD_DIR)/HistoryArchiveTransitionTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/HistoryArchiveTransition.swift Tests/HistoryArchiveTransitionTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/HistoryArchiveTransition.swift Tests/HistoryArchiveTransitionTests.swift -o "$@"

$(TEST_BUILD_DIR)/HistoryRecoveryServiceTests: Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/HistoryRecoveryService.swift Tests/HistoryRecoveryServiceTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/HistoryRecoveryService.swift Tests/HistoryRecoveryServiceTests.swift -o "$@"

$(TEST_BUILD_DIR)/NoteToolbarStateTests: Tests/NoteToolbarStateTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteToolbarStateTests.swift -o "$@"

$(TEST_BUILD_DIR)/PostProcessingStopSwitchTests: Sources/PostProcessingStopSwitch.swift Tests/PostProcessingStopSwitchTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/PostProcessingStopSwitch.swift Tests/PostProcessingStopSwitchTests.swift -o "$@"

$(TEST_BUILD_DIR)/MeetingSummaryUIContractTests: Tests/MeetingSummaryUIContractTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/MeetingSummaryUIContractTests.swift -o "$@"

$(TEST_BUILD_DIR)/LocalizationResourceTests: Tests/LocalizationResourceTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/LocalizationResourceTests.swift -o "$@"

$(FULL_SOURCE_TRANSCRIPTION_RUNNER): $(filter-out Sources/App.swift,$(SOURCES)) $(APP_SOURCES_STAMP) $(FULL_SOURCE_RUNNER_ARCH_STAMP) $(FULL_SOURCE_TRANSCRIPTION_TESTS) Tests/FullSourceTranscriptionTestRunner.swift Makefile $(SPARKLE_STAMP) $(call shared_core_lib,$(TEST_ARCH)) | $(TEST_BUILD_DIR)
	@framework="$$(cat "$(SPARKLE_STAMP)")"; framework_parent="$$(dirname "$$framework")"; swiftc -parse-as-library $(call shared_core_flags,$(TEST_ARCH)) -D QUILL_GROUPED_TEST_RUNNER -F "$$framework_parent" -framework Sparkle -Xlinker -rpath -Xlinker "$$framework_parent" -target $(TEST_ARCH)-apple-macosx13.0 $(filter-out Sources/App.swift,$(SOURCES)) $(FULL_SOURCE_TRANSCRIPTION_TESTS) Tests/FullSourceTranscriptionTestRunner.swift -o "$@"

$(FULL_SOURCE_APP_STATE_RUNNER): $(filter-out Sources/App.swift,$(SOURCES)) $(APP_SOURCES_STAMP) $(FULL_SOURCE_RUNNER_ARCH_STAMP) $(FULL_SOURCE_APP_STATE_TESTS) Tests/FullSourceAppStateTestRunner.swift Makefile $(SPARKLE_STAMP) $(call shared_core_lib,$(TEST_ARCH)) | $(TEST_BUILD_DIR)
	@framework="$$(cat "$(SPARKLE_STAMP)")"; framework_parent="$$(dirname "$$framework")"; swiftc -parse-as-library $(call shared_core_flags,$(TEST_ARCH)) -D QUILL_GROUPED_TEST_RUNNER -F "$$framework_parent" -framework Sparkle -Xlinker -rpath -Xlinker "$$framework_parent" -target $(TEST_ARCH)-apple-macosx13.0 $(filter-out Sources/App.swift,$(SOURCES)) $(FULL_SOURCE_APP_STATE_TESTS) Tests/FullSourceAppStateTestRunner.swift -o "$@"

$(TEST_BUILD_DIR)/LocalAIIntegrationTests: Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/MeetingSummaryModels.swift Sources/LocalAIDiagnostics.swift Sources/LocalAIServerProcess.swift Sources/LocalAIServerManager.swift Sources/QuillUserIssue.swift Sources/AIProcessingBackend.swift Sources/MeetingSummaryService.swift Tests/LocalAIIntegrationTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/MeetingSummaryModels.swift Sources/LocalAIDiagnostics.swift Sources/LocalAIServerProcess.swift Sources/LocalAIServerManager.swift Sources/QuillUserIssue.swift Sources/AIProcessingBackend.swift Sources/MeetingSummaryService.swift Tests/LocalAIIntegrationTests.swift -o "$@"

localization-bundle-test: $(TEST_BUILD_DIR)/LocalizationResourceTests $(APP_EXECUTABLE_TARGET)
	@$(TEST_BUILD_DIR)/LocalizationResourceTests --bundle "$(APP_BUNDLE)"

test-core: check-test-wiring
	@$(call RUN_TIMED_TARGET,_test-core,core)

test-recording: check-test-wiring
	@$(call RUN_TIMED_TARGET,_test-recording,recording)

test-transcription: check-test-wiring
	@$(call RUN_TIMED_TARGET,_test-transcription,transcription)

test-app-state: check-test-wiring
	@$(call RUN_TIMED_TARGET,_test-app-state,app-state)

$(TEST_BUILD_DIR)/LocalASRIntegrationTests: Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/LocalASRTranscriptionClient.swift Tests/LocalASRIntegrationTests.swift $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/LocalASRTranscriptionClient.swift Tests/LocalASRIntegrationTests.swift -o "$@"

test-local-ai-integration: $(TEST_BUILD_DIR)/LocalAIIntegrationTests
	@set -eu; \
		if ! command -v python3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1 || ! command -v shasum >/dev/null 2>&1; then \
			printf '[skip] Local AI integration prerequisites unavailable: python3, curl, and shasum are required.\n'; \
			exit 0; \
		fi; \
		helper="$(APP_BUNDLE)/Contents/Resources/llama/llama-server"; \
		if [ ! -x "$$helper" ]; then \
			printf '[skip] Local AI integration prerequisite unavailable: built app llama-server is missing or not executable at %s.\n' "$$helper"; \
			exit 0; \
		fi; \
		model_dir="$(LOCAL_AI_INTEGRATION_MODEL_DIR)"; \
		shard_one="$$model_dir/$(LOCAL_AI_INTEGRATION_SHARD_ONE)"; \
		shard_two="$$model_dir/$(LOCAL_AI_INTEGRATION_SHARD_TWO)"; \
		for shard in "$$shard_one" "$$shard_two"; do \
			if [ ! -f "$$shard" ]; then \
				printf '[skip] Local AI integration prerequisite unavailable: Quality Qwen shard is missing at %s.\n' "$$shard"; \
				exit 0; \
			fi; \
		done; \
		actual_one="$$(shasum -a 256 "$$shard_one" | cut -d ' ' -f 1)"; \
		actual_two="$$(shasum -a 256 "$$shard_two" | cut -d ' ' -f 1)"; \
		if [ "$$actual_one" != "$(LOCAL_AI_INTEGRATION_SHARD_ONE_SHA256)" ] || [ "$$actual_two" != "$(LOCAL_AI_INTEGRATION_SHARD_TWO_SHA256)" ]; then \
			printf '[skip] Local AI integration prerequisite unavailable: Quality Qwen checksum does not match the catalog.\n'; \
			exit 0; \
		fi; \
		port="$$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"; \
		log_file="$$(mktemp -t quill-local-ai-integration)"; \
		server_pid=''; \
		cleanup() { \
			if [ -n "$$server_pid" ] && kill -0 "$$server_pid" 2>/dev/null; then \
				kill "$$server_pid" 2>/dev/null || true; \
				wait "$$server_pid" 2>/dev/null || true; \
			fi; \
			rm -f "$$log_file"; \
		}; \
		trap cleanup EXIT INT TERM; \
		"$$helper" --host 127.0.0.1 --port "$$port" --model "$$shard_one" --ctx-size 16384 --no-webui >"$$log_file" 2>&1 & \
		server_pid="$$!"; \
		ready=0; \
		for attempt in $$(seq 1 150); do \
			if curl --fail --silent --show-error --max-time 1 "http://127.0.0.1:$$port/health" >/dev/null 2>&1; then ready=1; break; fi; \
			if ! kill -0 "$$server_pid" 2>/dev/null; then break; fi; \
			sleep 1; \
		done; \
		if [ "$$ready" -ne 1 ]; then \
			printf 'Local AI integration server did not become healthy.\n' >&2; \
			cat "$$log_file" >&2; \
			exit 1; \
		fi; \
		export QUILL_LOCAL_AI_INTEGRATION_BASE_URL="http://127.0.0.1:$$port/v1"; \
		$(TEST_BUILD_DIR)/LocalAIIntegrationTests

test-local-asr-integration: $(TEST_BUILD_DIR)/LocalASRIntegrationTests
	@set -eu; \
		if ! command -v python3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1 || ! command -v shasum >/dev/null 2>&1; then \
			printf '[skip] Local ASR integration prerequisites unavailable: python3, curl, and shasum are required.\n'; \
			exit 0; \
		fi; \
		if [ -z "$${QUILL_ASR_FIXTURE_DIR:-}" ]; then \
			printf '[skip] Local ASR integration needs QUILL_ASR_FIXTURE_DIR with synthetic .wav recordings.\n'; \
			exit 0; \
		fi; \
		helper="$(APP_BUNDLE)/Contents/Resources/llama/llama-server"; \
		if [ ! -x "$$helper" ]; then \
			printf '[skip] Local ASR integration prerequisite unavailable: built app llama-server is missing or not executable at %s.\n' "$$helper"; \
			exit 0; \
		fi; \
		model_dir="$(LOCAL_AI_INTEGRATION_MODEL_DIR)"; \
		model="$$model_dir/$(LOCAL_ASR_INTEGRATION_MODEL)"; \
		projector="$$model_dir/$(LOCAL_ASR_INTEGRATION_PROJECTOR)"; \
		for artifact in "$$model" "$$projector"; do \
			if [ ! -f "$$artifact" ]; then \
				printf '[skip] Local ASR integration prerequisite unavailable: Gemma 4 E4B artifact is missing at %s.\n' "$$artifact"; \
				exit 0; \
			fi; \
		done; \
		actual_model="$$(shasum -a 256 "$$model" | cut -d ' ' -f 1)"; \
		actual_projector="$$(shasum -a 256 "$$projector" | cut -d ' ' -f 1)"; \
		if [ "$$actual_model" != "$(LOCAL_ASR_INTEGRATION_MODEL_SHA256)" ] || [ "$$actual_projector" != "$(LOCAL_ASR_INTEGRATION_PROJECTOR_SHA256)" ]; then \
			printf '[skip] Local ASR integration prerequisite unavailable: Gemma 4 E4B checksum does not match the catalog.\n'; \
			exit 0; \
		fi; \
		port="$$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"; \
		log_file="$$(mktemp -t quill-local-asr-integration)"; \
		server_pid=''; \
		cleanup() { \
			if [ -n "$$server_pid" ] && kill -0 "$$server_pid" 2>/dev/null; then \
				kill "$$server_pid" 2>/dev/null || true; \
				wait "$$server_pid" 2>/dev/null || true; \
			fi; \
			rm -f "$$log_file"; \
		}; \
		trap cleanup EXIT INT TERM; \
		"$$helper" --host 127.0.0.1 --port "$$port" --model "$$model" --mmproj "$$projector" --ctx-size 16384 --parallel 1 --cache-ram 0 --no-webui --chat-template-kwargs '{"enable_thinking":false}' >"$$log_file" 2>&1 & \
		server_pid="$$!"; \
		ready=0; \
		for attempt in $$(seq 1 150); do \
			if curl --fail --silent --show-error --max-time 1 "http://127.0.0.1:$$port/health" >/dev/null 2>&1; then ready=1; break; fi; \
			if ! kill -0 "$$server_pid" 2>/dev/null; then break; fi; \
			sleep 1; \
		done; \
		if [ "$$ready" -ne 1 ]; then \
			printf 'Local ASR integration server did not become healthy.\n' >&2; \
			cat "$$log_file" >&2; \
			exit 1; \
		fi; \
		export QUILL_LOCAL_AI_INTEGRATION_BASE_URL="http://127.0.0.1:$$port/v1"; \
		$(TEST_BUILD_DIR)/LocalASRIntegrationTests

check: validate test

validate:
	plutil -lint Info.plist Quill.entitlements
	@set -e; for script in $(SHELL_SCRIPTS); do bash -n "$$script"; done
	@ruby -e 'require "yaml"; ARGV.each { |file| YAML.load_file(file) }' $(YAML_FILES)

test: check-test-wiring
	@$(call RUN_TIMED_TARGET,_test-core,core)
	@$(call RUN_TIMED_TARGET,_test-recording,recording)
	@$(call RUN_TIMED_TARGET,_test-transcription,transcription)
	@$(call RUN_TIMED_TARGET,_test-app-state,app-state)

_test-core: $(SPARKLE_STAMP) $(LOCALIZATION_STAMP) $(TEST_BUILD_DIR)/LocalizationResourceTests $(TEST_BUILD_DIR)/UpdateSnapshotStoreTests $(TEST_BUILD_DIR)/MeetingSummaryModelsTests $(TEST_BUILD_DIR)/MeetingSummaryTextChunkerTests $(TEST_BUILD_DIR)/SpokenLanguageResolutionTests $(TEST_BUILD_DIR)/MeetingSummaryUIContractTests $(TEST_BUILD_DIR)/NoteToolbarStateTests $(TEST_BUILD_DIR)/PostProcessingStopSwitchTests $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@$(TEST_BUILD_DIR)/UpdateSnapshotStoreTests
	@python3 Tests/StableReleaseValidationTests.py
	@bash Tests/SparkleKeyValidationTests.sh
	@bash Tests/ProvisioningSigningTests.sh
	@bash Tests/NotarizeScriptTests.sh
	@$(TEST_BUILD_DIR)/MeetingSummaryModelsTests
	@$(TEST_BUILD_DIR)/MeetingSummaryTextChunkerTests
	@$(TEST_BUILD_DIR)/SpokenLanguageResolutionTests
	@$(TEST_BUILD_DIR)/MeetingSummaryUIContractTests
	@$(TEST_BUILD_DIR)/NoteToolbarStateTests
	@$(TEST_BUILD_DIR)/PostProcessingStopSwitchTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/CalendarIntegrationModels.swift Tests/CalendarEventMatcherTests.swift -o $(TEST_BUILD_DIR)/CalendarEventMatcherTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AppName.swift Sources/ModifierKeyEventState.swift Sources/ShortcutCore/ShortcutModels.swift Sources/ShortcutCore/ShortcutMatcher.swift Sources/GlobalShortcutBackend.swift Sources/HotkeyManager.swift Tests/ShortcutMatcherTests.swift -o $(TEST_BUILD_DIR)/ShortcutMatcherTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/ShortcutCore/ShortcutModels.swift Sources/ShortcutBinding.swift Sources/ShortcutCaptureKeyHandling.swift Tests/ShortcutCaptureKeyHandlingTests.swift -o $(TEST_BUILD_DIR)/ShortcutCaptureKeyHandlingTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/ShortcutValidationMessages.swift Tests/ShortcutValidationMessagesTests.swift -o $(TEST_BUILD_DIR)/ShortcutValidationMessagesTests
	@$(TEST_BUILD_DIR)/ShortcutMatcherTests
	@$(TEST_BUILD_DIR)/ShortcutCaptureKeyHandlingTests
	@$(TEST_BUILD_DIR)/ShortcutValidationMessagesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ModelConfigurationTests.swift -o $(TEST_BUILD_DIR)/ModelConfigurationTests
	@$(TEST_BUILD_DIR)/ModelConfigurationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AppName.swift Sources/ShortcutCore/DictationShortcutSessionController.swift Sources/ShortcutCore/ShortcutMatcher.swift Sources/ShortcutCore/ShortcutModels.swift Sources/ShortcutCore/ShortcutPostProcessingPreference.swift Tests/ShortcutCoreTests.swift -o $(TEST_BUILD_DIR)/ShortcutCoreTests
	@$(TEST_BUILD_DIR)/ShortcutCoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AppTextInsertionCore.swift Sources/OriginalFieldInsertionPreference.swift Tests/AppTextInsertionCoreTests.swift -o $(TEST_BUILD_DIR)/AppTextInsertionCoreTests
	@$(TEST_BUILD_DIR)/AppTextInsertionCoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LazyAccessibilityActivation.swift Tests/LazyAccessibilityActivationCoreTests.swift -o $(TEST_BUILD_DIR)/LazyAccessibilityActivationCoreTests
	@$(TEST_BUILD_DIR)/LazyAccessibilityActivationCoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/BluetoothMicHardware.swift Sources/BluetoothMicWarmup.swift Tests/BluetoothMicWarmupTests.swift -o $(TEST_BUILD_DIR)/BluetoothMicWarmupTests
	@$(TEST_BUILD_DIR)/BluetoothMicWarmupTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/ConfiguredTimeout.swift Sources/WaveformAmplitude.swift Tests/RecordingSafetyLimitsTests.swift -o $(TEST_BUILD_DIR)/RecordingSafetyLimitsTests
	@$(TEST_BUILD_DIR)/RecordingSafetyLimitsTests
	@$(TEST_BUILD_DIR)/CalendarEventMatcherTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/CalendarRecordingReminderPlannerTests.swift -o $(TEST_BUILD_DIR)/CalendarRecordingReminderPlannerTests
	@$(TEST_BUILD_DIR)/CalendarRecordingReminderPlannerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/AppleCalendarModels.swift Sources/GoogleCalendarTokenStore.swift Sources/GoogleCalendarAccounts.swift Sources/SVGPath.swift Sources/GoogleLogoMark.swift Tests/CalendarSourcesTests.swift -o $(TEST_BUILD_DIR)/CalendarSourcesTests
	@$(TEST_BUILD_DIR)/CalendarSourcesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/GoogleCalendarTokenStore.swift Sources/GoogleCalendarAccounts.swift Tests/GoogleCalendarAccountsTests.swift -o $(TEST_BUILD_DIR)/GoogleCalendarAccountsTests
	@$(TEST_BUILD_DIR)/GoogleCalendarAccountsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/NoteTitleResolver.swift Sources/AudioImportCalendar.swift Tests/AudioImportCalendarTests.swift -o $(TEST_BUILD_DIR)/AudioImportCalendarTests
	@$(TEST_BUILD_DIR)/AudioImportCalendarTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/RecentlyDeletedPolicy.swift Tests/RecentlyDeletedCoreTests.swift -o $(TEST_BUILD_DIR)/RecentlyDeletedCoreTests
	@$(TEST_BUILD_DIR)/RecentlyDeletedCoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Tests/NoteSyncRecordTests.swift -o $(TEST_BUILD_DIR)/NoteSyncRecordTests
	@$(TEST_BUILD_DIR)/NoteSyncRecordTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Tests/NoteSyncPayloadTests.swift -o $(TEST_BUILD_DIR)/NoteSyncPayloadTests
	@$(TEST_BUILD_DIR)/NoteSyncPayloadTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/NoteAudioSync.swift Tests/NoteAudioSyncTests.swift -o $(TEST_BUILD_DIR)/NoteAudioSyncTests
	@$(TEST_BUILD_DIR)/NoteAudioSyncTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioOffloadPolicyTests.swift -o $(TEST_BUILD_DIR)/NoteAudioOffloadPolicyTests
	@$(TEST_BUILD_DIR)/NoteAudioOffloadPolicyTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSyncDriveLayoutTests.swift -o $(TEST_BUILD_DIR)/NoteSyncDriveLayoutTests
	@$(TEST_BUILD_DIR)/NoteSyncDriveLayoutTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSyncCloudReadsTests.swift -o $(TEST_BUILD_DIR)/NoteSyncCloudReadsTests
	@$(TEST_BUILD_DIR)/NoteSyncCloudReadsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSyncPlaceTurnOnTests.swift -o $(TEST_BUILD_DIR)/NoteSyncPlaceTurnOnTests
	@$(TEST_BUILD_DIR)/NoteSyncPlaceTurnOnTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSyncDriveAPITests.swift -o $(TEST_BUILD_DIR)/NoteSyncDriveAPITests
	@$(TEST_BUILD_DIR)/NoteSyncDriveAPITests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioAvailabilityTests.swift -o $(TEST_BUILD_DIR)/NoteAudioAvailabilityTests
	@$(TEST_BUILD_DIR)/NoteAudioAvailabilityTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioICloudDeleteTests.swift -o $(TEST_BUILD_DIR)/NoteAudioICloudDeleteTests
	@$(TEST_BUILD_DIR)/NoteAudioICloudDeleteTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioICloudDeleteCheckTests.swift -o $(TEST_BUILD_DIR)/NoteAudioICloudDeleteCheckTests
	@$(TEST_BUILD_DIR)/NoteAudioICloudDeleteCheckTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/NoteAudioSync.swift Sources/NoteAudioDownloader.swift Tests/NoteAudioDownloaderTests.swift -o $(TEST_BUILD_DIR)/NoteAudioDownloaderTests
	@$(TEST_BUILD_DIR)/NoteAudioDownloaderTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioDownloadThenDeleteTests.swift -o $(TEST_BUILD_DIR)/NoteAudioDownloadThenDeleteTests
	@$(TEST_BUILD_DIR)/NoteAudioDownloadThenDeleteTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/NoteTitleResolver.swift Tests/NoteTitleResolutionTests.swift -o $(TEST_BUILD_DIR)/NoteTitleResolutionTests
	@$(TEST_BUILD_DIR)/NoteTitleResolutionTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/TitleBarLayout.swift Tests/TitleBarLayoutTests.swift -o $(TEST_BUILD_DIR)/TitleBarLayoutTests
	@$(TEST_BUILD_DIR)/TitleBarLayoutTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/QuillDesignTokensTests.swift -o $(TEST_BUILD_DIR)/QuillDesignTokensTests
	@$(TEST_BUILD_DIR)/QuillDesignTokensTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/QuillWidthClassTests.swift -o $(TEST_BUILD_DIR)/QuillWidthClassTests
	@$(TEST_BUILD_DIR)/QuillWidthClassTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteBannerDetailsTests.swift -o $(TEST_BUILD_DIR)/NoteBannerDetailsTests
	@$(TEST_BUILD_DIR)/NoteBannerDetailsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteTextChangesTests.swift -o $(TEST_BUILD_DIR)/NoteTextChangesTests
	@$(TEST_BUILD_DIR)/NoteTextChangesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSummaryMarksTests.swift -o $(TEST_BUILD_DIR)/NoteSummaryMarksTests
	@$(TEST_BUILD_DIR)/NoteSummaryMarksTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteListRowPartsTests.swift -o $(TEST_BUILD_DIR)/NoteListRowPartsTests
	@$(TEST_BUILD_DIR)/NoteListRowPartsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteAudioDownloadCardTests.swift -o $(TEST_BUILD_DIR)/NoteAudioDownloadCardTests
	@$(TEST_BUILD_DIR)/NoteAudioDownloadCardTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/QuillNoteLayoutTests.swift -o $(TEST_BUILD_DIR)/QuillNoteLayoutTests
	@$(TEST_BUILD_DIR)/QuillNoteLayoutTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/PipelineHistoryItem+MeetingSummary.swift Sources/NoteTitleResolver.swift Sources/NotePayload.swift Tests/NotePayloadTests.swift -o $(TEST_BUILD_DIR)/NotePayloadTests
	@$(TEST_BUILD_DIR)/NotePayloadTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/NoteTitleResolver.swift Sources/NoteListRowDisplayData.swift Tests/NoteListRowDisplayDataTests.swift -o $(TEST_BUILD_DIR)/NoteListRowDisplayDataTests
	@$(TEST_BUILD_DIR)/NoteListRowDisplayDataTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/NoteTitleResolver.swift Sources/NoteListRowDisplayData.swift Tests/NoteWorkMacFlowReplayTests.swift -o $(TEST_BUILD_DIR)/NoteWorkMacFlowReplayTests
	@$(TEST_BUILD_DIR)/NoteWorkMacFlowReplayTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteWorkStatusTests.swift -o $(TEST_BUILD_DIR)/NoteWorkStatusTests
	@$(TEST_BUILD_DIR)/NoteWorkStatusTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteWorkTests.swift -o $(TEST_BUILD_DIR)/NoteWorkTests
	@$(TEST_BUILD_DIR)/NoteWorkTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/NoteSelection.swift Tests/NoteSelectionTests.swift -o $(TEST_BUILD_DIR)/NoteSelectionTests
	@$(TEST_BUILD_DIR)/NoteSelectionTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/CloudConsentTests.swift -o $(TEST_BUILD_DIR)/CloudConsentTests
	@$(TEST_BUILD_DIR)/CloudConsentTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ModelFeatureTabTests.swift -o $(TEST_BUILD_DIR)/ModelFeatureTabTests
	@$(TEST_BUILD_DIR)/ModelFeatureTabTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ModelListOrderTests.swift -o $(TEST_BUILD_DIR)/ModelListOrderTests
	@$(TEST_BUILD_DIR)/ModelListOrderTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/CloudTranscriptionResumeDecisionTests.swift -o $(TEST_BUILD_DIR)/CloudTranscriptionResumeDecisionTests
	@$(TEST_BUILD_DIR)/CloudTranscriptionResumeDecisionTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteTranscriptEditTests.swift -o $(TEST_BUILD_DIR)/NoteTranscriptEditTests
	@$(TEST_BUILD_DIR)/NoteTranscriptEditTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSearchTests.swift -o $(TEST_BUILD_DIR)/NoteSearchTests
	@$(TEST_BUILD_DIR)/NoteSearchTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSpeakerLabelsTests.swift -o $(TEST_BUILD_DIR)/NoteSpeakerLabelsTests
	@$(TEST_BUILD_DIR)/NoteSpeakerLabelsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteExportPlanTests.swift -o $(TEST_BUILD_DIR)/NoteExportPlanTests
	@$(TEST_BUILD_DIR)/NoteExportPlanTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteDeletionConfirmationTests.swift -o $(TEST_BUILD_DIR)/NoteDeletionConfirmationTests
	@$(TEST_BUILD_DIR)/NoteDeletionConfirmationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteTranscriptNoticesTests.swift -o $(TEST_BUILD_DIR)/NoteTranscriptNoticesTests
	@$(TEST_BUILD_DIR)/NoteTranscriptNoticesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteMetaTagsTests.swift -o $(TEST_BUILD_DIR)/NoteMetaTagsTests
	@$(TEST_BUILD_DIR)/NoteMetaTagsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteDetailSharedPiecesTests.swift -o $(TEST_BUILD_DIR)/NoteDetailSharedPiecesTests
	@$(TEST_BUILD_DIR)/NoteDetailSharedPiecesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSummaryNoticeTests.swift -o $(TEST_BUILD_DIR)/NoteSummaryNoticeTests
	@$(TEST_BUILD_DIR)/NoteSummaryNoticeTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteMachineStatusTests.swift -o $(TEST_BUILD_DIR)/NoteMachineStatusTests
	@$(TEST_BUILD_DIR)/NoteMachineStatusTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteListRowStateTests.swift -o $(TEST_BUILD_DIR)/NoteListRowStateTests
	@$(TEST_BUILD_DIR)/NoteListRowStateTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/QuillUserIssue.swift Sources/CalendarIntegrationModels.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/NoteTitleResolver.swift Sources/NoteListRowDisplayData.swift Tests/PipelineHistoryUserIssueTests.swift -o $(TEST_BUILD_DIR)/PipelineHistoryUserIssueTests
	@$(TEST_BUILD_DIR)/PipelineHistoryUserIssueTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteTitleHorizontalScrollFieldTests.swift -o $(TEST_BUILD_DIR)/NoteTitleHorizontalScrollFieldTests
	@$(TEST_BUILD_DIR)/NoteTitleHorizontalScrollFieldTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/LegacyNoteTitleMigration.swift Tests/LegacyNoteTitleMigrationTests.swift -o $(TEST_BUILD_DIR)/LegacyNoteTitleMigrationTests
	@$(TEST_BUILD_DIR)/LegacyNoteTitleMigrationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ManualReleaseWorkflowTests.swift -o $(TEST_BUILD_DIR)/ManualReleaseWorkflowTests
	@$(TEST_BUILD_DIR)/ManualReleaseWorkflowTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NativeWhisperBuildContractTests.swift -o $(TEST_BUILD_DIR)/NativeWhisperBuildContractTests
	@$(TEST_BUILD_DIR)/NativeWhisperBuildContractTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/LocalAIBuildContractTests.swift -o $(TEST_BUILD_DIR)/LocalAIBuildContractTests
	@$(TEST_BUILD_DIR)/LocalAIBuildContractTests
	@framework="$$(cat "$(SPARKLE_STAMP)")"; framework_parent="$$(dirname "$$framework")"; swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -F "$$framework_parent" -framework Sparkle -Xlinker -rpath -Xlinker "$$framework_parent" Sources/LocalizedStringLookup.swift Sources/LocalizedUserMessage.swift Sources/UpdateSnapshotStore.swift Sources/UpdateManager.swift Tests/UpdateManagerSafetyTests.swift -o $(TEST_BUILD_DIR)/UpdateManagerSafetyTests
	@$(TEST_BUILD_DIR)/UpdateManagerSafetyTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Tests/LocalizedStringLookupTests.swift -o $(TEST_BUILD_DIR)/LocalizedStringLookupTests
	@$(TEST_BUILD_DIR)/LocalizedStringLookupTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalizedUserMessage.swift Tests/LocalizedUserMessageTests.swift -o $(TEST_BUILD_DIR)/LocalizedUserMessageTests
	@$(TEST_BUILD_DIR)/LocalizedUserMessageTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIDiagnostics.swift Sources/QuillUserIssue.swift Tests/QuillUserIssueTests.swift -o $(TEST_BUILD_DIR)/QuillUserIssueTests
	@$(TEST_BUILD_DIR)/QuillUserIssueTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/QuillUserIssue.swift Sources/NoteBrowserRecovery.swift Tests/NoteBrowserRecoveryTests.swift -o $(TEST_BUILD_DIR)/NoteBrowserRecoveryTests
	@$(TEST_BUILD_DIR)/NoteBrowserRecoveryTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/NoteFileExport.swift Tests/NoteFileExportTests.swift -o $(TEST_BUILD_DIR)/NoteFileExportTests
	@$(TEST_BUILD_DIR)/NoteFileExportTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteFileExportUIContractTests.swift -o $(TEST_BUILD_DIR)/NoteFileExportUIContractTests
	@$(TEST_BUILD_DIR)/NoteFileExportUIContractTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/OverlayDisplayCopy.swift Tests/OverlayDisplayCopyTests.swift -o $(TEST_BUILD_DIR)/OverlayDisplayCopyTests
	@$(TEST_BUILD_DIR)/OverlayDisplayCopyTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/BuildMetadataTests.swift -o $(TEST_BUILD_DIR)/BuildMetadataTests
	@$(TEST_BUILD_DIR)/BuildMetadataTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AppNameDisplaySourceTests.swift -o $(TEST_BUILD_DIR)/AppNameDisplaySourceTests
	@$(TEST_BUILD_DIR)/AppNameDisplaySourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/StatusColorTokenSourceTests.swift -o $(TEST_BUILD_DIR)/StatusColorTokenSourceTests
	@$(TEST_BUILD_DIR)/StatusColorTokenSourceTests
	@$(TEST_BUILD_DIR)/LocalizationResourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/TranscriptionModel.swift Sources/NativeWhisperModel.swift Sources/AudioImportOptions.swift Sources/CalendarIntegrationModels.swift Sources/CalendarRefreshIntervalText.swift Sources/NoteSyncStatusText.swift Tests/SettingsLocalizationTests.swift -o $(TEST_BUILD_DIR)/SettingsLocalizationTests
	@$(TEST_BUILD_DIR)/SettingsLocalizationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ModelsSettingsUIContractTests.swift -o $(TEST_BUILD_DIR)/ModelsSettingsUIContractTests
	@$(TEST_BUILD_DIR)/ModelsSettingsUIContractTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/PromptsSettingsUIContractTests.swift -o $(TEST_BUILD_DIR)/PromptsSettingsUIContractTests
	@$(TEST_BUILD_DIR)/PromptsSettingsUIContractTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/QuillUserIssueUIContractTests.swift -o $(TEST_BUILD_DIR)/QuillUserIssueUIContractTests
	@$(TEST_BUILD_DIR)/QuillUserIssueUIContractTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/CanonicalPCM16WAVTests.swift -o $(TEST_BUILD_DIR)/CanonicalPCM16WAVTests
	@$(TEST_BUILD_DIR)/CanonicalPCM16WAVTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalASRRequestFormat.swift Sources/CloudTranscriptionChunking.swift Tests/CloudTranscriptionChunkingTests.swift -o $(TEST_BUILD_DIR)/CloudTranscriptionChunkingTests
	@$(TEST_BUILD_DIR)/CloudTranscriptionChunkingTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalASRRequestFormat.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Tests/CloudTranscriptionCoreTests.swift -o $(TEST_BUILD_DIR)/CloudTranscriptionCoreTests
	@$(TEST_BUILD_DIR)/CloudTranscriptionCoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/TranscriptionModel.swift Sources/LocalASRRequestFormat.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/CloudTranscriptionJobStore.swift Tests/CloudTranscriptionJobStoreTests.swift -o $(TEST_BUILD_DIR)/CloudTranscriptionJobStoreTests
	@$(TEST_BUILD_DIR)/CloudTranscriptionJobStoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/TranscriptionModel.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/CloudTranscriptionJobStore.swift Sources/NativeWhisperModel.swift Sources/NativeWhisperRuntime.swift Sources/AudioImportConversionService.swift Sources/NativeWhisperExecutionSnapshot.swift Sources/LocalASRRequestFormat.swift Sources/LocalAITranscriptionExecution.swift Sources/TranscriptionExecutionSnapshot.swift Tests/TranscriptionExecutionSnapshotTests.swift -o $(TEST_BUILD_DIR)/TranscriptionExecutionSnapshotTests
	@$(TEST_BUILD_DIR)/TranscriptionExecutionSnapshotTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/CalendarIntegrationModels.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/TranscriptionModel.swift Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/CloudTranscriptionJobStore.swift Sources/NoteTitleResolver.swift Sources/NoteListRowDisplayData.swift Sources/NativeWhisperModel.swift Sources/NativeWhisperRuntime.swift Sources/AudioImportConversionService.swift Sources/NativeWhisperExecutionSnapshot.swift Sources/LocalASRRequestFormat.swift Sources/LocalAITranscriptionExecution.swift Sources/TranscriptionExecutionSnapshot.swift Sources/CloudTranscriptionExecutionContext.swift Sources/CloudTranscriptionResumeIdentity.swift Sources/CloudTranscriptionHistoryCoordinator.swift Tests/CloudTranscriptionHistoryCoordinatorTests.swift -o $(TEST_BUILD_DIR)/CloudTranscriptionHistoryCoordinatorTests
	@$(TEST_BUILD_DIR)/CloudTranscriptionHistoryCoordinatorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AppStateCloudTranscriptionIntegrationSourceTests.swift -o $(TEST_BUILD_DIR)/AppStateCloudTranscriptionIntegrationSourceTests
	@$(TEST_BUILD_DIR)/AppStateCloudTranscriptionIntegrationSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AppStateCloudTranscriptionCleanupSourceTests.swift -o $(TEST_BUILD_DIR)/AppStateCloudTranscriptionCleanupSourceTests
	@$(TEST_BUILD_DIR)/AppStateCloudTranscriptionCleanupSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AppStateUserIssueLifecycleSourceTests.swift -o $(TEST_BUILD_DIR)/AppStateUserIssueLifecycleSourceTests
	@$(TEST_BUILD_DIR)/AppStateUserIssueLifecycleSourceTests
_test-recording: $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Tests/RecordingJournalFailureTests.swift -o $(TEST_BUILD_DIR)/RecordingJournalFailureTests
	@$(TEST_BUILD_DIR)/RecordingJournalFailureTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Tests/RecordingPCMJournalWriterFailureTests.swift -o $(TEST_BUILD_DIR)/RecordingPCMJournalWriterFailureTests
	@$(TEST_BUILD_DIR)/RecordingPCMJournalWriterFailureTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Tests/RecordingJournalManifestTests.swift -o $(TEST_BUILD_DIR)/RecordingJournalManifestTests
	@$(TEST_BUILD_DIR)/RecordingJournalManifestTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingMonotonicClock.swift Tests/RecordingMonotonicClockTests.swift -o $(TEST_BUILD_DIR)/RecordingMonotonicClockTests
	@$(TEST_BUILD_DIR)/RecordingMonotonicClockTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Tests/RecordingJournalRuntimeTests.swift -o $(TEST_BUILD_DIR)/RecordingJournalRuntimeTests
	@$(TEST_BUILD_DIR)/RecordingJournalRuntimeTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Tests/SegmentedRecordingJournalControllerTests.swift -o $(TEST_BUILD_DIR)/SegmentedRecordingJournalControllerTests
	@$(TEST_BUILD_DIR)/SegmentedRecordingJournalControllerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Tests/CombinedRecordingArtifactFinalizerTests.swift -o $(TEST_BUILD_DIR)/CombinedRecordingArtifactFinalizerTests
	@$(TEST_BUILD_DIR)/CombinedRecordingArtifactFinalizerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/SegmentedRecordingArtifactFinalizer.swift Tests/SegmentedRecordingArtifactFinalizerTests.swift -o $(TEST_BUILD_DIR)/SegmentedRecordingArtifactFinalizerTests
	@$(TEST_BUILD_DIR)/SegmentedRecordingArtifactFinalizerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/LocalizedStringLookup.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Tests/RecordingStorageFailureRecoveryIntegrationTests.swift -o $(TEST_BUILD_DIR)/RecordingStorageFailureRecoveryIntegrationTests
	@$(TEST_BUILD_DIR)/RecordingStorageFailureRecoveryIntegrationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Tests/CombinedRecordingNormalStopIntegrationTests.swift -o $(TEST_BUILD_DIR)/CombinedRecordingNormalStopIntegrationTests
	@$(TEST_BUILD_DIR)/CombinedRecordingNormalStopIntegrationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingPCMBufferCopy.swift Tests/RecordingPCMBufferCopyTests.swift -o $(TEST_BUILD_DIR)/RecordingPCMBufferCopyTests
	@$(TEST_BUILD_DIR)/RecordingPCMBufferCopyTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LatestValueProgressCoalescer.swift Sources/LiveTranscriptSegments.swift Tests/LiveTranscriptSegmentsTests.swift -o $(TEST_BUILD_DIR)/LiveTranscriptSegmentsTests
	@$(TEST_BUILD_DIR)/LiveTranscriptSegmentsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AudioRecorderJournalIntegrationSourceTests.swift -o $(TEST_BUILD_DIR)/AudioRecorderJournalIntegrationSourceTests
	@$(TEST_BUILD_DIR)/AudioRecorderJournalIntegrationSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Tests/RecordingJournalRecoveryExecutorTests.swift -o $(TEST_BUILD_DIR)/RecordingJournalRecoveryExecutorTests
	@$(TEST_BUILD_DIR)/RecordingJournalRecoveryExecutorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Sources/RecordingRecoveryHistory.swift Tests/RecordingRecoveryHistoryTests.swift -o $(TEST_BUILD_DIR)/RecordingRecoveryHistoryTests
	@$(TEST_BUILD_DIR)/RecordingRecoveryHistoryTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AppStateRecordingJournalIntegrationSourceTests.swift -o $(TEST_BUILD_DIR)/AppStateRecordingJournalIntegrationSourceTests
	@$(TEST_BUILD_DIR)/AppStateRecordingJournalIntegrationSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Sources/RecordingRecoveryHistory.swift Tests/CombinedRecordingStartupRecoveryIntegrationTests.swift -o $(TEST_BUILD_DIR)/CombinedRecordingStartupRecoveryIntegrationTests
	@$(TEST_BUILD_DIR)/CombinedRecordingStartupRecoveryIntegrationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) -framework AVFoundation Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/RecordingJournalStore.swift Sources/RecordingPCMJournalWriter.swift Sources/RecordingJournalSourceSink.swift Sources/SegmentedRecordingJournalController.swift Sources/RecordingArtifactFinalizer.swift Sources/AudioMixdownService.swift Sources/CombinedRecordingArtifactFinalizer.swift Sources/SegmentedRecordingArtifactFinalizer.swift Sources/InflightRecordingRecovery.swift Sources/RecordingJournalRecoveryExecutor.swift Sources/RecordingRecoveryHistory.swift Tests/SegmentedRecordingRecoveryIntegrationTests.swift -o $(TEST_BUILD_DIR)/SegmentedRecordingRecoveryIntegrationTests
	@$(TEST_BUILD_DIR)/SegmentedRecordingRecoveryIntegrationTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/RecoveredRecordingNoteBrowserSourceTests.swift -o $(TEST_BUILD_DIR)/RecoveredRecordingNoteBrowserSourceTests
	@$(TEST_BUILD_DIR)/RecoveredRecordingNoteBrowserSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteBrowserMultiSelectionSourceTests.swift -o $(TEST_BUILD_DIR)/NoteBrowserMultiSelectionSourceTests
	@$(TEST_BUILD_DIR)/NoteBrowserMultiSelectionSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/InstructionExecutionDetectorTests.swift -o $(TEST_BUILD_DIR)/InstructionExecutionDetectorTests
	@$(TEST_BUILD_DIR)/InstructionExecutionDetectorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ReleaseSDKCompatibilityTests.swift -o $(TEST_BUILD_DIR)/ReleaseSDKCompatibilityTests
	@$(TEST_BUILD_DIR)/ReleaseSDKCompatibilityTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AudioInputDevice.swift Tests/SystemAudioInputSelectionTests.swift -o $(TEST_BUILD_DIR)/SystemAudioInputSelectionTests
	@$(TEST_BUILD_DIR)/SystemAudioInputSelectionTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/SystemAudioRecorderSourceTests.swift -o $(TEST_BUILD_DIR)/SystemAudioRecorderSourceTests
	@$(TEST_BUILD_DIR)/SystemAudioRecorderSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/SystemDefaultAndSystemAudioRecorderSourceTests.swift -o $(TEST_BUILD_DIR)/SystemDefaultAndSystemAudioRecorderSourceTests
	@$(TEST_BUILD_DIR)/SystemDefaultAndSystemAudioRecorderSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/RecordingOverlayNoticeSourceTests.swift -o $(TEST_BUILD_DIR)/RecordingOverlayNoticeSourceTests
	@$(TEST_BUILD_DIR)/RecordingOverlayNoticeSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) "$(CURDIR)/Sources/AudioMixdownService.swift" "$(CURDIR)/Tests/AudioMixdownServiceTests.swift" -o $(TEST_BUILD_DIR)/AudioMixdownServiceTests
	@$(TEST_BUILD_DIR)/AudioMixdownServiceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) "$(CURDIR)/Sources/AudioImportConversionService.swift" "$(CURDIR)/Tests/AudioImportConversionServiceTests.swift" -o $(TEST_BUILD_DIR)/AudioImportConversionServiceTests
	@$(TEST_BUILD_DIR)/AudioImportConversionServiceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AudioImportFileConversionTests.swift -o $(TEST_BUILD_DIR)/AudioImportFileConversionTests
	@$(TEST_BUILD_DIR)/AudioImportFileConversionTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/AudioWaveformHeightsTests.swift -o $(TEST_BUILD_DIR)/AudioWaveformHeightsTests
	@$(TEST_BUILD_DIR)/AudioWaveformHeightsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/RecordingInputHintStateTests.swift -o $(TEST_BUILD_DIR)/RecordingInputHintStateTests
	@$(TEST_BUILD_DIR)/RecordingInputHintStateTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AudioInputDevice.swift Tests/SystemAudioAppStateRoutingTests.swift -o $(TEST_BUILD_DIR)/SystemAudioAppStateRoutingTests
	@$(TEST_BUILD_DIR)/SystemAudioAppStateRoutingTests
_test-transcription: $(SPARKLE_STAMP) $(LOCALIZATION_STAMP) $(FULL_SOURCE_TRANSCRIPTION_RUNNER) $(TEST_BUILD_DIR)/PipelineHistoryMeetingSummaryTests $(TEST_BUILD_DIR)/PipelineHistoryRecentlyDeletedStoreTests $(TEST_BUILD_DIR)/PipelineHistorySyncStoreTests $(TEST_BUILD_DIR)/PipelineHistoryStoreAudioLastUsedTests $(TEST_BUILD_DIR)/NoteSyncCoordinatorTests $(TEST_BUILD_DIR)/NoteSyncCloudRecordTests $(TEST_BUILD_DIR)/NoteSyncControllerTests $(TEST_BUILD_DIR)/NoteSyncDriveEngineTests $(TEST_BUILD_DIR)/PipelineHistoryStoreRecoveryTests $(TEST_BUILD_DIR)/HistoryArchiveTransitionTests $(TEST_BUILD_DIR)/HistoryRecoveryServiceTests $(call shared_core_lib,$(HOST_ARCH)) | $(TEST_BUILD_DIR)
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/TranscriptTextCore.swift Tests/TranscriptTextCoreTests.swift -o $(TEST_BUILD_DIR)/TranscriptTextCoreTests
	@$(TEST_BUILD_DIR)/TranscriptTextCoreTests
	@$(TEST_BUILD_DIR)/PipelineHistoryMeetingSummaryTests
	@$(TEST_BUILD_DIR)/PipelineHistoryRecentlyDeletedStoreTests
	@$(TEST_BUILD_DIR)/PipelineHistorySyncStoreTests
	@$(TEST_BUILD_DIR)/PipelineHistoryStoreAudioLastUsedTests
	@$(TEST_BUILD_DIR)/NoteSyncCoordinatorTests
	@$(TEST_BUILD_DIR)/NoteSyncCloudRecordTests
	@$(TEST_BUILD_DIR)/NoteSyncControllerTests
	@$(TEST_BUILD_DIR)/NoteSyncDriveEngineTests
	@$(TEST_BUILD_DIR)/PipelineHistoryStoreRecoveryTests
	@$(TEST_BUILD_DIR)/HistoryArchiveTransitionTests
	@$(TEST_BUILD_DIR)/HistoryRecoveryServiceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/LocalizedStringLookup.swift Sources/AppName.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Sources/TranscriptionModel.swift Sources/PipelineHistoryStore.swift Tests/PipelineHistoryCalendarMetadataTests.swift -o $(TEST_BUILD_DIR)/PipelineHistoryCalendarMetadataTests
	@$(TEST_BUILD_DIR)/PipelineHistoryCalendarMetadataTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/GoogleCalendarTokenStore.swift Sources/GoogleCalendarAccounts.swift Sources/GoogleCalendarAuthService.swift Sources/GoogleCalendarService.swift Tests/GoogleCalendarServiceTests.swift -o $(TEST_BUILD_DIR)/GoogleCalendarServiceTests
	@$(TEST_BUILD_DIR)/GoogleCalendarServiceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/GoogleCalendarTokenStore.swift Sources/GoogleCalendarAccounts.swift Sources/GoogleCalendarAuthService.swift Sources/GoogleDriveAuth.swift Tests/GoogleDriveAuthTests.swift -o $(TEST_BUILD_DIR)/GoogleDriveAuthTests
	@$(TEST_BUILD_DIR)/GoogleDriveAuthTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/CalendarIntegrationModels.swift Sources/AppNotificationManager.swift Sources/CalendarRecordingReminderScheduler.swift Tests/CalendarRecordingReminderSchedulerTests.swift -o $(TEST_BUILD_DIR)/CalendarRecordingReminderSchedulerTests
	@$(TEST_BUILD_DIR)/CalendarRecordingReminderSchedulerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionModel.swift Sources/AudioInputDevice.swift Sources/SetupFlow.swift Tests/SetupFlowTests.swift -o $(TEST_BUILD_DIR)/SetupFlowTests
	@$(TEST_BUILD_DIR)/SetupFlowTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/PermissionGuide.swift Tests/PermissionGuideTests.swift -o $(TEST_BUILD_DIR)/PermissionGuideTests
	@$(TEST_BUILD_DIR)/PermissionGuideTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/PermissionGuideSourceTests.swift -o $(TEST_BUILD_DIR)/PermissionGuideSourceTests
	@$(TEST_BUILD_DIR)/PermissionGuideSourceTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionModel.swift Tests/TranscriptionModelCacheTests.swift -o $(TEST_BUILD_DIR)/TranscriptionModelCacheTests
	@$(TEST_BUILD_DIR)/TranscriptionModelCacheTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionModel.swift Sources/AudioImportOptions.swift Tests/AudioImportOptionsTests.swift -o $(TEST_BUILD_DIR)/AudioImportOptionsTests
	@$(TEST_BUILD_DIR)/AudioImportOptionsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionModel.swift Sources/AudioImportOptions.swift Sources/AudioFileDrop.swift Tests/AudioFileDropTests.swift -o $(TEST_BUILD_DIR)/AudioFileDropTests
	@$(TEST_BUILD_DIR)/AudioFileDropTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/NativeWhisperModel.swift Tests/NativeWhisperModelTests.swift -o $(TEST_BUILD_DIR)/NativeWhisperModelTests
	@$(TEST_BUILD_DIR)/NativeWhisperModelTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Tests/AIModelCapabilitiesTests.swift -o $(TEST_BUILD_DIR)/AIModelCapabilitiesTests
	@$(TEST_BUILD_DIR)/AIModelCapabilitiesTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Tests/LocalAIModelTests.swift -o $(TEST_BUILD_DIR)/LocalAIModelTests
	@$(TEST_BUILD_DIR)/LocalAIModelTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Tests/LocalAIModelStoreTests.swift -o $(TEST_BUILD_DIR)/LocalAIModelStoreTests
	@$(TEST_BUILD_DIR)/LocalAIModelStoreTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/LocalAIInstaller.swift Tests/LocalAIInstallerTests.swift -o $(TEST_BUILD_DIR)/LocalAIInstallerTests
	@$(TEST_BUILD_DIR)/LocalAIInstallerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/SpeakerLabelRuntime.swift Sources/SpeakerLabelStore.swift Sources/SpeakerLabelController.swift Tests/SpeakerLabelControllerTests.swift -o $(TEST_BUILD_DIR)/SpeakerLabelControllerTests
	@$(TEST_BUILD_DIR)/SpeakerLabelControllerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/NoteSpeakerRunTests.swift -o $(TEST_BUILD_DIR)/NoteSpeakerRunTests
	@$(TEST_BUILD_DIR)/NoteSpeakerRunTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/SpeakerTurnNavigator.swift Sources/SpeakerTurnSelection.swift Tests/SpeakerTurnNavigatorTests.swift -o $(TEST_BUILD_DIR)/SpeakerTurnNavigatorTests
	@$(TEST_BUILD_DIR)/SpeakerTurnNavigatorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/LocalAIDiagnostics.swift Sources/LocalAIServerProcess.swift Tests/LocalAIServerProcessTests.swift -o $(TEST_BUILD_DIR)/LocalAIServerProcessTests
	@$(TEST_BUILD_DIR)/LocalAIServerProcessTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalAIDiagnostics.swift Tests/LocalAIDiagnosticsTests.swift -o $(TEST_BUILD_DIR)/LocalAIDiagnosticsTests
	@$(TEST_BUILD_DIR)/LocalAIDiagnosticsTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/QuillUserIssue.swift Sources/MeetingSummaryModels.swift Tests/AIProcessingEnvelopeTests.swift -o $(TEST_BUILD_DIR)/AIProcessingEnvelopeTests
	@$(TEST_BUILD_DIR)/AIProcessingEnvelopeTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/LocalAITokenBudgeterTests.swift -o $(TEST_BUILD_DIR)/LocalAITokenBudgeterTests
	@$(TEST_BUILD_DIR)/LocalAITokenBudgeterTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/TranscriptCleanupModeTests.swift -o $(TEST_BUILD_DIR)/TranscriptCleanupModeTests
	@$(TEST_BUILD_DIR)/TranscriptCleanupModeTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Tests/AIOutputLanguageValidatorTests.swift -o $(TEST_BUILD_DIR)/AIOutputLanguageValidatorTests
	@$(TEST_BUILD_DIR)/AIOutputLanguageValidatorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/LocalAIDiagnostics.swift Sources/LocalAIServerProcess.swift Sources/LocalAIServerManager.swift Tests/LocalAIServerManagerTests.swift -o $(TEST_BUILD_DIR)/LocalAIServerManagerTests
	@$(TEST_BUILD_DIR)/LocalAIServerManagerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/CloudTranscriptionChunking.swift Sources/CloudTranscriptionCore.swift Sources/LocalASRRequestFormat.swift Sources/LocalASRTranscriptionClient.swift Tests/LocalASRTranscriptionClientTests.swift -o $(TEST_BUILD_DIR)/LocalASRTranscriptionClientTests
	@$(TEST_BUILD_DIR)/LocalASRTranscriptionClientTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/QuillUserIssue.swift Sources/LocalAIModel.swift Sources/LocalASRRequestFormat.swift Sources/LocalAIDiagnostics.swift Sources/LocalAIServerProcess.swift Sources/LocalAIServerManager.swift Sources/AIProcessingBackend.swift Tests/AIProcessingBackendTests.swift -o $(TEST_BUILD_DIR)/AIProcessingBackendTests
	@$(TEST_BUILD_DIR)/AIProcessingBackendTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/TranscriptionLanguage.swift Sources/SpokenLanguageResolution.swift Sources/QuillUserIssue.swift Sources/NativeWhisperModel.swift Sources/NativeWhisperRuntime.swift Tests/NativeWhisperRuntimeTests.swift -o $(TEST_BUILD_DIR)/NativeWhisperRuntimeTests
	@$(TEST_BUILD_DIR)/NativeWhisperRuntimeTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/NativeWhisperModel.swift Sources/NativeWhisperInstaller.swift Tests/NativeWhisperInstallerTests.swift -o $(TEST_BUILD_DIR)/NativeWhisperInstallerTests
	@$(TEST_BUILD_DIR)/NativeWhisperInstallerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/LLMCooldownManagerTests.swift -o $(TEST_BUILD_DIR)/LLMCooldownManagerTests
	@$(TEST_BUILD_DIR)/LLMCooldownManagerTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/LLMAPITransportTests.swift -o $(TEST_BUILD_DIR)/LLMAPITransportTests
	@$(TEST_BUILD_DIR)/LLMAPITransportTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/ChatCompletionClientTests.swift -o $(TEST_BUILD_DIR)/ChatCompletionClientTests
	@$(TEST_BUILD_DIR)/ChatCompletionClientTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/MeetingSummaryCloudModelOrderTests.swift -o $(TEST_BUILD_DIR)/MeetingSummaryCloudModelOrderTests
	@$(TEST_BUILD_DIR)/MeetingSummaryCloudModelOrderTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/OverlayScreenGeometry.swift Tests/OverlayScreenGeometryTests.swift -o $(TEST_BUILD_DIR)/OverlayScreenGeometryTests
	@$(TEST_BUILD_DIR)/OverlayScreenGeometryTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/OverlayScreenGeometry.swift Sources/FixedIntrinsicHostingView.swift Sources/ShortcutCore/ShortcutModels.swift Sources/AudioInputDevice.swift Sources/LocalizedStringLookup.swift Sources/OverlayDisplayCopy.swift Sources/AccessibilityDisplayPreferences.swift Sources/RecordingOverlay.swift Sources/WaveformAmplitude.swift Tests/RecordingOverlayGeometryTests.swift -o $(TEST_BUILD_DIR)/RecordingOverlayGeometryTests
	@$(TEST_BUILD_DIR)/RecordingOverlayGeometryTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Tests/UpstreamMergeBehaviorTests.swift -o $(TEST_BUILD_DIR)/UpstreamMergeBehaviorTests
	@$(TEST_BUILD_DIR)/UpstreamMergeBehaviorTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/LocalizedStringLookup.swift Sources/OverlayDisplayCopy.swift Sources/OverlayScreenGeometry.swift Sources/FixedIntrinsicHostingView.swift Sources/ShortcutCore/ShortcutModels.swift Sources/AudioInputDevice.swift Sources/AccessibilityDisplayPreferences.swift Sources/RecordingOverlay.swift Sources/WaveformAmplitude.swift Sources/CalendarIntegrationModels.swift Sources/AppNotificationManager.swift Sources/CalendarRecordingReminderScheduler.swift Sources/AppName.swift Sources/MeetingReminderOverlay.swift Tests/MeetingReminderOverlayGeometryTests.swift -o $(TEST_BUILD_DIR)/MeetingReminderOverlayGeometryTests
	@$(TEST_BUILD_DIR)/MeetingReminderOverlayGeometryTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/AppBuild.swift Tests/AppBuildTests.swift -o $(TEST_BUILD_DIR)/AppBuildTests
	@$(TEST_BUILD_DIR)/AppBuildTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/DevelopmentModelSharing.swift Tests/DevelopmentModelSharingTests.swift -o $(TEST_BUILD_DIR)/DevelopmentModelSharingTests
	@$(TEST_BUILD_DIR)/DevelopmentModelSharingTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/CriticalDictationActivityState.swift Tests/CriticalDictationActivityStateTests.swift -o $(TEST_BUILD_DIR)/CriticalDictationActivityStateTests
	@$(TEST_BUILD_DIR)/CriticalDictationActivityStateTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/RecordingJournalFailure.swift Sources/RecoveredRecordingContext.swift Sources/LocalizedStringLookup.swift Sources/RecoveredRecordingMode.swift Sources/RecordingJournalModels.swift Sources/CalendarIntegrationModels.swift Sources/QuillUserIssue.swift $(PIPELINE_HISTORY_LANGUAGE_SOURCES) Sources/PipelineHistoryItem.swift Tests/TranscriptionRecoveryPlaceholderTests.swift -o $(TEST_BUILD_DIR)/TranscriptionRecoveryPlaceholderTests
	@$(TEST_BUILD_DIR)/TranscriptionRecoveryPlaceholderTests
	@swiftc -parse-as-library $(call shared_core_flags,$(HOST_ARCH)) $(STANDALONE_TEST_TARGET) Sources/MCPLocalAccessPolicy.swift Tests/MCPLocalAccessPolicyTests.swift -o $(TEST_BUILD_DIR)/MCPLocalAccessPolicyTests
	@$(TEST_BUILD_DIR)/MCPLocalAccessPolicyTests
	@$(wait_for_full_source_test_lock); \
		start="$$(date +%s)"; status=0; \
		lockf -k "$(FULL_SOURCE_TEST_LOCK)" $(FULL_SOURCE_TRANSCRIPTION_RUNNER) || status=$$?; \
		end="$$(date +%s)"; \
		printf '[timing] group=full-source-transcription seconds=%s status=%s\n' "$$((end - start))" "$$status"; \
		exit "$$status"

# The full-source runners read and write UserDefaults, which go through the
# user's cfprefsd (the app-state runner's isolated home doesn't change that),
# so two runs at once (from two worktrees) read each other's settings (#676).
# Each runner holds a kernel file lock (lockf) while it runs, so concurrent
# runs take turns; the lock is released when the runner exits, however it
# exits. Every lockf on the file passes -k: without it lockf removes the file
# on exit, and the next run would lock a new file while another holds the old.
# The wait isn't timed: a hung runner in another worktree holds the lock until
# it is stopped.
FULL_SOURCE_TEST_LOCK = /tmp/quill-full-source-tests-$(shell id -u).lock
wait_for_full_source_test_lock = lockf -k -s -t 0 "$(FULL_SOURCE_TEST_LOCK)" true \
		|| { [ $$? -ne 75 ] || echo "Waiting for another worktree's full-source tests (they share UserDefaults)..."; }

# Separate shard so CI compiles the two full-source runners on parallel runners.
_test-app-state: $(SPARKLE_STAMP) $(LOCALIZATION_STAMP) $(FULL_SOURCE_APP_STATE_RUNNER) | $(TEST_BUILD_DIR)
	@$(wait_for_full_source_test_lock); \
		start="$$(date +%s)"; status=0; \
		isolated_home="$$(mktemp -d /tmp/quill-app-state-tests.XXXXXX)"; \
		test -n "$$isolated_home" || exit 1; \
		trap 'rm -rf "$$isolated_home"' EXIT; \
		mkdir -p "$$isolated_home/tmp"; \
		CFFIXED_USER_HOME="$$isolated_home" TMPDIR="$$isolated_home/tmp" lockf -k "$(FULL_SOURCE_TEST_LOCK)" $(FULL_SOURCE_APP_STATE_RUNNER) || status=$$?; \
		end="$$(date +%s)"; \
		printf '[timing] group=full-source-app-state seconds=%s status=%s\n' "$$((end - start))" "$$status"; \
		exit "$$status"
