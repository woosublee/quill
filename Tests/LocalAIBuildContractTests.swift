import Foundation

@main
struct LocalAIBuildContractTests {
    static func main() throws {
        let buildScriptPath = "BuildSupport/LlamaRuntime/build-llama.cpp.sh"
        let verifierPath = "BuildSupport/LlamaRuntime/verify-llama-server.sh"
        let makefilePath = "Makefile"
        let contextServicePath = "Sources/AppContextService.swift"

        let buildScript = try String(contentsOfFile: buildScriptPath, encoding: .utf8)
        try expect(
            FileManager.default.fileExists(atPath: verifierPath),
            "local AI server verifier exists"
        )
        let verifier = try String(contentsOfFile: verifierPath, encoding: .utf8)
        let makefile = try String(contentsOfFile: makefilePath, encoding: .utf8)
        let contextService = try String(contentsOfFile: contextServicePath, encoding: .utf8)

        try expect(buildScript.contains("-DGGML_METAL=ON"), "build explicitly enables Metal")
        try expect(buildScript.contains("-DGGML_METAL_EMBED_LIBRARY=ON"), "build explicitly embeds Metal kernels")
        try expect(buildScript.contains("-DGGML_NATIVE=OFF"), "build disables host-native CPU tuning for distribution")
        try expect(makefile.contains("LLAMA_CPP_VERSION ?= v1.1.1"), "llama.cpp is pinned to the v1.1.1 stable release (#915)")
        try expect(buildScript.contains("-DLLAMA_OPENSSL=OFF"), "build does not link OpenSSL from the build machine")
        // #867: llama.cpp downloads its web UI's assets at build time, and a
        // failed download broke every build. Quill never serves that UI.
        try expect(buildScript.contains("-DLLAMA_USE_PREBUILT_UI=OFF"), "build downloads no web UI assets")
        try expect(buildScript.contains("-DLLAMA_BUILD_UI=OFF"), "build doesn't build the web UI")
        try expect(buildScript.contains("fetched web UI assets"), "build fails if the UI assets were fetched anyway")
        // v1.1.1 moved the UI from tools/ui to ui/apps/chat (#915); the cleanup
        // and the check must look where the build writes it.
        try expect(buildScript.contains(#""$checkout_dir/ui/apps/chat/dist""#), "leftover UI in the checkout is removed")
        try expect(buildScript.contains(#"[ -e "$build_dir/ui/apps/chat/dist.tar.gz" ]"#), "a fetched UI archive fails the build")
        try expect(buildScript.contains("-DBUILD_SHARED_LIBS=OFF"), "build links llama.cpp statically")
        try expect(buildScript.contains("-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0"), "helper runs on the app's minimum macOS")
        try expect(buildScript.contains("lipo -create"), "universal helper combines per-architecture builds so each keeps its CPU kernels")
        try expect(!buildScript.contains(#"-DCMAKE_OSX_ARCHITECTURES="arm64;x86_64""#), "no single multi-architecture ggml build (falls back to generic CPU code)")
        try expect(verifier.contains("minos"), "verifier checks the helper's minimum macOS")
        try expect(buildScript.contains("-DBUILD_SHARED_LIBS=OFF"), "build links llama/ggml statically")
        try expect(buildScript.contains("-DLLAMA_BUILD_EXAMPLES=ON"), "build enables the examples tree containing llama-server")
        try expect(buildScript.contains("-DLLAMA_BUILD_SERVER=ON"), "build enables the llama-server tool subdirectory")
        try expect(
            buildScript.contains(#"verify_script="$(cd "$(dirname "$0")" && pwd)/verify-llama-server.sh""#),
            "build resolves the shared verifier"
        )
        try expect(buildScript.contains(#""$verify_script" "$helper" "$arch""#), "build invokes the shared verifier")
        try expect(buildScript.contains("--target llama-server"), "build targets llama-server")
        try expect(
            buildScript.contains(#"license="$checkout_dir/LICENSE""#),
            "build resolves the exact pinned checkout LICENSE"
        )
        try expect(
            buildScript.contains(#"if [ ! -s "$license" ]; then"#),
            "build fails when the pinned checkout LICENSE is missing or empty"
        )

        for marker in [
            "lipo -archs",
            "otool -arch",
            "Metal.framework",
            "MetalKit.framework",
            "lib(llama|ggml)",
            "nm -arch",
            "ggml_metallib(_[a-z0-9_]+)?_start",
            "ggml_metallib(_[a-z0-9_]+)?_end",
            "non-system library"
        ] {
            try expect(verifier.contains(marker), "verifier contains contract marker: \(marker)")
        }

        try expect(
            makefile.contains("LLAMA_VERIFY_SCRIPT = BuildSupport/LlamaRuntime/verify-llama-server.sh"),
            "Makefile names the shared verifier"
        )
        try expect(
            makefile.contains(
                "$(LLAMA_STAMP): BuildSupport/LlamaRuntime/build-llama.cpp.sh $(LLAMA_VERIFY_SCRIPT) $(LLAMA_BUILD_SETTINGS)"
            ),
            "verifier changes invalidate the helper stamp"
        )
        try expect(makefile.contains("llama-server-helper-test: $(LLAMA_STAMP)"), "Makefile exposes actual helper validation")
        // #438: a shared BUILD_DIR must not reuse another source tree's helper,
        // and paths with spaces stay intact (no Make word splitting).
        for name in ["WHISPER", "LLAMA"] {
            try expect(
                makefile.contains("*) checkout=\"$(CURDIR)/$(\(name)_CPP_DIR)\" ;; esac;"),
                "the \(name) build settings name this source tree's checkout"
            )
            try expect(
                makefile.contains("\"$(ARCH)\" \"$$checkout\" > \"$@.tmp\""),
                "the \(name) build settings record the checkout path"
            )
            try expect(
                makefile.contains("*) helper=\"$(CURDIR)/$(\(name)_HELPER)\" ;; esac;"),
                "the \(name) stamp records the helper's absolute path"
            )
        }
        try expect(!makefile.contains("$(abspath $("), "helper paths avoid Make's word-splitting abspath")
        try expect(
            makefile.contains("$(LLAMA_VERIFY_SCRIPT) \"$$helper\" \"$(ARCH)\""),
            "Make target invokes the shared verifier"
        )
        try expect(
            makefile.contains(
                "$(APP_EXECUTABLE_TARGET): $(SOURCES) Info.plist $(ICON_ICNS) $(BUILD_SETTINGS) $(SPARKLE_STAMP) $(WHISPER_STAMP) $(LLAMA_STAMP) $(LOCALIZATION_STAMP)"
            ),
            "app target depends on the llama helper stamp"
        )
        try expect(
            makefile.contains(#"cp "$$llama_helper" "$(RESOURCES)/llama/llama-server""#)
                && makefile.contains(#"chmod 755 "$(RESOURCES)/llama/llama-server""#),
            "Makefile copies the llama helper and makes it executable"
        )
        try expect(
            makefile.contains(#"llama_license="$(LLAMA_CPP_DIR)/LICENSE""#)
                && makefile.contains(#"if [ ! -s "$$llama_license" ]; then"#)
                && makefile.contains(#"cp "$$llama_license" "$(RESOURCES)/llama/LICENSE""#)
                && makefile.contains(#"test -s "$(RESOURCES)/llama/LICENSE""#),
            "Makefile validates and copies the pinned checkout LICENSE into the app bundle"
        )
        try expect(
            makefile.contains(
                #"llama_helper="$(BUILD_DIR)/codesign-staging/$(APP_NAME).app/Contents/Resources/llama/llama-server""#
            )
                && makefile.contains(
                    #"codesign --force --options runtime $(CODESIGN_TIMESTAMP) --sign "$(CODESIGN_IDENTITY)" "$$llama_helper""#
                ),
            "staged llama-server receives its own runtime codesign invocation"
        )
        try expect(
            makefile.contains("test-local-ai-integration: $(TEST_BUILD_DIR)/LocalAIIntegrationTests")
                && makefile.contains("--ctx-size 16384")
                && makefile.contains("LOCAL_AI_INTEGRATION_SHARD_ONE_SHA256")
                && makefile.contains("LOCAL_AI_INTEGRATION_SHARD_TWO_SHA256")
                && makefile.contains("[skip] Local AI integration prerequisite unavailable"),
            "Makefile exposes a checksum-verified opt-in loopback integration target"
        )
        try expect(
            makefile.contains("test-local-ai-integration test-local-asr-integration > \"$$plan_file\"")
                && makefile.contains("Tests/LocalAIIntegrationTests.swift")
                && makefile.contains("Tests/LocalASRIntegrationTests.swift"),
            "test wiring plans the opt-in integration executables exactly once"
        )
        try expect(
            makefile.contains("test-local-asr-integration: $(TEST_BUILD_DIR)/LocalASRIntegrationTests")
                && makefile.contains("LOCAL_ASR_INTEGRATION_MODEL_SHA256")
                && makefile.contains("LOCAL_ASR_INTEGRATION_PROJECTOR_SHA256")
                && makefile.contains("[skip] Local ASR integration prerequisite unavailable"),
            "Makefile exposes a checksum-verified opt-in Local AI transcription target"
        )
        try expect(
            contextService.contains("if endpoint.supportsImages")
                && contextService.contains("\"type\": \"image_url\"")
                && contextService.contains("\"image_url\": [\"url\": screenshotDataURL]")
                && contextService.contains("\"text\": metadata"),
            "Context keeps the compatible vision screenshot request shape"
        )

        try expect(
            makefile.contains("LLAMA_CPP_COMMIT ?= 1579b02545274244eb159d204218d8dfab37baf0"),
            "llama.cpp v1.1.1 is pinned to its commit (#919)"
        )
        try expect(
            makefile.contains(#""$(LLAMA_CPP_VERSION)" "$(LLAMA_CPP_DIR)" "$(ARCH)" "$(LLAMA_CPP_COMMIT)""#),
            "the build gets the pinned commit"
        )
        try buildRejectsTagAtUnpinnedCommit(buildScriptPath: buildScriptPath)

        print("LocalAIBuildContractTests passed")
    }

    // #919: a moved upstream tag must fail the build instead of compiling
    // other source into the signed helper. Runs the real build script against
    // a local repository whose tag points somewhere other than the pin.
    private static func buildRejectsTagAtUnpinnedCommit(buildScriptPath: String) throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("quill-engine-pin-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        let upstream = root.appendingPathComponent("upstream")
        try fileManager.createDirectory(at: upstream, withIntermediateDirectories: true)
        try "synthetic license\n".write(
            to: upstream.appendingPathComponent("LICENSE"), atomically: true, encoding: .utf8
        )
        // Independent of the user's git setup: no signing, no hooks.
        let git = [
            "-c", "user.name=test", "-c", "user.email=test@invalid",
            "-c", "commit.gpgsign=false", "-c", "tag.gpgSign=false",
            "-c", "core.hooksPath=/dev/null", "-C", upstream.path
        ]
        func runGit(_ arguments: [String]) throws -> String {
            let result = try runPinProcess("/usr/bin/git", git + arguments, in: root)
            try expect(result.status == 0, "fixture git \(arguments.first ?? "") succeeds: \(result.stderr)")
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try runGit(["init", "-q"])
        _ = try runGit(["add", "LICENSE"])
        _ = try runGit(["commit", "-q", "-m", "first"])
        _ = try runGit(["tag", "-a", "v9.9.9", "-m", "tag"])
        let tagged = try runGit(["rev-parse", "v9.9.9^{commit}"])
        try expect(tagged.count == 40 && tagged.allSatisfy(\.isHexDigit), "fixture tag names a commit")

        let scriptPath = URL(fileURLWithPath: buildScriptPath).standardizedFileURL.path
        let wrong = String(repeating: "0", count: 40)
        let rejected = try runPinProcess("/bin/bash", [
            scriptPath, upstream.path, "v9.9.9",
            root.appendingPathComponent("checkout-wrong").path, "arm64", wrong
        ], in: root)
        try expect(rejected.status != 0, "a tag at another commit fails the build")
        try expect(
            rejected.stderr.contains("is not the pinned commit"),
            "the failure names the commit mismatch: \(rejected.stderr)"
        )

        // The pinned commit gets past the check: the synthetic checkout then
        // fails at the first build step, cmake.
        let checkout = root.appendingPathComponent("checkout-right")
        let accepted = try runPinProcess("/bin/bash", [
            scriptPath, upstream.path, "v9.9.9", checkout.path, "arm64", tagged
        ], in: root)
        try expect(
            !accepted.stderr.contains("is not the pinned commit") && accepted.stderr.contains("CMakeLists.txt"),
            "the pinned commit passes the check and reaches the build: \(accepted.stderr)"
        )

        // Upstream moves the tag; an existing checkout can't fetch it and
        // says how to recover.
        try "moved\n".write(to: upstream.appendingPathComponent("LICENSE"), atomically: true, encoding: .utf8)
        _ = try runGit(["commit", "-q", "-am", "second"])
        _ = try runGit(["tag", "-f", "-a", "v9.9.9", "-m", "moved"])
        let moved = try runPinProcess("/bin/bash", [
            scriptPath, upstream.path, "v9.9.9", checkout.path, "arm64", tagged
        ], in: root)
        try expect(moved.status != 0, "a moved tag fails an existing checkout")
        try expect(
            moved.stderr.contains("Delete \(checkout.path)"),
            "the failure says to delete the checkout: \(moved.stderr)"
        )
    }

    /// Runs a process without the caller's GIT_* variables, so a hook's
    /// GIT_DIR can't point the fixture at this repository. Output goes to
    /// files, so neither stream can fill a pipe and block.
    private static func runPinProcess(
        _ executable: String,
        _ arguments: [String],
        in directory: URL
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let outURL = directory.appendingPathComponent("out-\(UUID().uuidString)")
        let errURL = directory.appendingPathComponent("err-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL)
        let err = try FileHandle(forWritingTo: errURL)
        defer {
            try? out.close()
            try? err.close()
            try? FileManager.default.removeItem(at: outURL)
            try? FileManager.default.removeItem(at: errURL)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        process.standardOutput = out
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        let stdout = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ label: String) throws {
        guard condition() else { throw TestFailure(label) }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
