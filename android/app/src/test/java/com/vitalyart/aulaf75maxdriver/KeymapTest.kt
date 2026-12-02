package com.vitalyart.aulaf75maxdriver

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class KeymapTest {
    @Test
    fun writesVendorTableAndAcknowledgesOnlyCommands() {
        val transaction = F75MaxKeymap.transaction(
            KeymapLayer.BASE,
            mapOf("Q" to KeymapAction.Key(0x0f), "Caps" to KeymapAction.Key(0xe0),
                "Backspace" to KeymapAction.Media(0x0192))
        )
        val reports = mutableListOf<ByteArray>()
        val confirmed = mutableListOf<Int>()
        transaction.write(sendConfirmed = {
            confirmed += reports.size
            reports += it
        }, send = { reports += it })

        assertEquals(listOf(0, 1, 11), confirmed)
        assertEquals(List(13) { 64 }, reports.map { it.size })
        assertEquals(listOf(0x18, 0x11, 0x02, 0xf0), listOf(0, 1, 11, 12).map { reports[it][1].toUByte().toInt() })
        assertEquals(9, reports[1][8].toInt())
        val expected = ByteArray(576)
        byteArrayOf(2, 0, 0x0f, 0).copyInto(expected, 152)
        byteArrayOf(2, 1, 0, 0).copyInto(expected, 220)
        byteArrayOf(3, 0x92.toByte(), 1, 0).copyInto(expected, 412)
        byteArrayOf(0xaa.toByte(), 0x55).copyInto(expected, 574)
        assertArrayEquals(expected, reports.subList(2, 11).fold(byteArrayOf()) { all, page -> all + page })
    }

    @Test
    fun fnTransferStopsBeforeCommitAfterFailedPage() {
        val confirmed = mutableListOf<Int>()
        val transaction = F75MaxKeymap.transaction(KeymapLayer.FN, mapOf("F8" to KeymapAction.Key(0x69)))
        assertThrows(IllegalStateException::class.java) {
            transaction.write(sendConfirmed = { confirmed += it[1].toInt() }, send = { error("disconnected") })
        }
        assertEquals(listOf(0x18, 0x27), confirmed)
    }

    @Test
    fun onlyStandardLayoutKeysAndProductAreAccepted() {
        assertEquals(79, KeyboardLayout.keys.count { F75MaxKeymap.usage(it.id) != null })
        assertNull(F75MaxKeymap.usage("Fn"))
        assertTrue(F75MaxKeymap.matchesProduct("AULA F75Max"))
        assertFalse(F75MaxKeymap.matchesProduct("AULA F108Pro"))
        assertThrows(IllegalArgumentException::class.java) {
            F75MaxKeymap.transaction(KeymapLayer.FN, mapOf("Fn" to KeymapAction.Key(0x04)))
        }
    }
}
