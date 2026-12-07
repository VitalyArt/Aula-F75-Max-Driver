package com.vitalyart.aulaf75maxdriver

import android.content.Context
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.SystemClock
import java.util.Date
import kotlin.math.min

class AndroidAulaBackend(private val context: Context) {
    private val usbManager = context.getSystemService(UsbManager::class.java)

    @Synchronized
    fun scanEndpoints(): List<HIDEndpointInfo> {
        return usbManager.deviceList.values
            .filter { isAulaDevice(it) }
            .flatMap { device ->
                val product = device.productName ?: productName(device.vendorId, device.productId)
                val transport = "usbHost"
                val reports = UsbHidSession.reportInfoByInterface(context, device)
                if (device.interfaceCount == 0) {
                    listOf(
                        HIDEndpointInfo(
                            id = device.deviceName,
                            vendorID = device.vendorId,
                            productID = device.productId,
                            usagePage = 0,
                            usage = 0,
                            maxInputReportSize = 64,
                            maxOutputReportSize = 64,
                            maxFeatureReportSize = 64,
                            product = product,
                            transport = transport
                        )
                    )
                } else {
                    (0 until device.interfaceCount).map { index ->
                        val usbInterface = device.getInterface(index)
                        val inputSize = endpointSize(usbInterface, UsbConstants.USB_DIR_IN)
                        val outputSize = endpointSize(usbInterface, UsbConstants.USB_DIR_OUT)
                        val report = reports[usbInterface.id]
                        HIDEndpointInfo(
                            id = "${device.deviceName}:$index",
                            vendorID = device.vendorId,
                            productID = device.productId,
                            usagePage = report?.usagePages?.firstOrNull() ?: 0,
                            usage = 0,
                            maxInputReportSize = report?.inputBytes ?: inputSize,
                            maxOutputReportSize = report?.outputBytes ?: outputSize,
                            maxFeatureReportSize = report?.featureBytes ?: maxOf(64, inputSize, outputSize),
                            product = product,
                            transport = transport
                        )
                    }
                }
            }
            .sortedWith(compareBy<HIDEndpointInfo> { it.vendorID }.thenBy { it.productID }.thenBy { it.id })
    }

    @Synchronized
    fun syncTime(date: Date = Date()) {
        openWiredCommandSession().use { session ->
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x18))
            val prepare = AulaWiredPackets.packet(0x04, 0x28).apply {
                this[8] = 0x01.toByte()
            }
            commandExchange(session, prepare)
            commandExchange(session, AulaWiredPackets.timePayload(date = date))
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))
        }
    }

    @Synchronized
    fun uploadDisplayStream(
        stream: ByteArray,
        slot: Int,
        progress: (DisplayUploadProgress) -> Unit
    ) {
        if (slot !in 1..255) {
            throw AulaError.InvalidSlot
        }

        openWiredCommandSession().use { commandSession ->
            openWiredDisplaySession().use { displaySession ->
                val chunkCount = (stream.size + AulaConstants.chunkLength - 1) / AulaConstants.chunkLength
                if (chunkCount > 0xffff) {
                    throw AulaError.ImageTooLarge("$chunkCount chunks exceeds UInt16 metadata")
                }

                commandExchange(commandSession, AulaWiredPackets.packet(0x04, 0x18))

                val metadata = AulaWiredPackets.packet(0x04, 0x72).apply {
                    this[2] = slot.toByte()
                    this[8] = (chunkCount and 0xff).toByte()
                    this[9] = ((chunkCount shr 8) and 0xff).toByte()
                }
                commandExchange(commandSession, metadata)
                displaySession.readInputReport(AulaConstants.ackLength, 150)

                for (chunkIndex in 0 until chunkCount) {
                    val offset = chunkIndex * AulaConstants.chunkLength
                    val chunk = stream.copyOfRange(offset, min(offset + AulaConstants.chunkLength, stream.size))
                    val padded = if (chunk.size == AulaConstants.chunkLength) {
                        chunk
                    } else {
                        chunk + ByteArray(AulaConstants.chunkLength - chunk.size)
                    }
                    sendOutputReport(displaySession, padded, "display chunk ${chunkIndex + 1}/$chunkCount")
                    displaySession.readInputReport(AulaConstants.ackLength, 350)
                    progress(DisplayUploadProgress(chunkIndex + 1, chunkCount))
                }

                commandExchange(commandSession, AulaWiredPackets.packet(0x04, 0x02))
            }
        }
    }

    @Synchronized
    fun factoryReset(progress: (String) -> Unit) {
        openWiredCommandSession().use { session ->
            progress("Clearing display memory")
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x19))
            val clearSlots = AulaWiredPackets.packet(0x04, 0x15).apply { this[8] = 0x08.toByte() }
            commandExchange(session, clearSlots)
            sendZeroPages(session, 8)
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))

            progress("Resetting keymap and macro data")
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x18))
            val keymap = AulaWiredPackets.packet(0x04, 0x11).apply { this[8] = 0x09.toByte() }
            commandExchange(session, keymap)
            sendZeroPages(session, 9)
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))
            commandExchange(session, AulaWiredPackets.packet(0x04, 0xf0))

            progress("Resetting lighting data")
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x18))
            val lighting = AulaWiredPackets.packet(0x04, 0x27).apply { this[8] = 0x09.toByte() }
            commandExchange(session, lighting)
            sendZeroPages(session, 9)
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))
            commandExchange(session, AulaWiredPackets.packet(0x04, 0xf0))

            progress("Sending reset footer")
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x18))
            val resetPayloadHeader = AulaWiredPackets.packet(0x04, 0x13).apply { this[8] = 0x01.toByte() }
            commandExchange(session, resetPayloadHeader)

            val resetPayload = ByteArray(AulaConstants.commandLength).apply {
                this[0] = 0x0b.toByte()
                this[1] = 0xff.toByte()
                this[8] = 0x01.toByte()
                this[9] = 0x05.toByte()
                this[10] = 0x03.toByte()
                this[14] = 0xaa.toByte()
                this[15] = 0x55.toByte()
            }
            commandExchange(session, resetPayload)
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))
            commandExchange(session, AulaWiredPackets.packet(0x04, 0xf0))

            progress("Resetting display config")
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x18))
            val displayReset = AulaWiredPackets.packet(0x04, 0x17).apply {
                this[2] = 0x01.toByte()
                this[8] = 0x01.toByte()
            }
            commandExchange(session, displayReset)

            val displayConfig = ByteArray(AulaConstants.commandLength).apply {
                this[0] = 0x00.toByte()
                this[1] = 0x01.toByte()
                this[6] = 0x02.toByte()
                this[8] = 0x02.toByte()
            }
            commandExchange(session, displayConfig)
            commandExchange(session, AulaWiredPackets.packet(0x04, 0x02))
        }
    }

    @Synchronized
    fun queryBattery(): Int? {
        openDongleSession().use { session ->
            val lengths = listOf(64, 33, 32)
            for (length in lengths) {
                sendOutputReport(session, AulaWirelessReports.batteryQuery(includeReportID = false, length = length), "battery query")
                readBatteryPercent(session.readInputReport(512, 250))?.let { return it }

                sendOutputReport(session, AulaWirelessReports.batteryQuery(includeReportID = true, length = length), "battery query")
                readBatteryPercent(session.readInputReport(512, 250))?.let { return it }
            }
            return null
        }
    }

    @Synchronized
    fun applyRGB(mode: Int, brightness: Int, speed: Int, direction: Int, colorful: Boolean, color: Int, useCable: Boolean) {
        if (useCable) {
            val effect = mode.coerceIn(0, 31)
            val rgb = color.coerceIn(0, 0xffffff)
            val payload = ByteArray(AulaConstants.commandLength).apply {
                this[0] = effect.toByte()
                if (effect != 0) {
                    this[1] = (rgb shr 16).toByte()
                    this[2] = (rgb shr 8).toByte()
                    this[3] = rgb.toByte()
                    this[8] = if (colorful) 1 else 0
                    this[9] = brightness.coerceIn(1, 5).toByte()
                    this[10] = speed.coerceIn(1, 5).toByte()
                    this[11] = direction.coerceIn(0, 3).toByte()
                }
                this[14] = 0xaa.toByte()
                this[15] = 0x55
            }
            withWiredConfiguration { send, confirm, _ -> writeLightingMode(payload, send, confirm) }
            return
        }
        openWirelessConfiguration().use { session ->
            sendOutputReport(session, AulaWirelessReports.rgbCommitReport(), "RGB commit")
            Thread.sleep(50)
            sendOutputReport(
                session,
                AulaWirelessReports.rgbLEDReport(
                    mode = mode.coerceIn(0, 31),
                    brightness = brightness.coerceIn(1, 5),
                    speed = speed.coerceIn(1, 5),
                    direction = direction.coerceIn(0, 3),
                    colorful = if (colorful) 1 else 0,
                    color = color.coerceIn(0, 0xffffff)
                ),
                "RGB LED"
            )
        }
    }

    @Synchronized
    fun applyPerformance(level: Int, sleepTime: Int) {
        openDongleSession().use { session ->
            sendOutputReport(
                session,
                AulaWirelessReports.keyResponseReport(
                    responseLevel = level.coerceIn(1, 5),
                    fnSwitch = 1,
                    sleepTime = sleepTime.coerceIn(0, 3)
                ),
                "performance"
            )
        }
    }

    @Synchronized
    fun setGameMode(enabled: Boolean, level: Int, sleepTime: Int) {
        openDongleSession().use { session ->
            val value = if (enabled) 1 else 0
            sendOutputReport(
                session,
                AulaWirelessReports.gameModeReport(
                    responseLevel = level.coerceIn(1, 5),
                    fnSwitch = 1,
                    sleepTime = sleepTime.coerceIn(0, 3),
                    gameMode = value,
                    disableAltTab = value,
                    disableAltF4 = value,
                    disableWin = value
                ),
                "game mode"
            )
        }
    }

    @Synchronized
    internal fun applyKeymap(transaction: KeymapTransaction, macros: List<KeyboardMacro>?, useReceiver: Boolean) {
        if (useReceiver) {
            val reports = macros?.let(CustomConfiguration::wirelessMacros)
            openWirelessConfiguration().use { session ->
                if (reports != null) writeWirelessConfiguration(session, reports, "macros")
                writeWirelessConfiguration(session, transaction.wirelessReports(), "keymap")
            }
            return
        }
        val payload = macros?.let(CustomConfiguration::macros)
        withWiredConfiguration { send, confirm, bulk ->
            if (payload != null) {
                confirm(configurationCommand(0x19))
                confirm(configurationCommand(0x15, payload.size / AulaConstants.commandLength))
                bulk(payload)
                confirm(configurationCommand(0x02))
            }
            transaction.write(confirm, send)
        }
    }

    @Synchronized
    internal fun applyPerKeyColors(table: ByteArray, brightness: Int, useReceiver: Boolean) {
        if (useReceiver) {
            openWirelessConfiguration().use { session ->
                writeWirelessConfiguration(session, AulaWirelessReports.perKeyReports(table, brightness), "per-key lighting")
            }
            return
        }
        withWiredConfiguration { send, confirm, bulk ->
            val mode = ByteArray(AulaConstants.commandLength).apply {
                this[0] = 0x80.toByte()
                this[9] = brightness.toByte()
                this[14] = 0xaa.toByte()
                this[15] = 0x55
            }
            writeLightingMode(mode, send, confirm)
            confirm(configurationCommand(0x18))
            confirm(configurationCommand(0x23, table.size / AulaConstants.commandLength))
            bulk(table)
            confirm(configurationCommand(0x02))
            send(configurationCommand(0xf0))
        }
    }

    private fun writeLightingMode(mode: ByteArray, send: (ByteArray) -> Unit, confirm: (ByteArray) -> Unit) {
        confirm(configurationCommand(0x18))
        confirm(configurationCommand(0x13, 1))
        send(mode)
        Thread.sleep(40)
        confirm(configurationCommand(0x02))
        send(configurationCommand(0xf0))
    }

    private fun openWirelessConfiguration(): UsbHidSession {
        if (usbManager.deviceList.values.count {
            it.vendorId == AulaConstants.dongleVendorID && it.productId == AulaConstants.dongleProductID
        } != 1) {
            throw AulaError.EndpointNotFound("one AULA 2.4G receiver")
        }
        return openDongleSession()
    }

    private fun writeWirelessConfiguration(session: UsbHidSession, reports: List<ByteArray>, operation: String) {
        val wake = AulaWirelessReports.batteryQuery(includeReportID = false, length = 32)
        sendOutputReport(session, wake, "2.4G battery query")
        waitForWirelessAcknowledgement(session, wake)
        for ((index, report) in reports.withIndex()) {
            var confirmed = false
            for (attempt in 1..4) {
                sendOutputReport(session, report, "2.4G $operation")
                if (waitForWirelessAcknowledgement(session, report)) {
                    confirmed = true
                    break
                }
            }
            if (!confirmed) {
                throw AulaError.HidFailed("2.4G $operation acknowledgement (report ${index + 1})", -1)
            }
            Thread.sleep(35)
        }
    }

    private fun waitForWirelessAcknowledgement(session: UsbHidSession, sent: ByteArray): Boolean {
        val deadline = SystemClock.elapsedRealtime() + 300
        while (true) {
            val remaining = deadline - SystemClock.elapsedRealtime()
            if (remaining <= 0) return false
            val reply = session.readInputReport(32, remaining.toInt()) ?: return false
            if (reply.size >= 3 && (0 until 3).all { reply[it] == sent[it] }) return true
        }
    }

    private fun configurationCommand(opcode: Int, pages: Int = 0): ByteArray =
        AulaWiredPackets.packet(0x04, opcode).apply { this[8] = pages.toByte() }

    private fun withWiredConfiguration(
        write: (send: (ByteArray) -> Unit, confirm: (ByteArray) -> Unit, bulk: (ByteArray) -> Unit) -> Unit
    ) {
        require(scanEndpoints().count {
            it.vendorID == AulaConstants.wiredVendorID && it.productID == AulaConstants.wiredProductID &&
                it.usagePage == AulaConstants.wiredCommandUsagePage && F75MaxKeymap.matchesProduct(it.product)
        } == 1) { "Connect exactly one AULA F75 Max by USB-C." }
        UsbHidSession.open(
            context = context,
            vendorId = AulaConstants.wiredVendorID,
            productId = AulaConstants.wiredProductID,
            label = "F75 Max USB keymap command endpoint",
            requiredUsagePage = AulaConstants.wiredCommandUsagePage,
            requiredFeatureBytes = AulaConstants.commandLength,
            requireProduct = F75MaxKeymap::matchesProduct
        ).use { session ->
            fun send(packet: ByteArray) {
                Thread.sleep(35)
                val written = session.sendFeatureReport(packet, allowPrefixFallback = false)
                if (written != packet.size) throw AulaError.HidFailed("keymap SET_REPORT", written)
            }

            fun confirm(packet: ByteArray) {
                send(packet)
                repeat(6) {
                    Thread.sleep(50)
                    val reply = session.readFeatureReport(AulaConstants.commandLength, 100)
                        ?: throw AulaError.HidFailed("keymap GET_REPORT", -1)
                    if (reply.size > 3 && reply[0] == packet[0] && reply[1] == packet[1] && reply[3] == 1.toByte()) {
                        return
                    }
                }
                throw AulaError.HidFailed("keymap acknowledgement 0x%02x".format(packet[1]), -1)
            }

            fun bulk(payload: ByteArray) {
                val size = AulaConstants.commandLength
                for (offset in payload.indices step size) {
                    send(payload.copyOfRange(offset, offset + size))
                }
                Thread.sleep(40)
                session.readFeatureReport(size, 100) ?: throw AulaError.HidFailed("configuration GET_REPORT", -1)
            }

            write(::send, ::confirm, ::bulk)
        }
    }

    private fun openWiredCommandSession(): UsbHidSession {
        return UsbHidSession.open(
            context = context,
            vendorId = AulaConstants.wiredVendorID,
            productId = AulaConstants.wiredProductID,
            label = "wired keyboard command endpoint",
            requiredUsagePage = AulaConstants.wiredCommandUsagePage
        )
    }

    private fun openWiredDisplaySession(): UsbHidSession {
        return UsbHidSession.open(
            context = context,
            vendorId = AulaConstants.wiredVendorID,
            productId = AulaConstants.wiredProductID,
            label = "wired keyboard display endpoint",
            requiredUsagePage = AulaConstants.wiredRawUsagePage
        )
    }

    private fun openDongleSession(): UsbHidSession {
        return UsbHidSession.open(
            context = context,
            vendorId = AulaConstants.dongleVendorID,
            productId = AulaConstants.dongleProductID,
            label = "2.4G receiver raw",
            requiredUsagePage = AulaConstants.wirelessRawUsagePage,
            interfacePredicate = { usbInterface ->
                endpointSize(usbInterface, UsbConstants.USB_DIR_OUT) in 1 until AulaConstants.chunkLength
            }
        )
    }

    private fun commandExchange(session: UsbHidSession, packet: ByteArray) {
        sendFeatureReport(session, packet, "SET_REPORT")
        if (session.readFeatureReport(AulaConstants.commandLength, 100) == null) {
            throw AulaError.HidFailed("GET_REPORT", -1)
        }
    }

    private fun sendZeroPages(session: UsbHidSession, count: Int) {
        if (count <= 0) {
            return
        }
        val zero = ByteArray(AulaConstants.commandLength)
        repeat(count - 1) {
            sendFeatureReport(session, zero, "zero page")
            Thread.sleep(40)
        }
        commandExchange(session, zero)
    }

    private fun sendOutputReport(session: UsbHidSession, bytes: ByteArray, operation: String) {
        val written = session.sendOutputReport(bytes)
        if (written != bytes.size) {
            throw AulaError.HidFailed("$operation ($written/${bytes.size} bytes)", written)
        }
    }

    private fun sendFeatureReport(session: UsbHidSession, bytes: ByteArray, operation: String) {
        val written = session.sendFeatureReport(bytes)
        if (written < 0) {
            throw AulaError.HidFailed(operation, written)
        }
    }

    private fun readBatteryPercent(report: ByteArray?): Int? {
        if (report == null || report.size < 4) {
            return null
        }
        if (report[0] == 0x20.toByte() && report[1] == 0x01.toByte()) {
            val percent = report.getOrNull(3)?.toInt()?.and(0xff) ?: return null
            if (percent in 1..100) {
                return percent
            }
        }
        if (report.size >= 5 && report[1] == 0x20.toByte() && report[2] == 0x01.toByte()) {
            val percent = report.getOrNull(4)?.toInt()?.and(0xff) ?: return null
            if (percent in 1..100) {
                return percent
            }
        }
        return null
    }

    private fun isAulaDevice(device: UsbDevice): Boolean {
        return (device.vendorId == AulaConstants.wiredVendorID && device.productId == AulaConstants.wiredProductID) ||
            (device.vendorId == AulaConstants.dongleVendorID && device.productId == AulaConstants.dongleProductID)
    }

    private fun endpointSize(usbInterface: UsbInterface, direction: Int): Int {
        var size = 0
        for (index in 0 until usbInterface.endpointCount) {
            val endpoint = usbInterface.getEndpoint(index)
            if (endpoint.direction == direction) {
                size = maxOf(size, endpoint.maxPacketSize)
            }
        }
        return size
    }

    private fun productName(vendorID: Int, productID: Int): String {
        if (vendorID == AulaConstants.dongleVendorID && productID == AulaConstants.dongleProductID) {
            return "Aula F75 Max 2.4G"
        }
        return "Aula F75 Max"
    }
}
