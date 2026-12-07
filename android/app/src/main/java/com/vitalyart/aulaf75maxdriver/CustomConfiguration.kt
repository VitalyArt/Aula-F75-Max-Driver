package com.vitalyart.aulaf75maxdriver

import java.util.UUID
import kotlin.math.roundToInt

data class KeyboardMacro(val id: String = UUID.randomUUID().toString(), val name: String = "", val events: List<Event> = emptyList()) {
    data class Event(val usage: Int, val pressed: Boolean, val delay: Int)

    val isBalanced: Boolean get() {
        val held = mutableSetOf<Int>()
        return events.isNotEmpty() && events.all {
            (it.usage in 4..0x73 || it.usage in 0xe0..0xe7) &&
                if (it.pressed) held.add(it.usage) else held.remove(it.usage)
        } && held.isEmpty()
    }
}

internal object CustomConfiguration {
    const val slotCount = 100
    const val recordBudget = 2700 / 8

    fun macros(library: List<KeyboardMacro>): ByteArray {
        val data = encodeMacroLibrary(library)
        val pageSize = AulaConstants.commandLength
        val size = ((data.size + pageSize - 1) / pageSize + 1) * pageSize
        return data.copyOf(size).apply { put16(size - 2, 0x55aa) }
    }

    fun wirelessMacros(library: List<KeyboardMacro>): List<ByteArray> {
        val data = encodeMacroLibrary(library)
        val chunkSize = AulaWirelessReports.chunkLength
        val tailLength = data.size % chunkSize
        val reportCount = data.size / chunkSize + if (tailLength == 0) 1 else 2
        val padded = data.copyOf(reportCount * chunkSize)
        // Keep the tested terminal report format, including its padded trailer.
        padded.put16(padded.size - 2, 0x55aa)
        return List(reportCount) { index ->
            val start = index * chunkSize
            AulaWirelessReports.chunkReport(0x09, index, padded, start, start + chunkSize,
                if (index == reportCount - 1) tailLength else chunkSize)
        }
    }

    private fun encodeMacroLibrary(library: List<KeyboardMacro>): ByteArray {
        require(library.size <= slotCount && library.distinctBy { it.id }.size == library.size &&
            library.all { it.isBalanced } && library.sumOf { it.events.size + 1 } <= recordBudget)
        val table = ByteArray(slotCount * 4 + library.sumOf { (it.events.size + 1) * 8 })
        var offset = slotCount * 4
        library.forEachIndexed { index, macro ->
            table.put16(index * 4, offset)
            table.put16(offset, macro.events.size * 2)
            offset += 8
            for (event in macro.events) {
                table[offset + 2] = event.usage.toByte()
                table[offset + 3] = (if (event.pressed) 0xb0 else 0x30).toByte()
                table.put16(offset + 4, event.delay.coerceIn(10, 65_535))
                table[offset + 7] = 0x50
                offset += 8
            }
        }
        return table
    }

    fun ledIndex(id: String): Int? = if (id == "Fn") 96 else F75MaxKeymap.index(id)

    fun colors(colors: Map<String, Int>): ByteArray {
        val table = ByteArray(576)
        val indices = KeyboardLayout.keys.mapNotNull { ledIndex(it.id) } + listOf(97, 98)
        val values = colors.mapNotNull { (id, color) -> ledIndex(id)?.let { it to color } }.toMap()
        for (index in indices) {
            val color = values[index] ?: 0
            val offset = index * 4
            table[offset] = index.toByte()
            table[offset + 1] = (color shr 16).toByte()
            table[offset + 2] = (color shr 8).toByte()
            table[offset + 3] = color.toByte()
        }
        table.put16(table.size - 2, 0x55aa)
        return table
    }

    private fun ByteArray.put16(offset: Int, value: Int) {
        this[offset] = value.toByte()
        this[offset + 1] = (value shr 8).toByte()
    }
}

data class PhotoCrop(val x: Float = 0.5f, val y: Float = 0.5f, val zoom: Float = 1f) {
    fun clamped(width: Int, height: Int): PhotoCrop {
        val half = minOf(width, height) / (2f * zoom)
        return copy(x = x.coerceIn(half / width, 1 - half / width),
            y = y.coerceIn(half / height, 1 - half / height))
    }

    internal fun bounds(width: Int, height: Int): CropBounds {
        val side = (minOf(width, height) / zoom).roundToInt().coerceAtLeast(1)
        return CropBounds((x * width - side / 2f).roundToInt().coerceIn(0, width - side),
            (y * height - side / 2f).roundToInt().coerceIn(0, height - side), side)
    }
}

internal data class CropBounds(val x: Int, val y: Int, val side: Int)
