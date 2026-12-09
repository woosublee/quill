import AVFoundation
import Foundation
import QuillAudioFormatCore

/// The shared import rules and the decoder both apps use for an imported
/// file. Every file here is a synthetic tone written by the test.
@main
struct AudioImportFileConversionTests {
    static func main() async throws {
        try testImportTypes()
        try testRecordingTimeNeedsEmbeddedDateAndLength()
        try await testVoiceMemosTagIsReadFromTheFile()
        try testStereoFloatWAVBecomesCanonicalRecording()
        try testAACM4ABecomesCanonicalRecording()
        try testInspectEstimatesTheCanonicalSize()
        try testUnreadableFileIsRejectedWithoutOutput()
        try testEmptyFileIsRejected()
        try testMacKeepsAnEmptyFileAsAnEmptyRecording()
        try testChannelMixingIsTheCallersChoice()
        try testConvertingOntoTheSourceKeepsIt()
        try await testCancellationLeavesNoOutput()
        print("AudioImportFileConversionTests passed")
    }

    private static func testImportTypes() throws {
        for name in ["a.mp3", "b.M4A", "c.mp4", "d.mpeg", "e.mpga", "f.WAV"] {
            try expect(AudioImportFileTypes.isDecodable(fileName: name), "\(name) decodes on the device")
        }
        for name in ["a.flac", "b.ogg", "c.webm", "d.txt", "e", "f.m4a.zip"] {
            try expect(!AudioImportFileTypes.isDecodable(fileName: name), "\(name) doesn't decode on the device")
        }
        try expect(AudioImportFileTypes.decodableExtensions.isSubset(of: AudioImportFileTypes.broadlySupportedExtensions),
                   "every decodable type is an import type")
        try expect(AudioImportFileTypes.storageExtension(for: "x.OGG") == "ogg", "keeps a known extension")
        try expect(AudioImportFileTypes.storageExtension(for: "x.exe") == "wav", "unknown extension stores as wav")
    }

    private static func testRecordingTimeNeedsEmbeddedDateAndLength() throws {
        let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try expect(AudioFileRecordingTime.make(creationDate: nil, duration: 60) == nil, "no date, no time")
        try expect(AudioFileRecordingTime.make(creationDate: base, duration: 0) == nil, "no length, no time")
        try expect(AudioFileRecordingTime.make(creationDate: base, duration: .nan) == nil, "bad length, no time")
        // The embedded date is when the recorder finished the file, so it is
        // the end; the start is that minus the length.
        try expect(AudioFileRecordingTime.make(creationDate: base, duration: 90)
                   == AudioFileRecordingTime(start: base.addingTimeInterval(-90), end: base), "date is the end")
        // Voice Memos dates the file when recording starts.
        try expect(AudioFileRecordingTime.make(
            creationDate: base, duration: 90,
            software: "com.apple.VoiceMemos (iPhone Version 27.3 (Build 24C5037i))"
        ) == AudioFileRecordingTime(start: base, end: base.addingTimeInterval(90)), "Voice Memos date is the start")
        try expect(AudioFileRecordingTime.make(creationDate: base, duration: 90, software: "Samsung Voice Recorder")
                   == AudioFileRecordingTime(start: base.addingTimeInterval(-90), end: base), "other recorders date the end")
    }

    /// Voice Memos names itself in the iTunes `©too` tag of its `.m4a`; a
    /// QuickTime file carries the same name in `udta`'s `©swr`. The case of
    /// the name doesn't matter.
    private static func testVoiceMemosTagIsReadFromTheFile() async throws {
        let voiceMemos = "com.apple.VoiceMemos (iPhone Version 27.3)"
        let cases: [(tags: [(AVMetadataIdentifier, String)], fileExtension: String, startDated: Bool)] = [
            ([(.iTunesMetadataEncodingTool, voiceMemos)], "m4a", true),
            ([(.iTunesMetadataEncodingTool, "com.apple.voicememos")], "m4a", true),
            ([(.quickTimeUserDataSoftware, voiceMemos)], "mov", true),
            // Another software tag ahead of the Voice Memos one.
            ([(.quickTimeUserDataSoftware, "Synthetic Encoder"), (.quickTimeMetadataSoftware, voiceMemos)], "mov", true),
            ([(.iTunesMetadataEncodingTool, "Samsung Voice Recorder")], "m4a", false),
            ([], "m4a", false),
        ]
        for item in cases {
            let url = try await writeTaggedAAC(tags: item.tags, fileExtension: item.fileExtension)
            defer { try? FileManager.default.removeItem(at: url) }
            let created = try await AVURLAsset(url: url).load(.creationDate)?.load(.dateValue)
            let time = await AudioFileRecordingTime.read(from: url)
            let label = "\(item.tags.map(\.1).joined(separator: " + ").isEmpty ? "no tag" : item.tags.map(\.1).joined(separator: " + ")) .\(item.fileExtension)"
            try expect(created != nil && time != nil, "\(label): has a date and length")
            try expect((item.startDated ? time?.start : time?.end) == created, "\(label): date read as \(item.startDated ? "start" : "end")")
        }
    }

    /// Two seconds of AAC with the given tags; AVAssetWriter writes the
    /// creation date.
    private static func writeTaggedAAC(tags: [(AVMetadataIdentifier, String)], fileExtension: String) async throws -> URL {
        let url = temporaryURL(fileExtension)
        let writer = try AVAssetWriter(outputURL: url, fileType: fileExtension == "mov" ? .mov : .m4a)
        writer.metadata = tags.map { identifier, value in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw TestFailure("writer didn't start") }
        writer.startSession(atSourceTime: .zero)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        let frames = 44_100 * 2
        var samples = [Float](repeating: 0, count: frames)
        for index in 0..<frames { samples[index] = 0.3 * sin(Float(index) * 0.06) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: frames * 4, flags: 0, blockBufferOut: &block
        )
        samples.withUnsafeBytes {
            _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: frames * 4)
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sampleSize = 4
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(
            allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: format.formatDescription, sampleCount: frames, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample
        )
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        guard let sample, input.append(sample) else { throw TestFailure("writer didn't take the audio") }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw TestFailure("writer didn't finish") }
        return url
    }

    private static func testStereoFloatWAVBecomesCanonicalRecording() throws {
        let source = try writeTone(sampleRate: 44_100, channels: 2, seconds: 0.5, fileExtension: "wav", settings: nil)
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        var reported: [Double] = []
        let layout = try CanonicalAudioFileConversion.convert(source, to: output) { reported.append($0) }
        try expectCanonical(output, layout: layout, expectedSeconds: 0.5)
        try expect(reported.last == 1, "progress ends at 1")
        try expect(reported == reported.sorted(), "progress only grows")
    }

    private static func testAACM4ABecomesCanonicalRecording() throws {
        let source = try writeTone(sampleRate: 44_100, channels: 1, seconds: 1, fileExtension: "m4a", settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
        ])
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        let layout = try CanonicalAudioFileConversion.convert(source, to: output)
        try expectCanonical(output, layout: layout, expectedSeconds: 1)
    }

    private static func testInspectEstimatesTheCanonicalSize() throws {
        let source = try writeTone(sampleRate: 48_000, channels: 2, seconds: 2, fileExtension: "wav", settings: nil)
        defer { remove(source) }
        let info = try CanonicalAudioFileConversion.inspect(source)
        try expect(abs(info.duration - 2) < 0.01, "duration")
        try expect(info.estimatedDataByteCount == 64_000, "2 s is 64,000 canonical bytes, got \(info.estimatedDataByteCount)")
        try expect(CanonicalAudioFileConversion.estimatedDataByteCount(frameCount: 0, sampleRate: 48_000) == 0, "no frames")
        try expect(CanonicalAudioFileConversion.maximumDataByteCount == UInt64(UInt32.max) - 37,
                   "the header limit in whole frames")
    }

    /// A destination that is the source fails before touching the file.
    private static func testConvertingOntoTheSourceKeepsIt() throws {
        let source = try writeTone(sampleRate: 44_100, channels: 2, seconds: 0.2, fileExtension: "wav", settings: nil)
        defer { remove(source) }
        let before = try Data(contentsOf: source)
        do {
            try CanonicalAudioFileConversion.convert(source, to: source)
            try expect(false, "converting onto the source must fail")
        } catch CanonicalAudioFileConversionError.conversionFailed {
        }
        try expect(try Data(contentsOf: source) == before, "the source is untouched")

        // The same file under a path that differs only in case.
        let alias = source.deletingLastPathComponent()
            .appendingPathComponent(source.lastPathComponent.uppercased())
        if FileManager.default.fileExists(atPath: alias.path) {
            do {
                try CanonicalAudioFileConversion.convert(source, to: alias)
                try expect(false, "converting onto a case alias of the source must fail")
            } catch CanonicalAudioFileConversionError.conversionFailed {
            }
            try expect(try Data(contentsOf: source) == before, "the source is untouched by its alias")
        }
    }

    private static func testUnreadableFileIsRejectedWithoutOutput() throws {
        let source = temporaryURL("m4a")
        try Data("not audio at all".utf8).write(to: source)
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        try expectThrows(.unreadable) { try CanonicalAudioFileConversion.convert(source, to: output) }
        try expectThrows(.unreadable) { _ = try CanonicalAudioFileConversion.inspect(source) }
        try expect(!FileManager.default.fileExists(atPath: output.path), "no output after a failure")
    }

    private static func testEmptyFileIsRejected() throws {
        let source = try writeTone(sampleRate: 16_000, channels: 1, seconds: 0, fileExtension: "wav", settings: nil)
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        try expectThrows(.empty) { _ = try CanonicalAudioFileConversion.inspect(source) }
        try expectThrows(.empty) { try CanonicalAudioFileConversion.convert(source, to: output) }
        try expect(!FileManager.default.fileExists(atPath: output.path), "no output for an empty file")
    }

    private static func testMacKeepsAnEmptyFileAsAnEmptyRecording() throws {
        let source = try writeTone(sampleRate: 16_000, channels: 1, seconds: 0, fileExtension: "wav", settings: nil)
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        let layout = try CanonicalAudioFileConversion.convert(source, to: output, allowsEmpty: true)
        try expect(layout.dataByteCount == 0, "an empty recording")
        try expect(try CanonicalPCM16WAV.validateFile(at: output, requireNonEmpty: false) == layout, "a valid empty file")
    }

    private static func testChannelMixingIsTheCallersChoice() throws {
        // The tone is only on the left channel.
        let source = try writeTone(sampleRate: 16_000, channels: 2, seconds: 0.5, fileExtension: "wav", settings: nil, silentAfterFirstChannel: true)
        let firstOnly = temporaryURL("wav")
        let mixed = temporaryURL("wav")
        defer { remove(source, firstOnly, mixed) }
        try CanonicalAudioFileConversion.convert(source, to: firstOnly, mixesChannels: false)
        try CanonicalAudioFileConversion.convert(source, to: mixed, mixesChannels: true)
        let firstPeak = try peak(firstOnly)
        let mixedPeak = try peak(mixed)
        try expect(firstPeak > 15_000, "the first channel is kept whole, peak \(firstPeak)")
        try expect(mixedPeak > 3_000 && mixedPeak < firstPeak, "the mix holds both channels, peak \(mixedPeak)")
    }

    private static func peak(_ url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let samples = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        return samples.map { abs(Int($0)) }.max() ?? 0
    }

    private static func testCancellationLeavesNoOutput() async throws {
        let source = try writeTone(sampleRate: 16_000, channels: 1, seconds: 2, fileExtension: "wav", settings: nil)
        let output = temporaryURL("wav")
        defer { remove(source, output) }
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try CanonicalAudioFileConversion.convert(source, to: output)
        }
        do {
            _ = try await task.value
            throw TestFailure("a cancelled conversion must throw")
        } catch is CancellationError {
        }
        try expect(!FileManager.default.fileExists(atPath: output.path), "no output after cancelling")
    }

    // MARK: - Helpers

    private static func expectCanonical(_ url: URL, layout: CanonicalPCM16WAVLayout, expectedSeconds: Double) throws {
        let validated = try CanonicalPCM16WAV.validateFile(at: url)
        try expect(validated == layout, "returned layout matches the file")
        try expect(layout.dataOffset == 44, "plain 44-byte header")
        try expect(abs(layout.duration - expectedSeconds) < 0.05, "duration \(layout.duration)")
        let data = try Data(contentsOf: url)
        let samples = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        try expect(samples.contains { abs(Int($0)) > 1_000 }, "the tone survives the conversion")
    }

    /// A 440 Hz tone, the same on every channel.
    private static func writeTone(
        sampleRate: Double,
        channels: AVAudioChannelCount,
        seconds: Double,
        fileExtension: String,
        settings: [String: Any]?,
        silentAfterFirstChannel: Bool = false
    ) throws -> URL {
        let url = temporaryURL(fileExtension)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let frames = AVAudioFrameCount(sampleRate * seconds)
        do {
            let floatWAV: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: Int(channels),
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let file = try AVAudioFile(forWriting: url, settings: settings ?? floatWAV)
            if frames > 0 {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
                buffer.frameLength = frames
                for channel in 0..<Int(channels) {
                    let samples = buffer.floatChannelData![channel]
                    for frame in 0..<Int(frames) {
                        samples[frame] = channel > 0 && silentAfterFirstChannel
                            ? 0
                            : 0.5 * sin(2 * .pi * 440 * Float(frame) / Float(sampleRate))
                    }
                }
                try file.write(from: buffer)
            }
        }
        return url
    }

    private static func temporaryURL(_ fileExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-import-test-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
    }

    private static func remove(_ urls: URL...) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    private static func expectThrows(_ expected: CanonicalAudioFileConversionError, _ body: () throws -> Void) throws {
        do {
            try body()
        } catch let error as CanonicalAudioFileConversionError {
            try expect(error == expected, "expected \(expected), got \(error)")
            return
        }
        throw TestFailure("expected \(expected)")
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message) }
    }

    struct TestFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
