#if os(Linux)
import AulaCore
import CHIDAPI
import Foundation

public final class LinuxHIDBackend {
    private static let hidInitialized: Int32 = hid_init()

    // Response/sleep and Game Mode share one settings report, and backends
    // are created per operation, so the last successfully applied settings
    // live here process-wide. They change only after a report was sent.
    private nonisolated(unsafe) static var sharedSettings = AulaSharedSettings()
    private static let sharedSettingsLock = NSLock()

    private static func sharedSettingsSnapshot() -> AulaSharedSettings {
        sharedSettingsLock.lock()
        defer { sharedSettingsLock.unlock() }
        return sharedSettings
    }

    private static func commitSharedSettings(_ settings: AulaSharedSettings) {
        sharedSettingsLock.lock()
        defer { sharedSettingsLock.unlock() }
        sharedSettings = settings
    }

    public init() {
        _ = Self.hidInitialized
    }

    public func scanEndpoints() -> [HIDEndpointInfo] {
        scanWiredEndpoints() + scanDongleEndpoints()
    }

    public func scanWiredEndpoints() -> [HIDEndpointInfo] {
        scan(vendorID: AulaConstants.wiredVendorID, productID: AulaConstants.wiredProductID)
            .filter { $0.transport == "USB" }
    }

    public func scanDongleEndpoints() -> [HIDEndpointInfo] {
        scan(vendorID: AulaConstants.dongleVendorID, productID: AulaConstants.dongleProductID)
            .filter { $0.transport == "USB" }
    }

    public static func isKeymapEndpoint(_ endpoint: HIDEndpointInfo) -> Bool {
        endpoint.vendorID == AulaConstants.wiredVendorID && endpoint.productID == AulaConstants.wiredProductID
            && endpoint.usagePage == AulaConstants.wiredCommandUsagePage && endpoint.usage == 1
            && endpoint.transport == "USB" && F75MaxKeymap.matchesProduct(endpoint.product)
    }

    public static func isWirelessConfigurationEndpoint(_ endpoint: HIDEndpointInfo) -> Bool {
        endpoint.vendorID == AulaConstants.dongleVendorID && endpoint.productID == AulaConstants.dongleProductID
            && endpoint.transport == "USB" && endpoint.usagePage == AulaConstants.wirelessRawUsagePage
    }

    private func openStandardCommand() throws -> OpaquePointer {
        let endpoints = scanWiredEndpoints().filter(Self.isKeymapEndpoint)
        guard endpoints.count == 1, let endpoint = endpoints.first else {
            throw AulaError.endpointNotFound("exactly one AULA F75 Max on USB-C (0xff13)")
        }
        return try open(path: endpoint.id, label: "wired configuration")
    }

    private func sendConfiguration(_ device: OpaquePointer, _ packet: [UInt8], delay: Double = 0.035) throws {
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        let report = [UInt8(0)] + packet
        let written = writeFeature(device, report)
        guard written == Int32(report.count) else {
            throw AulaError.hidFailed("configuration SET_REPORT", written)
        }
    }

    private func readConfiguration(_ device: OpaquePointer) throws -> [UInt8] {
        var response = [UInt8](repeating: 0, count: AulaConstants.commandLength + 1)
        let count = response.withUnsafeMutableBufferPointer {
            hid_get_feature_report(device, $0.baseAddress!, $0.count)
        }
        guard count >= 0 else { throw AulaError.hidFailed("configuration GET_REPORT", count) }
        return Array(response.prefix(Int(count)))
    }

    private func confirmConfiguration(_ device: OpaquePointer, _ packet: [UInt8]) throws {
        try sendConfiguration(device, packet)
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.05)
            let reply = try readConfiguration(device)
            if Self.isKeymapAcknowledgement(reply[...], for: packet) { return }
        }
        throw AulaError.hidFailed(String(format: "configuration acknowledgement 0x%02x", Int(packet[1])), -1)
    }

    private func configurationCommand(_ opcode: UInt8, pages: Int = 0) -> [UInt8] {
        var packet = AulaWiredPackets.packet(0x04, opcode)
        packet[8] = UInt8(pages)
        return packet
    }

    private func writePages(_ device: OpaquePointer, _ table: [UInt8], delay: Double) throws {
        for start in stride(from: 0, to: table.count, by: AulaConstants.commandLength) {
            try sendConfiguration(device, Array(table[start..<start + AulaConstants.commandLength]), delay: delay)
        }
    }

    public func applyKeymap(_ transaction: KeymapTransaction, macros: [KeyboardMacro]? = nil) throws {
        let wired = scanWiredEndpoints().filter(Self.isKeymapEndpoint)
        guard wired.count == 1, let endpoint = wired.first else {
            let macroReports = try macros.map { try F75MaxMacros.wirelessReports(for: $0) }
            let device = try openWirelessConfiguration()
            defer { hid_close(device) }
            if let macroReports {
                try writeWirelessConfiguration(device, reports: macroReports, operation: "macros")
            }
            try writeWirelessConfiguration(device, reports: transaction.wirelessReports, operation: "keymap")
            return
        }
        let payload = try macros.map { try F75MaxMacros.payload(for: $0) }
        let device = try open(path: endpoint.id, label: "wired configuration")
        defer { hid_close(device) }
        if let payload {
            try confirmConfiguration(device, configurationCommand(0x19))
            try confirmConfiguration(device, configurationCommand(0x15, pages: payload.count / AulaConstants.commandLength))
            try writePages(device, payload, delay: 0.035)
            Thread.sleep(forTimeInterval: 0.04)
            _ = try readConfiguration(device)
            try confirmConfiguration(device, configurationCommand(0x02))
        }
        try transaction.write(sendConfirmed: { try confirmConfiguration(device, $0) },
                              send: { try sendConfiguration(device, $0) })
    }

    public func applyPerKeyColors(_ colors: [Int: UInt32], brightness: Int) throws {
        let wired = scanWiredEndpoints().filter(Self.isKeymapEndpoint)
        guard wired.count == 1, let endpoint = wired.first else {
            let device = try openWirelessConfiguration()
            defer { hid_close(device) }
            let reports = AulaWirelessReports.perKeyReports(colors: colors, brightness: brightness)
            try writeWirelessConfiguration(device, reports: reports, operation: "per-key lighting")
            return
        }
        let device = try open(path: endpoint.id, label: "wired configuration")
        defer { hid_close(device) }
        try restoreLighting(device, LightingSettings(mode: 0x80, brightness: brightness, speed: 0,
                                                     direction: 0, colorful: false, red: 0, green: 0, blue: 0))
        try confirmConfiguration(device, configurationCommand(0x18))
        try confirmConfiguration(device, configurationCommand(0x23, pages: 9))
        try writePages(device, F75MaxLighting.persistentTable(colors: colors), delay: 0.035)
        Thread.sleep(forTimeInterval: 0.04)
        _ = try readConfiguration(device)
        try confirmConfiguration(device, configurationCommand(0x02))
        try sendConfiguration(device, configurationCommand(0xf0))
    }

    private func openWirelessConfiguration() throws -> OpaquePointer {
        let endpoints = scanDongleEndpoints().filter(Self.isWirelessConfigurationEndpoint)
        guard endpoints.count == 1, let endpoint = endpoints.first else {
            throw AulaError.endpointNotFound("one AULA 2.4G receiver (0xff60)")
        }
        return try open(path: endpoint.id, label: "2.4G configuration")
    }

    private func writeWirelessConfiguration(_ device: OpaquePointer, reports: [[UInt8]], operation: String) throws {
        try AulaWirelessReports.writeConfirmed(reports, operation: operation, send: { report in
            // HIDAPI adds a report ID byte at the start of an unnumbered report.
            let output = [UInt8(0)] + report
            let written = writeOutput(device, output)
            guard written == Int32(output.count) else {
                throw AulaError.hidFailed("2.4G \(operation) write", written)
            }
        }, waitFor: { header in
            let deadline = ProcessInfo.processInfo.systemUptime + 0.3
            var report = [UInt8](repeating: 0, count: 32)
            while ProcessInfo.processInfo.systemUptime < deadline {
                let remaining = max(1, Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1_000))
                let count = report.withUnsafeMutableBufferPointer {
                    hid_read_timeout(device, $0.baseAddress!, $0.count, remaining)
                }
                guard count >= 0 else { throw AulaError.hidFailed("2.4G \(operation) read", count) }
                if count == 0 { return false }
                if count >= header.count && report.prefix(header.count).elementsEqual(header) { return true }
            }
            return false
        })
    }

    private func restoreLighting(_ device: OpaquePointer, _ settings: LightingSettings) throws {
        var block = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        block[0] = UInt8(clamping: settings.mode)
        if settings.mode != 0 {
            block[1] = UInt8(clamping: settings.red)
            block[2] = UInt8(clamping: settings.green)
            block[3] = UInt8(clamping: settings.blue)
            block[8] = settings.colorful ? 1 : 0
            block[9] = UInt8(clamping: settings.brightness)
            block[10] = UInt8(clamping: settings.speed)
            block[11] = UInt8(clamping: settings.direction)
        }
        block[14] = 0xaa
        block[15] = 0x55
        try confirmConfiguration(device, configurationCommand(0x18))
        try confirmConfiguration(device, configurationCommand(0x13, pages: 1))
        try sendConfiguration(device, block)
        Thread.sleep(forTimeInterval: 0.04)
        try confirmConfiguration(device, configurationCommand(0x02))
        try sendConfiguration(device, configurationCommand(0xf0))
    }

    public func runReactiveLighting(restore: LightingSettings, nextFrame: () throws -> [UInt8]?) throws {
        let device = try openStandardCommand()
        defer { hid_close(device) }
        func live(_ packet: [UInt8]) throws {
            try sendConfiguration(device, packet, delay: 0)
            Thread.sleep(forTimeInterval: 0.007)
            _ = try? readConfiguration(device)
        }
        do {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: Date())
            var clock = [UInt8](repeating: 0, count: AulaConstants.commandLength)
            clock.replaceSubrange(0..<11, with: [0, 1, 0x5a, UInt8(clamping: (parts.year ?? 2000) - 2000),
                UInt8(parts.month ?? 1), UInt8(parts.day ?? 1), UInt8(parts.hour ?? 0),
                UInt8(parts.minute ?? 0), UInt8(parts.second ?? 0), 0, UInt8((parts.weekday ?? 1) - 1)])
            clock[62] = 0xaa
            clock[63] = 0x55
            try live(configurationCommand(0x18))
            try live(configurationCommand(0x28, pages: 1))
            try live(clock)
            try live(configurationCommand(0x02))
            Thread.sleep(forTimeInterval: 0.2)
            while let frame = try nextFrame() {
                try live(configurationCommand(0x20, pages: 8))
                try writePages(device, frame, delay: 0.003)
                Thread.sleep(forTimeInterval: 0.006)
                try live(configurationCommand(0x02))
            }
        } catch {
            try? restoreLighting(device, restore)
            throw error
        }
        try restoreLighting(device, restore)
    }

    public func runWirelessCPULighting(
        restore: LightingSettings, brightness: Int, nextColor: () throws -> UInt32?
    ) throws {
        let device = try openWirelessConfiguration()
        defer { hid_close(device) }
        try AulaWirelessReports.runCPULighting(restore: restore, brightness: brightness, nextColor: nextColor) { report in
            try writeWirelessConfiguration(device, reports: [report], operation: "CPU lighting")
        }
    }

    static func isKeymapAcknowledgement(_ report: ArraySlice<UInt8>, for packet: [UInt8]) -> Bool {
        let reply = report.first == 0 ? report.dropFirst() : report
        guard reply.count >= 4 else { return false }
        let start = reply.startIndex
        return reply[start] == packet[0] && reply[start + 1] == packet[1] && reply[start + 3] == 1
    }

    public func syncTime(date: Date = Date()) throws {
        let device = try openWiredCommand()
        defer { hid_close(device) }

        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x18))
        var prepare = AulaWiredPackets.packet(0x04, 0x28)
        prepare[8] = 0x01
        try commandExchange(device, prepare)
        try commandExchange(device, AulaWiredPackets.timePayload(date: date))
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))
    }

    public func uploadDisplayStream(
        _ stream: Data,
        slot: Int,
        progress: (DisplayUploadProgress) -> Void
    ) throws {
        guard (1...255).contains(slot) else {
            throw AulaError.invalidSlot
        }

        let command = try wiredCommand()
        let parent = try usbDevice(command)
        let channels = scanWiredEndpoints().filter {
            $0.usagePage == AulaConstants.wiredRawUsagePage && (try? usbDevice($0)) == parent
        }
        guard channels.count == 1, let raw = channels.first else { throw AulaError.endpointNotFound("one unchanged AULA F75 Max on USB-C") }
        let commandDevice = try open(path: command.id, label: "wired command")
        defer { hid_close(commandDevice) }
        let rawDevice = try open(path: raw.id, label: "wired display")
        defer { hid_close(rawDevice) }

        let chunkCount = stream.count / AulaConstants.chunkLength
        guard chunkCount <= 0xffff else {
            throw AulaError.imageTooLarge("\(chunkCount) chunks exceeds UInt16 metadata")
        }

        try commandExchange(commandDevice, AulaWiredPackets.packet(0x04, 0x18))

        var metadata = AulaWiredPackets.packet(0x04, 0x72)
        metadata[2] = UInt8(slot)
        metadata[8] = UInt8(chunkCount & 0xff)
        metadata[9] = UInt8((chunkCount >> 8) & 0xff)
        try commandExchange(commandDevice, metadata)
        _ = waitForRawAck(rawDevice, timeoutMilliseconds: 150)

        for chunkIndex in 0..<chunkCount {
            let offset = chunkIndex * AulaConstants.chunkLength
            let chunk = Array(stream[offset..<(offset + AulaConstants.chunkLength)])
            try sendDisplayChunk(rawDevice, chunk, index: chunkIndex + 1, total: chunkCount)
            _ = waitForRawAck(rawDevice, timeoutMilliseconds: 350)
            progress(DisplayUploadProgress(sentChunks: chunkIndex + 1, totalChunks: chunkCount))
        }

        try commandExchange(commandDevice, AulaWiredPackets.packet(0x04, 0x02))
    }

    public func factoryReset(expected: UInt64, progress: (String) -> Void) throws {
        let device = try openWiredCommand()
        defer { hid_close(device) }

        guard expected != 0, try resetTarget() == expected else { throw AulaError.endpointNotFound("one unchanged AULA F75 Max on USB-C") }
        progress("Clearing display memory")
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x19))
        var clearSlots = AulaWiredPackets.packet(0x04, 0x15)
        clearSlots[8] = 0x08
        try commandExchange(device, clearSlots)
        try sendZeroPages(device, 8)
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))

        progress("Resetting keymap and macro data")
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x18))
        var keymap = AulaWiredPackets.packet(0x04, 0x11)
        keymap[8] = 0x09
        try commandExchange(device, keymap)
        try sendZeroPages(device, 9)
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0xf0))

        progress("Resetting lighting data")
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x18))
        var lighting = AulaWiredPackets.packet(0x04, 0x27)
        lighting[8] = 0x09
        try commandExchange(device, lighting)
        try sendZeroPages(device, 9)
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0xf0))

        progress("Sending reset footer")
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x18))
        var resetPayloadHeader = AulaWiredPackets.packet(0x04, 0x13)
        resetPayloadHeader[8] = 0x01
        try commandExchange(device, resetPayloadHeader)

        var resetPayload = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        resetPayload[0] = 0x0b
        resetPayload[1] = 0xff
        resetPayload[8] = 0x01
        resetPayload[9] = 0x05
        resetPayload[10] = 0x03
        resetPayload[14] = 0xaa
        resetPayload[15] = 0x55
        try commandExchange(device, resetPayload)
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0xf0))

        progress("Resetting display config")
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x18))
        var displayReset = AulaWiredPackets.packet(0x04, 0x17)
        displayReset[2] = 0x01
        displayReset[8] = 0x01
        try commandExchange(device, displayReset)

        var displayConfig = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        displayConfig[0] = 0x00
        displayConfig[1] = 0x01
        displayConfig[6] = 0x02
        displayConfig[8] = 0x02
        try commandExchange(device, displayConfig)
        try commandExchange(device, AulaWiredPackets.packet(0x04, 0x02))
    }

    public func queryBattery() throws -> Int? {
        let device = try openDongleRaw()
        defer { hid_close(device) }

        let lengths = [64, 33, 32]
        for length in lengths {
            try sendOutputReport(device, AulaWirelessReports.batteryQuery(includeReportID: false, length: length), operation: "battery query")
            if let percent = readBatteryPercent(device, timeoutMilliseconds: 250) {
                return percent
            }

            try sendOutputReport(device, AulaWirelessReports.batteryQuery(includeReportID: true, length: length), operation: "battery query")
            if let percent = readBatteryPercent(device, timeoutMilliseconds: 250) {
                return percent
            }
        }
        return nil
    }

    public func applyRGB(mode: Int, brightness: Int, speed: Int, direction: Int, colorful: Bool, color: Int) throws {
        let brightness = min(max(brightness, 1), 5)
        let wired = scanWiredEndpoints().filter(Self.isKeymapEndpoint)
        if mode == 0x80 {
            if wired.count == 1, let endpoint = wired.first {
                let device = try open(path: endpoint.id, label: "wired configuration")
                defer { hid_close(device) }
                try restoreLighting(device, LightingSettings(mode: mode, brightness: brightness, speed: 0,
                    direction: 0, colorful: false, red: 0, green: 0, blue: 0))
            } else {
                let device = try openWirelessConfiguration()
                defer { hid_close(device) }
                let report = AulaWirelessReports.perKeyModeReport(brightness: brightness)
                try writeWirelessConfiguration(device, reports: [report], operation: "per-key brightness")
            }
            return
        }
        if wired.count == 1, let endpoint = wired.first {
            let device = try open(path: endpoint.id, label: "wired configuration")
            defer { hid_close(device) }
            let color = min(max(color, 0), 0xffffff)
            try restoreLighting(device, LightingSettings(
                mode: min(max(mode, 0), 31), brightness: brightness,
                speed: min(max(speed, 1), 5), direction: min(max(direction, 0), 3), colorful: colorful,
                red: (color >> 16) & 0xff, green: (color >> 8) & 0xff, blue: color & 0xff
            ))
            return
        }

        let device = try openWirelessConfiguration()
        defer { hid_close(device) }

        try sendOutputReport(device, AulaWirelessReports.rgbCommitReport(), operation: "RGB commit")
        Thread.sleep(forTimeInterval: 0.05)
        try sendOutputReport(
            device,
            AulaWirelessReports.rgbLEDReport(
                mode: min(max(mode, 0), 31),
                brightness: brightness,
                speed: min(max(speed, 1), 5),
                direction: min(max(direction, 0), 3),
                colorful: colorful ? 1 : 0,
                color: min(max(color, 0), 0xffffff)
            ),
            operation: "RGB LED"
        )
    }

    public func applyPerformance(level: Int, sleepTime: Int) throws {
        let device = try openDongleRaw()
        defer { hid_close(device) }

        var next = Self.sharedSettingsSnapshot()
        next.applyPerformance(responseLevel: level, sleepTime: sleepTime)
        try sendOutputReport(device, next.report(), operation: "performance")
        Self.commitSharedSettings(next)
    }

    public func setGameMode(enabled: Bool, level: Int, sleepTime: Int) throws {
        let device = try openDongleRaw()
        defer { hid_close(device) }

        // level/sleepTime come from the not-yet-applied Typing widgets;
        // applying Game Mode must not send them, so the last successfully
        // applied performance settings are replayed instead.
        var next = Self.sharedSettingsSnapshot()
        next.applyGameMode(enabled: enabled)
        try sendOutputReport(device, next.report(), operation: "game mode")
        Self.commitSharedSettings(next)
    }

    public func restoreCommandKey() throws {
        let device = try openDongleRaw()
        defer { hid_close(device) }

        var next = Self.sharedSettingsSnapshot()
        next.applyGameMode(enabled: false)
        try sendOutputReport(device, next.report(), operation: "restore command key")
        Self.commitSharedSettings(next)
    }

    private func scan(vendorID: Int, productID: Int) -> [HIDEndpointInfo] {
        guard let root = hid_enumerate(UInt16(vendorID), UInt16(productID)) else {
            return []
        }
        defer { hid_free_enumeration(root) }

        var endpoints: [HIDEndpointInfo] = []
        var current: UnsafeMutablePointer<hid_device_info>? = root
        while let info = current {
            let item = info.pointee
            let path = item.path.map { String(cString: $0) } ?? "\(vendorID):\(productID):\(endpoints.count)"
            let usagePage = Int(item.usage_page)
            let usage = Int(item.usage)
            endpoints.append(
                HIDEndpointInfo(
                    id: path,
                    vendorID: Int(item.vendor_id),
                    productID: Int(item.product_id),
                    usagePage: usagePage,
                    usage: usage,
                    maxInputReportSize: 512,
                    maxOutputReportSize: 64,
                    maxFeatureReportSize: 64,
                    product: item.product_string.map(Self.productString) ?? "Unknown device",
                    transport: item.bus_type == HID_API_BUS_USB ? "USB" : "hidraw"
                )
            )
            current = item.next
        }

        return endpoints.sorted {
            if $0.usagePage != $1.usagePage { return $0.usagePage < $1.usagePage }
            return $0.usage < $1.usage
        }
    }

    private func wiredCommand() throws -> HIDEndpointInfo {
        let commands = scanWiredEndpoints().filter(Self.isKeymapEndpoint)
        guard commands.count == 1, let command = commands.first else { throw AulaError.endpointNotFound("one unchanged AULA F75 Max on USB-C") }
        return command
    }

    // hidraw -> HID device -> USB interface -> physical USB device.
    private func usbDevice(_ endpoint: HIDEndpointInfo) throws -> URL {
        let name = URL(fileURLWithPath: endpoint.id).lastPathComponent
        var url = URL(fileURLWithPath: "/sys/class/hidraw/\(name)/device").resolvingSymlinksInPath()
        while url.path.hasPrefix("/sys/") {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("idVendor").path) { return url }
            url.deleteLastPathComponent()
        }
        throw AulaError.endpointNotFound("one unchanged AULA F75 Max on USB-C")
    }

    private func identity(_ command: HIDEndpointInfo) throws -> UInt64 {
        let path = try usbDevice(command).path
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber else { throw AulaError.endpointNotFound("one unchanged AULA F75 Max on USB-C") }
        let address = try String(contentsOfFile: path + "/devnum", encoding: .utf8)
        guard let number = UInt8(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw AulaError.endpointNotFound("USB address")
        }
        return (inode.uint64Value << 8) | UInt64(number)
    }

    public func resetTarget() throws -> UInt64 { try identity(wiredCommand()) }

    private func openWiredCommand() throws -> OpaquePointer {
        try open(path: wiredCommand().id, label: "wired command")
    }

    private func openDongleRaw() throws -> OpaquePointer {
        let endpoints = scanDongleEndpoints()
        guard !endpoints.isEmpty else {
            throw AulaError.endpointNotFound("2.4G raw 0xff60")
        }

        let candidates = endpoints.sorted { lhs, rhs in
            let lhsRaw = lhs.usagePage == AulaConstants.wirelessRawUsagePage
            let rhsRaw = rhs.usagePage == AulaConstants.wirelessRawUsagePage
            if lhsRaw != rhsRaw { return lhsRaw }
            if lhs.maxOutputReportSize != rhs.maxOutputReportSize {
                return lhs.maxOutputReportSize > rhs.maxOutputReportSize
            }
            return lhs.usagePage < rhs.usagePage
        }

        var failures: [String] = []
        for endpoint in candidates {
            if let device = tryOpen(path: endpoint.id) {
                hid_set_nonblocking(device, 0)
                return device
            }
            failures.append("\(endpoint.role) usagePage=0x\(String(endpoint.usagePage, radix: 16)) path=\(endpoint.id)")
        }

        throw AulaError.openFailed(
            "2.4G raw. Could not open any 05AC:024F hidraw endpoint. " +
            "Install the udev rule with `make linux-install-udev`, replug the receiver, then run the app again. " +
            "Tried: \(failures.joined(separator: "; "))"
        )
    }

    private func open(path: String, label: String) throws -> OpaquePointer {
        guard let device = tryOpen(path: path) else {
            throw AulaError.openFailed(
                "\(label) path=\(path). Install the udev rule with `make linux-install-udev`, replug the device, then run the app again."
            )
        }
        hid_set_nonblocking(device, 0)
        return device
    }

    private func tryOpen(path: String) -> OpaquePointer? {
        path.withCString { hid_open_path($0) }
    }

    private func commandExchange(_ device: OpaquePointer, _ packet: [UInt8]) throws {
        try sendFeatureReport(device, packet, operation: "SET_REPORT")
        var response = [UInt8](repeating: 0, count: AulaConstants.commandLength + 1)
        response[0] = 0x00
        let count = response.withUnsafeMutableBufferPointer { pointer in
            hid_get_feature_report(device, pointer.baseAddress!, pointer.count)
        }
        guard count >= 0 else {
            throw AulaError.hidFailed("GET_REPORT", Int32(count))
        }
    }

    private func sendZeroPages(_ device: OpaquePointer, _ count: Int) throws {
        guard count > 0 else { return }
        let zero = [UInt8](repeating: 0, count: AulaConstants.commandLength)
        for _ in 0..<(count - 1) {
            try sendFeatureReport(device, zero, operation: "zero page")
            Thread.sleep(forTimeInterval: 0.04)
        }
        try commandExchange(device, zero)
    }

    private func sendDisplayChunk(_ device: OpaquePointer, _ bytes: [UInt8], index: Int, total: Int) throws {
        let report = Self.displayOutputReport(bytes)
        let written = writeOutput(device, report)
        guard written >= 0 else {
            throw AulaError.hidFailed("display chunk \(index)/\(total)", Int32(written))
        }
        guard written == Int32(report.count) else {
            throw AulaError.hidFailed("display chunk \(index)/\(total) short write \(written)/\(report.count)", Int32(written))
        }
    }

    static func displayOutputReport(_ payload: [UInt8]) -> [UInt8] {
        // HIDAPI requires a Report ID byte even for unnumbered reports.
        // It is transport framing, separate from the 4096-byte display payload.
        [0] + payload
    }

    private func waitForRawAck(_ device: OpaquePointer, timeoutMilliseconds: Int32) -> Bool {
        var buffer = [UInt8](repeating: 0, count: max(512, AulaConstants.ackLength))
        let count = buffer.withUnsafeMutableBufferPointer { pointer in
            hid_read_timeout(device, pointer.baseAddress!, pointer.count, timeoutMilliseconds)
        }
        return count > 0
    }

    static func checkWrite(_ written: Int32, size: Int, operation: String) throws {
        guard written == size else { throw AulaError.hidFailed(operation, written) }
    }

    private func sendOutputReport(_ device: OpaquePointer, _ bytes: [UInt8], operation: String) throws {
        let direct = writeOutput(device, bytes)
        if direct >= 0 {
            try Self.checkWrite(direct, size: bytes.count, operation: operation)
            return
        }

        var prefixed = [UInt8](repeating: 0, count: bytes.count + 1)
        prefixed.replaceSubrange(1..<prefixed.count, with: bytes)
        let prefixedResult = writeOutput(device, prefixed)
        try Self.checkWrite(prefixedResult, size: prefixed.count, operation: operation)
    }

    private func sendFeatureReport(_ device: OpaquePointer, _ bytes: [UInt8], operation: String) throws {
        let direct = writeFeature(device, bytes)
        if direct >= 0 {
            try Self.checkWrite(direct, size: bytes.count, operation: operation)
            return
        }

        var prefixed = [UInt8](repeating: 0, count: bytes.count + 1)
        prefixed.replaceSubrange(1..<prefixed.count, with: bytes)
        let prefixedResult = writeFeature(device, prefixed)
        try Self.checkWrite(prefixedResult, size: prefixed.count, operation: operation)
    }

    private func writeOutput(_ device: OpaquePointer, _ bytes: [UInt8]) -> Int32 {
        bytes.withUnsafeBufferPointer { pointer in
            hid_write(device, pointer.baseAddress!, bytes.count)
        }
    }

    private func writeFeature(_ device: OpaquePointer, _ bytes: [UInt8]) -> Int32 {
        bytes.withUnsafeBufferPointer { pointer in
            hid_send_feature_report(device, pointer.baseAddress!, bytes.count)
        }
    }

    private func readBatteryPercent(_ device: OpaquePointer, timeoutMilliseconds: Int32) -> Int? {
        var buffer = [UInt8](repeating: 0, count: 512)
        let count = buffer.withUnsafeMutableBufferPointer { pointer in
            hid_read_timeout(device, pointer.baseAddress!, pointer.count, timeoutMilliseconds)
        }
        guard count >= 4 else {
            return nil
        }

        if buffer[0] == 0x20, buffer[1] == 0x01, buffer[3] > 0, buffer[3] <= 100 {
            return Int(buffer[3])
        }
        if count >= 5, buffer[1] == 0x20, buffer[2] == 0x01, buffer[4] > 0, buffer[4] <= 100 {
            return Int(buffer[4])
        }
        return nil
    }

    private static func productString(_ pointer: UnsafeMutablePointer<wchar_t>) -> String {
        var scalars = String.UnicodeScalarView()
        var cursor = pointer
        while cursor.pointee != 0 {
            scalars.append(UnicodeScalar(UInt32(truncatingIfNeeded: cursor.pointee)) ?? "\u{fffd}")
            cursor = cursor.advanced(by: 1)
        }
        return String(scalars)
    }
}
#endif
