package com.vitalyart.aulaf75maxdriver

enum class KeymapLayer(val selector: Int) {
    BASE(0x11),
    FN(0x27)
}

sealed interface KeymapAction {
    data class Key(val usage: Int) : KeymapAction
    data class Media(val usage: Int) : KeymapAction

    data class Macro(val id: String) : KeymapAction

    fun bytes(slots: Map<String, Int> = emptyMap()): ByteArray = when (this) {
        is Key -> {
            require(usage in 0x04..0x73 || usage in 0xe0..0xe7)
            if (usage in 0xe0..0xe7) byteArrayOf(2, (1 shl (usage - 0xe0)).toByte(), 0, 0)
            else byteArrayOf(2, 0, usage.toByte(), 0)
        }
        is Macro -> byteArrayOf(6, requireNotNull(slots[id]).toByte(), 0, 1)
        is Media -> {
            require(usage in 1..0xffff)
            byteArrayOf(3, usage.toByte(), (usage shr 8).toByte(), 0)
        }
    }
}

internal object F75MaxKeymap {
    private data class Key(val index: Int, val usage: Int)

    // Standard ANSI matrix from AULA's F75 Max driver 1.0.0.5, as in AulaCore.
    // Fn remains reserved as the layer switch.
    private val keys = mapOf(
        "Esc" to Key(1, 0x29),
        "F1" to Key(2, 0x3a),
        "F2" to Key(3, 0x3b),
        "F3" to Key(4, 0x3c),
        "F4" to Key(5, 0x3d),
        "F5" to Key(6, 0x3e),
        "F6" to Key(7, 0x3f),
        "F7" to Key(8, 0x40),
        "F8" to Key(9, 0x41),
        "F9" to Key(10, 0x42),
        "F10" to Key(11, 0x43),
        "F11" to Key(12, 0x44),
        "F12" to Key(13, 0x45),
        "`" to Key(19, 0x35),
        "1" to Key(20, 0x1e),
        "2" to Key(21, 0x1f),
        "3" to Key(22, 0x20),
        "4" to Key(23, 0x21),
        "5" to Key(24, 0x22),
        "6" to Key(25, 0x23),
        "7" to Key(26, 0x24),
        "8" to Key(27, 0x25),
        "9" to Key(28, 0x26),
        "0" to Key(29, 0x27),
        "-" to Key(30, 0x2d),
        "=" to Key(31, 0x2e),
        "Backspace" to Key(103, 0x2a),
        "Del" to Key(119, 0x4c),
        "Tab" to Key(37, 0x2b),
        "Q" to Key(38, 0x14),
        "W" to Key(39, 0x1a),
        "E" to Key(40, 0x08),
        "R" to Key(41, 0x15),
        "T" to Key(42, 0x17),
        "Y" to Key(43, 0x1c),
        "U" to Key(44, 0x18),
        "I" to Key(45, 0x0c),
        "O" to Key(46, 0x12),
        "P" to Key(47, 0x13),
        "[" to Key(48, 0x2f),
        "]" to Key(49, 0x30),
        "\\" to Key(67, 0x31),
        "PgUp" to Key(118, 0x4b),
        "Caps" to Key(55, 0x39),
        "A" to Key(56, 0x04),
        "S" to Key(57, 0x16),
        "D" to Key(58, 0x07),
        "F" to Key(59, 0x09),
        "G" to Key(60, 0x0a),
        "H" to Key(61, 0x0b),
        "J" to Key(62, 0x0d),
        "K" to Key(63, 0x0e),
        "L" to Key(64, 0x0f),
        ";" to Key(65, 0x33),
        "'" to Key(66, 0x34),
        "Enter" to Key(85, 0x28),
        "PgDn" to Key(121, 0x4e),
        "LShift" to Key(73, 0xe1),
        "Z" to Key(74, 0x1d),
        "X" to Key(75, 0x1b),
        "C" to Key(76, 0x06),
        "V" to Key(77, 0x19),
        "B" to Key(78, 0x05),
        "N" to Key(79, 0x11),
        "M" to Key(80, 0x10),
        "," to Key(81, 0x36),
        "." to Key(82, 0x37),
        "/" to Key(83, 0x38),
        "RShift" to Key(84, 0xe5),
        "Up" to Key(101, 0x52),
        "End" to Key(120, 0x4d),
        "Ctrl" to Key(91, 0xe0),
        "Win" to Key(92, 0xe3),
        "LAlt" to Key(93, 0xe2),
        "Space" to Key(94, 0x2c),
        "RAlt" to Key(95, 0xe6),
        "Left" to Key(99, 0x50),
        "Down" to Key(100, 0x51),
        "Right" to Key(102, 0x4f),
    )

    fun matchesProduct(name: String?) = name?.filterNot(Char::isWhitespace).equals("AulaF75Max", ignoreCase = true)
    fun index(keyId: String): Int? = keys[keyId]?.index
    fun usage(keyId: String): Int? = keys[keyId]?.usage

    fun transaction(layer: KeymapLayer, assignments: Map<String, KeymapAction>, slots: Map<String, Int> = emptyMap()): KeymapTransaction {
        val table = ByteArray(9 * AulaConstants.commandLength)
        assignments.forEach { (keyId, action) ->
            val key = requireNotNull(keys[keyId]) { "Unsupported F75 Max key: $keyId" }
            action.bytes(slots).copyInto(table, key.index * 4)
        }
        table[574] = 0xaa.toByte()
        table[575] = 0x55

        return KeymapTransaction(
            layer = layer,
            begin = AulaWiredPackets.packet(0x04, 0x18),
            select = AulaWiredPackets.packet(0x04, layer.selector).apply { this[8] = 9 },
            pages = List(9) { page ->
                val start = page * AulaConstants.commandLength
                table.copyOfRange(start, start + AulaConstants.commandLength)
            },
            commit = AulaWiredPackets.packet(0x04, 0x02),
            finish = AulaWiredPackets.packet(0x04, 0xf0)
        )
    }
}

internal class KeymapTransaction(
    private val layer: KeymapLayer,
    private val begin: ByteArray,
    private val select: ByteArray,
    private val pages: List<ByteArray>,
    private val commit: ByteArray,
    private val finish: ByteArray
) {
    fun wirelessReports(): List<ByteArray> = AulaWirelessReports.tableReports(
        if (layer == KeymapLayer.BASE) 0x10 else 0x12, pages.reduce(ByteArray::plus)
    )

    fun write(sendConfirmed: (ByteArray) -> Unit, send: (ByteArray) -> Unit) {
        sendConfirmed(begin)
        sendConfirmed(select)
        pages.forEach(send)
        sendConfirmed(commit)
        send(finish)
    }
}
