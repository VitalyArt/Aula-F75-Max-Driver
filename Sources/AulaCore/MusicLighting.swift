import Foundation

/// A bounded stereo PCM buffer. The producer can skip a callback if the reader holds the lock.
public final class MusicPCMBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var samples: [StereoSample]
    private var cursor = 0
    private var count = 0
    private var overflow = false

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        samples = Array(repeating: .silence, count: capacity)
    }

    public func append(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int, stride: Int) {
        guard frames > 0, lock.try() else { return }
        defer { lock.unlock() }
        for index in max(0, frames - capacity)..<frames {
            let offset = index * stride
            let first = left?[offset] ?? 0
            let second = right?[offset] ?? first
            samples[cursor] = StereoSample(left: first.isFinite ? first : 0, right: second.isFinite ? second : 0)
            cursor += 1
            if cursor == capacity { cursor = 0 }
        }
        overflow = overflow || frames > capacity - count
        count = min(capacity, count + frames)
    }

    fileprivate func drain(into batch: inout [StereoSample]) -> Bool {
        batch.removeAll(keepingCapacity: true)
        lock.lock()
        defer { lock.unlock() }
        let first = (cursor - count + capacity) % capacity
        let end = min(first + count, capacity)
        batch.append(contentsOf: samples[first..<end])
        batch.append(contentsOf: samples[0..<(count - (end - first))])
        let dropped = overflow
        count = 0
        overflow = false
        return dropped
    }
}

private struct StereoSample {
    var left: Float
    var right: Float

    static let silence = StereoSample(left: 0, right: 0)

    var power: Double { (Double(left) * Double(left) + Double(right) * Double(right)) * 0.5 }
}

public struct MusicLightingFrame {
    public let colors: [Int: UInt32]
    public let hasSignal: Bool
}

public enum MusicLightingEffect: Int, CaseIterable, Sendable {
    case hybridBeatWave = 0
    case spectrumAnalyzer = 1
    case bassRipple = 2
    case frequencyZones = 3
    case spectralWaterfall = 4
    case reactivePlasma = 5

    public var title: String {
        switch self {
        case .hybridBeatWave: "Hybrid Beat Wave"
        case .spectrumAnalyzer: "Spectrum Analyzer"
        case .bassRipple: "Bass Ripple"
        case .frequencyZones: "Frequency Zones"
        case .spectralWaterfall: "Spectral Waterfall"
        case .reactivePlasma: "Reactive Plasma"
        }
    }
}

public struct MusicLighting {
    private static let silenceFloor = 0.001 // -60 dBFS
    private static let bandCount = 32
    private static let emptySpectrum = Array(repeating: 0.0, count: bandCount)
    private static let historyInterval = 0.085
    private static let rowCount = 6
    private static let melMin = mel(20)
    private static let melSpan = mel(16_000) - melMin
    private static let fluxRegions = (0..<bandCount).map { index in
        let center = melMin + melSpan * Double(index + 1) / Double(bandCount + 1)
        return center < mel(330) ? 0 : center < mel(2_000) ? 1 : 2
    }

    private struct LED {
        let id: Int
        let x: Double
        let y: Double
        let row: Int
        let distance: Double
        let band: Double

        init(id: Int, x: Double, y: Double, row: Int) {
            self.id = id
            self.x = x
            self.y = y
            self.row = row
            distance = hypot((x - 0.5) * 2, (y - 0.5) * 0.65)
            // Spread bass and midrange across more columns than a linear frequency axis.
            let frequency = 55 * pow(14_000 / 55, x)
            let melFraction = (MusicLighting.mel(frequency) - MusicLighting.melMin) / MusicLighting.melSpan
            band = min(Double(MusicLighting.bandCount - 1),
                       max(0, melFraction * Double(MusicLighting.bandCount + 1) - 1))
        }

        func energy(in spectrum: [Double]) -> Double {
            let lower = Int(band)
            let upper = min(lower + 1, spectrum.count - 1)
            return spectrum[lower] + (spectrum[upper] - spectrum[lower]) * (band - Double(lower))
        }
    }

    private static let ledPositions: [LED] = {
        let layout = KeyboardLayout.f75Max
        let keys = layout.keys.compactMap { key -> LED? in
            guard let index = F75MaxLighting.ledIndex(for: key.id) else { return nil }
            return LED(id: index, x: Double(key.frame.midX / layout.size.width),
                       y: Double(key.frame.midY / layout.size.height), row: key.row)
        }
        return keys + [LED(id: 97, x: 0.68, y: 0.9, row: 5), LED(id: 98, x: 0.74, y: 0.9, row: 5)]
    }()
    private static let darkFrame = Dictionary(uniqueKeysWithValues: ledPositions.map { ($0.id, UInt32(0)) })

    private let sampleRate: Double
    private let effect: MusicLightingEffect
    private let windowSize: Int
    private let hopSize: Int
    private let bins: [FrequencyBin]
    private var fft: MusicFFT
    private var batch: [StereoSample] = []
    private var window: [StereoSample]
    private var cursor = 0
    private var pendingSamples = 0
    private var samplesInWindow = 0
    private var previousSpectrum: [Double]?
    private var spectrum = Self.emptySpectrum
    private var levels = [0.0, 0.0, 0.0]
    private var balance = [0.0, 0.0, 0.0]
    private var reference = 0.008
    private var bassOnset = OnsetDetector(cooldown: 0.14)
    private var midOnset = OnsetDetector(cooldown: 0.12)
    private var trebleOnset = OnsetDetector(cooldown: 0.10)
    private var waves: [BassWave] = []
    private var midAccent: Accent?
    private var trebleAccent: Accent?
    private var lowMid = 0.0
    private var highMid = 0.0
    private var trebleBalance = 0.0
    private var history = Array(repeating: Self.emptySpectrum, count: rowCount)
    private var historyCursor = 0
    private var lastHistory: Double?
    private var lastCapture: Double?
    private var lastSignal: Double?
    private var lastOutput: Double?
    private var visibility = 0.0
    private var motion = 0.0

    public init(sampleRate: Double, effect: MusicLightingEffect = .hybridBeatWave) {
        precondition(sampleRate.isFinite && sampleRate > 0)
        self.sampleRate = sampleRate
        self.effect = effect
        // Keep the window close to 43 ms even when the audio output runs at 96 or 192 kHz.
        let sizeExponent = max(8, min(14, Int(log2(sampleRate * (2048.0 / 48_000)).rounded())))
        let size = 1 << sizeExponent
        windowSize = size
        hopSize = size / 4
        fft = MusicFFT(size: size)
        window = Array(repeating: .silence, count: size)
        let boundaries = [60.0, 250, 500, 2_000, 4_000, 6_000]
        // Adjacent triangular Mel filters share each bin's power.
        bins = (1...size / 2).compactMap { index in
            let hz = Double(index) * sampleRate / Double(size)
            guard hz >= 20, hz < 16_000 else { return nil }
            let position = (Self.mel(hz) - Self.melMin) / Self.melSpan * Double(Self.bandCount + 1) - 1
            let lower = Int(position.rounded(.down))
            return FrequencyBin(index: index, lowerBand: lower, upperWeight: position - Double(lower),
                                range: boundaries.firstIndex { hz < $0 } ?? boundaries.count)
        }
        batch.reserveCapacity(Int(sampleRate * 0.2))
    }

    /// Call from the consumer using a monotonic clock, immediately before sending the frame.
    public mutating func frame(from pcm: MusicPCMBuffer, at time: Double, brightness: Double) -> MusicLightingFrame {
        let overflow = pcm.drain(into: &batch)
        if overflow || (lastCapture.map { time - $0 > 0.20 } ?? false) {
            samplesInWindow = 0
            pendingSamples = 0
            previousSpectrum = nil
        }
        if !batch.isEmpty { lastCapture = time }
        for (index, sample) in batch.enumerated() {
            window[cursor] = sample
            cursor = (cursor + 1) % windowSize
            samplesInWindow = min(samplesInWindow + 1, windowSize)
            pendingSamples += 1
            if samplesInWindow == windowSize, pendingSamples >= hopSize {
                let sampleTime = time - Double(batch.count - 1 - index) / sampleRate
                analyze(at: sampleTime)
                pendingSamples = 0
            }
        }

        let hasSignal = lastSignal.map { time - $0 < 0.16 } ?? false
        let elapsed = max(0, time - (lastOutput ?? time - 0.05))
        lastOutput = time
        let wasVisible = visibility > 0
        visibility = hasSignal ? min(1, visibility + elapsed / 0.06) : max(0, visibility - elapsed / 0.22)
        let cap = min(1, max(0, brightness)) * visibility
        waves.removeAll { time - $0.accent.time >= 0.8 }
        if !hasSignal, visibility == 0 {
            if wasVisible {
                waves.removeAll(keepingCapacity: true)
                spectrum = Self.emptySpectrum
                history = Array(repeating: Self.emptySpectrum, count: Self.rowCount)
                lastHistory = nil
            }
            return MusicLightingFrame(colors: Self.darkFrame, hasSignal: false)
        }

        let mid = midAccent?.glow(at: time, decay: 9) ?? 0
        let treble = trebleAccent?.glow(at: time, decay: 16) ?? 0
        let colors = Dictionary(uniqueKeysWithValues: Self.ledPositions.map { led in
            (led.id, color(for: led, at: time, mid: mid, treble: treble).rgb(cap: cap))
        })
        return MusicLightingFrame(colors: colors, hasSignal: hasSignal)
    }

    private static func mel(_ frequency: Double) -> Double {
        log1p(frequency / 700)
    }

    private mutating func analyze(at time: Double) {
        let rms = sqrt(window.reduce(0) { $0 + $1.power } / Double(windowSize))
        let step = Double(hopSize) / sampleRate
        var melPower = Self.emptySpectrum
        var ranges = Array(repeating: 0.0, count: 7)
        if rms >= Self.silenceFloor {
            lastSignal = time
            reference += (max(0.008, rms) - reference) * (1 - exp(-step / (rms > reference ? 0.35 : 4)))
            fft.calculate(window, start: cursor)
            for bin in bins {
                let power = fft.power(bin: bin.index)
                if bin.lowerBand >= 0 {
                    melPower[bin.lowerBand] += power * (1 - bin.upperWeight)
                }
                if bin.lowerBand + 1 < Self.bandCount {
                    melPower[bin.lowerBand + 1] += power * bin.upperWeight
                }
                ranges[bin.range] += power
            }
        }

        let compressed = melPower.map { log1p(3 * sqrt($0) / max(0.035, reference)) }
        if let previous = previousSpectrum, rms >= Self.silenceFloor {
            detectOnsets(in: compressed, after: previous, ranges: ranges, at: time, step: step)
        }
        previousSpectrum = compressed

        let regions = [ranges[0] + ranges[1], ranges[2] + ranges[3], ranges[4] + ranges[5] + ranges[6]]
        let total = max(1e-9, regions.reduce(0, +))
        let loudness = rms >= Self.silenceFloor ? sqrt(min(1, rms / reference)) : 0
        for index in regions.indices {
            let share = regions[index] / total
            let weighted = sqrt(share) * loudness
            levels[index] = Self.smooth(levels[index], toward: weighted, step: step)
            balance[index] += (share - balance[index]) * (1 - exp(-step / 0.28))
        }
        for index in spectrum.indices {
            let intensity = min(1, 1.9 * sqrt(melPower[index] / total) * loudness)
            spectrum[index] = Self.smooth(spectrum[index], toward: intensity, step: step)
        }
        lowMid = Self.smooth(lowMid, toward: sqrt(ranges[2] / total) * loudness, step: step)
        highMid = Self.smooth(highMid, toward: sqrt(ranges[4] / total) * loudness, step: step)
        trebleBalance = Self.smooth(trebleBalance, toward: ranges[6] / max(1e-9, ranges[5] + ranges[6]), step: step)
        let midMotion = sqrt(ranges[3] / total) * loudness
        motion = (motion + step * (1.1 * midMotion + 0.3 * levels[0])).truncatingRemainder(dividingBy: 2 * .pi)
        if effect == .spectralWaterfall, lastHistory.map({ time - $0 >= Self.historyInterval }) ?? true {
            history[historyCursor] = spectrum
            historyCursor = (historyCursor + 1) % Self.rowCount
            lastHistory = time
        }
    }

    private static func smooth(_ current: Double, toward target: Double, step: Double) -> Double {
        current + (target - current) * (1 - exp(-step / (target > current ? 0.022 : 0.19)))
    }

    private mutating func detectOnsets(in current: [Double], after previous: [Double], ranges: [Double],
                                       at time: Double, step: Double) {
        var flux = [0.0, 0.0, 0.0]
        for index in current.indices {
            // Compare nearby bins to keep vibrato from registering as repeated attacks.
            let localPeak = max(previous[max(0, index - 1)], previous[index],
                                previous[min(Self.bandCount - 1, index + 1)])
            flux[Self.fluxRegions[index]] += max(0, current[index] - localPeak)
        }
        let bass = ranges[0] + ranges[1]
        // Sharp treble attacks can leak into the lower FFT bins.
        let bassFlux = bass > 0.04 * ranges.reduce(0, +) ? flux[0] : 0
        if let accent = bassOnset.update(bassFlux, at: time, step: step) {
            waves.append(BassWave(accent: accent, width: 0.17 + 0.08 * ranges[0] / bass))
        }
        if let accent = midOnset.update(flux[1], at: time, step: step) { midAccent = accent }
        if let accent = trebleOnset.update(flux[2], at: time, step: step) { trebleAccent = accent }
    }

    private func ripple(for led: LED, at time: Double) -> Double {
        min(1, waves.reduce(0) { sum, wave in
            let age = max(0, time - wave.accent.time)
            let edge = (led.distance - age * 4.1) / wave.width
            return sum + wave.accent.strength * exp(-0.5 * edge * edge - 1.6 * age)
        })
    }

    private func color(for led: LED, at time: Double, mid: Double, treble: Double) -> MusicColor {
        switch effect {
        case .hybridBeatWave:
            let middle = 0.5 + 0.16 * (balance[0] - balance[2])
            let region = led.x < middle ? 0 : 1
            let fraction = region == 0 ? led.x / middle : (led.x - middle) / (1 - middle)
            func stop(_ index: Int) -> MusicColor {
                let energy = levels[index]
                let tone = 42 * (balance[(index + 1) % 3] - balance[(index + 2) % 3])
                return MusicColor(lightness: 0.19 + 0.58 * energy + 0.06 * lowMid,
                                  chroma: 0.05 + 0.12 * energy + 0.025 * highMid,
                                  hue: [35.0, 320, 215][index] + tone + 14 * sin(motion) + mid * 24)
            }
            var base = stop(region).mixed(with: stop(region + 1), fraction: fraction)
            base.lightness += 0.10 * led.energy(in: spectrum)
            let pattern = sin(Double(led.id) * 2.4 + (trebleAccent?.time ?? 0) * 19)
            let spark = treble * (0.3 + 0.7 * led.x) * max(0, pattern - 0.5 * trebleBalance)
            let highlight = MusicColor(lightness: 0.93, chroma: 0.09, hue: base.hue + 28)
            return base.mixed(with: highlight, fraction: min(0.95, ripple(for: led, at: time) + spark))

        case .spectrumAnalyzer:
            let level = led.energy(in: spectrum)
            let fill = min(1, max(0, level * Double(Self.rowCount) - Double(Self.rowCount - 1 - led.row)))
            return MusicColor(lightness: fill * 0.76, chroma: fill * 0.15, hue: led.x * 270)

        case .bassRipple:
            let wave = ripple(for: led, at: time)
            return MusicColor(lightness: 0.14 * levels[0] + 0.78 * wave, chroma: 0.15 * wave,
                              hue: 265 + 100 * led.distance)

        case .frequencyZones:
            let region = min(2, Int(led.x * 3))
            let intensity = levels[region]
            return MusicColor(lightness: 0.10 + 0.70 * intensity, chroma: 0.18 * intensity,
                              hue: [350.0, 145, 205][region])

        case .spectralWaterfall:
            let index = (historyCursor + Self.rowCount - led.row - 1) % Self.rowCount
            let energy = led.energy(in: history[index])
            return MusicColor(lightness: 0.78 * energy, chroma: 0.17 * energy,
                              hue: led.x * 280 + Double(led.row) * 11)

        case .reactivePlasma:
            let field = sin(led.x * 8 - led.y * 4 + motion)
            let hue = 250 + 95 * sin(led.x * 6 + led.y * 3 + motion)
            let pulse = waves.last?.accent.glow(at: time, decay: 8) ?? 0
            return MusicColor(lightness: 0.20 + 0.22 * (0.5 + 0.5 * field)
                                  + 0.20 * led.energy(in: spectrum) + 0.28 * pulse,
                              chroma: 0.14, hue: hue)
        }
    }

    private struct FrequencyBin {
        let index: Int
        let lowerBand: Int
        let upperWeight: Double
        let range: Int
    }

    private struct Accent {
        let time: Double
        let strength: Double

        func glow(at now: Double, decay: Double) -> Double {
            strength * exp(-max(0, now - time) * decay)
        }
    }

    private struct BassWave {
        let accent: Accent
        let width: Double
    }

    private struct OnsetDetector {
        let cooldown: Double
        private var mean = 0.0
        private var variance = 0.0
        private var last: Double?

        init(cooldown: Double) { self.cooldown = cooldown }

        mutating func update(_ flux: Double, at time: Double, step: Double) -> Accent? {
            let threshold = max(0.045, mean + 3 * sqrt(variance))
            // Keep large attacks from training the noise estimate up to their own level.
            let difference = min(flux, threshold) - mean
            let smoothing = 1 - exp(-step / 0.65)
            mean += smoothing * difference
            variance = (1 - smoothing) * (variance + smoothing * difference * difference)
            guard flux > threshold, last.map({ time - $0 >= cooldown }) ?? true else { return nil }
            last = time
            return Accent(time: time, strength: min(1, 0.52 + 0.35 * (flux - threshold) / threshold))
        }
    }
}

private struct MusicColor {
    var lightness: Double
    var chroma: Double
    var hue: Double

    func mixed(with other: Self, fraction: Double) -> Self {
        let delta = (other.hue - hue + 540).truncatingRemainder(dividingBy: 360) - 180
        return Self(lightness: lightness + (other.lightness - lightness) * fraction,
                    chroma: chroma + (other.chroma - chroma) * fraction, hue: hue + delta * fraction)
    }

    func rgb(cap: Double) -> UInt32 {
        guard cap > 0 else { return 0 }
        let angle = hue * .pi / 180
        let a = chroma * cos(angle)
        let b = chroma * sin(angle)
        let lp = lightness + 0.3963377774 * a + 0.2158037573 * b
        let mp = lightness - 0.1055613458 * a - 0.0638541728 * b
        let sp = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l = lp * lp * lp
        let m = mp * mp * mp
        let s = sp * sp * sp

        func encode(_ linear: Double) -> UInt32 {
            let value = min(1, max(0, linear))
            let srgb = value < 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return UInt32((srgb * cap * 255).rounded())
        }
        let red = encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
        let green = encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
        let blue = encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        return red << 16 | green << 8 | blue
    }
}

/// A radix-2 FFT packs the two real channels into one complex transform.
/// The sum of the powers of the mirrored bins gives their combined energy.
private struct MusicFFT {
    private let size: Int
    private let bitReversal: [Int]
    private let window: [Double]
    private let rotations: [(Double, Double)]
    private var real: [Double]
    private var imaginary: [Double]

    init(size: Int) {
        self.size = size
        let bits = size.trailingZeroBitCount
        bitReversal = (0..<size).map { index in
            (0..<bits).reduce(0) { ($0 << 1) | ((index >> $1) & 1) }
        }
        window = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size)) }
        rotations = (0..<size / 2).map {
            let angle = -2 * Double.pi * Double($0) / Double(size)
            return (cos(angle), sin(angle))
        }
        real = Array(repeating: 0, count: size)
        imaginary = real
    }

    mutating func calculate(_ samples: [StereoSample], start: Int) {
        for index in 0..<size {
            let sample = samples[(start + index) % size]
            let output = bitReversal[index]
            real[output] = Double(sample.left) * window[index]
            imaginary[output] = Double(sample.right) * window[index]
        }
        var span = 2
        while span <= size {
            let half = span / 2
            for base in stride(from: 0, to: size, by: span) {
                for offset in 0..<half {
                    let first = base + offset
                    let second = first + half
                    let (cosine, sine) = rotations[offset * size / span]
                    let x = real[second] * cosine - imaginary[second] * sine
                    let y = real[second] * sine + imaginary[second] * cosine
                    real[second] = real[first] - x
                    imaginary[second] = imaginary[first] - y
                    real[first] += x
                    imaginary[first] += y
                }
            }
            span *= 2
        }
    }

    func power(bin: Int) -> Double {
        let mirror = (size - bin) % size
        return (real[bin] * real[bin] + imaginary[bin] * imaginary[bin] +
                real[mirror] * real[mirror] + imaginary[mirror] * imaginary[mirror]) / Double(size * size)
    }
}
