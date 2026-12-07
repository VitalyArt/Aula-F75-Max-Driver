import Foundation

public struct KeyboardMacro: Codable, Equatable, Identifiable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let usage: UInt8
        public let pressed: Bool
        public var delayMilliseconds: UInt16

        public init(usage: UInt8, pressed: Bool, delayMilliseconds: UInt16) {
            self.usage = usage
            self.pressed = pressed
            self.delayMilliseconds = delayMilliseconds
        }
    }

    public let id: UUID
    public var name: String
    public var events: [Event]

    public init(id: UUID = UUID(), name: String = "", events: [Event] = []) {
        self.id = id
        self.name = name
        self.events = events
    }

    public var hasBalancedEvents: Bool {
        var held: Set<UInt8> = []
        for event in events {
            guard KeymapAction.key(event.usage).isSupported else { return false }
            if event.pressed {
                guard held.insert(event.usage).inserted else { return false }
            } else {
                guard held.remove(event.usage) != nil else { return false }
            }
        }
        return !events.isEmpty && held.isEmpty
    }
}

public enum F75MaxMacros {
    public static let slotCount = 100
    public static let recordBudget = 2700 / 8

    /// Slot numbers follow library order. Keep existing indices stable across writes.
    public static func payload(for macros: [KeyboardMacro]) throws -> [UInt8] {
        var bytes = try encodedLibrary(macros)
        let pageSize = AulaConstants.commandLength
        let length = ((bytes.count + pageSize - 1) / pageSize + 1) * pageSize
        bytes += [UInt8](repeating: 0, count: length - bytes.count - 2)
        bytes += [0xaa, 0x55]
        return bytes
    }

    public static func wirelessReports(for macros: [KeyboardMacro]) throws -> [[UInt8]] {
        var bytes = try encodedLibrary(macros)
        let chunkSize = AulaWirelessReports.chunkLength
        let (wholeChunks, tailLength) = bytes.count.quotientAndRemainder(dividingBy: chunkSize)
        let reportCount = wholeChunks + (tailLength == 0 ? 1 : 2)
        // The final macro report carries the original remainder in its header
        // and puts the trailer at the end of the padded payload.
        bytes += [UInt8](repeating: 0, count: reportCount * chunkSize - bytes.count - 2)
        bytes += [0xaa, 0x55]
        return (0..<reportCount).map { index in
            let offset = index * chunkSize
            return AulaWirelessReports.chunkReport(command: 0x09, index: index,
                bytes: bytes[offset..<(offset + chunkSize)],
                length: index == reportCount - 1 ? tailLength : chunkSize)
        }
    }

    private static func encodedLibrary(_ macros: [KeyboardMacro]) throws -> [UInt8] {
        guard macros.count <= slotCount,
              macros.allSatisfy(\.hasBalancedEvents),
              Set(macros.map(\.id)).count == macros.count,
              macros.reduce(0, { $0 + $1.events.count + 1 }) <= recordBudget else {
            throw EncodingError.invalidLibrary
        }
        // The OEM table starts with 100 four-byte slot descriptors. Events use
        // eight-byte records with delay in milliseconds, little endian.
        var bytes = [UInt8](repeating: 0, count: slotCount * 4)
        for (slot, macro) in macros.enumerated() {
            let offset = bytes.count
            bytes[slot * 4] = UInt8(truncatingIfNeeded: offset)
            bytes[slot * 4 + 1] = UInt8(offset >> 8)
            let length = macro.events.count * 2
            bytes += [UInt8(truncatingIfNeeded: length), UInt8(length >> 8), 0, 0, 0, 0, 0, 0]
            for event in macro.events {
                let delay = max(10, event.delayMilliseconds)
                bytes += [0, 0, event.usage, event.pressed ? 0xb0 : 0x30,
                          UInt8(truncatingIfNeeded: delay), UInt8(delay >> 8), 0, 0x50]
            }
        }
        return bytes
    }

    public enum EncodingError: LocalizedError {
        case invalidLibrary

        public var errorDescription: String? {
            "The macro library exceeds the keyboard capacity or contains incomplete key presses."
        }
    }
}
