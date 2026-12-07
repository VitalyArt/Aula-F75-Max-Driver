import Foundation
import XCTest
@testable import AulaCore

final class MusicLightingTests: XCTestCase {
    func testEqualVolumeBassAndTrebleLightDifferentAreas() {
        var bass = Source()
        var treble = Source()
        let bassFrame = bass.play(count: 24) { 0.15 * sin(2 * .pi * 90 * $0) }.last!
        let trebleFrame = treble.play(count: 24) { 0.15 * sin(2 * .pi * 4_000 * $0) }.last!
        XCTAssertTrue(bassFrame.hasSignal)
        XCTAssertTrue(trebleFrame.hasSignal)
        XCTAssertEqual(Set(bassFrame.colors.keys), Set(F75MaxLighting.orderedLEDs))
        XCTAssertGreaterThan(Set(bassFrame.colors.values).count, 16)
        XCTAssertGreaterThan(light(bassFrame, "A"), light(trebleFrame, "A") + 100)
        XCTAssertGreaterThan(light(trebleFrame, "PgDn"), light(bassFrame, "PgDn") + 100)
    }

    func testBassRemainsVisibleOnHighSampleRateOutput() {
        var bass = Source(sampleRate: 192_000)
        let frame = bass.play(count: 10) { 0.15 * sin(2 * .pi * 60 * $0) }.last!
        XCTAssertGreaterThan(light(frame, "A"), light(frame, "PgDn") + 100)
    }

    func testAttackStartsMovingAccentOverSteadyBackground() {
        var music = Source()
        var reference = Source()
        let tone: (Double) -> Double = { 0.16 * sin(2 * .pi * 440 * $0) }
        _ = music.play(count: 24, tone)
        _ = reference.play(count: 24, tone)
        let accented = music.play(count: 8) { time in
            let offset = time - 1.205
            let kick = offset >= 0 && offset < 0.04 ? 0.50 * sin(2 * .pi * 90 * offset) * exp(-offset * 60) : 0
            return tone(time) + kick
        }
        let background = reference.play(count: 8, tone)
        func difference(_ frame: Int, _ key: String) -> Int {
            light(accented[frame], key) - light(background[frame], key)
        }
        XCTAssertGreaterThan(difference(0, "H"), difference(0, "PgDn") + 50)
        XCTAssertGreaterThan(difference(3, "A"), difference(2, "A") + 30)
        XCTAssertGreaterThan(difference(4, "PgDn"), difference(4, "H") + 50)
        XCTAssertLessThan(abs(difference(7, "H")), 25)
    }

    func testVibratoDoesNotTriggerRepeatedWaves() {
        var music = Source()
        let frames = music.play(count: 70) { time in
            0.15 * sin(2 * .pi * 440 * time + 0.75 * sin(2 * .pi * 6 * time))
        }.dropFirst(20)
        let center = frames.map { light($0, "H") }
        XCTAssertLessThan(center.max()! - center.min()!, 40)
    }

    func testSilenceFadeAndRecoveryWithAntiPhaseStereoAndBrightnessLimit() {
        var music = Source()
        let tone: (Double) -> Double = { 0.2 * sin(2 * .pi * 600 * $0) }
        let sounding = music.play(count: 10, antiPhase: true, brightness: 0.4, tone).last!
        XCTAssertTrue(sounding.hasSignal)
        XCTAssertGreaterThan(light(sounding, "H"), 0)
        XCTAssertTrue(sounding.colors.values.allSatisfy {
            ($0 >> 16) <= 102 && ($0 >> 8 & 255) <= 102 && ($0 & 255) <= 102
        })
        let pause = music.play(count: 12) { _ in 0 }
        XCTAssertGreaterThan(light(pause[0], "H"), 0)
        XCTAssertFalse(pause.last!.hasSignal)
        XCTAssertTrue(pause.last!.colors.values.allSatisfy { $0 == 0 })
        let resumed = music.play(count: 4, tone).last!
        XCTAssertTrue(resumed.hasSignal)
        XCTAssertGreaterThan(light(resumed, "H"), 0)
    }

    func testAllEffectsProduceDistinctFramesAndFadeWithoutAudio() {
        var palettes = Set<[UInt32]>()
        for effect in MusicLightingEffect.allCases {
            var source = Source(effect: effect)
            let playing = source.play(count: 12, brightness: 0.5) {
                0.18 * sin(2 * .pi * 90 * $0)
                    + 0.13 * sin(2 * .pi * 900 * $0)
                    + 0.13 * sin(2 * .pi * 6_000 * $0)
            }.last!
            let palette = F75MaxLighting.orderedLEDs.compactMap { playing.colors[$0] }
            XCTAssertTrue(playing.hasSignal, effect.title)
            XCTAssertEqual(palette.count, F75MaxLighting.orderedLEDs.count, effect.title)
            XCTAssertTrue(palette.contains { $0 != 0 }, effect.title)
            XCTAssertTrue(palette.allSatisfy { ($0 >> 16) <= 128 && ($0 >> 8 & 255) <= 128 && ($0 & 255) <= 128 })
            palettes.insert(palette)
            let silence = source.play(count: 12) { _ in 0 }.last!
            XCTAssertFalse(silence.hasSignal, effect.title)
            XCTAssertTrue(silence.colors.values.allSatisfy { $0 == 0 }, effect.title)
        }
        XCTAssertEqual(palettes.count, MusicLightingEffect.allCases.count)
    }

    func testDemoPreviewAnimatesAllEffectsAndLoops() {
        var snapshots = Set<[UInt32]>()
        for effect in MusicLightingEffect.allCases {
            var preview = MusicLightingPreview(effect: effect)
            let initial = preview.nextFrame()
            XCTAssertTrue(initial.hasSignal, effect.title)
            XCTAssertTrue(initial.colors.values.contains { $0 != 0 }, effect.title)
            snapshots.insert(F75MaxLighting.orderedLEDs.compactMap { initial.colors[$0] })
            let frames = (0..<12).map { _ in preview.nextFrame() }
            XCTAssertTrue(frames.contains { $0.colors != initial.colors }, effect.title)
        }
        XCTAssertEqual(snapshots.count, MusicLightingEffect.allCases.count)
        var looping = MusicLightingPreview(effect: .hybridBeatWave)
        let loop = (0..<90).map { _ in looping.nextFrame() }
        XCTAssertTrue(loop.allSatisfy(\.hasSignal))
    }

    func testBassRippleRespondsToBassAttacksRatherThanTrebleAttacks() {
        var bass = Source(effect: .bassRipple)
        var treble = Source(effect: .bassRipple)
        _ = bass.play(count: 8) { _ in 0 }
        _ = treble.play(count: 8) { _ in 0 }
        let kick = bass.play(count: 3) { 0.2 * sin(2 * .pi * 90 * $0) }
        let hat = treble.play(count: 3) { 0.2 * sin(2 * .pi * 7_000 * $0) }
        XCTAssertGreaterThan(kick.map { light($0, "H") }.max()!, 100)
        XCTAssertLessThan(hat.map { light($0, "H") }.max()!, 10)
    }

    func testWaterfallMovesRecentBassIntoOlderRowsWhileAnalyzerShowsCurrentSpectrum() {
        func changingTone(_ time: Double) -> Double {
            0.18 * sin(2 * .pi * (time < 0.6 ? 90 : 11_800) * time)
        }
        var waterfall = Source(effect: .spectralWaterfall)
        var analyzer = Source(effect: .spectrumAnalyzer)
        let history = waterfall.play(count: 18, changingTone).last!
        let bass = analyzer.play(count: 12, changingTone).last!
        let treble = analyzer.play(count: 9, changingTone).last!
        XCTAssertGreaterThan(light(history, "Ctrl"), light(history, "Esc") + 80)
        XCTAssertGreaterThan(light(treble, "Right"), light(bass, "Right") + 100)
        XCTAssertLessThan(light(treble, "Ctrl"), light(bass, "Ctrl") - 100)
    }

    func testPerKeyFrameKeepsLEDOrderAndZeroPadding() {
        let colors: [Int: UInt32] = [96: 0xC41209, 99: 0x42FA11, 100: 0x012345, 102: 0xF01252]
        let frame = F75MaxLighting.realtimeFrame(colors: colors)
        XCTAssertEqual(frame.count, 512)
        for (index, led) in F75MaxLighting.orderedLEDs.enumerated() {
            let rgb = colors[led, default: 0]
            XCTAssertEqual(Array(frame[(index * 4)..<(index * 4 + 4)]), [
                UInt8(led), UInt8(truncatingIfNeeded: rgb >> 16),
                UInt8(truncatingIfNeeded: rgb >> 8), UInt8(truncatingIfNeeded: rgb)
            ])
        }
        XCTAssertTrue(frame.dropFirst(F75MaxLighting.orderedLEDs.count * 4).allSatisfy { $0 == 0 })
    }

    private func light(_ frame: MusicLightingFrame, _ key: String) -> Int {
        let color = frame.colors[F75MaxLighting.ledIndex(for: key)!]!
        return Int(color >> 16) + Int(color >> 8 & 255) + Int(color & 255)
    }

    private struct Source {
        var music: MusicLighting
        let pcm: MusicPCMBuffer
        let sampleRate: Double
        var position = 0

        init(sampleRate: Double = 48_000, effect: MusicLightingEffect = .hybridBeatWave) {
            self.sampleRate = sampleRate
            music = MusicLighting(sampleRate: sampleRate, effect: effect)
            pcm = MusicPCMBuffer(capacity: Int(sampleRate * 0.12))
        }

        mutating func play(count: Int, antiPhase: Bool = false, brightness: Double = 1,
                           _ signal: (Double) -> Double) -> [MusicLightingFrame] {
            let frameCount = Int(sampleRate * 0.05)
            return (0..<count).map { _ in
                let samples = (position..<(position + frameCount)).map { Float(signal(Double($0) / sampleRate)) }
                let right = antiPhase ? samples.map { -$0 } : samples
                samples.withUnsafeBufferPointer { first in
                    right.withUnsafeBufferPointer { second in
                        pcm.append(left: first.baseAddress, right: second.baseAddress, frames: frameCount, stride: 1)
                    }
                }
                position += frameCount
                return music.frame(from: pcm, at: Double(position) / sampleRate, brightness: brightness)
            }
        }
    }
}
