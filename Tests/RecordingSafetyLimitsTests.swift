import CoreGraphics
import Foundation

/// The limits taken from upstream for timeouts (PR 359) and for the
/// recording waveform (PR 362).
@main
struct RecordingSafetyLimitsTests {
    static func main() {
        for unset in [0, -5, .nan, .infinity, -.infinity] as [Double] {
            precondition(ConfiguredTimeout.seconds(override: unset, defaultSeconds: 20) == 20, "\(unset) uses the default")
        }
        precondition(ConfiguredTimeout.seconds(override: 45, defaultSeconds: 20) == 45)
        precondition(ConfiguredTimeout.seconds(override: 1e300, defaultSeconds: 20) == ConfiguredTimeout.maximumSeconds)
        for (seconds, shown) in [(7.9, 7), (-1, 0), (.nan, 0), (.infinity, 0), (1e300, Int(Int32.max))] as [(Double, Int)] {
            precondition(ConfiguredTimeout.wholeSeconds(seconds) == shown, "\(seconds) shows \(shown)")
        }

        let multipliers: [CGFloat] = [0.35, 0.55, 0.75, 0.9, 1.0, 0.9, 0.75, 0.55, 0.35]
        func bars(_ level: Float, at time: TimeInterval?) -> [CGFloat] {
            multipliers.enumerated().map {
                WaveformAmplitude.barAmplitude(level: level, multiplier: $1, index: $0, pulseTime: time)
            }
        }
        for tick in 0..<240 {
            let time = Double(tick) / 60
            for silent in [0, -1, -.infinity, .nan] as [Float] {
                precondition(bars(silent, at: time).allSatisfy { $0 <= 0.001 }, "silence is flat")
            }
            // Quiet speech still moves, and louder speech is taller.
            precondition(zip(bars(0.12, at: time), bars(0.6, at: time)).allSatisfy { $0 >= 0.05 && $1 > $0 && $1 <= 1 })
        }
        precondition(bars(0.5, at: nil) == multipliers.map { 0.5 * $0 }, "Reduce Motion shows the level only")
        print("RecordingSafetyLimitsTests passed")
    }
}
