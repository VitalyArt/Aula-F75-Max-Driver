package com.vitalyart.aulaf75maxdriver

import android.content.SharedPreferences

internal class KeymapProfileStore(private val preferences: SharedPreferences) {
    fun load(): Map<KeymapLayer, Map<String, KeymapAction>> =
        KeymapLayer.entries.associateWith { layer ->
            preferences.getStringSet(layer.name, emptySet()).orEmpty().mapNotNull { entry ->
                val value = entry.substringBefore(':').toIntOrNull() ?: return@mapNotNull null
                val id = entry.substringAfter(':', "")
                if (F75MaxKeymap.usage(id) == null) return@mapNotNull null
                val action = when {
                    value in 0x04..0x73 || value in 0xe0..0xe7 -> KeymapAction.Key(value)
                    value in -0xffff..-1 -> KeymapAction.Media(-value)
                    else -> return@mapNotNull null
                }
                id to action
            }.toMap()
        }

    fun save(layer: KeymapLayer, assignments: Map<String, KeymapAction>) {
        val entries = assignments.mapTo(mutableSetOf()) { (id, action) ->
            val value = when (action) {
                is KeymapAction.Key -> action.usage
                is KeymapAction.Media -> -action.usage
            }
            "$value:$id"
        }
        preferences.edit().putStringSet(layer.name, entries).apply()
    }
}
