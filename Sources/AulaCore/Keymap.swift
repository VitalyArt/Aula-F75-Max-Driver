import Foundation

public enum KeymapLayer: String, CaseIterable, Codable, Sendable {
    case base
    case fn

    var selector: UInt8 { self == .base ? 0x11 : 0x27 }
}

public enum KeymapAction: Hashable, Codable, Sendable {
    case key(UInt8)
    case media(UInt16)
    case macro(UUID)

    func bytes(macroSlots: [UUID: UInt8]) -> [UInt8]? {
        switch self {
        case .key(let usage) where (0xe0...0xe7).contains(usage):
            return [0x02, 1 << (usage - 0xe0), 0, 0]
        case .key(let usage):
            return [0x02, 0, usage, 0]
        case .media(let usage):
            return [0x03, UInt8(truncatingIfNeeded: usage), UInt8(usage >> 8), 0]
        case .macro(let id):
            return macroSlots[id].map { [0x06, $0, 0, 1] }
        }
    }

    var isSupported: Bool {
        switch self {
        case .key(let usage): return (0x04...0x73).contains(usage) || (0xe0...0xe7).contains(usage)
        case .media(let usage): return usage != 0
        case .macro: return true
        }
    }
}

public struct KeymapProfile: Codable, Equatable, Sendable {
    private var base: [String: KeymapAction] = [:]
    private var fn: [String: KeymapAction] = [:]

    public init() {}

    public subscript(layer: KeymapLayer) -> [String: KeymapAction] {
        get { layer == .base ? base : fn }
        set {
            switch layer {
            case .base: base = newValue
            case .fn: fn = newValue
            }
        }
    }
}

public enum F75MaxKeymap {
    // Physical key indices and output usages from the F75 Max 1.0.0.5 driver.
    // Fn is reserved as the layer switch.
    private static let keys: [String: (index: Int, usage: UInt8)] = [
        "Esc": (1, 0x29),
        "F1": (2, 0x3a),
        "F2": (3, 0x3b),
        "F3": (4, 0x3c),
        "F4": (5, 0x3d),
        "F5": (6, 0x3e),
        "F6": (7, 0x3f),
        "F7": (8, 0x40),
        "F8": (9, 0x41),
        "F9": (10, 0x42),
        "F10": (11, 0x43),
        "F11": (12, 0x44),
        "F12": (13, 0x45),

        "`": (19, 0x35),
        "1": (20, 0x1e),
        "2": (21, 0x1f),
        "3": (22, 0x20),
        "4": (23, 0x21),
        "5": (24, 0x22),
        "6": (25, 0x23),
        "7": (26, 0x24),
        "8": (27, 0x25),
        "9": (28, 0x26),
        "0": (29, 0x27),
        "-": (30, 0x2d),
        "=": (31, 0x2e),
        "Backspace": (103, 0x2a),
        "Del": (119, 0x4c),

        "Tab": (37, 0x2b),
        "Q": (38, 0x14),
        "W": (39, 0x1a),
        "E": (40, 0x08),
        "R": (41, 0x15),
        "T": (42, 0x17),
        "Y": (43, 0x1c),
        "U": (44, 0x18),
        "I": (45, 0x0c),
        "O": (46, 0x12),
        "P": (47, 0x13),
        "[": (48, 0x2f),
        "]": (49, 0x30),
        "\\": (67, 0x31),
        "PgUp": (118, 0x4b),

        "Caps": (55, 0x39),
        "A": (56, 0x04),
        "S": (57, 0x16),
        "D": (58, 0x07),
        "F": (59, 0x09),
        "G": (60, 0x0a),
        "H": (61, 0x0b),
        "J": (62, 0x0d),
        "K": (63, 0x0e),
        "L": (64, 0x0f),
        ";": (65, 0x33),
        "'": (66, 0x34),
        "Enter": (85, 0x28),
        "PgDn": (121, 0x4e),

        "LShift": (73, 0xe1),
        "Z": (74, 0x1d),
        "X": (75, 0x1b),
        "C": (76, 0x06),
        "V": (77, 0x19),
        "B": (78, 0x05),
        "N": (79, 0x11),
        "M": (80, 0x10),
        ",": (81, 0x36),
        ".": (82, 0x37),
        "/": (83, 0x38),
        "RShift": (84, 0xe5),
        "Up": (101, 0x52),
        "End": (120, 0x4d),

        "Ctrl": (91, 0xe0),
        "Win": (92, 0xe3),
        "LAlt": (93, 0xe2),
        "Space": (94, 0x2c),
        "RAlt": (95, 0xe6),
        "Left": (99, 0x50),
        "Down": (100, 0x51),
        "Right": (102, 0x4f),
    ]

    public static func matchesProduct(_ name: String) -> Bool {
        let normalized = name.lowercased().filter { !$0.isWhitespace }
        return normalized == "aulaf75max"
    }

    public static func matchesBluetoothProduct(_ name: String) -> Bool {
        let normalized = name.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        switch normalized {
        case "aulaf75max", "aulaf75max1", "aulaf75max2", "aulaf75max3": return true
        default: return false
        }
    }

    public static func index(for keyID: String) -> Int? { keys[keyID]?.index }
    public static func usage(for keyID: String) -> UInt8? { keys[keyID]?.usage }

    public static func transaction(
        for layer: KeymapLayer,
        assignments: [String: KeymapAction],
        macroSlots: [UUID: UInt8] = [:]
    ) throws -> KeymapTransaction {
        var table = [UInt8](repeating: 0, count: 9 * AulaConstants.commandLength)
        for (keyID, action) in assignments {
            guard let index = index(for: keyID), action.isSupported,
                  let bytes = action.bytes(macroSlots: macroSlots) else {
                throw KeymapEncodingError.unsupportedAssignment(keyID)
            }
            let offset = index * 4
            table.replaceSubrange(offset..<(offset + 4), with: bytes)
        }
        table[574] = 0xaa
        table[575] = 0x55

        var select = AulaWiredPackets.packet(0x04, layer.selector)
        select[8] = 9
        let pages = stride(from: 0, to: table.count, by: AulaConstants.commandLength).map { offset in
            Array(table[offset..<(offset + AulaConstants.commandLength)])
        }

        return KeymapTransaction(
            layer: layer,
            begin: AulaWiredPackets.packet(0x04, 0x18),
            select: select,
            pages: pages,
            commit: AulaWiredPackets.packet(0x04, 0x02),
            finish: AulaWiredPackets.packet(0x04, 0xf0)
        )
    }
}

public struct KeymapTransaction: Sendable {
    public let layer: KeymapLayer
    public let begin: [UInt8]
    public let select: [UInt8]
    public let pages: [[UInt8]]
    public let commit: [UInt8]
    public let finish: [UInt8]

    public var wirelessReports: [[UInt8]] {
        AulaWirelessReports.tableReports(command: layer == .base ? 0x10 : 0x12, bytes: pages.flatMap { $0 })
    }

    public func write(
        sendConfirmed: ([UInt8]) throws -> Void,
        send: ([UInt8]) throws -> Void
    ) throws {
        try sendConfirmed(begin)
        try sendConfirmed(select)
        for page in pages {
            try send(page)
        }
        try sendConfirmed(commit)
        try send(finish)
    }
}

public enum KeymapEncodingError: LocalizedError {
    case unsupportedAssignment(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedAssignment(let keyID): return "Unsupported F75 Max assignment for \(keyID)."
        }
    }
}
