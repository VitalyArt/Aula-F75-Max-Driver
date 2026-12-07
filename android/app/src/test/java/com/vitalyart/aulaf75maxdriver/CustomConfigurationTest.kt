package com.vitalyart.aulaf75maxdriver

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CustomConfigurationTest {
    @Test
    fun macroLayoutAndKeymapMatchSwiftFixtures() {
        val macro = KeyboardMacro(name = "A", events = listOf(
            KeyboardMacro.Event(4, true, 10), KeyboardMacro.Event(4, false, 500)
        ))
        val payload = CustomConfiguration.macros(listOf(macro))
        assertArrayEquals(byteArrayOf(0x90.toByte(), 1, 0, 0), payload.copyOfRange(0, 4))
        assertArrayEquals(byteArrayOf(0, 0, 4, 0x30, 0xf4.toByte(), 1, 0, 0x50), payload.copyOfRange(416, 424))
        assertEquals(512, payload.size)
        assertTrue(runCatching { CustomConfiguration.macros(listOf(macro, macro)) }.isFailure)

        val pages = mutableListOf<ByteArray>()
        F75MaxKeymap.transaction(KeymapLayer.BASE, mapOf("Q" to KeymapAction.Macro(macro.id),
            "A" to KeymapAction.Key(4)), mapOf(macro.id to 0))
            .write({}, { pages.add(it) })
        val table = pages.take(9).reduce(ByteArray::plus)
        assertArrayEquals(byteArrayOf(6, 0, 0, 1), table.copyOfRange(152, 156))
        assertArrayEquals(byteArrayOf(2, 0, 4, 0), table.copyOfRange(224, 228))
    }

    @Test
    fun persistentColorsRespectIndependentBottomRowLeds() {
        val bytes = CustomConfiguration.colors(mapOf("RAlt" to 0xff0000, "Fn" to 0x00ff00))
        assertArrayEquals(byteArrayOf(95, -1, 0, 0, 96, 0, -1, 0), bytes.copyOfRange(380, 388))
        assertArrayEquals(byteArrayOf(0xaa.toByte(), 0x55), bytes.takeLast(2).toByteArray())
        assertEquals(576, bytes.size)
    }

    @Test
    fun wirelessPerKeyReportsCarryThePersistentTableInOrder() {
        val table = CustomConfiguration.colors(mapOf("Esc" to 0xff00ff, "Fn" to 0x012345))
        val reports = AulaWirelessReports.perKeyReports(table, brightness = 3)
        assertEquals(22, reports.size)
        assertArrayEquals(byteArrayOf(0x05, 0x10, 0, 0x80.toByte()), reports.first().copyOf(4))
        assertEquals(3.toByte(), reports.first()[12])
        assertArrayEquals(byteArrayOf(0x14, 0x10, 20), reports.last().copyOf(3))
        val chunks = reports.drop(1).mapIndexed { index, report ->
            assertEquals(index.toByte(), report[2])
            report.copyOfRange(3, 3 + report[1])
        }
        assertArrayEquals(table, chunks.reduce(ByteArray::plus))
        reports.forEach { report ->
            assertEquals(32, report.size)
            assertEquals(report.take(31).sumOf { it.toInt() }.toByte(), report[31])
        }
    }

    @Test
    fun wirelessKeymapUsesTheSelectedLayerAndKeepsMacroSlots() {
        val assignments = mapOf("PgDn" to KeymapAction.Key(4), "PgUp" to KeymapAction.Macro("test"))
        val slots = mapOf("test" to 1)
        for ((layer, command) in listOf(KeymapLayer.BASE to 0x10, KeymapLayer.FN to 0x12)) {
            val reports = F75MaxKeymap.transaction(layer, assignments, slots).wirelessReports()
            assertEquals(21, reports.size)
            assertArrayEquals(byteArrayOf(command.toByte(), 28, 0), reports[0].copyOf(3))
            assertArrayEquals(byteArrayOf(command.toByte(), 16, 20), reports[20].copyOf(3))
            val table = reports.map { it.copyOfRange(3, 3 + it[1]) }.reduce(ByteArray::plus)
            assertArrayEquals(byteArrayOf(6, 1, 0, 1), table.copyOfRange(472, 476))
            assertArrayEquals(byteArrayOf(2, 0, 4, 0), table.copyOfRange(484, 488))
            assertArrayEquals(byteArrayOf(0xaa.toByte(), 0x55), table.takeLast(2).toByteArray())
        }
    }

    @Test
    fun wirelessMacrosKeepTheTerminalReportForAlignedAndUnalignedData() {
        val events = listOf(KeyboardMacro.Event(4, true, 40), KeyboardMacro.Event(4, false, 40))
        val macros = listOf(KeyboardMacro(events = events), KeyboardMacro(events = events))
        for ((count, tail) in listOf(1 to 4, 2 to 0)) {
            val library = macros.take(count)
            val reports = CustomConfiguration.wirelessMacros(library)
            assertEquals(17, reports.size)
            assertArrayEquals(byteArrayOf(0x09, 28, 0), reports[0].copyOf(3))
            assertArrayEquals(byteArrayOf(0x09, tail.toByte(), 16), reports[16].copyOf(3))
            assertArrayEquals(byteArrayOf(0xaa.toByte(), 0x55), reports[16].copyOfRange(29, 31))
            val used = 400 + count * 24
            val data = reports.map { it.copyOfRange(3, 31) }.reduce(ByteArray::plus)
            assertArrayEquals(CustomConfiguration.macros(library).copyOf(used), data.copyOf(used))
            reports.forEach { report ->
                assertEquals(report.take(31).sumOf { it.toInt() }.toByte(), report[31])
            }
        }
    }

    @Test
    fun cropStaysSquareWithinLandscapeAndPortraitPhotos() {
        assertEquals(CropBounds(100, 0, 200), PhotoCrop().bounds(400, 200))
        assertEquals(CropBounds(0, 300, 100), PhotoCrop(0f, 1f, 2f).bounds(200, 400))
    }
}
