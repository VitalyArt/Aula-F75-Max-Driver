import Foundation

public enum F75MaxLighting {
    // The LED map follows the key matrix. Fn has an LED but is not remappable;
    // the two remaining bottom-row LEDs have no key in our visual layout.
    public static func ledIndex(for keyID: String) -> Int? {
        keyID == "Fn" ? 96 : F75MaxKeymap.index(for: keyID)
    }

    public static let orderedLEDs: [Int] = {
        let indices = KeyboardLayout.f75Max.keys.compactMap { ledIndex(for: $0.id) }
        let arrows = [99, 100, 102]
        return indices.filter { !arrows.contains($0) } + [97, 98] + arrows
    }()

    public static func persistentTable(colors: [Int: UInt32]) -> [UInt8] {
        var table = [UInt8](repeating: 0, count: 9 * AulaConstants.commandLength)
        for index in orderedLEDs {
            let offset = index * 4
            table.replaceSubrange(offset..<(offset + 4), with: record(index: index, color: colors[index, default: 0]))
        }
        table[574] = 0xaa
        table[575] = 0x55
        return table
    }

    public static func realtimeFrame(color: UInt32) -> [UInt8] {
        realtimeFrame { _ in color }
    }

    public static func realtimeFrame(colors: [Int: UInt32]) -> [UInt8] {
        realtimeFrame { colors[$0, default: 0] }
    }

    private static func realtimeFrame(colorForLED: (Int) -> UInt32) -> [UInt8] {
        let bytes = orderedLEDs.flatMap { record(index: $0, color: colorForLED($0)) }
        return bytes + [UInt8](repeating: 0, count: 512 - bytes.count)
    }

    public static func cpuColor(load: Double) -> UInt32 {
        cpuColor(palettePosition: cpuPalettePosition(load: load))
    }

    fileprivate static func cpuPalettePosition(load: Double) -> Double {
        min(1, max(0, (load - 0.20) / 0.70))
    }

    fileprivate static func cpuColor(palettePosition position: Double) -> UInt32 {
        let red = UInt32((255 * min(1, position * 2)).rounded())
        let green = UInt32((255 * min(1, (1 - position) * 2)).rounded())
        return red << 16 | green << 8
    }

    private static func record(index: Int, color: UInt32) -> [UInt8] {
        [UInt8(index), UInt8(truncatingIfNeeded: color >> 16),
         UInt8(truncatingIfNeeded: color >> 8), UInt8(truncatingIfNeeded: color)]
    }
}

public struct CPULighting {
    private var start = 0.0
    private var target: Double?
    private var transitionStart: TimeInterval = 0
    private var lastColor: UInt32?

    public init() {}

    public mutating func nextColor(load: Double?, at now: TimeInterval) -> UInt32? {
        if let load, load.isFinite {
            let position = F75MaxLighting.cpuPalettePosition(load: load)
            if position != target {
                start = displayedPosition(at: now) ?? position
                target = position
                transitionStart = now
            }
        }
        guard let position = displayedPosition(at: now) else { return nil }
        let color = F75MaxLighting.cpuColor(palettePosition: position)
        guard color != lastColor else { return nil }
        lastColor = color
        return color
    }

    private func displayedPosition(at now: TimeInterval) -> Double? {
        guard let target else { return nil }
        let progress = min(1, max(0, (now - transitionStart) / 0.4))
        // Travel along the hue palette, including yellow when crossing the midpoint.
        let eased = progress * progress * (3 - 2 * progress)
        return start + (target - start) * eased
    }
}

public struct WirelessCPULighting {
    private var lastStep: Int?
    private var nextUpdate = 0.0

    public init() {}

    public mutating func nextColor(load: Double, at now: TimeInterval) -> UInt32? {
        guard load.isFinite, now >= nextUpdate else { return nil }
        // The receiver's RGB command can persist the setting. Coalesce small
        // changes and send at most one new color per second.
        let position = F75MaxLighting.cpuPalettePosition(load: load)
        let target = Int((position * 14).rounded())
        let step = lastStep.map { min($0 + 4, max($0 - 4, target)) } ?? target
        guard step != lastStep else { return nil }
        lastStep = step
        nextUpdate = now + 1
        return F75MaxLighting.cpuColor(palettePosition: Double(step) / 14)
    }
}
