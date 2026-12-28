package com.vitalyart.aulaf75maxdriver

import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

private val idleLighting = LightingSettings(
    mode = 7, brightness = 2, speed = 2, colorful = false, color = 0xFFFFFF
)

@Composable
internal fun HomeScreen(
    state: AulaUiState,
    model: AulaViewModel,
    onOpenLighting: () -> Unit,
    onOpenDisplay: () -> Unit
) {
    val compactHeight = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < 480
    ScreenColumn(footer = {
        AulaButton(stringResource(R.string.lighting) + " →", onOpenLighting, Modifier.fillMaxWidth(), action = AulaAction.PRIMARY)
    }) {
        StagePanel {
            Box(
                Modifier.fillMaxWidth()
                    .background(Brush.radialGradient(listOf(androidx.compose.ui.graphics.Color(0xFF392219),
                        MaterialTheme.colorScheme.background)))
                    .padding(vertical = if (compactHeight) 2.dp else 20.dp),
                contentAlignment = Alignment.Center
            ) {
                KeyboardStage(
                    state.lastAppliedLighting ?: idleLighting,
                    modifier = Modifier.widthIn(max = if (compactHeight) 405.dp else 760.dp)
                )
            }
            Row(
                horizontalArrangement = Arrangement.spacedBy(AulaSpacing.control),
                verticalAlignment = Alignment.Top
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                    ConnectionStatus(R.string.wired, state.isWiredConnected)
                    ConnectionStatus(R.string.receiver, state.isReceiverConnected)
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(stringResource(R.string.battery), style = MaterialTheme.typography.labelMedium, color = StageSecondary)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(
                            onClick = model::queryBattery,
                            enabled = state.isReceiverConnected && state.receiverPermissionGranted && !state.isWorking
                        ) {
                            Icon(Icons.Outlined.Refresh, stringResource(R.string.refresh_battery))
                        }
                        Text(
                            state.batteryPercent?.let { "$it%" } ?: "—",
                            style = MaterialTheme.typography.headlineSmall.copy(fontFamily = FontFamily.Monospace),
                            color = when (state.batteryPercent) {
                                null -> StageSecondary
                                in 0..20 -> ConnectionWarning
                                else -> MaterialTheme.colorScheme.tertiary
                            }
                        )
                    }
                }
            }
            if ((state.isWiredConnected && !state.wiredPermissionGranted) ||
                (state.isReceiverConnected && !state.receiverPermissionGranted)
            ) {
                AulaButton(stringResource(R.string.grant_access), model::requestUsbPermission, enabled = !state.isWorking)
            }
        }
        ProfilesPanel(state, model, compact = true)
        LevelSlider(R.string.brightness, state.rgbBrightness, model::setRgbBrightness)
        HorizontalDivider()
        Row(
            Modifier.height(IntrinsicSize.Min),
            horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)
        ) {
            HomeShortcut(
                R.string.sync_clock, Icons.Outlined.Schedule, model::syncTime, Modifier.weight(1f),
                enabled = state.isWiredConnected && state.wiredPermissionGranted && !state.isWorking
            )
            HomeShortcut(R.string.tab_display, Icons.Outlined.Image, onOpenDisplay, Modifier.weight(1f))
        }
    }
}

@Composable
private fun ConnectionStatus(@StringRes label: Int, connected: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
        Box(Modifier.size(7.dp).background(
            if (connected) MaterialTheme.colorScheme.tertiary else ConnectionWarning, CircleShape
        ))
        val name = stringResource(label)
        val status = stringResource(if (connected) R.string.detected else R.string.not_visible)
        Text("$name · $status", style = MaterialTheme.typography.bodySmall, color = StageSecondary)
    }
}

@Composable
private fun HomeShortcut(
    @StringRes label: Int,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier,
    enabled: Boolean = true
) {
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxHeight(),
        enabled = enabled,
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.background
    ) {
        Column(
            Modifier.fillMaxHeight().heightIn(min = 64.dp).padding(AulaSpacing.inline),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline, Alignment.CenterVertically)
        ) {
            val muted = MaterialTheme.colorScheme.onSurfaceVariant
            Icon(icon, null, tint = if (enabled) MaterialTheme.colorScheme.primary else muted)
            Text(
                stringResource(label),
                style = MaterialTheme.typography.labelLarge,
                textAlign = TextAlign.Center,
                color = if (enabled) MaterialTheme.colorScheme.onSurface else muted
            )
        }
    }
}

@Composable
internal fun EffectStrip(state: AulaUiState, onSelected: (Int) -> Unit) {
    val scroll = rememberLazyListState(initialFirstVisibleItemIndex = state.rgbMode.coerceIn(0, 19))
    Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
        var expanded by rememberSaveable { mutableStateOf(false) }
        TextButton(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth()) {
            Icon(Icons.Outlined.AutoAwesome, null)
            Text(stringResource(R.string.lighting_effect), Modifier.weight(1f).padding(start = 10.dp),
                textAlign = TextAlign.Start, color = StageForeground, style = MaterialTheme.typography.titleMedium)
            Text(rgbModeLabel(state.rgbMode) + if (expanded) "  ▴" else "  ▾", color = StageForeground)
        }
        if (!expanded) return@Column
        LazyRow(state = scroll, horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
            items(20) { mode ->
                val active = mode == state.rgbMode
                Surface(
                    onClick = { onSelected(mode) },
                    shape = MaterialTheme.shapes.medium,
                    color = if (active) MaterialTheme.colorScheme.secondaryContainer else androidx.compose.ui.graphics.Color.Transparent,
                    modifier = Modifier.width(92.dp).semantics { this.selected = active }
                ) {
                    Column(
                        Modifier.padding(AulaSpacing.compact),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)
                    ) {
                        Surface(
                            shape = MaterialTheme.shapes.small,
                            border = if (active) BorderStroke(2.dp, MaterialTheme.colorScheme.primary) else null
                        ) {
                            EffectSwatch(state.lighting.copy(mode = mode, brightness = 5), Modifier.fillMaxWidth().height(36.dp))
                        }
                        Text(
                            rgbModeLabel(mode),
                            style = MaterialTheme.typography.labelMedium,
                            color = if (active) StageForeground else StageSecondary,
                            minLines = 2,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun ProfilesPanel(state: AulaUiState, model: AulaViewModel, compact: Boolean = false) {
    var pending by remember { mutableStateOf<LightingProfile?>(null) }
    var deleting by remember { mutableStateOf<LightingProfile?>(null) }
    var naming by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf<LightingProfile?>(null) }
    var name by remember { mutableStateOf("") }
    val selected = state.profiles.find { it.id == state.selectedProfileId }
    SectionCard {
        if (compact && state.profiles.isNotEmpty()) {
            var expanded by remember { mutableStateOf(false) }
            Box {
                TextButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.lighting_profiles), Modifier.weight(1f), textAlign = TextAlign.Start)
                    Text(selected?.name ?: "—", maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 160.dp))
                    Text("  ▾")
                }
                DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                    state.profiles.forEach { profile ->
                        DropdownMenuItem(text = { Text(profile.name) }, onClick = {
                            expanded = false
                            if (state.hasUnsavedLighting) pending = profile else model.selectProfile(profile)
                        })
                    }
                }
            }
        } else {
            Text(stringResource(R.string.lighting_profiles), style = MaterialTheme.typography.titleLarge)
            if (state.profiles.isEmpty()) Text(stringResource(R.string.profiles_empty))
        }
        if (!compact) {
            if (state.profiles.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
                state.profiles.forEach { profile ->
                    ProfileTile(profile, profile.id == state.selectedProfileId, Modifier.fillMaxWidth()) {
                        if (state.hasUnsavedLighting) pending = profile else model.selectProfile(profile)
                    }
                }
            }
            AulaButton(
                stringResource(R.string.profile_save_new),
                onClick = {
                    name = ""
                    renaming = null
                    naming = true
                },
                modifier = Modifier.fillMaxWidth(),
                action = AulaAction.PRIMARY
            )
            if (selected != null) {
                AulaButton(
                    stringResource(R.string.profile_update), onClick = { model.updateProfile(selected) },
                    modifier = Modifier.fillMaxWidth(), enabled = selected.settings != state.lighting
                )
                Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
                    AulaButton(
                        stringResource(R.string.profile_rename),
                        onClick = {
                            renaming = selected
                            name = selected.name
                            naming = true
                        },
                        modifier = Modifier.weight(1f).fillMaxHeight()
                    )
                    AulaButton(
                        stringResource(R.string.profile_delete), onClick = { deleting = selected },
                        modifier = Modifier.weight(1f).fillMaxHeight(), action = AulaAction.DESTRUCTIVE
                    )
                }
            }
        }
    }
    if(naming) AlertDialog(onDismissRequest={naming=false},title={Text(stringResource(if(renaming==null) R.string.profile_save_new else R.string.profile_rename))},
        text={OutlinedTextField(value=name,onValueChange={name=it},label={Text(stringResource(R.string.profile_name))},singleLine=true)},
        dismissButton={TextButton(onClick={naming=false}) {Text(stringResource(R.string.cancel))}},
        confirmButton={TextButton(enabled=name.isNotBlank(),onClick={renaming?.let {model.renameProfile(it,name)} ?: model.saveProfile(name);naming=false}) {Text(stringResource(R.string.profile_save))}})
    if(pending!=null) AlertDialog(onDismissRequest={pending=null},title={Text(stringResource(R.string.profile_discard))},
        dismissButton={TextButton(onClick={pending=null}) {Text(stringResource(R.string.cancel))}},
        confirmButton={TextButton(onClick={pending?.let(model::selectProfile);pending=null}) {Text(stringResource(R.string.profile_switch))}})
    if(deleting!=null) AlertDialog(onDismissRequest={deleting=null},title={Text(stringResource(R.string.profile_delete_confirm))},text={Text(deleting!!.name)},
        dismissButton={TextButton(onClick={deleting=null}) {Text(stringResource(R.string.cancel))}},
        confirmButton={TextButton(onClick={deleting?.let(model::deleteProfile);deleting=null}) {Text(stringResource(R.string.profile_delete))}})
}

@Composable
private fun ProfileTile(
    profile: LightingProfile,
    active: Boolean,
    modifier: Modifier,
    onClick: () -> Unit
) {
    Surface(
        onClick = onClick,
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        border = if (active) BorderStroke(1.dp, MaterialTheme.colorScheme.primary) else null,
        modifier = modifier.semantics { this.selected = active }
    ) {
        val labelStyle = MaterialTheme.typography.labelLarge
        Row(
            Modifier.heightIn(min = 48.dp).padding(AulaSpacing.inline),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)
        ) {
            EffectSwatch(profile.settings, Modifier.size(width = 32.dp, height = 22.dp))
            Text(
                profile.name,
                Modifier.weight(1f),
                style = labelStyle,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Box(Modifier.width(32.dp), contentAlignment = Alignment.Center) {
                if (active) Icon(Icons.Outlined.Check, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
            }
        }
    }
}
