import Foundation

@main
struct BuildMetadataTests {
    static func main() throws {
        try testMakefileStampsLocalBuildMetadata()
        try testMakefilePrintsVersionMetadata()
        try testBuildSettingsTrackCodesignIdentity()
        try testGroupedTestArchitectureRespectsBuildOverride()
        try testAppStateRunnerRequiresIsolatedHome()
        try testFullSourceRunnersTakeTurns()
        try testMakefileSeparatesDevRunFromInstallBuild()
        try testMakefileCopiesSelectedIconToBundleIconName()
        try testInfoPlistLaunchesAsRegularApp()
        try testMakefileBundlesLocalizationResources()
        try testMakefileBuildsAppBundleForLocalizationValidation()
        try testTranscriptionShardBuildsLocalizationResources()
        try testAppStateRunnerHasItsOwnShard()
        try testTestsWorkflowRunsRequiredChecksInParallel()
        try testMakefileExposesRepositoryValidationTargets()
        try testTestsWorkflowRequiresRepositoryValidation()
        try testReleaseWorkflowsPinActionsAndScopeGitCredentials()
        try testRepositoryMaintenanceFilesAreQuillSpecific()
        try testMakefileStripsExtendedAttributesDuringCodesignStaging()
        try testMakefileStripsExtendedAttributesDuringDmgStaging()
        try testMakefileCreatesDmgWithoutFinderMetadata()
        try testSparkleEntitlementsAllowFrameworkLoading()
        try testProvisioningProfileAddsICloudOnlyWhenGiven()
        try testSparkleMetadataAndBuildIntegration()
        try testSparkleAppcastGeneratorValidatesSigningKey()
        try testReleaseWorkflowsPassBuildMetadataToMake()
        try testStableReleaseWorkflowsEnforceMonotonicUpdates()
        try testNotarizedReleaseWorkflowIsManualByDefault()
        try testNotarizedReleaseWorkflowUsesAPIKeyAndStaplesApp()
        try testSettingsSeparatesVersionBuildAndReleaseTag()
        print("BuildMetadataTests passed")
    }

    private static func testMakefileStampsLocalBuildMetadata() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)
        let versionFile = try String(contentsOfFile: "version.mk", encoding: .utf8)

        let versionMetadata = parseVersionMetadata(versionFile)
        assertMatches(versionMetadata["APP_VERSION"], #"^\d+\.\d+\.\d+$"#)
        assertMatches(versionMetadata["BUILD_NUMBER"], #"^[1-9]\d*$"#)
        assertMatches(versionMetadata["BUILD_TAG"], #"^v\d+\.\d+\.\d+$"#)
        assertContains(makefile, "-include version.mk")
        assertContains(makefile, "APP_VERSION ?= $(patsubst v%,%,$(if $(GIT_RELEASE_TAG),$(GIT_RELEASE_TAG),v0.0.1))")
        assertContains(makefile, "BUILD_NUMBER ?= 1")
        assertDoesNotContain(makefile, "GIT_COMMIT_COUNT := $(shell git rev-list --count HEAD")
        assertDoesNotContain(makefile, "BUILD_NUMBER ?= $(if $(GIT_COMMIT_COUNT),$(GIT_COMMIT_COUNT),1)")
        assertContains(makefile, "GIT_SHORT_SHA := $(shell git rev-parse --short HEAD")
        assertContains(makefile, "BUILD_TAG ?= $(if $(GIT_SHORT_SHA),local-$(GIT_SHORT_SHA),local-unknown)")
        assertContains(makefile, "$(APP_VERSION)")
        assertContains(makefile, "$(BUILD_NUMBER)")
        assertContains(makefile, "$(BUILD_TAG)")
        assertContains(makefile, "$(APP_VERSION)\" \"$(BUILD_NUMBER)\" \"$(BUILD_TAG)")
        assertContains(makefile, "plutil -replace CFBundleShortVersionString -string \"$(APP_VERSION)\" \"$(CONTENTS)/Info.plist\"")
        assertContains(makefile, "plutil -replace CFBundleVersion -string \"$(BUILD_NUMBER)\" \"$(CONTENTS)/Info.plist\"")
        assertContains(makefile, "plutil -replace QuillBuildTag -string \"$(BUILD_TAG)\" \"$(CONTENTS)/Info.plist\"")
    }

    private static func testMakefilePrintsVersionMetadata() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        for target in [
            "check-test-wiring", "test", "test-core", "test-recording", "test-transcription",
            "test-app-state", "localization-bundle-test", "native-whisper-helper-test", "print-version-metadata"
        ] {
            assertContains(makefile, "\n\(target):")
        }
        assertContains(makefile, "TEST_BUILD_DIR = $(BUILD_DIR)/tests")
        // A source removed from or moved between shared modules rebuilds them (#812):
        // every module's library depends on the stamp of every module's sources.
        assertContains(makefile, "@printf '%s\\n' $(SHARED_CORE_SOURCE_LIST) > \"$@.tmp\"")
        let moduleNames = makefile.components(separatedBy: "\n")
            .first { $0.hasPrefix("SHARED_CORE_MODULES = ") }!
            .dropFirst("SHARED_CORE_MODULES = ".count)
            .split(separator: " ")
        let libraryRules = makefile.components(separatedBy: "\n")
            .filter { $0.hasPrefix("$(SHARED_CORE_BUILD_DIR)/%/lib") }
        precondition(libraryRules.count == moduleNames.count, "one library rule per shared module")
        for rule in libraryRules {
            precondition(rule.hasSuffix(" $(SHARED_CORE_SOURCES_STAMP)"), "\(rule) depends on the source list")
        }
        let sourceList = makefile.components(separatedBy: "\n")
            .first { $0.hasPrefix("SHARED_CORE_SOURCE_LIST = ") }!
        for rule in libraryRules {
            let variable = rule.components(separatedBy: ": ")[1].split(separator: " ")[0]
            precondition(sourceList.contains(variable), "\(variable) is in the source list")
        }
        // Building another ARCH in the same BUILD_DIR rewrites the settings stamp,
        // so the app is rebuilt for it instead of keeping the old binary (#901).
        assertContains(makefile, "%s\\n' \"$(ARCH)\" \"$(APP_NAME)\" \"$(BUNDLE_ID)\"")
        // Changed settings also remove the app binary, so the rebuild never rests on
        // the stamp being newer within the same second, and the app rule reads the stamp.
        assertContains(makefile, "\t\trm -f \"$(APP_EXECUTABLE)\"; \\\n\t\tmv \"$@.tmp\" \"$@\"; \\\n\telse rm \"$@.tmp\"; fi")
        let appRule = makefile.components(separatedBy: "\n").first { $0.hasPrefix("$(APP_EXECUTABLE_TARGET): ") }!
        precondition(appRule.contains(" $(BUILD_SETTINGS) "), "the app rule depends on the settings stamp")
        // A file removed from Sources/ (or moved into Packages/) rebuilds the app and
        // the two full-source runners (#828): they depend on a stamp of the app's
        // source list, rewritten only when the list changes.
        assertContains(makefile, "APP_SOURCES_STAMP = $(BUILD_DIR)/.app-sources")
        assertContains(makefile, "\t@printf '%s\\n' $(SOURCES) > \"$@.tmp\"")
        // A changed list also removes the binaries built from it, so a rebuild
        // never rests on the stamp being newer within the same second.
        assertContains(makefile, "rm -f \"$(APP_EXECUTABLE)\" \"$(FULL_SOURCE_TRANSCRIPTION_RUNNER)\" \"$(FULL_SOURCE_APP_STATE_RUNNER)\"")
        // Every rule built from the whole of Sources/ depends on the stamp.
        let wholeSourceRules = makefile.components(separatedBy: "\n").filter { line in
            guard let colon = line.range(of: ": "), !line.hasPrefix("\t"), !line.hasPrefix("#") else { return false }
            let prerequisites = line[colon.upperBound...]
            return prerequisites.contains("$(SOURCES) ") || prerequisites.contains(",$(SOURCES))")
        }
        precondition(wholeSourceRules.count >= 3, "the app and both full-source runners are found")
        for rule in wholeSourceRules {
            precondition(rule.contains(" $(APP_SOURCES_STAMP) "), "\(rule.prefix(60)) depends on the app's source list")
        }
        // The two full-source runners build for TEST_ARCH, so a changed ARCH in the
        // same build folder removes and rebuilds them (#906).
        assertContains(makefile, "FULL_SOURCE_RUNNER_ARCH_STAMP = $(TEST_BUILD_DIR)/.full-source-runner-arch")
        let archStampRule = makefile.components(separatedBy: "\n\n").first { $0.hasPrefix("$(FULL_SOURCE_RUNNER_ARCH_STAMP): FORCE\n") }
        precondition(archStampRule != nil, "the runner architecture stamp is rewritten on every run")
        assertContains(archStampRule!, "\t@printf '%s\\n' \"$(TEST_ARCH)\" > \"$@.tmp\"")
        assertContains(archStampRule!, "\t\trm -f \"$(FULL_SOURCE_TRANSCRIPTION_RUNNER)\" \"$(FULL_SOURCE_APP_STATE_RUNNER)\"; \\\n\t\tmv \"$@.tmp\" \"$@\"; \\\n\telse rm \"$@.tmp\"; fi")
        // The wiring check counts only lines that run a runner, not the stamps' removals.
        assertContains(makefile, "grep -Fv 'swiftc ' | grep -Fv 'rm -f ' | wc -l")
        for runner in ["$(FULL_SOURCE_TRANSCRIPTION_RUNNER): ", "$(FULL_SOURCE_APP_STATE_RUNNER): "] {
            let rule = makefile.components(separatedBy: "\n").first { $0.hasPrefix(runner) }!
            precondition(rule.contains(" $(FULL_SOURCE_RUNNER_ARCH_STAMP) "), "\(runner)depends on the runner architecture stamp")
        }
        // The localization tests read the strings from the build folder in use (#823).
        assertContains(makefile, "export QUILL_LOCALIZATION_DIR = $(if $(filter /%,$(LOCALIZATION_BUILD_DIR)),$(LOCALIZATION_BUILD_DIR),$(CURDIR)/$(LOCALIZATION_BUILD_DIR))")
        assertContains(makefile, "print-app-version:")
        assertContains(makefile, "print-build-number:")
        assertContains(makefile, "print-build-tag:")
        assertContains(makefile, "print-version-metadata:")
        assertContains(makefile, "@printf '%s\\n' \"$(APP_VERSION)\"")
        assertContains(makefile, "@printf '%s\\n' \"$(BUILD_NUMBER)\"")
        assertContains(makefile, "@printf '%s\\n' \"$(BUILD_TAG)\"")
        assertContains(makefile, "app_version=%s\\nbuild_number=%s\\nbuild_tag=%s\\n")
        assertContains(makefile, "\"$(APP_VERSION)\" \"$(BUILD_NUMBER)\" \"$(BUILD_TAG)\"")
    }

    private static func testBuildSettingsTrackCodesignIdentity() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        // Resolve one valid Developer ID by hash: a partial name is
        // ambiguous while an old and a renewed certificate both exist.
        assertContains(makefile, "ifeq ($(origin CODESIGN_IDENTITY),undefined)")
        assertContains(makefile, #"CODESIGN_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application: / { print $$2; exit }')"#)
        assertDoesNotContain(makefile, "CODESIGN_IDENTITY ?= Quill")
        assertDoesNotContain(makefile, "CODESIGN_IDENTITY ?= Developer ID Application")
        assertContains(makefile, "$(CODESIGN_IDENTITY)")
        assertContains(makefile, "$(BUILD_TAG)\" \"$(GOOGLE_CALENDAR_OAUTH_CLIENT_ID)\" \"$(GOOGLE_CALENDAR_OAUTH_CLIENT_SECRET)\" \"$(CODESIGN_IDENTITY)")
    }

    private static func testGroupedTestArchitectureRespectsBuildOverride() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "TEST_ARCH = $(if $(filter universal,$(ARCH)),$(shell uname -m),$(ARCH))")
        assertContains(makefile, "-target $(TEST_ARCH)-apple-macosx13.0")
        assertDoesNotContain(makefile, "-target $(shell uname -m)-apple-macosx13.0")
    }

    private static func testAppStateRunnerRequiresIsolatedHome() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "test -n \"$$isolated_home\" || exit 1")
    }

    /// Concurrent runs from two worktrees take turns on the full-source
    /// runners (#676). A lockf without -k removes the file, which lets the
    /// next run lock a new file while another run holds the old one.
    private static func testFullSourceRunnersTakeTurns() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "lockf -k \"$(FULL_SOURCE_TEST_LOCK)\" $(FULL_SOURCE_APP_STATE_RUNNER)")
        assertContains(makefile, "lockf -k \"$(FULL_SOURCE_TEST_LOCK)\" $(FULL_SOURCE_TRANSCRIPTION_RUNNER)")
        let lockLines = makefile.split(separator: "\n").filter { $0.contains("lockf ") && !$0.hasPrefix("#") }
        precondition(lockLines.count >= 3, "Expected the wait probe and both runners to use lockf")
        for line in lockLines {
            precondition(line.contains("lockf -k "), "Every lockf on the test lock must keep the file: \(line)")
        }
    }

    private static func testMakefileSeparatesDevRunFromInstallBuild() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "APP_NAME ?= Quill")
        assertContains(makefile, "BUNDLE_ID ?= com.woosublee.quill")
        assertContains(makefile, "DEV_APP_NAME ?= Quill Dev")
        assertContains(makefile, "DEV_BUNDLE_ID ?= com.woosublee.quill.dev")
        assertContains(makefile, "run:\n\t$(MAKE) all APP_NAME=\"$(DEV_APP_NAME)\" BUNDLE_ID=\"$(DEV_BUNDLE_ID)\"")
        assertContains(makefile, "\topen \"$(BUILD_DIR)/$(DEV_APP_NAME).app\"")
        assertContains(makefile, "install: all\n\t@mkdir -p \"/Applications/$(APP_NAME).app\"")
    }

    private static func testMakefileCopiesSelectedIconToBundleIconName() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)
        let infoPlist = try String(contentsOfFile: "Info.plist", encoding: .utf8)

        assertContains(infoPlist, "<key>CFBundleIconFile</key>\n    <string>AppIcon</string>")
        assertContains(makefile, "ICON_ICNS = Resources/AppIcon-Dev.icns")
        assertContains(makefile, "@cp $(ICON_ICNS) \"$(RESOURCES)/AppIcon.icns\"")
    }

    /// Quill keeps its Dock icon (#524), so macOS must launch it as a
    /// regular app for the Dock icon to bounce while it starts (#881).
    private static func testInfoPlistLaunchesAsRegularApp() throws {
        let infoPlist = try String(contentsOfFile: "Info.plist", encoding: .utf8)

        assertDoesNotContain(infoPlist, "<key>LSUIElement</key>")
        assertDoesNotContain(infoPlist, "<key>LSBackgroundOnly</key>")
    }

    private static func testMakefileBundlesLocalizationResources() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "LOCALIZATION_CATALOG = Resources/Localization/Localizable.xcstrings")
        assertContains(makefile, "xcrun xcstringstool compile")
        assertContains(makefile, "-l en -l ko")
        assertContains(makefile, "$(RESOURCES)/en.lproj")
        assertContains(makefile, "$(RESOURCES)/ko.lproj")
    }

    private static func testMakefileBuildsAppBundleForLocalizationValidation() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(
            makefile,
            "localization-bundle-test: $(TEST_BUILD_DIR)/LocalizationResourceTests $(APP_EXECUTABLE_TARGET)"
        )
        assertContains(makefile, #"$(TEST_BUILD_DIR)/LocalizationResourceTests --bundle "$(APP_BUNDLE)""#)
        assertDoesNotContain(makefile, "/tmp/LocalizationResourceTests")
        assertDoesNotContain(makefile, "Quill Localization Test.app")
        assertDoesNotContain(makefile, "PlaceholderFixtures.strings")
    }

    private static func testTranscriptionShardBuildsLocalizationResources() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(
            makefile,
            "_test-transcription: $(SPARKLE_STAMP) $(LOCALIZATION_STAMP)"
        )
    }

    // #357: the app-state full-source runner has its own shard, so CI compiles
    // the two full-source runners on separate runners in parallel.
    private static func testAppStateRunnerHasItsOwnShard() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(
            makefile,
            "_test-app-state: $(SPARKLE_STAMP) $(LOCALIZATION_STAMP) $(FULL_SOURCE_APP_STATE_RUNNER)"
        )
        assertContains(makefile, "test-app-state: check-test-wiring\n\t@$(call RUN_TIMED_TARGET,_test-app-state,app-state)")
        assertContains(makefile, "\t@$(call RUN_TIMED_TARGET,_test-app-state,app-state)\n\n_test-core:")
        assertContains(makefile, "_test-core _test-recording _test-transcription _test-app-state test-local-ai-integration")
        let transcriptionLines = makefile
            .components(separatedBy: "\n")
            .filter { $0.hasPrefix("_test-transcription:") }
        precondition(transcriptionLines.count == 1, "expected one _test-transcription rule")
        // The transcription shard must not also build the app-state runner.
        assertDoesNotContain(transcriptionLines[0], "$(FULL_SOURCE_APP_STATE_RUNNER)")
    }

    private static func testTestsWorkflowRunsRequiredChecksInParallel() throws {
        let workflow = try String(contentsOfFile: ".github/workflows/tests.yml", encoding: .utf8)

        for target in ["test-core", "test-recording", "test-transcription", "test-app-state"] {
            assertContains(workflow, "target: \(target)")
        }
        assertContains(workflow, "fail-fast: false")
        assertContains(workflow, "make localization-bundle-test CODESIGN_IDENTITY=-")
        assertContains(workflow, "timeout-minutes: 25")
        assertContains(workflow, "tests:\n    name: Tests")
        assertContains(workflow, "if: ${{ always() }}")
        assertContains(workflow, "TEST_SHARDS_RESULT: ${{ needs.test-shards.result }}")
        assertContains(workflow, "LOCALIZATION_RESULT: ${{ needs.localization.result }}")
        assertContains(workflow, "VALIDATION_RESULT: ${{ needs.repository-validation.result }}")
    }

    private static func testMakefileExposesRepositoryValidationTargets() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "\nvalidate:")
        assertContains(makefile, "\ncheck: validate test")
    }

    private static func testTestsWorkflowRequiresRepositoryValidation() throws {
        let workflow = try String(contentsOfFile: ".github/workflows/tests.yml", encoding: .utf8)

        assertContains(workflow, "repository-validation:")
        assertContains(workflow, "run: make validate")
        assertContains(workflow, "git diff --check")
        assertContains(workflow, "      - repository-validation")
        assertContains(workflow, "VALIDATION_RESULT: ${{ needs.repository-validation.result }}")
        assertContains(workflow, "test \"$VALIDATION_RESULT\" = \"success\"")
        assertDoesNotContain(workflow, "make check")
    }

    private static func testReleaseWorkflowsPinActionsAndScopeGitCredentials() throws {
        let releaseWorkflowPaths = [
            ".github/workflows/dev-release.yml",
            ".github/workflows/manual-release.yml",
            ".github/workflows/release.yml",
            ".github/workflows/self-signed-release.yml",
        ]
        let workflowPaths = releaseWorkflowPaths + [".github/workflows/tests.yml"]

        for path in workflowPaths {
            let workflow = try String(contentsOfFile: path, encoding: .utf8)
            let checkoutCount = workflow.components(separatedBy: "actions/checkout@").count - 1
            let credentialOptOutCount = workflow.components(
                separatedBy: "persist-credentials: false"
            ).count - 1

            precondition(checkoutCount > 0, "Expected checkout action in \(path)")
            precondition(
                checkoutCount == credentialOptOutCount,
                "Every checkout in \(path) must disable persisted credentials"
            )

            for line in workflow.split(separator: "\n") {
                guard let usesRange = line.range(of: "uses: ") else { continue }
                let action = line[usesRange.upperBound...].split(separator: " ", maxSplits: 1)[0]
                guard let atIndex = action.lastIndex(of: "@") else {
                    preconditionFailure("Expected pinned action reference in \(path): \(action)")
                }
                let revision = String(action[action.index(after: atIndex)...])
                assertMatches(revision, "^[0-9a-f]{40}$")
            }
        }

        for path in releaseWorkflowPaths {
            let workflow = try String(contentsOfFile: path, encoding: .utf8)
            assertContains(workflow, "softprops/action-gh-release@")
            assertDoesNotContain(workflow, "Install build tools")
            assertDoesNotContain(workflow, "brew install create-dmg fileicon")
            assertDoesNotContain(workflow, "aws/tap")
        }

        for path in [
            ".github/workflows/dev-release.yml",
            ".github/workflows/release.yml",
            ".github/workflows/self-signed-release.yml",
        ] {
            let workflow = try String(contentsOfFile: path, encoding: .utf8)
            assertContains(workflow, "GITHUB_TOKEN: ${{ github.token }}")
            assertContains(workflow, "AUTHORIZATION: basic $AUTHORIZATION")
            assertContains(workflow, "http.https://github.com/.extraheader")
            assertContains(workflow, "--unset-all http.https://github.com/.extraheader")
        }
    }

    private static func testRepositoryMaintenanceFilesAreQuillSpecific() throws {
        let agents = try String(contentsOfFile: "AGENTS.md", encoding: .utf8)
        let bug = try String(contentsOfFile: ".github/ISSUE_TEMPLATE/bug.yml", encoding: .utf8)
        let feature = try String(contentsOfFile: ".github/ISSUE_TEMPLATE/feature.yml", encoding: .utf8)
        let config = try String(contentsOfFile: ".github/ISSUE_TEMPLATE/config.yml", encoding: .utf8)
        let dependabot = try String(contentsOfFile: ".github/dependabot.yml", encoding: .utf8)
        let pullRequest = try String(contentsOfFile: ".github/pull_request_template.md", encoding: .utf8)

        for content in [agents, bug, feature, pullRequest] {
            assertContains(content, "Quill")
            assertDoesNotContain(content, "FreeFlow")
            assertDoesNotContain(content, "zachlatta/freeflow")
        }
        assertContains(agents, "self-signed-release.yml")
        assertContains(agents, "The current official update path is `.github/workflows/release.yml`")
        assertContains(agents, "are retired and must not be dispatched for stable releases")

        let retiredWorkflow = try String(contentsOfFile: ".github/workflows/self-signed-release.yml", encoding: .utf8)
        assertContains(retiredWorkflow, "name: Self-signed Release (retired)")
        assertAppearsInOrder(retiredWorkflow, ["steps:", "Refuse retired workflow", "exit 1", "actions/checkout@"])
        assertContains(agents, "Google Calendar OAuth")
        assertContains(agents, "appcast.xml")
        assertContains(config, "blank_issues_enabled: true")
        assertDoesNotContain(config, "discussions")
        assertContains(dependabot, "timezone: Asia/Seoul")
        assertContains(pullRequest, "`make check`")
        precondition(!FileManager.default.fileExists(atPath: ".github/workflows/check.yml"))
    }

    private static func testMakefileStripsExtendedAttributesDuringCodesignStaging() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "@ditto --norsrc --noextattr \"$(APP_BUNDLE)\" \"$(BUILD_DIR)/codesign-staging/$(APP_NAME).app\"")
        assertContains(makefile, "@ditto --norsrc --noextattr \"$(BUILD_DIR)/codesign-staging/$(APP_NAME).app\" \"$(APP_BUNDLE)\"\n\t@xattr -cr \"$(APP_BUNDLE)\"")
    }

    private static func testMakefileStripsExtendedAttributesDuringDmgStaging() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "xattr -cr \"$(APP_BUNDLE)\"")
        assertContains(makefile, "ditto --norsrc --noextattr \"$(APP_BUNDLE)\" \"$$mount_dir/$(APP_NAME).app\"")
        assertContains(makefile, "xattr -cr \"$$mount_dir/$(APP_NAME).app\"")
        assertDoesNotContain(makefile, "@cp -R \"$(APP_BUNDLE)\" $(BUILD_DIR)/dmg-staging/")
    }

    private static func testMakefileCreatesDmgWithoutFinderMetadata() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(makefile, "dmg_size_mb=$$(($$(du -sm \"$(APP_BUNDLE)\" | cut -f1) + 64))")
        assertContains(makefile, "hdiutil create -size \"$${dmg_size_mb}m\" -fs HFS+ -volname \"$(APP_NAME)\"")
        assertContains(makefile, "trap 'hdiutil detach \"$$mount_dir\" >/dev/null 2>&1 || true; rm -f \"$$rw_dmg\"; rm -rf \"$$mount_dir\"' EXIT")
        assertContains(makefile, "ditto --norsrc --noextattr \"$(APP_BUNDLE)\" \"$$mount_dir/$(APP_NAME).app\"")
        assertContains(makefile, "ln -s /Applications \"$$mount_dir/Applications\"")
        assertContains(makefile, "xattr -cr \"$$mount_dir/$(APP_NAME).app\"")
        assertContains(makefile, "codesign --verify --deep --strict --verbose=2 \"$$mount_dir/$(APP_NAME).app\"")
        assertContains(makefile, "hdiutil convert \"$$rw_dmg\" -format UDZO -o \"$(BUILD_DIR)/$(APP_NAME).dmg\"")
        assertDoesNotContain(makefile, "create-dmg")
        assertDoesNotContain(makefile, "fileicon set")
        assertDoesNotContain(makefile, "hdiutil create -srcfolder")
        assertDoesNotContain(makefile, "-size 120m")
    }

    private static func testSparkleEntitlementsAllowFrameworkLoading() throws {
        let entitlements = try String(contentsOfFile: "Quill.entitlements", encoding: .utf8)

        assertContains(entitlements, "<key>com.apple.security.device.audio-input</key>")
        assertContains(entitlements, "<key>com.apple.security.cs.disable-library-validation</key>")
        assertContains(entitlements, "<key>com.apple.security.personal-information.calendars</key>")
        let info = try String(contentsOfFile: "Info.plist", encoding: .utf8)
        assertContains(info, "<key>NSCalendarsFullAccessUsageDescription</key>")
        assertContains(info, "<key>NSCalendarsUsageDescription</key>")
    }

    private static func testProvisioningProfileAddsICloudOnlyWhenGiven() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)
        let entitlements = try String(contentsOfFile: "Quill.entitlements", encoding: .utf8)

        // Without a profile the app signs with today's entitlements: a
        // restricted iCloud entitlement without a profile stops launch.
        assertContains(makefile, "PROVISIONING_PROFILE ?=\n")
        assertContains(makefile, "SIGNING_ENTITLEMENTS = $(if $(PROVISIONING_PROFILE),$(BUILD_DIR)/signing.entitlements,Quill.entitlements)")
        assertContains(makefile, "--entitlements \"$(SIGNING_ENTITLEMENTS)\"")
        assertDoesNotContain(makefile, "--entitlements Quill.entitlements")
        assertDoesNotContain(entitlements, "icloud")
        assertContains(makefile, "rm -f \"$$staged_profile\"")
        assertContains(makefile, "cp \"$(PROVISIONING_PROFILE)\" \"$$staged_profile\" || exit 1")
        // A rejected profile stops the build instead of signing with an
        // entitlements file left by an earlier build.
        assertContains(makefile, "rm -f \"$(SIGNING_ENTITLEMENTS)\"")
        assertContains(makefile, "\"$(CODESIGN_IDENTITY)\" Quill.entitlements \"$(SIGNING_ENTITLEMENTS)\" || exit 1")
        assertContains(makefile, "\"$(PROVISIONING_PROFILE)\" \"$(ICLOUD_CONTAINER)\" \"$(ICLOUD_ENVIRONMENT)\" > \"$@.tmp\"")

        // Releases use Production; only Quill Dev uses Development, with
        // the development profile and the identity that profile lists.
        assertContains(makefile, "ICLOUD_ENVIRONMENT ?= Production")
        assertContains(makefile, "ICLOUD_CONTAINER ?= iCloud.com.woosublee.quill")
        assertContains(makefile, "$(if $(DEV_PROVISIONING_PROFILE), PROVISIONING_PROFILE=\"$(DEV_PROVISIONING_PROFILE)\" ICLOUD_ENVIRONMENT=Development CODESIGN_IDENTITY=\"$(DEV_CODESIGN_IDENTITY)\")")
        assertContains(makefile, "\t@bash Tests/ProvisioningSigningTests.sh")
        assertContains(makefile, "\t@bash Tests/NotarizeScriptTests.sh")
    }

    private static func testSparkleMetadataAndBuildIntegration() throws {
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)
        let infoPlist = try String(contentsOfFile: "Info.plist", encoding: .utf8)
        let package = try String(contentsOfFile: "Package.swift", encoding: .utf8)

        assertContains(package, #".package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.2")"#)
        assertContains(package, #".product(name: "Sparkle", package: "Sparkle")"#)
        assertContains(infoPlist, "<key>SUFeedURL</key>")
        assertContains(infoPlist, "https://github.com/woosublee/quill/releases/latest/download/appcast.xml")
        assertContains(infoPlist, "<key>SUPublicEDKey</key>")
        assertContains(infoPlist, "CnlcVsnQ8m/2VyZD7xL4ovP/ukAJtDJY19aVlfOSoOg=")
        assertContains(infoPlist, "<key>SUEnableAutomaticChecks</key>")
        assertContains(infoPlist, "<key>SUAutomaticallyUpdate</key>")
        assertContains(infoPlist, "<key>SUScheduledCheckInterval</key>")
        assertContains(infoPlist, "<integer>86400</integer>")
        assertDoesNotContain(infoPlist, "<key>SUUpdateCheckInterval</key>")

        assertContains(makefile, "SPARKLE_VERSION ?= 2.9.2")
        assertContains(makefile, "swift build --product SparkleResolver")
        assertContains(makefile, "Sparkle.framework")
        assertContains(makefile, "-framework Sparkle")
        assertContains(makefile, "@executable_path/../Frameworks")
        assertContains(makefile, "Contents/Frameworks")
        assertContains(makefile, "Versions/Current/XPCServices")
        assertContains(makefile, "Versions/Current/Updater.app")
        assertContains(makefile, "Versions/Current/Autoupdate")
    }

    private static func testSparkleAppcastGeneratorValidatesSigningKey() throws {
        let generator = try String(contentsOfFile: "scripts/generate-sparkle-appcast.sh", encoding: .utf8)

        assertContains(generator, "validate-sparkle-key.swift")
        assertContains(generator, "SUPublicEDKey")
        assertContains(generator, "--verify --ed-key-file -")
        assertContains(generator, #"printf '%s\n' "$private_key" |"#)
    }

    private static func testReleaseWorkflowsPassBuildMetadataToMake() throws {
        let manualReleaseWorkflow = try String(contentsOfFile: ".github/workflows/manual-release.yml", encoding: .utf8)
        let releaseWorkflow = try String(contentsOfFile: ".github/workflows/release.yml", encoding: .utf8)
        let devReleaseWorkflow = try String(contentsOfFile: ".github/workflows/dev-release.yml", encoding: .utf8)

        assertContains(manualReleaseWorkflow, "APP_VERSION=\"$(make -s print-app-version)\"")
        assertContains(manualReleaseWorkflow, "BUILD_NUMBER=\"$(make -s print-build-number)\"")
        assertContains(manualReleaseWorkflow, "BUILD_TAG=\"$(make -s print-build-tag)\"")
        assertContains(releaseWorkflow, "APP_VERSION=\"$(make -s print-app-version)\"")
        assertContains(releaseWorkflow, "BUILD_NUMBER=\"$(make -s print-build-number)\"")
        assertContains(releaseWorkflow, "BUILD_TAG=\"$(make -s print-build-tag)\"")

        assertContains(manualReleaseWorkflow, "APP_VERSION=\"${{ steps.metadata.outputs.version }}\"")
        assertContains(manualReleaseWorkflow, "BUILD_NUMBER=\"${{ steps.metadata.outputs.build_number }}\"")
        assertContains(manualReleaseWorkflow, "BUILD_TAG=\"${{ steps.metadata.outputs.tag }}\"")

        assertContains(releaseWorkflow, "APP_VERSION=\"${{ steps.version.outputs.version }}\"")
        assertContains(releaseWorkflow, "BUILD_NUMBER=\"${{ steps.version.outputs.build_number }}\"")
        assertContains(releaseWorkflow, "BUILD_TAG=\"${{ steps.version.outputs.tag }}\"")

        assertContains(devReleaseWorkflow, "BASE_VERSION=\"$(make -s print-app-version)\"")
        assertContains(devReleaseWorkflow, "BUILD_NUMBER=\"$(make -s print-build-number)\"")
        assertContains(devReleaseWorkflow, #"BUILD_TAG="dev-${SHORT_SHA}""#)
        assertContains(devReleaseWorkflow, #"BUILD_NUMBER="${{ steps.version.outputs.build_number }}""#)
        assertContains(devReleaseWorkflow, #"BUILD_TAG="${{ steps.version.outputs.build_tag }}""#)
        assertContains(devReleaseWorkflow, #"run: make ARCH=universal CODESIGN_IDENTITY="$CODESIGN_IDENTITY" APP_VERSION="${{ steps.version.outputs.version }}" BUILD_NUMBER="${{ steps.version.outputs.build_number }}" BUILD_TAG="${{ steps.version.outputs.build_tag }}""#)
        assertContains(devReleaseWorkflow, #"run: make dmg ARCH=universal CODESIGN_IDENTITY="$CODESIGN_IDENTITY" APP_VERSION="${{ steps.version.outputs.version }}" BUILD_NUMBER="${{ steps.version.outputs.build_number }}" BUILD_TAG="${{ steps.version.outputs.build_tag }}""#)
        assertContains(devReleaseWorkflow, #"plutil -replace CFBundleVersion -string "${{ steps.version.outputs.build_number }}" Info.plist"#)
        assertDoesNotContain(devReleaseWorkflow, #"plutil -replace CFBundleVersion -string "${{ github.run_number }}" Info.plist"#)
        assertContains(devReleaseWorkflow, #"plutil -replace QuillBuildTag -string "${{ steps.version.outputs.build_tag }}" Info.plist"#)
        assertContains(releaseWorkflow, "Generate Sparkle appcast")
        assertContains(releaseWorkflow, "SPARKLE_PRIVATE_KEY: ${{ secrets.SPARKLE_PRIVATE_KEY }}")
        assertContains(releaseWorkflow, "scripts/generate-sparkle-appcast.sh")
        assertContains(releaseWorkflow, "appcast.xml")
        assertContains(releaseWorkflow, "Quill.dmg")
        assertDoesNotContain(devReleaseWorkflow, "plutil -replace FreeFlowBuildTag")
    }

    private static func testStableReleaseWorkflowsEnforceMonotonicUpdates() throws {
        let stableWorkflows = [
            try String(contentsOfFile: ".github/workflows/self-signed-release.yml", encoding: .utf8),
            try String(contentsOfFile: ".github/workflows/release.yml", encoding: .utf8),
        ]
        let manualWorkflow = try String(contentsOfFile: ".github/workflows/manual-release.yml", encoding: .utf8)
        let devWorkflow = try String(contentsOfFile: ".github/workflows/dev-release.yml", encoding: .utf8)

        for workflow in stableWorkflows {
            assertContains(workflow, "group: quill-official-stable-release")
            assertContains(workflow, "cancel-in-progress: false")
            assertContains(workflow, "Validate stable release ordering")
            assertContains(workflow, "scripts/validate_stable_release.py preflight")
            assertContains(workflow, "Verify published latest release")
            assertContains(workflow, "scripts/validate_stable_release.py verify-latest")
            assertContains(workflow, "--attempts 12")
            assertContains(workflow, "--retry-delay 10")
            assertContains(workflow, #"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#)
            assertContains(workflow, "GITHUB_TOKEN: ${{ github.token }}")
            assertAppearsInOrder(
                workflow,
                [
                    "Validate stable release ordering",
                    "Stamp app version",
                    "Create tag",
                    "Create Release",
                    "Verify published latest release",
                ]
            )
        }

        assertDoesNotContain(manualWorkflow, "validate_stable_release.py")
        assertDoesNotContain(devWorkflow, "validate_stable_release.py")
    }

    private static func testNotarizedReleaseWorkflowIsManualByDefault() throws {
        let releaseWorkflow = try String(contentsOfFile: ".github/workflows/release.yml", encoding: .utf8)

        assertContains(releaseWorkflow, "name: Official Notarized Release")
        assertContains(releaseWorkflow, "workflow_dispatch:")
        assertContains(releaseWorkflow, "# To re-enable automatic notarized releases from version tags:")
        assertContains(releaseWorkflow, "# push:")
        assertContains(releaseWorkflow, "#   tags:")
        assertContains(releaseWorkflow, "#     - \"v*.*.*\"")
        assertContains(releaseWorkflow, "INPUT_TAG: ${{ inputs.tag }}")
        assertContains(releaseWorkflow, "TAG=\"$INPUT_TAG\"")
        assertContains(releaseWorkflow, "BUILD_NUMBER=\"$(make -s print-build-number)\"")
        assertDoesNotContain(releaseWorkflow, "build_number:")
        assertDoesNotContain(releaseWorkflow, "BUILD_NUMBER=\"${{ inputs.build_number }}\"")
        assertDoesNotContain(releaseWorkflow, "on:\n  push:")
        assertDoesNotContain(releaseWorkflow, "BUILD_NUMBER=\"${{ github.run_number }}\"")
    }

    private static func testNotarizedReleaseWorkflowUsesAPIKeyAndStaplesApp() throws {
        let releaseWorkflow = try String(contentsOfFile: ".github/workflows/release.yml", encoding: .utf8)
        let notarizeScript = try String(contentsOfFile: "scripts/notarize.sh", encoding: .utf8)
        let makefile = try String(contentsOfFile: "Makefile", encoding: .utf8)

        assertContains(releaseWorkflow, "CERTIFICATE_BASE64: ${{ secrets.DEVELOPER_ID_CERTIFICATE_BASE64 }}")
        // iCloud note sync: both the app build and the DMG build get the
        // profile, or make dmg rebuilds the notarized app without it.
        assertContains(releaseWorkflow, "PROVISIONING_PROFILE_BASE64: ${{ secrets.DEVELOPER_ID_PROVISIONING_PROFILE_BASE64 }}")
        assertContains(releaseWorkflow, #"echo "QUILL_RELEASE_PROFILE=$PROFILE_PATH" >> "$GITHUB_ENV""#)
        // PROVISIONING_PROFILE is only ever passed on a make command line:
        // set as an env var or in GITHUB_ENV, make would read it in every call.
        for line in releaseWorkflow.split(separator: "\n") {
            let text = String(line)
            if text.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
            let setsProfile = text.range(of: #"(^|[^_A-Z])PROVISIONING_PROFILE\s*[:=]"#, options: .regularExpression) != nil
            precondition(
                !setsProfile || text.contains("make "),
                "PROVISIONING_PROFILE set outside a make call: \(text)"
            )
        }
        assertContains(releaseWorkflow, #"BuildSupport/Signing/provisioning.sh identity "$PROFILE_PATH""#)
        assertContains(releaseWorkflow, "The provisioning profile expired on $EXPIRES")
        assertContains(releaseWorkflow, "::warning::The provisioning profile expires on $EXPIRES")
        assertContains(releaseWorkflow, "isn't a signed provisioning profile")
        assertContains(releaseWorkflow, "DEVELOPER_ID_PROVISIONING_PROFILE_BASE64 is not set")
        for check in [
            "expect com.apple.developer.icloud-container-environment Production",
            "expect com.apple.developer.aps-environment production",
            "expect com.apple.developer.icloud-container-identifiers iCloud.com.woosublee.quill",
            "expect com.apple.developer.icloud-services CloudKit",
            #"cmp -s "$QUILL_RELEASE_PROFILE" build/Quill.app/Contents/embedded.provisionprofile"#,
            #"expect com.apple.application-identifier "$TEAM.com.woosublee.quill""#,
            "Unexpected iCloud entitlements",
        ] {
            assertContains(releaseWorkflow, check)
        }
        assertAppearsInOrder(releaseWorkflow, ["Create universal DMG", "xcrun stapler validate build/Quill.app", "Sign universal DMG"])
        let cleanup = releaseWorkflow.components(separatedBy: "- name: Cleanup signing artifacts").last ?? ""
        for file in [#""$RUNNER_TEMP/developer_id.provisionprofile""#, #""$RUNNER_TEMP/quill-entitlements.plist""#] {
            assertContains(cleanup, file)
        }
        let profileMakeLines = releaseWorkflow.split(separator: "\n").filter {
            $0.contains("make ARCH=universal APP_NAME=Quill") || $0.contains("make dmg ARCH=universal APP_NAME=Quill")
        }
        precondition(profileMakeLines.count == 2, "Expected the app and DMG make calls")
        for line in profileMakeLines {
            assertContains(String(line), #"PROVISIONING_PROFILE="$QUILL_RELEASE_PROFILE""#)
        }
        assertContains(releaseWorkflow, "ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}")
        assertContains(releaseWorkflow, "ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}")
        assertContains(releaseWorkflow, "ASC_KEY_P8_BASE64: ${{ secrets.ASC_KEY_P8_BASE64 }}")
        assertDoesNotContain(releaseWorkflow, "APPLE_APP_PASSWORD")
        assertDoesNotContain(releaseWorkflow, "QUILL_CERTIFICATE")
        assertContains(releaseWorkflow, "security default-keychain -s \"$KEYCHAIN_PATH\"")
        assertContains(releaseWorkflow, "No Developer ID Application identity found")
        assertContains(releaseWorkflow, "CODESIGN_TIMESTAMP=--timestamp")
        assertContains(releaseWorkflow, #"codesign --force --timestamp --sign "$CODESIGN_IDENTITY" build/Quill.dmg"#)
        assertAppearsInOrder(
            releaseWorkflow,
            [
                "Install provisioning profile",
                "Build universal",
                "Verify iCloud entitlements",
                "Notarize universal app",
                "xcrun stapler staple build/Quill.app",
                "Create universal DMG",
                "Notarize universal DMG",
                "xcrun stapler staple build/Quill.dmg",
                "Verify Gatekeeper acceptance",
                #"xcrun stapler validate "$MOUNT_DIR/Quill.app""#,
                #"spctl -a -vv -t exec "$MOUNT_DIR/Quill.app""#,
                "Generate Sparkle appcast",
                "Create Release",
            ]
        )

        assertContains(notarizeScript, "--wait")
        assertContains(notarizeScript, "--timeout")
        assertContains(notarizeScript, "submit_status")
        assertContains(releaseWorkflow, "import_intermediate DeveloperIDG2CA f16cd3c54c7f83cea4bf1a3e6a0819c8aaa8e4a1528fd144715f350643d2df3a")
        assertContains(releaseWorkflow, "shasum -a 256 -c -")
        assertContains(releaseWorkflow, #"security find-certificate -a -Z "$KEYCHAIN_PATH" | grep -qi "SHA-256 hash: $expected_sha256""#)
        assertDoesNotContain(releaseWorkflow, #"security import "$path" -k "$KEYCHAIN_PATH" ||"#)
        assertContains(notarizeScript, "xcrun notarytool log")
        // make notarize follows the release order: app first, then the DMG.
        assertAppearsInOrder(
            makefile,
            [
                "$(MAKE) all CODESIGN_TIMESTAMP=--timestamp",
                #"scripts/notarize.sh "$$zip""#,
                #"xcrun stapler staple "$(APP_BUNDLE)""#,
                "$(MAKE) codesign-dmg CODESIGN_TIMESTAMP=--timestamp",
                #"scripts/notarize.sh "$(BUILD_DIR)/$(APP_NAME).dmg""#,
                #"xcrun stapler staple "$(BUILD_DIR)/$(APP_NAME).dmg""#,
                #"spctl -a -vv -t exec "$$mount_dir/$(APP_NAME).app""#,
            ]
        )
        assertContains(notarizeScript, #"[ "$status" != "Accepted" ]"#)

        assertContains(makefile, "CODESIGN_TIMESTAMP ?=\n")
        assertContains(makefile, #""$(CODESIGN_IDENTITY)" "$(CODESIGN_TIMESTAMP)" "$(SPEAKER_LABELS)" "$(PROVISIONING_PROFILE)""#)
        let codesignLines = makefile.split(separator: "\n").filter { $0.contains("codesign --force") }
        precondition(!codesignLines.isEmpty, "Expected codesign calls in Makefile")
        for line in codesignLines {
            assertContains(String(line), "$(CODESIGN_TIMESTAMP)")
        }
    }

    private static func testSettingsSeparatesVersionBuildAndReleaseTag() throws {
        let settingsView = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)

        assertContains(settingsView, "private var appReleaseTag: String")
        assertContains(settingsView, "Bundle.main.object(forInfoDictionaryKey: \"CFBundleVersion\") as? String ?? \"unknown\"")
        assertContains(settingsView, "Bundle.main.object(forInfoDictionaryKey: \"QuillBuildTag\") as? String ?? \"unknown\"")
        assertContains(settingsView, "Text(\"Version\")")
        assertContains(settingsView, "Text(\"Build number\")")
        assertContains(settingsView, "Text(\"Release tag\")")
        assertContains(settingsView, #"\(appDisplayName) \(appVersion) (build \(appBuildNumber), \(appReleaseTag))"#)
    }

    private static func parseVersionMetadata(_ text: String) -> [String: String] {
        var metadata: [String: String] = [:]

        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 {
                metadata[parts[0]] = parts[1]
            }
        }

        return metadata
    }

    private static func assertAppearsInOrder(_ text: String, _ markers: [String]) {
        var searchStart = text.startIndex
        for marker in markers {
            guard let range = text[searchStart...].range(of: marker) else {
                preconditionFailure("Expected content to contain \(marker) after previous markers")
            }
            searchStart = range.upperBound
        }
    }

    private static func assertContains(_ text: String, _ expected: String) {
        precondition(text.contains(expected), "Expected content to contain \(expected)")
    }

    private static func assertDoesNotContain(_ text: String, _ unexpected: String) {
        precondition(!text.contains(unexpected), "Expected content not to contain \(unexpected)")
    }

    private static func assertMatches(_ value: String?, _ pattern: String) {
        guard let value else {
            preconditionFailure("Expected metadata value matching \(pattern)")
        }

        precondition(value.range(of: pattern, options: .regularExpression) != nil, "Expected \(value) to match \(pattern)")
    }
}
