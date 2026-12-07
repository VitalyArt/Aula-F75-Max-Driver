package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

private val sourceKeys = KeyboardLayout.keys.filter { F75MaxKeymap.usage(it.id) != null }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun KeymapScreen(state: AulaUiState, model: AulaViewModel) {
    var layer by rememberSaveable { mutableStateOf(KeymapLayer.BASE) }
    var keyId by rememberSaveable { mutableStateOf("Q") }
    var confirm by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<KeyboardMacro?>(null) }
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
        ) + state.macros.map { KeymapAction.Macro(it.id) to it.name }

    val needsPermission = state.needsConfigurationPermission
    Column(Modifier.fillMaxSize()) {
        ScreenColumn(Modifier.weight(1f)) {
            if (!state.canApplyKeymap && !state.isWorking && !needsPermission) {
                DeviceRequirementNote(R.string.keymap_connect)
            }
            WorkspaceColumns(
                preview = {
                    StagePanel {
                        KeyboardStage(
                            settings = LightingSettings(mode = 0),
                            selectedKeyId = keyId,
                            onSelectKey = if (state.isWorking) null else { key ->
                                if (F75MaxKeymap.usage(key.id) != null) keyId = key.id
                            }
                        )
                    }
                },
                controls = {
                    SectionCard(spacing = AulaSpacing.control) {
                        AulaChoices(
                            options = KeymapLayer.entries,
                            selected = layer,
                            onSelect = { layer = it },
                            label = { layerName(it) },
                            enabled = !state.isWorking
                        )
                        Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.control)) {
                            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                                Text(stringResource(R.string.keymap_source_key), style = MaterialTheme.typography.titleMedium)
                                KeymapMenu(keyId, keys, !state.isWorking) { keyId = it }
                            }
                            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                                Text(stringResource(R.string.keymap_assigned_action), style = MaterialTheme.typography.titleMedium)
                                KeymapMenu(selected, actions, !state.isWorking) { model.setKeymapAction(layer, keyId, it) }
                            }
                            AulaButton(stringResource(R.string.custom_new_macro), { editing = KeyboardMacro() }, enabled = !state.isWorking)
                            if (selected is KeymapAction.Macro) {
                                AulaButton(stringResource(R.string.custom_edit_macro), {
                                    editing = state.macros.firstOrNull { it.id == selected.id }
                                }, enabled = !state.isWorking)
                            }
                            if (selected != null) {
                                AulaButton(
                                    label = stringResource(R.string.keymap_restore_action),
                                    onClick = { model.setKeymapAction(layer, keyId, null) },
                                    enabled = !state.isWorking
                                )
                            }
                            Text(
                                stringResource(R.string.keymap_local_profile),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            state.keymapResult?.let { (writtenLayer, success) ->
                                Text(
                                    stringResource(if (success) R.string.keymap_sent else R.string.keymap_unknown, layerName(writtenLayer)),
                                    color = if (success) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.error
                                )
                            }
                        }
                    }
                }
            )
        }
        HorizontalDivider()
        Surface(color = MaterialTheme.colorScheme.surfaceContainerLowest) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Column(
                    Modifier.widthIn(max = AulaSpacing.pageWidth).fillMaxWidth()
                        .padding(horizontal = AulaSpacing.pageInset, vertical = AulaSpacing.inline),
                    verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)
                ) {
                    AulaButton(
                        label = stringResource(if (needsPermission) R.string.keymap_usb_permission else R.string.keymap_apply),
                        onClick = {
                            if (needsPermission) model.requestConfigurationPermission() else confirm = true
                        },
                        enabled = state.canApplyKeymap || needsPermission,
                        modifier = Modifier.fillMaxWidth(),
                        action = AulaAction.PRIMARY
                    )
                }
            }
        }
    }

    editing?.let { macro -> MacroEditor(macro, { editing = null }) { model.saveMacro(layer, keyId, it) } }

    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(stringResource(R.string.keymap_confirm, layerName(layer))) },
            text = {
                Text(stringResource(if (state.keymap[layer].orEmpty().values.any { it is KeymapAction.Macro })
                    R.string.custom_macro_overwrite else R.string.keymap_overwrite))
            },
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
        AulaSelector(
            label = choices.firstOrNull { it.first == value }?.second ?: stringResource(R.string.keymap_custom_action),
            icon = Icons.Outlined.ExpandMore,
            onClick = { expanded = true },
            enabled = enabled
        )
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }, modifier = Modifier.heightIn(max = 380.dp)) {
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
