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

public struct MusicLighting {
    private static let silenceFloor = 0.001 // -60 dBFS
    private static let anchors = [35.0, 320.0, 215.0]
    private static let emptySpectrum = Array(repeating: 0.0, count: 24)
    private static let ledPositions: [(id: Int, x: Double, distance: Double)] = {
        let layout = KeyboardLayout.f75Max
        let keys = layout.keys.compactMap { key -> (Int, Double, Double)? in
            guard let index = F75MaxLighting.ledIndex(for: key.id) else { return nil }
            return (index, Double(key.frame.midX / layout.size.width), Double(key.frame.midY / layout.size.height))
        }
        return (keys + [(97, 0.68, 0.9), (98, 0.74, 0.9)]).map { id, x, y in
            (id, x, hypot((x - 0.5) * 2, (y - 0.5) * 0.65))
        }
    }()

    private let sampleRate: Double
    private let windowSize: Int
    private let hopSize: Int
    private let frequencyBands: [Int]
    private let gradientBands: [Int]
    private var fft: MusicFFT
    private var batch: [StereoSample] = []
    private var window: [StereoSample]
    private var cursor = 0
    private var pendingSamples = 0
    private var samplesInWindow = 0
    private var previousSpectrum: [Double]?
    private var fluxMean = 0.0
    private var fluxVariance = 0.0
    private var reference = 0.008
    private var levels = [0.0, 0.0, 0.0]
    private var balance = [0.0, 0.0, 0.0]
    private var lastCapture: Double?
    private var lastSignal: Double?
    private var lastOutput: Double?
    private var lastAccent: Double?
    private var accentStrength = 0.0
    private var freshAccent = false
    private var visibility = 0.0

    public init(sampleRate: Double) {
        precondition(sampleRate.isFinite && sampleRate > 0)
        self.sampleRate = sampleRate
        // Keep the window close to 43 ms even when the audio output runs at 96 or 192 kHz.
        let sizeExponent = max(8, min(14, Int(log2(sampleRate * (2048.0 / 48_000)).rounded())))
        let size = 1 << sizeExponent
        windowSize = size
        hopSize = size / 4
        fft = MusicFFT(size: size)
        window = Array(repeating: .silence, count: size)
        let frequencies = (0...size / 2).map { Double($0) * sampleRate / Double(size) }
        frequencyBands = frequencies.map { hz in
            guard hz >= 40, hz < 10_000 else { return -1 }
            return min(23, Int(log(hz / 40) / log(250) * 24))
        }
        gradientBands = frequencies.map { hz in
            switch hz {
            case 40..<180: 0
            case 180..<2_000: 1
            case 2_000..<10_000: 2
            default: -1
            }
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
        visibility = hasSignal ? min(1, visibility + elapsed / 0.06) : max(0, visibility - elapsed / 0.22)
        let waveAge = freshAccent ? 0 : lastAccent.map { time - $0 } ?? 1
        if freshAccent { lastAccent = time }
        freshAccent = false
        let cap = min(1, max(0, brightness)) * visibility
        let stops = colorStops()

        let middle = 0.5 + 0.16 * (balance[0] - balance[2])
        let colors = Dictionary(uniqueKeysWithValues: Self.ledPositions.map { id, x, distance in
            let segment = x < middle ? 0 : 1
            let fraction = segment == 0 ? x / middle : (x - middle) / (1 - middle)
            let base = stops[segment].mixed(with: stops[segment + 1], fraction: fraction)
            let edge = max(0, 1 - abs(distance - waveAge * 4.2) / 0.30)
            let wave = waveAge < 0.30 ? edge * accentStrength * (1 - waveAge / 0.33) : 0
            return (id, base.mixed(with: MusicColor(lightness: 0.91, chroma: 0.09, hue: base.hue + 28),
                                     fraction: min(0.9, wave)).rgb(cap: cap))
        })
        return MusicLightingFrame(colors: colors, hasSignal: hasSignal)
    }

    private mutating func analyze(at time: Double) {
        let rms = sqrt(window.reduce(0) { $0 + $1.power } / Double(windowSize))
        let step = Double(hopSize) / sampleRate
        guard rms >= Self.silenceFloor else {
            previousSpectrum = Self.emptySpectrum
            return
        }
        lastSignal = time
        let gainTime = rms > reference ? 0.45 : 2.5
        reference += (max(0.008, rms) - reference) * (1 - exp(-step / gainTime))
        fft.calculate(window, start: cursor)
        var spectrum = Array(repeating: 0.0, count: 24)
        var bands = [0.0, 0.0, 0.0]
        for index in frequencyBands.indices where frequencyBands[index] >= 0 {
            let power = fft.power(bin: index)
            spectrum[frequencyBands[index]] += power
            bands[gradientBands[index]] += power
        }
        spectrum = spectrum.map { log1p(32 * sqrt($0)) }
        if let previous = previousSpectrum {
            var flux = 0.0
            for index in spectrum.indices {
                let localPeak = max(previous[max(0, index - 1)], previous[index], previous[min(23, index + 1)])
                flux += max(0, spectrum[index] - localPeak) * (index < 7 ? 1.7 : 1.0)
            }
            let threshold = max(0.035, fluxMean + 3 * sqrt(fluxVariance))
            if flux > threshold, lastAccent.map({ time - $0 >= 0.15 }) ?? true, !freshAccent {
                accentStrength = min(1, 0.55 + 0.35 * (flux - threshold) / max(0.035, threshold))
                freshAccent = true
            }
            // Keep large attacks from training the noise estimate up to their own level.
            let difference = min(flux, threshold) - fluxMean
            let smoothing = 1 - exp(-step / 0.65)
            fluxMean += smoothing * difference
            fluxVariance = (1 - smoothing) * (fluxVariance + smoothing * difference * difference)
        }
        previousSpectrum = spectrum
        let total = max(0.000_000_001, bands.reduce(0, +))
        let loudness = sqrt(min(1, rms / reference))
        for index in bands.indices {
            let target = sqrt(bands[index] / total) * loudness
            let timeConstant = target > levels[index] ? 0.045 : 0.18
            levels[index] += (target - levels[index]) * (1 - exp(-step / timeConstant))
            balance[index] += (bands[index] / total - balance[index]) * (1 - exp(-step / 0.28))
        }
    }

    private func colorStops() -> [MusicColor] {
        Self.anchors.indices.map { index in
            let offset = 42 * (balance[(index + 1) % 3] - balance[(index + 2) % 3])
            let energy = levels[index]
            return MusicColor(lightness: 0.21 + 0.57 * energy, chroma: 0.05 + 0.12 * energy,
                              hue: Self.anchors[index] + offset)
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
