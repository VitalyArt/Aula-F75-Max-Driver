import Foundation

public enum AulaConstants {
    public static let wiredVendorID = 0x0c45
    public static let wiredProductID = 0x800a
    public static let dongleVendorID = 0x05ac
    public static let dongleProductID = 0x024f

    public static let wiredCommandUsagePage = 0xff13
    public static let wiredRawUsagePage = 0xff68
    public static let wirelessCommandUsagePage = 0xff59
    public static let wirelessRawUsagePage = 0xff60
    public static let commandUsagePage = wiredCommandUsagePage
    public static let rawUsagePage = wiredRawUsagePage
    public static let vendorUsage = 0x61

    public static let commandLength = 64
    public static let ackLength = 128
    public static let displayWidth = 128
    public static let displayHeight = 128
    public static let headerLength = 256
    public static let frameBytes = displayWidth * displayHeight * 2
    public static let chunkLength = 4096
    public static let maxFrames = 255
}

public enum AulaError: LocalizedError {
    case deviceNotFound
    case endpointNotFound(String)
    case openFailed(String)
    case hidFailed(String, Int32)
    case imageLoadFailed(String)
    case imageTooLarge(String)
    case invalidSlot
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return "Aula F75 Max device was not found."
        case .endpointNotFound(let endpoint):
            return "Required HID endpoint was not found: \(endpoint)."
        case .openFailed(let detail):
            return "Failed to open HID device: \(detail)."
        case .hidFailed(let operation, let code):
            return "\(operation) failed with HID status \(code)."
        case .imageLoadFailed(let detail):
            return "Failed to load image: \(detail)."
        case .imageTooLarge(let detail):
            return "Image payload is too large: \(detail)."
        case .invalidSlot:
            return "Slot must be between 1 and 255."
        case .cancelled:
            return "Operation cancelled."
        }
    }
}

public struct HIDEndpointInfo: Identifiable, Hashable {
    public let id: String
    public let vendorID: Int
    public let productID: Int
    public let usagePage: Int
    public let usage: Int
    public let maxInputReportSize: Int
    public let maxOutputReportSize: Int
    public let maxFeatureReportSize: Int
    public let product: String
    public let transport: String

    public init(
        id: String,
        vendorID: Int,
        productID: Int,
        usagePage: Int,
        usage: Int,
        maxInputReportSize: Int,
        maxOutputReportSize: Int,
        maxFeatureReportSize: Int,
        product: String,
        transport: String
    ) {
        self.id = id
        self.vendorID = vendorID
        self.productID = productID
        self.usagePage = usagePage
        self.usage = usage
        self.maxInputReportSize = maxInputReportSize
        self.maxOutputReportSize = maxOutputReportSize
        self.maxFeatureReportSize = maxFeatureReportSize
        self.product = product
        self.transport = transport
    }

    public var role: String {
        if vendorID == AulaConstants.dongleVendorID && productID == AulaConstants.dongleProductID {
            if usagePage == AulaConstants.wirelessCommandUsagePage {
                return "2.4G command"
            }
            if usagePage == AulaConstants.wirelessRawUsagePage {
                return "2.4G raw"
            }
        }
        if usagePage == AulaConstants.wiredCommandUsagePage {
            return "Wired command"
        }
        if usagePage == AulaConstants.wiredRawUsagePage {
            return "Wired display"
        }
        if usagePage == 0x0001 && usage == 0x0006 {
            return "Keyboard"
        }
        if usagePage == 0x000c {
            return "Media"
        }
        return "HID"
    }

    public var summary: String {
        "\(role) usagePage=0x\(String(usagePage, radix: 16)) in=\(maxInputReportSize) out=\(maxOutputReportSize) feature=\(maxFeatureReportSize)"
    }
}

public struct DisplayUploadProgress: Sendable {
    public let sentChunks: Int
    public let totalChunks: Int

    public init(sentChunks: Int, totalChunks: Int) {
        self.sentChunks = sentChunks
        self.totalChunks = totalChunks
    }

    public var fraction: Double {
        guard totalChunks > 0 else { return 0 }
        return Double(sentChunks) / Double(totalChunks)
    }
}

public enum AulaChecksum {
    public static func apply(to bytes: inout [UInt8], checksumIndex: Int) {
        guard bytes.indices.contains(checksumIndex) else { return }
        bytes[checksumIndex] = 0
        let sum = bytes.reduce(UInt8(0)) { partial, byte in
            partial &+ byte
        }
        bytes[checksumIndex] = sum
    }
}

public enum AulaWiredPackets {
    public static func packet(_ first: UInt8, _ second: UInt8) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        data[0] = first
        data[1] = second
        return data
    }

    public static func timePayload(date: Date = Date(), calendar: Calendar = .current) -> [UInt8] {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute, .second, .weekday], from: date)
        var payload = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        payload[0] = 0x00
        payload[1] = 0x01
        payload[2] = 0x5a
        payload[3] = 0x1a
        payload[4] = UInt8(clamping: parts.month ?? 1)
        payload[5] = UInt8(clamping: parts.day ?? 1)
        payload[6] = UInt8(clamping: parts.hour ?? 0)
        payload[7] = UInt8(clamping: parts.minute ?? 0)
        payload[8] = UInt8(clamping: parts.second ?? 0)
        payload[10] = UInt8(clamping: max((parts.weekday ?? 1) - 1, 0))
        payload[62] = 0xaa
        payload[63] = 0x55
        return payload
    }
}

public enum AulaWirelessReports {
    public static func rgbCommitReport() -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 32)
        report[0] = 0x0f
        AulaChecksum.apply(to: &report, checksumIndex: 31)
        return report
    }

    public static func rgbLEDReport(
        mode: Int,
        brightness: Int,
        speed: Int,
        direction: Int,
        colorful: Int,
        color: Int
    ) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 32)
        report[0] = 0x05
        report[1] = 0x10
        report[2] = 0x00
        report[3] = UInt8(mode)
        if mode != 0 {
            report[4] = UInt8((color >> 16) & 0xff)
            report[5] = UInt8((color >> 8) & 0xff)
            report[6] = UInt8(color & 0xff)
            report[11] = UInt8(colorful)
            report[12] = UInt8(brightness)
            report[13] = UInt8(speed)
            report[14] = UInt8(direction)
        }
        report[17] = 0xaa
        report[18] = 0x55
        AulaChecksum.apply(to: &report, checksumIndex: 31)
        return report
    }

    public static func perKeyModeReport(brightness: Int) -> [UInt8] {
        rgbLEDReport(mode: 0x80, brightness: min(max(brightness, 1), 5),
                     speed: 0, direction: 0, colorful: 0, color: 0)
    }

    public static func perKeyReports(colors: [Int: UInt32], brightness: Int) -> [[UInt8]] {
        let mode = perKeyModeReport(brightness: brightness)
        return [mode] + tableReports(command: 0x14, bytes: F75MaxLighting.persistentTable(colors: colors))
    }

    public static func runCPULighting(
        restore: LightingSettings,
        brightness: Int,
        nextColor: () throws -> UInt32?,
        write: ([UInt8]) throws -> Void
    ) throws {
        let restoreReport = rgbLEDReport(
            mode: restore.mode, brightness: restore.brightness, speed: restore.speed,
            direction: restore.direction, colorful: restore.colorful ? 1 : 0, color: restore.rgbInteger
        )
        var didAttemptUpdate = false
        do {
            while let color = try nextColor() {
                didAttemptUpdate = true
                try write(rgbLEDReport(mode: 1, brightness: brightness, speed: 3,
                                       direction: 0, colorful: 0, color: Int(color)))
            }
        } catch {
            if didAttemptUpdate { try? write(restoreReport) }
            throw error
        }
        if didAttemptUpdate { try write(restoreReport) }
    }

    static let chunkLength = 28

    static func tableReports(command: UInt8, bytes: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: bytes.count, by: chunkLength).enumerated().map { index, offset in
            let chunk = bytes[offset..<min(offset + chunkLength, bytes.count)]
            return chunkReport(command: command, index: index, bytes: chunk, length: chunk.count)
        }
    }

    static func chunkReport(command: UInt8, index: Int, bytes: ArraySlice<UInt8>, length: Int) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 32)
        report[0] = command
        report[1] = UInt8(length)
        report[2] = UInt8(index)
        report.replaceSubrange(3..<(3 + bytes.count), with: bytes)
        AulaChecksum.apply(to: &report, checksumIndex: 31)
        return report
    }

    public static func writePerKey(
        colors: [Int: UInt32],
        brightness: Int,
        send: ([UInt8]) throws -> Void,
        waitFor: ([UInt8]) throws -> Bool
    ) throws {
        try writeConfirmed(perKeyReports(colors: colors, brightness: brightness),
                           operation: "per-key lighting", send: send, waitFor: waitFor)
    }

    public static func writeConfirmed(
        _ reports: [[UInt8]],
        operation: String,
        send: ([UInt8]) throws -> Void,
        waitFor: ([UInt8]) throws -> Bool
    ) throws {
        let wake = batteryQuery(includeReportID: false, length: 32)
        try send(wake)
        _ = try waitFor(Array(wake.prefix(3)))

        for (index, report) in reports.enumerated() {
            let header = Array(report.prefix(3))
            var confirmed = false
            for _ in 0..<4 {
                try send(report)
                if try waitFor(header) {
                    confirmed = true
                    break
                }
            }
            guard confirmed else {
                throw AulaError.hidFailed("2.4G \(operation) acknowledgement (report \(index + 1))", -1)
            }
            Thread.sleep(forTimeInterval: 0.035)
        }
    }

    public static func keyResponseReport(responseLevel: Int, fnSwitch: Int, sleepTime: Int) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: 32)
        report[0] = 0x07
        report[1] = 0x10
        report[2] = 0x00
        report[3] = 0x00
        // Bytes 4-7 stay 0 here: they mirror the byte-12 restriction
        // aggregate (see gameModeReport), and 1 engages the Win/Alt+Tab/
        // Alt+F4 locks in firmware regardless of bytes 12-15.
        report[8] = UInt8(fnSwitch)
        report[9] = UInt8(sleepTime)
        report[11] = UInt8(responseLevel)
        report[17] = 0xaa
        report[18] = 0x55
        AulaChecksum.apply(to: &report, checksumIndex: 31)
        return report
    }

    public static func gameModeReport(
        responseLevel: Int,
        fnSwitch: Int,
        sleepTime: Int,
        gameMode: Int,
        disableAltTab: Int,
        disableAltF4: Int,
        disableWin: Int
    ) -> [UInt8] {
        var report = keyResponseReport(responseLevel: responseLevel, fnSwitch: fnSwitch, sleepTime: sleepTime)
        report[12] = UInt8(gameMode)
        report[13] = UInt8(disableAltTab)
        report[14] = UInt8(disableAltF4)
        report[15] = UInt8(disableWin)
        let restrictionActive: UInt8 = (gameMode != 0 || disableAltTab != 0 || disableAltF4 != 0 || disableWin != 0) ? 1 : 0
        report[4] = restrictionActive
        report[5] = restrictionActive
        report[6] = restrictionActive
        report[7] = restrictionActive
        AulaChecksum.apply(to: &report, checksumIndex: 31)
        return report
    }

    public static func batteryQuery(includeReportID: Bool, length: Int) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: max(length, 0))
        guard !payload.isEmpty else { return payload }
        if includeReportID {
            payload[0] = 0x00
            if payload.count > 1 { payload[1] = 0x20 }
            if payload.count > 2 { payload[2] = 0x01 }
        } else {
            payload[0] = 0x20
            if payload.count > 1 { payload[1] = 0x01 }
        }

        let checksumIndex = includeReportID ? 32 : 31
        AulaChecksum.apply(to: &payload, checksumIndex: checksumIndex)
        return payload
    }
}

/// Effective fields of the shared op-7 settings report: response, sleep, Fn,
/// Game Mode and its individual locks travel in one packet, so every write
/// must replay the fields it does not change. Backends keep the last
/// successfully applied settings here (starting from the defaults below,
/// which match the packets sent before any settings were applied) and only
/// replace them after a report was sent without error.
public struct AulaSharedSettings: Equatable {
    public var responseLevel = 1
    public var sleepTime = 1
    public var fnSwitch = 0
    public var gameMode = 0
    public var disableAltTab = 0
    public var disableAltF4 = 0
    public var disableWin = 0

    public init() {}

    public func report() -> [UInt8] {
        AulaWirelessReports.gameModeReport(
            responseLevel: responseLevel,
            fnSwitch: fnSwitch,
            sleepTime: sleepTime,
            gameMode: gameMode,
            disableAltTab: disableAltTab,
            disableAltF4: disableAltF4,
            disableWin: disableWin
        )
    }

    /// Latency update: touches only response and sleep, preserving Fn,
    /// Game Mode and the individual locks.
    public mutating func applyPerformance(responseLevel: Int, sleepTime: Int) {
        self.responseLevel = min(max(responseLevel, 1), 5)
        self.sleepTime = min(max(sleepTime, 0), 3)
    }

    /// Game Mode update: touches only Game Mode and its locks, preserving
    /// response, sleep and Fn.
    public mutating func applyGameMode(enabled: Bool) {
        let value = enabled ? 1 : 0
        gameMode = value
        disableAltTab = value
        disableAltF4 = value
        disableWin = value
    }
}
