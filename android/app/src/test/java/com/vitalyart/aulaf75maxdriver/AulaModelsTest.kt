package com.vitalyart.aulaf75maxdriver

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AulaModelsTest {
    @Test
    fun `rgb commit report is sized and checksummed`() {
        val report = AulaWirelessReports.rgbCommitReport()

        assertEquals(32, report.size)
        assertTrue(report[0] == 0x0f.toByte())
        assertTrue(report[31] != 0.toByte())
    }

    @Test
    fun `rgb report sends color channels in red green blue order`() {
        val report = AulaWirelessReports.rgbLEDReport(
            mode = 1,
            brightness = 5,
            speed = 3,
            direction = 0,
            colorful = 0,
            color = 0x123456
        )

        assertEquals(0x12.toByte(), report[4])
        assertEquals(0x34.toByte(), report[5])
        assertEquals(0x56.toByte(), report[6])
    }

    @Test
    fun `battery query uses expected header`() {
        val payload = AulaWirelessReports.batteryQuery(includeReportID = false, length = 64)

        assertEquals(64, payload.size)
        assertEquals(0x20.toByte(), payload[0])
        assertEquals(0x01.toByte(), payload[1])
    }

    @Test
    fun `time payload ends with footer bytes`() {
        val payload = AulaWiredPackets.timePayload()

        assertEquals(64, payload.size)
        assertEquals(0xaa.toByte(), payload[62])
        assertEquals(0x55.toByte(), payload[63])
    }

    @Test
    fun `latency keeps previously applied game mode`() {
        val settings = AulaSharedSettings()
        settings.applyGameMode(true)

        settings.applyPerformance(5, 0)
        val report = settings.report()

        assertEquals(5.toByte(), report[11])
        assertEquals(0.toByte(), report[9])
        assertEquals(1.toByte(), report[12])
        assertEquals(1.toByte(), report[13])
        assertEquals(1.toByte(), report[14])
        assertEquals(1.toByte(), report[15])
        assertTrue((4..7).all { report[it] == 1.toByte() })
    }

    @Test
    fun `latency keeps individual locks and fn`() {
        val settings = AulaSharedSettings()
        settings.fnSwitch = 1
        settings.disableWin = 1

        settings.applyPerformance(2, 3)
        val report = settings.report()

        assertEquals(1.toByte(), report[8])
        assertEquals(0.toByte(), report[12])
        assertEquals(1.toByte(), report[15])
        assertTrue((4..7).all { report[it] == 1.toByte() })
    }

    @Test
    fun `game mode keeps previously applied latency`() {
        val settings = AulaSharedSettings()
        settings.applyPerformance(4, 3)

        settings.applyGameMode(true)
        val report = settings.report()

        assertEquals(4.toByte(), report[11])
        assertEquals(3.toByte(), report[9])
        assertTrue((12..15).all { report[it] == 1.toByte() })
        assertTrue((4..7).all { report[it] == 1.toByte() })
    }

    @Test
    fun `game mode off clears restriction bytes`() {
        val settings = AulaSharedSettings()
        settings.applyGameMode(true)
        settings.applyGameMode(false)

        val report = settings.report()

        assertTrue((12..15).all { report[it] == 0.toByte() })
        assertTrue((4..7).all { report[it] == 0.toByte() })
    }

    @Test
    fun `wired high bandwidth endpoint is detected as display`() {
        val endpoint = HIDEndpointInfo(
            id = "wired-display",
            vendorID = AulaConstants.wiredVendorID,
            productID = AulaConstants.wiredProductID,
            usagePage = AulaConstants.wiredRawUsagePage,
            usage = 0,
            maxInputReportSize = AulaConstants.ackLength,
            maxOutputReportSize = AulaConstants.chunkLength,
            maxFeatureReportSize = 64,
            product = "Aula F75 Max",
            transport = "usbHost"
        )

        assertEquals("Wired display", endpoint.role)
    }
}
