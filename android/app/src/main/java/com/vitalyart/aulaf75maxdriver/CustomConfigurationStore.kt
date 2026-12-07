package com.vitalyart.aulaf75maxdriver

import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

internal class CustomConfigurationStore(private val preferences: SharedPreferences) {
    fun loadMacros(): List<KeyboardMacro> = runCatching {
        val array = JSONArray(preferences.getString("macros", "[]"))
        List(array.length()) { index ->
            val macro = array.getJSONObject(index)
            val events = macro.getJSONArray("events")
            KeyboardMacro(macro.getString("id"), macro.getString("name"), List(events.length()) {
                val event = events.getJSONArray(it)
                KeyboardMacro.Event(event.getInt(0), event.getBoolean(1), event.getInt(2))
            })
        }.also { CustomConfiguration.macros(it) }
    }.getOrDefault(emptyList())

    fun saveMacros(macros: List<KeyboardMacro>) {
        val array = JSONArray()
        for (macro in macros) {
            val events = JSONArray()
            for (event in macro.events) {
                events.put(JSONArray().put(event.usage).put(event.pressed).put(event.delay))
            }
            array.put(JSONObject().put("id", macro.id).put("name", macro.name).put("events", events))
        }
        preferences.edit().putString("macros", array.toString()).apply()
    }

    fun loadColors(): Map<String, Int> = runCatching {
        val objectValue = JSONObject(preferences.getString("colors", null) ?: "{}")
        objectValue.keys().asSequence().filter { CustomConfiguration.ledIndex(it) != null }
            .associateWith { objectValue.getInt(it) and 0xffffff }
    }.getOrDefault(emptyMap())

    fun saveColors(colors: Map<String, Int>) {
        preferences.edit().putString("colors", JSONObject(colors).toString()).apply()
    }
}
