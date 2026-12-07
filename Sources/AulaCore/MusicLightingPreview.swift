import Foundation

/// A silent demo that runs the same audio analysis and per-key renderer as live Music.
public struct MusicLightingPreview {
    private static let sampleRate = 48_000
    private static let samplesPerFrame = sampleRate / 20
    private static let demo: [Float] = {
        let bassNotes = [65.0, 82, 98, 73]
        let leadNotes = [520.0, 660, 780, 1_040, 1_320, 1_560, 1_980, 2_150]
        return (0..<(4 * sampleRate)).map { index in
            let time = Double(index) / Double(sampleRate)
            let beat = Int(time * 2)
            let kickAge = time - Double(beat) / 2
            let noteAge = time.truncatingRemainder(dividingBy: 0.25)
            let bass = 0.42 * exp(-kickAge * 19) * sin(2 * .pi * bassNotes[beat / 2] * kickAge)
            let lead = 0.20 * exp(-noteAge * 8) * sin(2 * .pi * leadNotes[Int(time * 4) % 8] * noteAge)
            let hat = 0.08 * exp(-noteAge * 54) * (sin(2 * .pi * 6_880 * noteAge)
                + sin(2 * .pi * 9_230 * noteAge) + sin(2 * .pi * 12_740 * noteAge))
            return Float(bass + lead + hat)
        }
    }()

    private let pcm = MusicPCMBuffer(capacity: samplesPerFrame)
    private var lighting: MusicLighting
    private var position = 0

    public init(effect: MusicLightingEffect) {
        lighting = MusicLighting(sampleRate: Double(Self.sampleRate), effect: effect)
        // Prime the analyzer and give history-based effects a populated first snapshot.
        for _ in 0..<10 { _ = nextFrame() }
    }

    public mutating func nextFrame() -> MusicLightingFrame {
        Self.demo.withUnsafeBufferPointer { samples in
            pcm.append(left: samples.baseAddress! + position % samples.count,
                       right: nil, frames: Self.samplesPerFrame, stride: 1)
        }
        position += Self.samplesPerFrame
        return lighting.frame(from: pcm, at: Double(position) / Double(Self.sampleRate), brightness: 1)
    }
}
