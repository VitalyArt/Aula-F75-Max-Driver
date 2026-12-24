import AulaCore
import Foundation
import IOKit
import IOKit.hid

final class AulaDevice {
    private let commandDevice: IOHIDDevice
    private let rawDevice: IOHIDDevice?
    private var rawInputPipe: RawInputPipe?

    private init(commandDevice: IOHIDDevice, rawDevice: IOHIDDevice?) throws {
        self.commandDevice = commandDevice
        self.rawDevice = rawDevice

        try Self.open(commandDevice, label: "command endpoint")
        if let rawDevice {
            try Self.open(rawDevice, label: "raw display endpoint")
            self.rawInputPipe = RawInputPipe(device: rawDevice)
        }
    }

    deinit {
        rawInputPipe?.close()
        if let rawDevice {
            IOHIDDeviceClose(rawDevice, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        IOHIDDeviceClose(commandDevice, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private static func registryID(_ device: IOHIDDevice) throws -> UInt64 {
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id) == KERN_SUCCESS else {
            throw KeymapTransferError.device
        }
        return id
    }

    static func resetTarget() throws -> UInt64 {
        try registryID(uniqueCommand())
    }

    static func connectForReset(expected: UInt64) throws -> AulaDevice {
        let device = try connectForKeymap()
        guard try registryID(device.commandDevice) == expected else { throw KeymapTransferError.device }
        return device
    }

    static func connect() throws -> AulaDevice {
        let devices = matchingHIDDevices().filter { stringProperty($0, kIOHIDTransportKey) == "USB" }
        let commands = devices.filter { usagePage($0) == AulaConstants.wiredCommandUsagePage }
        guard commands.count == 1, let command = commands.first else { throw KeymapTransferError.device }
        let location = intProperty(command, kIOHIDLocationIDKey)
        let channels = devices.filter {
            usagePage($0) == AulaConstants.wiredRawUsagePage && location != 0 &&
                intProperty($0, kIOHIDLocationIDKey) == location
        }
        return try AulaDevice(commandDevice: command, rawDevice: channels.count == 1 ? channels.first : nil)
    }

    private static func uniqueCommand() throws -> IOHIDDevice {
        let commands = matchingHIDDevices().filter { device in
            usagePage(device) == AulaConstants.wiredCommandUsagePage
                && usage(device) == 1
                && (AulaConstants.commandLength...AulaConstants.commandLength + 1).contains(maxFeatureReportSize(device))
                && stringProperty(device, kIOHIDTransportKey) == "USB"
                && F75MaxKeymap.matchesProduct(stringProperty(device, kIOHIDProductKey) ?? "")
        }
        guard commands.count == 1, let command = commands.first else {
            throw KeymapTransferError.device
        }
        return command
    }

    static func connectForKeymap() throws -> AulaDevice {
        try AulaDevice(commandDevice: uniqueCommand(), rawDevice: nil)
    }

    func applyKeymap(_ transaction: KeymapTransaction) throws {
        // AULA HUB sends the final report without a read. The device can
        // re-enumerate while finalizing and drop its current HID connection.
        try transaction.write(sendConfirmed: sendKeymapCommand, send: sendKeymapReport)
    }

    func uploadMacros(_ payload: [UInt8]) throws {
        try sendKeymapCommand(Self.packet(0x04, 0x19))
        try sendKeymapCommand(Self.blockCommand(0x15, pages: payload.count / AulaConstants.commandLength))
        try writeConfigurationPages(payload)
        try sendKeymapCommand(Self.packet(0x04, 0x02))
    }

    func applyPerKeyLighting(_ colors: [Int: UInt32], brightness: Int) throws {
        let table = F75MaxLighting.persistentTable(colors: colors)
        try restorePerKeyLighting(brightness: brightness)
        try sendKeymapCommand(Self.packet(0x04, 0x18))
        try sendKeymapCommand(Self.blockCommand(0x23, pages: 9))
        try writeConfigurationPages(table)
        try sendKeymapCommand(Self.packet(0x04, 0x02))
        try sendKeymapReport(Self.packet(0x04, 0xf0))
    }

    func restorePerKeyLighting(brightness: Int) throws {
        var mode = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        mode[0] = 0x80
        mode[9] = UInt8(clamping: brightness)
        mode[14] = 0xaa
        mode[15] = 0x55
        try writeLightingMode(mode)
    }

    func restoreLighting(_ settings: LightingSettings) throws {
        var mode = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        mode[0] = UInt8(min(max(settings.mode, 0), 31))
        if mode[0] != 0 {
            mode[1] = UInt8(clamping: settings.red)
            mode[2] = UInt8(clamping: settings.green)
            mode[3] = UInt8(clamping: settings.blue)
            mode[8] = settings.colorful ? 1 : 0
            mode[9] = UInt8(min(max(settings.brightness, 1), 5))
            mode[10] = UInt8(min(max(settings.speed, 1), 5))
            mode[11] = UInt8(min(max(settings.direction, 0), 3))
        }
        mode[14] = 0xaa
        mode[15] = 0x55
        try writeLightingMode(mode)
    }

    private func writeLightingMode(_ mode: [UInt8]) throws {
        try sendKeymapCommand(Self.packet(0x04, 0x18))
        try sendKeymapCommand(Self.blockCommand(0x13, pages: 1))
        try sendKeymapReport(mode)
        Thread.sleep(forTimeInterval: 0.04)
        try sendKeymapCommand(Self.packet(0x04, 0x02))
        try sendKeymapReport(Self.packet(0x04, 0xf0))
    }

    func beginLiveLighting() throws {
        let date = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: Date())
        var clock = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        clock.replaceSubrange(0..<11, with: [
            0, 1, 0x5a, UInt8(clamping: (date.year ?? 2000) - 2000),
            UInt8(date.month ?? 1), UInt8(date.day ?? 1), UInt8(date.hour ?? 0),
            UInt8(date.minute ?? 0), UInt8(date.second ?? 0), 0, UInt8((date.weekday ?? 1) - 1)
        ])
        clock[62] = 0xaa
        clock[63] = 0x55
        try sendLiveReport(Self.packet(0x04, 0x18))
        try sendLiveReport(Self.blockCommand(0x28, pages: 1))
        try sendLiveReport(clock)
        try sendLiveReport(Self.packet(0x04, 0x02))
        Thread.sleep(forTimeInterval: 0.2)
    }

    func sendLiveFrame(_ frame: [UInt8]) throws {
        try sendLiveReport(Self.blockCommand(0x20, pages: 8))
        for offset in stride(from: 0, to: frame.count, by: AulaConstants.commandLength) {
            try writeFeature(Array(frame[offset..<offset + AulaConstants.commandLength]))
            Thread.sleep(forTimeInterval: 0.003)
        }
        Thread.sleep(forTimeInterval: 0.006)
        try sendLiveReport(Self.packet(0x04, 0x02))
    }

    private func sendLiveReport(_ packet: [UInt8]) throws {
        try writeFeature(packet)
        Thread.sleep(forTimeInterval: 0.007)
        // Live readbacks are drained, but do not carry the configuration ACK.
        _ = try? Self.getFeatureReport(device: commandDevice)
    }

    private static func blockCommand(_ opcode: UInt8, pages: Int) -> [UInt8] {
        var command = packet(0x04, opcode)
        command[8] = UInt8(pages)
        return command
    }

    private func writeConfigurationPages(_ bytes: [UInt8]) throws {
        for offset in stride(from: 0, to: bytes.count, by: AulaConstants.commandLength) {
            try sendKeymapReport(Array(bytes[offset..<offset + AulaConstants.commandLength]))
        }
        Thread.sleep(forTimeInterval: 0.04)
        _ = try Self.getFeatureReport(device: commandDevice)
    }

    private func sendKeymapCommand(_ packet: [UInt8]) throws {
        try sendKeymapReport(packet)
        let reply = try waitForReady(after: packet)
        guard reply.count > 3,
              reply[0] == packet[0], reply[1] == packet[1], reply[3] == 1 else {
            throw KeymapTransferError.acknowledgement(packet[1])
        }
    }

    private func sendKeymapReport(_ packet: [UInt8]) throws {
        // The official driver spaces writes by at least 35 ms.
        Thread.sleep(forTimeInterval: 0.035)
        try writeFeature(packet)
    }

    private func writeFeature(_ packet: [UInt8]) throws {
        try Self.setReport(
            device: commandDevice, type: kIOHIDReportTypeFeature, reportID: 0,
            bytes: packet, operation: "wired configuration SET_REPORT"
        )
    }

    static func scanEndpoints() -> [HIDEndpointInfo] {
        matchingHIDDevices().enumerated().map { index, device in
            let vendorID = intProperty(device, kIOHIDVendorIDKey)
            let productID = intProperty(device, kIOHIDProductIDKey)
            let page = usagePage(device)
            let usage = usage(device)
            let product = stringProperty(device, kIOHIDProductKey) ?? "Aula F75 Max"
            let transport = stringProperty(device, kIOHIDTransportKey) ?? "USB"
            return HIDEndpointInfo(
                id: "\(index)-\(page)-\(usage)-\(maxInputReportSize(device))-\(maxOutputReportSize(device))",
                vendorID: vendorID,
                productID: productID,
                usagePage: page,
                usage: usage,
                maxInputReportSize: maxInputReportSize(device),
                maxOutputReportSize: maxOutputReportSize(device),
                maxFeatureReportSize: maxFeatureReportSize(device),
                product: product,
                transport: transport
            )
        }
        .sorted {
            if $0.usagePage != $1.usagePage { return $0.usagePage < $1.usagePage }
            return $0.usage < $1.usage
        }
    }

    func syncTime(date: Date = Date()) throws {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.month, .day, .hour, .minute, .second, .weekday], from: date)
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let second = parts.second ?? 0
        let weekday = max((parts.weekday ?? 1) - 1, 0)

        try commandExchange(Self.packet(0x04, 0x18))

        var prepare = Self.packet(0x04, 0x28)
        prepare[8] = 0x01
        try commandExchange(prepare)

        var timePacket = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        timePacket[0] = 0x00
        timePacket[1] = 0x01
        timePacket[2] = 0x5a
        timePacket[3] = 0x1a
        timePacket[4] = UInt8(clamping: month)
        timePacket[5] = UInt8(clamping: day)
        timePacket[6] = UInt8(clamping: hour)
        timePacket[7] = UInt8(clamping: minute)
        timePacket[8] = UInt8(clamping: second)
        timePacket[10] = UInt8(clamping: weekday)
        timePacket[62] = 0xaa
        timePacket[63] = 0x55
        try commandExchange(timePacket)

        try commandExchange(Self.packet(0x04, 0x02))
    }

    func uploadDisplayStream(
        _ stream: Data,
        slot: Int,
        progress: @escaping @Sendable (DisplayUploadProgress) -> Void
    ) throws {
        guard (1...255).contains(slot) else {
            throw AulaError.invalidSlot
        }
        guard let rawDevice else {
            throw AulaError.endpointNotFound("wired display channel 0xff68")
        }

        let chunkCount = stream.count / AulaConstants.chunkLength
        guard chunkCount <= 0xffff else {
            throw AulaError.imageTooLarge("\(chunkCount) chunks exceeds UInt16 metadata")
        }

        try commandExchange(Self.packet(0x04, 0x18))

        var metadata = Self.packet(0x04, 0x72)
        metadata[2] = UInt8(slot)
        metadata[8] = UInt8(chunkCount & 0xff)
        metadata[9] = UInt8((chunkCount >> 8) & 0xff)
        try commandExchange(metadata)

        rawInputPipe?.start()
        _ = rawInputPipe?.waitForAck(timeout: 0.15)

        for chunkIndex in 0..<chunkCount {
            let offset = chunkIndex * AulaConstants.chunkLength
            let chunk = stream[offset..<(offset + AulaConstants.chunkLength)]
            try Self.setReport(
                device: rawDevice,
                type: kIOHIDReportTypeOutput,
                reportID: 0,
                bytes: Array(chunk),
                operation: "display chunk \(chunkIndex + 1)/\(chunkCount)"
            )
            _ = rawInputPipe?.waitForAck(timeout: 0.35)
            progress(DisplayUploadProgress(sentChunks: chunkIndex + 1, totalChunks: chunkCount))
        }

        try commandExchange(Self.packet(0x04, 0x02))
    }

    func factoryReset(progress: @escaping @Sendable (String) -> Void) throws {
        progress("Clearing display memory")
        try commandExchange(Self.packet(0x04, 0x19))
        var clearSlots = Self.packet(0x04, 0x15)
        clearSlots[8] = 0x08
        try commandExchange(clearSlots)
        try sendZeroPages(8)
        try commandExchange(Self.packet(0x04, 0x02))

        progress("Resetting keymap and macro data")
        try commandExchange(Self.packet(0x04, 0x18))
        var keymap = Self.packet(0x04, 0x11)
        keymap[8] = 0x09
        try commandExchange(keymap)
        try sendZeroPages(9)
        try commandExchange(Self.packet(0x04, 0x02))
        try commandExchange(Self.packet(0x04, 0xf0))

        progress("Resetting lighting data")
        try commandExchange(Self.packet(0x04, 0x18))
        var lighting = Self.packet(0x04, 0x27)
        lighting[8] = 0x09
        try commandExchange(lighting)
        try sendZeroPages(9)
        try commandExchange(Self.packet(0x04, 0x02))
        try commandExchange(Self.packet(0x04, 0xf0))

        progress("Sending reset footer")
        try commandExchange(Self.packet(0x04, 0x18))
        var resetPayloadHeader = Self.packet(0x04, 0x13)
        resetPayloadHeader[8] = 0x01
        try commandExchange(resetPayloadHeader)

        var resetPayload = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        resetPayload[0] = 0x0b
        resetPayload[1] = 0xff
        resetPayload[8] = 0x01
        resetPayload[9] = 0x05
        resetPayload[10] = 0x03
        resetPayload[14] = 0xaa
        resetPayload[15] = 0x55
        try commandExchange(resetPayload)
        try commandExchange(Self.packet(0x04, 0x02))
        try commandExchange(Self.packet(0x04, 0xf0))

        progress("Resetting display config")
        try commandExchange(Self.packet(0x04, 0x18))
        var displayReset = Self.packet(0x04, 0x17)
        displayReset[2] = 0x01
        displayReset[8] = 0x01
        try commandExchange(displayReset)

        var displayConfig = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        displayConfig[0] = 0x00
        displayConfig[1] = 0x01
        displayConfig[6] = 0x02
        displayConfig[8] = 0x02
        try commandExchange(displayConfig)
        try commandExchange(Self.packet(0x04, 0x02))
    }

    // Observed the evening of 2026-08-24: this device intermittently fails
    // GET_REPORT (and occasionally SET_REPORT) with timeout-flavored
    // IOReturn codes (0xe00002d6, 0x800020b, 0x8000206) under sustained
    // command traffic, including mid-factoryReset and mid-keymap-write.
    // 0xe00002d6 specifically was already root-caused in an earlier session
    // (see project memory "factory-reset-reboot-fix"): the 0x04/0xf0 "apply"
    // command makes the keyboard reboot mid-sequence, dropping the open HID
    // connection out from under any commands still in flight on it - normal
    // single-shot operations don't hit this because each calls
    // AulaDevice.connect() fresh, but factoryReset and writeKeymapPages both
    // send several 0x04/0xf0 commands within one long-lived connection. That
    // session fixed it with an explicit reconnect (close + rematch + reopen)
    // after a reboot-flavored failure. This is a simpler same-handle retry
    // instead - empirically it got every operation through on this same
    // hardware tonight, including full factoryReset and repeated keymap
    // writes, but if it ever proves insufficient the reconnect approach is
    // the known-correct fix, not more retries.
    @discardableResult
    private func commandExchange(_ packet: [UInt8]) throws -> [UInt8] {
        var lastError: Error?
        for attempt in 1...6 {
            do {
                try Self.setReport(
                    device: commandDevice,
                    type: kIOHIDReportTypeFeature,
                    reportID: 0,
                    bytes: packet,
                    operation: "SET_REPORT"
                )
                return try waitForReady(after: packet)
            } catch {
                lastError = error
                guard attempt < 6 else { break }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        throw lastError!
    }

    // The firmware needs time to apply each packet before the next one
    // arrives. Reading the reply once, immediately, made clock sync a no-op
    // on some units (issue #7). Instead, poll GET_REPORT until the device
    // echoes this command's two header bytes with byte[3] == 0x01 ("ready").
    // Data packets (e.g. the time payload) are echoed verbatim and never set
    // the flag, so on timeout we return the last reply instead of throwing -
    // the wait itself is still applied to them.
    private func waitForReady(after packet: [UInt8]) throws -> [UInt8] {
        let pollInterval = 0.05
        let maxPolls = 6

        var reply: [UInt8] = []
        for _ in 0..<maxPolls {
            Thread.sleep(forTimeInterval: pollInterval)
            reply = try Self.getFeatureReport(device: commandDevice)
            let isReady = reply.count > 3
                && reply[0] == packet[0]
                && reply[1] == packet[1]
                && reply[3] == 0x01
            if isReady {
                return reply
            }
        }
        return reply
    }

    private static func getFeatureReport(device: IOHIDDevice) throws -> [UInt8] {
        var response = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        var responseLength = response.count
        let result = response.withUnsafeMutableBufferPointer { pointer in
            IOHIDDeviceGetReport(
                device,
                kIOHIDReportTypeFeature,
                0,
                pointer.baseAddress!,
                &responseLength
            )
        }
        guard result == kIOReturnSuccess else {
            throw AulaError.hidFailed("GET_REPORT", Int32(result))
        }
        return Array(response.prefix(responseLength))
    }

    /// Read-only probe: selects the keymap configuration region (same 0x11
    /// sub-command factoryReset uses to write it) and reads back each page
    /// via GET_REPORT instead of writing zero pages. Never sends page data,
    /// so it should not alter stored configuration. Existence and semantics
    /// of the per-page read cursor are not documented anywhere - this is
    /// exploratory, used to find the knob's byte before attempting a write.
    @discardableResult
    func inspectKeymapPages() throws -> [[UInt8]] {
        try commandExchange(Self.packet(0x04, 0x18))

        var selectKeymap = Self.packet(0x04, 0x11)
        selectKeymap[8] = 0x09
        let selectResponse = try commandExchange(selectKeymap)

        var pages: [[UInt8]] = [selectResponse]
        defer {
            // Always close the transaction we opened above, even if a page
            // read below fails partway through - an unclosed 0x18/0x11
            // bracket should not be left hanging on the device.
            _ = try? commandExchange(Self.packet(0x04, 0x02))
        }

        for _ in 0..<8 {
            Thread.sleep(forTimeInterval: 0.04)
            guard let page = try? Self.getFeatureReport(device: commandDevice) else {
                break
            }
            pages.append(page)
        }

        return pages
    }

    /// Writes a full 9-page keymap image, mirroring the exact transaction
    /// factoryReset uses for this region (0x18 begin -> 0x11 select 9 pages
    /// -> 9 page writes -> 0x02 end -> 0xf0 finish) but with caller-supplied
    /// content instead of always-zero pages. Exploratory: used to localize
    /// which byte(s) control the knob's push function. Writing all-zero
    /// pages reproduces exactly what factoryReset already does for this
    /// region, so that remains the known-safe fallback if a written pattern
    /// causes unexpected behavior.
    func writeKeymapPages(_ pages: [[UInt8]]) throws {
        precondition(pages.count == 9 && pages.allSatisfy { $0.count == AulaConstants.commandLength })

        try commandExchange(Self.packet(0x04, 0x18))

        var keymap = Self.packet(0x04, 0x11)
        keymap[8] = 0x09
        try commandExchange(keymap)

        for page in pages.dropLast() {
            try Self.setReportWithRetry(device: commandDevice, bytes: page, operation: "keymap page")
            Thread.sleep(forTimeInterval: 0.04)
        }
        try commandExchange(pages[8])

        try commandExchange(Self.packet(0x04, 0x02))
        try commandExchange(Self.packet(0x04, 0xf0))
    }

    /// setReport with a few retries on transient failures - see the note on
    /// commandExchange. Used for the raw (unverified) page writes in
    /// sendZeroPages and the exploratory keymap write path, which call
    /// setReport directly rather than through commandExchange.
    private static func setReportWithRetry(
        device: IOHIDDevice,
        bytes: [UInt8],
        operation: String,
        attempts: Int = 6
    ) throws {
        for attempt in 1...attempts {
            do {
                try Self.setReport(device: device, type: kIOHIDReportTypeFeature, reportID: 0, bytes: bytes, operation: operation)
                return
            } catch {
                guard attempt < attempts else { throw error }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
    }

    private func sendZeroPages(_ count: Int) throws {
        guard count > 0 else { return }
        let zero = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        for _ in 0..<(count - 1) {
            try Self.setReportWithRetry(device: commandDevice, bytes: zero, operation: "zero page")
            Thread.sleep(forTimeInterval: 0.04)
        }
        try commandExchange(zero)
    }

    private static func packet(_ first: UInt8, _ second: UInt8) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        data[0] = first
        data[1] = second
        return data
    }

    private static func open(_ device: IOHIDDevice, label: String) throws {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            throw AulaError.openFailed("\(label), IOReturn 0x\(String(UInt32(bitPattern: result), radix: 16))")
        }
    }

    private static func setReport(
        device: IOHIDDevice,
        type: IOHIDReportType,
        reportID: CFIndex,
        bytes: [UInt8],
        operation: String
    ) throws {
        let result = bytes.withUnsafeBufferPointer { pointer in
            IOHIDDeviceSetReport(device, type, reportID, pointer.baseAddress!, bytes.count)
        }
        guard result == kIOReturnSuccess else {
            throw AulaError.hidFailed(operation, Int32(result))
        }
    }

    private static func matchingHIDDevices() -> [IOHIDDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let matching: [String: Any] = [
            kIOHIDVendorIDKey: AulaConstants.wiredVendorID,
            kIOHIDProductIDKey: AulaConstants.wiredProductID,
            kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        _ = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        guard let deviceSet = IOHIDManagerCopyDevices(manager) else {
            return []
        }

        let count = CFSetGetCount(deviceSet)
        var rawValues = [UnsafeRawPointer?](repeating: nil, count: count)
        CFSetGetValues(deviceSet, &rawValues)
        return rawValues.compactMap { value in
            guard let value else { return nil }
            return Unmanaged<IOHIDDevice>.fromOpaque(value).retain().takeRetainedValue()
        }
    }

    private static func intProperty(_ device: IOHIDDevice, _ key: String) -> Int {
        guard let value = IOHIDDeviceGetProperty(device, key as CFString) else {
            return 0
        }
        if CFGetTypeID(value) == CFNumberGetTypeID() {
            return (value as! NSNumber).intValue
        }
        return 0
    }

    private static func stringProperty(_ device: IOHIDDevice, _ key: String) -> String? {
        guard let value = IOHIDDeviceGetProperty(device, key as CFString) else {
            return nil
        }
        return value as? String
    }

    private static func usagePage(_ device: IOHIDDevice) -> Int {
        let primary = intProperty(device, kIOHIDPrimaryUsagePageKey)
        return primary != 0 ? primary : intProperty(device, kIOHIDDeviceUsagePageKey)
    }

    private static func usage(_ device: IOHIDDevice) -> Int {
        let primary = intProperty(device, kIOHIDPrimaryUsageKey)
        return primary != 0 ? primary : intProperty(device, kIOHIDDeviceUsageKey)
    }

    private static func maxInputReportSize(_ device: IOHIDDevice) -> Int {
        intProperty(device, kIOHIDMaxInputReportSizeKey)
    }

    private static func maxOutputReportSize(_ device: IOHIDDevice) -> Int {
        intProperty(device, kIOHIDMaxOutputReportSizeKey)
    }

    private static func maxFeatureReportSize(_ device: IOHIDDevice) -> Int {
        intProperty(device, kIOHIDMaxFeatureReportSizeKey)
    }
}

private enum KeymapTransferError: LocalizedError {
    case device
    case acknowledgement(UInt8)

    var errorDescription: String? {
        switch self {
        case .device:
            return L10n.text("Connect exactly one AULA F75 Max by USB-C.")
        case .acknowledgement(let command):
            return L10n.format("The keyboard did not acknowledge keymap command 0x%02X.", Int(command))
        }
    }
}

private final class RawInputPipe {
    private let device: IOHIDDevice
    private var inputBuffer: [UInt8]
    private var ackCounter = 0
    private var started = false

    init(device: IOHIDDevice) {
        self.device = device
        let maxInput = max(512, AulaConstants.ackLength)
        self.inputBuffer = [UInt8](repeating: 0, count: maxInput)
    }

    func start() {
        guard !started else { return }
        started = true

        let context = Unmanaged.passUnretained(self).toOpaque()
        inputBuffer.withUnsafeMutableBufferPointer { pointer in
            IOHIDDeviceRegisterInputReportCallback(
                device,
                pointer.baseAddress!,
                pointer.count,
                { context, result, _, _, _, _, reportLength in
                    guard result == kIOReturnSuccess, reportLength > 0, let context else {
                        return
                    }
                    let pipe = Unmanaged<RawInputPipe>.fromOpaque(context).takeUnretainedValue()
                    pipe.ackCounter += 1
                },
                context
            )
        }
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    func waitForAck(timeout: TimeInterval) -> Bool {
        let baseline = ackCounter
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if ackCounter > baseline {
                return true
            }
            CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.02, true)
        }
        return ackCounter > baseline
    }

    func close() {
        guard started else { return }
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        started = false
    }
}
