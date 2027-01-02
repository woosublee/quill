import Foundation

/// Where to end a piece of a recording so that no word is cut, for an engine
/// that takes only so much audio at a time. The Mac and the iPhone both plan
/// their pieces with it.
extension CanonicalPCM16WAV {
    /// 20 ms at 16 kHz.
    private static let pauseWindowFrameCount: UInt64 = 320
    /// A pause is at least this many quiet windows in a row: 200 ms.
    private static let minimumPauseWindowCount = 10
    private static let quietRMSThreshold: Int64 = 128

    /// The middle of the last pause in the `searchFrameCount` frames before
    /// `nominalEndFrame`, or nil when there is none: the piece then ends at
    /// its nominal end. The same file always gives the same answer.
    public static func lastPause(
        in handle: FileHandle,
        layout: CanonicalPCM16WAVLayout,
        startFrame: UInt64,
        nominalEndFrame: UInt64,
        searchFrameCount: UInt64
    ) throws -> UInt64? {
        let searchStart = max(
            startFrame,
            nominalEndFrame > searchFrameCount ? nominalEndFrame - searchFrameCount : 0
        )
        guard nominalEndFrame > searchStart else { return nil }
        let windowCount = (nominalEndFrame - searchStart) / pauseWindowFrameCount
        guard windowCount >= UInt64(minimumPauseWindowCount) else { return nil }

        try handle.seek(toOffset: layout.dataOffset + searchStart * UInt64(bytesPerFrame))
        // Read at once: one small read per window adds up over a long recording.
        let windowByteCount = Int(pauseWindowFrameCount * UInt64(bytesPerFrame))
        let searchByteCount = Int(windowCount) * windowByteCount
        guard let searched = try handle.read(upToCount: searchByteCount), searched.count == searchByteCount else {
            throw CanonicalPCM16WAVError.truncatedPayload
        }
        var pauseStart: UInt64?
        var quietWindows = 0
        var lastPause: UInt64?
        func endPause() {
            if let start = pauseStart, quietWindows >= minimumPauseWindowCount {
                let middle = start + UInt64(quietWindows) * pauseWindowFrameCount / 2
                if middle > startFrame { lastPause = middle }
            }
            pauseStart = nil
            quietWindows = 0
        }
        for index in 0..<windowCount {
            try Task.checkCancellation()
            let first = searched.startIndex + Int(index) * windowByteCount
            if isQuiet(searched[first..<first + windowByteCount]) {
                if pauseStart == nil { pauseStart = searchStart + index * pauseWindowFrameCount }
                quietWindows += 1
            } else {
                endPause()
            }
        }
        endPause()
        return lastPause
    }

    private static func isQuiet(_ data: Data) -> Bool {
        let frames = data.count / Int(bytesPerFrame)
        let squareSum = data.withUnsafeBytes { bytes in
            (0..<frames).reduce(Int64(0)) { sum, frame in
                let sample = Int64(Int16(littleEndian: bytes.loadUnaligned(
                    fromByteOffset: frame * Int(bytesPerFrame), as: Int16.self
                )))
                return sum + sample * sample
            }
        }
        return squareSum <= quietRMSThreshold * quietRMSThreshold * Int64(frames)
    }
}
