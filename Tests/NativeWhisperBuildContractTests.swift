import Foundation

@main
struct NativeWhisperBuildContractTests {
    static func main() throws {
        let buildScriptPath = "BuildSupport/WhisperRuntime/build-whisper.cpp.sh"
        let verifierPath = "BuildSupport/WhisperRuntime/verify-whisper-helper.sh"
        let makefilePath = "Makefile"

        let buildScript = try String(
            contentsOfFile: buildScriptPath,
            encoding: .utf8
        )
        try expect(
            FileManager.default.fileExists(atPath: verifierPath),
            "native whisper helper verifier exists"
        )
        let verifier = try String(
            contentsOfFile: verifierPath,
            encoding: .utf8
        )
        let makefile = try String(
            contentsOfFile: makefilePath,
            encoding: .utf8
        )

        try expect(
            buildScript.contains("-DGGML_METAL=ON"),
            "build explicitly enables Metal"
        )
        try expect(
            buildScript.contains("-DGGML_METAL_EMBED_LIBRARY=ON"),
            "build explicitly embeds Metal kernels"
        )
        try expect(
            buildScript.contains(
                #"verify_script="$(cd "$(dirname "$0")" && pwd)/verify-whisper-helper.sh""#
            ),
            "build resolves the shared verifier"
        )
        try expect(
            buildScript.contains(#""$verify_script" "$helper" "$arch""#),
            "build invokes the shared verifier"
        )
        try expect(
            !buildScript.contains("otool -L \"$helper\" | grep"),
            "build script no longer duplicates verifier implementation"
        )
        try expect(
            buildScript.contains("-DGGML_NATIVE=OFF"),
            "build does not tune CPU code for the build machine"
        )
        try expect(
            buildScript.contains("-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0"),
            "helper runs on the app's minimum macOS"
        )
        try expect(
            buildScript.contains("lipo -create"),
            "universal helper combines per-architecture builds so each keeps its CPU kernels"
        )
        try expect(
            !buildScript.contains(#"-DCMAKE_OSX_ARCHITECTURES="arm64;x86_64""#),
            "no single multi-architecture ggml build (falls back to generic CPU code)"
        )

        for marker in [
            "lipo -archs",
            "otool -arch",
            "Metal.framework",
            "MetalKit.framework",
            "lib(whisper|ggml)",
            "nm -arch",
            "ggml_metallib(_[a-z0-9_]+)?_start",
            "ggml_metallib(_[a-z0-9_]+)?_end",
            "minos"
        ] {
            try expect(
                verifier.contains(marker),
                "verifier contains contract marker: \(marker)"
            )
        }

        try expect(
            makefile.contains(
                "WHISPER_VERIFY_SCRIPT = BuildSupport/WhisperRuntime/verify-whisper-helper.sh"
            ),
            "Makefile names the shared verifier"
        )
        try expect(
            makefile.contains(
                "$(WHISPER_STAMP): BuildSupport/WhisperRuntime/build-whisper.cpp.sh $(WHISPER_VERIFY_SCRIPT) $(WHISPER_BUILD_SETTINGS)"
            ),
            "verifier changes invalidate the helper stamp"
        )
        try expect(
            makefile.contains("native-whisper-helper-test: $(WHISPER_STAMP)"),
            "Makefile exposes actual helper validation"
        )
        try expect(
            makefile.contains(
                "$(WHISPER_VERIFY_SCRIPT) \"$$helper\" \"$(ARCH)\""
            ),
            "Make target invokes the shared verifier"
        )

        try verifierAcceptsUniversalMetalHelper(verifierPath: verifierPath)
        try verifierRejectsMissingUniversalSlice(verifierPath: verifierPath)
        try verifierRejectsMissingMetalKit(verifierPath: verifierPath)
        try verifierRejectsDynamicGGMLDependency(verifierPath: verifierPath)
        try verifierRejectsMissingEmbeddedKernelBoundary(verifierPath: verifierPath)
        try verifierAcceptsPerModuleMetalLibraries(verifierPath: verifierPath)
        try verifierRejectsUnpairedModuleBoundary(verifierPath: verifierPath)
        try verifierRejectsEmptyHelper(verifierPath: verifierPath)
        try expect(
            makefile.contains("WHISPER_CPP_COMMIT ?= 96ec4d9823e9d0211944172da35f9f29134af990"),
            "whisper.cpp v1.9.6 is pinned to its commit (#919)"
        )
        try expect(
            makefile.contains(#""$(WHISPER_CPP_VERSION)" "$(WHISPER_CPP_DIR)" "$(ARCH)" "$(WHISPER_CPP_COMMIT)""#),
            "the build gets the pinned commit"
        )
        try buildRejectsTagAtUnpinnedCommit(buildScriptPath: buildScriptPath)
        try verifierRejectsHelperRequiringNewerMacOS(verifierPath: verifierPath)

        print("NativeWhisperBuildContractTests passed")
    }

    private static func verifierAcceptsUniversalMetalHelper(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "universal",
            archs: "x86_64 arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols
        )
        try expect(result.status == 0, "valid universal Metal helper passes")
    }

    private static func verifierRejectsHelperRequiringNewerMacOS(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "universal",
            archs: "x86_64 arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols,
            minimumMacOS: "26.0"
        )
        try expect(result.status != 0, "helper built for a newer macOS than the app fails")
        try expect(
            result.stderr.contains("requires macOS 26.0"),
            "minimum macOS diagnostic"
        )
        let minorNewer = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "universal",
            archs: "x86_64 arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols,
            minimumMacOS: "13.3"
        )
        try expect(minorNewer.status != 0, "a helper for macOS 13.3 fails; the app supports 13.0")
        let older = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "universal",
            archs: "x86_64 arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols,
            minimumMacOS: "12.3"
        )
        try expect(older.status == 0, "a helper for an older macOS passes")
    }

    private static func verifierRejectsMissingUniversalSlice(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "universal",
            archs: "arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols
        )
        try expect(result.status != 0, "missing x86_64 slice fails")
        try expect(
            result.stderr.contains("missing required architecture x86_64"),
            "missing architecture diagnostic"
        )
    }

    private static func verifierRejectsMissingMetalKit(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries.replacingOccurrences(
                of: metalKitLine,
                with: ""
            ),
            symbols: embeddedSymbols
        )
        try expect(result.status != 0, "missing MetalKit fails")
        try expect(
            result.stderr.contains("missing MetalKit.framework linkage for arm64"),
            "missing MetalKit diagnostic"
        )
    }

    private static func verifierRejectsDynamicGGMLDependency(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries
                + "\t@rpath/libggml.dylib (compatibility version 0.0.0)\n",
            symbols: embeddedSymbols
        )
        try expect(result.status != 0, "dynamic ggml dependency fails")
        try expect(
            result.stderr.contains("links dynamic whisper.cpp/ggml libraries"),
            "dynamic dependency diagnostic"
        )
    }

    private static func verifierRejectsMissingEmbeddedKernelBoundary(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries,
            symbols: "000000 T _ggml_metallib_start\n"
        )
        try expect(result.status != 0, "missing kernel end symbol fails")
        try expect(
            result.stderr.contains("missing embedded Metal kernel symbol ggml_metallib(_[a-z0-9_]+)?_end for arm64"),
            "missing kernel diagnostic"
        )
    }

    // whisper.cpp v1.9.6's ggml embeds one Metal library per kernel module
    // (ggml_metallib_<module>_start/end) instead of one ggml_metallib_start/end (#914).
    private static func verifierAcceptsPerModuleMetalLibraries(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries,
            symbols: "000000 S _ggml_metallib_argsort_start\n000001 S _ggml_metallib_argsort_end\n"
        )
        try expect(result.status == 0, "per-module Metal libraries pass: \(result.stderr)")
    }

    // A module's start needs its own end; a start and an end from two
    // different modules don't make an embedded library.
    private static func verifierRejectsUnpairedModuleBoundary(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries,
            symbols: "000000 S _ggml_metallib_argsort_start\n000001 S _ggml_metallib_softmax_end\n"
        )
        try expect(result.status != 0, "unpaired module boundaries fail")
        try expect(
            result.stderr.contains("embedded Metal kernel library argsort has no end for arm64"),
            "unpaired module diagnostic: \(result.stderr)"
        )
    }

    private static func verifierRejectsEmptyHelper(
        verifierPath: String
    ) throws {
        let result = try runVerifier(
            verifierPath: verifierPath,
            expectedArch: "arm64",
            archs: "arm64",
            linkedLibraries: metalLibraries,
            symbols: embeddedSymbols,
            helperData: Data()
        )
        try expect(result.status != 0, "empty helper fails")
        try expect(
            result.stderr.contains("helper is empty"),
            "empty helper diagnostic"
        )
    }

    private static func runVerifier(
        verifierPath: String,
        expectedArch: String,
        archs: String,
        linkedLibraries: String,
        symbols: String,
        helperData: Data = Data([0x01]),
        minimumMacOS: String = "13.0"
    ) throws -> ProcessResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bin,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let helper = root.appendingPathComponent("whisper-cli")
        FileManager.default.createFile(
            atPath: helper.path,
            contents: helperData
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: helper.path
        )

        let librariesFile = root.appendingPathComponent("libraries.txt")
        let symbolsFile = root.appendingPathComponent("symbols.txt")
        try linkedLibraries.write(
            to: librariesFile,
            atomically: true,
            encoding: .utf8
        )
        try symbols.write(
            to: symbolsFile,
            atomically: true,
            encoding: .utf8
        )

        try writeTool(
            named: "lipo",
            in: bin,
            body: "printf '%s\\n' \"$FAKE_ARCHS\""
        )
        try writeTool(
            named: "otool",
            in: bin,
            body: """
            case " $* " in
              *" -l "*) printf 'Load command 9\\n      cmd LC_BUILD_VERSION\\n    minos %s\\n      sdk 26.5\\n' "$FAKE_MINOS" ;;
              *) cat "$FAKE_LIBRARIES_FILE" ;;
            esac
            """
        )
        try writeTool(
            named: "nm",
            in: bin,
            body: "cat \"$FAKE_SYMBOLS_FILE\""
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [verifierPath, helper.path, expectedArch]
        process.environment = [
            "PATH": "\(bin.path):/usr/bin:/bin",
            "FAKE_ARCHS": archs,
            "FAKE_LIBRARIES_FILE": librariesFile.path,
            "FAKE_SYMBOLS_FILE": symbolsFile.path,
            "FAKE_MINOS": minimumMacOS
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(
                data: try stdout.fileHandleForReading.readToEnd() ?? Data(),
                encoding: .utf8
            ) ?? "",
            stderr: String(
                data: try stderr.fileHandleForReading.readToEnd() ?? Data(),
                encoding: .utf8
            ) ?? ""
        )
    }

    private static func writeTool(
        named name: String,
        in directory: URL,
        body: String
    ) throws {
        let url = directory.appendingPathComponent(name)
        try "#!/bin/sh\nset -eu\n\(body)\n".write(
            to: url,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: url.path
        )
    }

    private static let metalLine =
        "\t/System/Library/Frameworks/Metal.framework/Versions/A/Metal\n"
    private static let metalKitLine =
        "\t/System/Library/Frameworks/MetalKit.framework/Versions/A/MetalKit\n"
    private static let metalLibraries = metalLine + metalKitLine
    private static let embeddedSymbols = """
    000000 T _ggml_metallib_start
    000001 T _ggml_metallib_end
    """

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

    private static func expect(
        _ condition: @autoclosure () -> Bool,
        _ label: String
    ) throws {
        guard condition() else { throw TestFailure(label) }
    }
}

private struct ProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
