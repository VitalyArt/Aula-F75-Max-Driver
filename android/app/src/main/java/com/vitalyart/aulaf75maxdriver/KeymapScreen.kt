package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

private val sourceKeys = KeyboardLayout.keys.filter { F75MaxKeymap.usage(it.id) != null }

@Composable
internal fun KeymapScreen(state: AulaUiState, model: AulaViewModel, onBack: () -> Unit) {
    var layer by rememberSaveable { mutableStateOf(KeymapLayer.BASE) }
    var keyId by rememberSaveable { mutableStateOf("Q") }
    var confirm by remember { mutableStateOf(false) }
    val selected = state.keymap[layer]?.get(keyId)
    val keys = sourceKeys.map { it.id to keyName(it) }
    val actions: List<Pair<KeymapAction?, String>> = listOf(null to stringResource(R.string.keymap_factory_action)) +
        sourceKeys.map { KeymapAction.Key(F75MaxKeymap.usage(it.id)!!) to keyName(it) } +
        (13..24).map { KeymapAction.Key(0x68 + it - 13) to "F$it" } +
        listOf(KeymapAction.Key(0xe4) to "Right Ctrl", KeymapAction.Key(0xe7) to "Right Win") +
        listOf(
            KeymapAction.Media(0xcd) to stringResource(R.string.keymap_play_pause),
            KeymapAction.Media(0xb5) to stringResource(R.string.keymap_next),
            KeymapAction.Media(0xb6) to stringResource(R.string.keymap_previous),
            KeymapAction.Media(0xe2) to stringResource(R.string.keymap_mute),
            KeymapAction.Media(0xe9) to stringResource(R.string.keymap_volume_up),
            KeymapAction.Media(0xea) to stringResource(R.string.keymap_volume_down)
        )

    ScreenColumn {
        TextButton(onClick = onBack) { Text(stringResource(R.string.keymap_back)) }
        Text(stringResource(R.string.keymap_title), style = MaterialTheme.typography.headlineSmall)
        Text(stringResource(R.string.keymap_usb_ansi), style = MaterialTheme.typography.bodySmall)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            KeymapLayer.entries.forEach { choice ->
                FilterChip(
                    selected = layer == choice, enabled = !state.isWorking,
                    onClick = { layer = choice }, label = { Text(layerName(choice)) }
                )
            }
        }
        KeyboardStage(
            settings = state.lighting.copy(mode = 1),
            selectedKeyId = keyId,
            onSelectKey = if (state.isWorking) null else { key ->
                if (F75MaxKeymap.usage(key.id) != null) keyId = key.id
            }
        )
        Text(stringResource(R.string.keymap_source_key))
        KeymapMenu(keyId, keys, !state.isWorking) { keyId = it }
        Text(stringResource(R.string.keymap_assigned_action))
        KeymapMenu(selected, actions, !state.isWorking) { model.setKeymapAction(layer, keyId, it) }
        OutlinedButton(
            onClick = { model.setKeymapAction(layer, keyId, null) },
            enabled = !state.isWorking && selected != null
        ) { Text(stringResource(R.string.keymap_restore_action)) }
        Text(stringResource(R.string.keymap_local_profile), style = MaterialTheme.typography.bodySmall)
        if (state.isWiredConnected && !state.wiredPermissionGranted) {
            OutlinedButton(onClick = model::requestKeymapPermission, enabled = !state.isWorking) {
                Text(stringResource(R.string.keymap_usb_permission))
            }
        } else if (!state.canApplyKeymap && !state.isWorking) {
            Text(stringResource(R.string.keymap_connect))
        }
        Button(onClick = { confirm = true }, enabled = state.canApplyKeymap, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.keymap_apply))
        }
        state.keymapResult?.let { (writtenLayer, success) ->
            Text(
                stringResource(if (success) R.string.keymap_sent else R.string.keymap_unknown, layerName(writtenLayer)),
                color = if (success) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.error
            )
        }
    }

    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(stringResource(R.string.keymap_confirm, layerName(layer))) },
            text = { Text(stringResource(R.string.keymap_overwrite)) },
            confirmButton = {
                TextButton(onClick = { confirm = false; model.applyKeymap(layer) }) {
                    Text(stringResource(R.string.keymap_apply))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirm = false }) { Text(stringResource(android.R.string.cancel)) }
            }
        )
    }
}

@Composable
private fun <T> KeymapMenu(value: T, choices: List<Pair<T, String>>, enabled: Boolean, onSelect: (T) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { expanded = true }, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
            Text(choices.firstOrNull { it.first == value }?.second ?: stringResource(R.string.keymap_custom_action))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            choices.forEach { (option, name) ->
                DropdownMenuItem(text = { Text(name) }, enabled = enabled, onClick = {
                    expanded = false
                    onSelect(option)
                })
            }
        }
    }
}

@Composable
private fun layerName(layer: KeymapLayer) =
    stringResource(if (layer == KeymapLayer.BASE) R.string.keymap_base else R.string.keymap_fn)

private fun keyName(key: KeyboardKey): String = when (key.id) {
    "Caps" -> "Caps Lock"
    "Ctrl" -> "Left Ctrl"
    "Win" -> "Left Win"
    "LAlt" -> "Left Alt"
    "RAlt" -> "Right Alt"
    "LShift" -> "Left Shift"
    "RShift" -> "Right Shift"
    else -> key.label.ifEmpty { key.id }
}
