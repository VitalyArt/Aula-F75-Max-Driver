package com.vitalyart.aulaf75maxdriver

import android.graphics.Bitmap
import android.net.Uri
import android.view.KeyEvent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

@Composable
internal fun PerKeyLighting(state: AulaUiState, model: AulaViewModel) {
    var selected by remember { mutableStateOf(emptySet<String>()) }
    var color by remember { mutableIntStateOf(0x00ff00) }
    var hex by remember(color) { mutableStateOf("%06X".format(color)) }
    val keys = remember { KeyboardLayout.keys.map { it.id }.filter { CustomConfiguration.ledIndex(it) != null }.toSet() }
    if (!state.isWiredConnected && !state.isReceiverConnected) {
        DeviceRequirementNote(R.string.custom_per_key_connect)
    }
    StagePanel {
        KeyboardStage(LightingSettings(mode = 0), selectedKeys = selected, customColors = state.perKeyColors,
            onSelectKey = { key ->
                if (key.id in keys) selected = if (key.id in selected) selected - key.id else selected + key.id
            })
    }
    SectionCard {
        Row {
            TextButton(onClick = { selected = keys }) { Text(stringResource(R.string.custom_select_all)) }
            TextButton(onClick = { selected = emptySet() }, enabled = selected.isNotEmpty()) {
                Text(stringResource(R.string.custom_clear_selection))
            }
        }
        ColorPalette(color, !state.isWorking) { color = it and 0xffffff }
        OutlinedTextField(hex, { input ->
            if (input.length <= 6 && input.all { it in "0123456789abcdefABCDEF" }) hex = input
        }, label = { Text("HEX") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        val packed = hex.takeIf { it.length == 6 }?.toIntOrNull(16)
        AulaButton(stringResource(R.string.custom_set_color), {
            packed?.let { model.setPerKeyColors(selected, it) }
        }, enabled = selected.isNotEmpty() && packed != null && !state.isWorking)
        val needsPermission = state.needsConfigurationPermission
        AulaButton(stringResource(if (needsPermission) R.string.grant_access else R.string.apply_lighting),
            if (needsPermission) model::requestConfigurationPermission else model::applyPerKeyColors,
            enabled = needsPermission || state.canApplyKeymap)
        state.perKeyResult?.let { Text(stringResource(if (it) R.string.custom_rgb_sent else R.string.custom_rgb_failed)) }
    }
}

@Composable
internal fun MacroEditor(macro: KeyboardMacro, dismiss: () -> Unit, save: (KeyboardMacro) -> Boolean) {
    var name by remember { mutableStateOf(macro.name) }
    var events by remember { mutableStateOf(macro.events) }
    var recording by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val held = remember { mutableSetOf<Int>() }
    var lastTime by remember { mutableLongStateOf(0) }

    fun stop() {
        if (recording) {
            events = events + held.sorted().map { KeyboardMacro.Event(it, false, 10) }
            held.clear()
            recording = false
        }
    }

    LaunchedEffect(recording) { if (recording) focus.requestFocus() }
    AlertDialog(
        onDismissRequest = dismiss,
        properties = DialogProperties(dismissOnBackPress = !recording),
        title = { Text(stringResource(R.string.custom_macro)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(name, { name = it }, label = { Text(stringResource(R.string.custom_name)) }, enabled = !recording, singleLine = true)
                Text(stringResource(R.string.custom_record_hint), modifier = Modifier.focusRequester(focus)
                    .onFocusChanged { if (!it.hasFocus && recording && lastTime != 0L) stop() }
                    .onPreviewKeyEvent { compose ->
                        if (!recording) return@onPreviewKeyEvent false
                        val event = compose.nativeKeyEvent
                        val usage = macroUsage(event.keyCode) ?: return@onPreviewKeyEvent false
                        if (event.repeatCount == 0 && event.action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
                            val pressed = event.action == KeyEvent.ACTION_DOWN
                            if (held.contains(usage) != pressed) {
                                if (events.size + held.size + (if (pressed) 2 else 0) >= CustomConfiguration.recordBudget) {
                                    stop()
                                } else {
                                    if (pressed) held.add(usage) else held.remove(usage)
                                    val delay = if (lastTime == 0L) 10 else (event.eventTime - lastTime).coerceIn(10, 65_535).toInt()
                                    events = events + KeyboardMacro.Event(usage, pressed, delay)
                                    lastTime = event.eventTime
                                }
                            }
                        }
                        true
                    }.focusable())
                TextButton(onClick = {
                    if (recording) stop() else {
                        events = emptyList()
                        lastTime = 0
                        error = false
                        recording = true
                    }
                }) { Text(stringResource(if (recording) R.string.custom_stop_recording else R.string.custom_record)) }
                Column(Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState())) {
                    events.forEachIndexed { index, event ->
                        val label = KeyboardLayout.keys.firstOrNull { F75MaxKeymap.usage(it.id) == event.usage }
                            ?.id ?: "%02X".format(event.usage)
                        OutlinedTextField(event.delay.toString(), { input ->
                            val value = input.toIntOrNull() ?: if (input.isEmpty()) 0 else return@OutlinedTextField
                            if (value in 0..65_535) events = events.toMutableList().apply { this[index] = event.copy(delay = value) }
                        }, enabled = !recording, singleLine = true,
                            label = { Text(stringResource(if (event.pressed) R.string.custom_press_delay else R.string.custom_release_delay, label)) })
                    }
                }
                if (error) Text(stringResource(R.string.custom_macro_capacity), color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            val draft = macro.copy(name = name.trim(), events = events)
            TextButton(onClick = { if (save(draft)) dismiss() else error = true },
                enabled = !recording && draft.name.isNotEmpty() && draft.isBalanced) {
                Text(stringResource(android.R.string.ok))
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } }
    )
}

private fun macroUsage(key: Int): Int? = when (key) {
    in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z -> key - KeyEvent.KEYCODE_A + 4
    in KeyEvent.KEYCODE_1..KeyEvent.KEYCODE_9 -> key - KeyEvent.KEYCODE_1 + 0x1e
    in KeyEvent.KEYCODE_F1..KeyEvent.KEYCODE_F12 -> key - KeyEvent.KEYCODE_F1 + 0x3a
    else -> otherMacroUsages[key]
}

private val otherMacroUsages = mapOf(
    KeyEvent.KEYCODE_0 to 0x27, KeyEvent.KEYCODE_ENTER to 0x28, KeyEvent.KEYCODE_ESCAPE to 0x29,
    KeyEvent.KEYCODE_DEL to 0x2a, KeyEvent.KEYCODE_TAB to 0x2b, KeyEvent.KEYCODE_SPACE to 0x2c,
    KeyEvent.KEYCODE_MINUS to 0x2d, KeyEvent.KEYCODE_EQUALS to 0x2e, KeyEvent.KEYCODE_LEFT_BRACKET to 0x2f,
    KeyEvent.KEYCODE_RIGHT_BRACKET to 0x30, KeyEvent.KEYCODE_BACKSLASH to 0x31, KeyEvent.KEYCODE_SEMICOLON to 0x33,
    KeyEvent.KEYCODE_APOSTROPHE to 0x34, KeyEvent.KEYCODE_GRAVE to 0x35, KeyEvent.KEYCODE_COMMA to 0x36,
    KeyEvent.KEYCODE_PERIOD to 0x37, KeyEvent.KEYCODE_SLASH to 0x38, KeyEvent.KEYCODE_CAPS_LOCK to 0x39,
    KeyEvent.KEYCODE_INSERT to 0x49, KeyEvent.KEYCODE_MOVE_HOME to 0x4a, KeyEvent.KEYCODE_PAGE_UP to 0x4b,
    KeyEvent.KEYCODE_FORWARD_DEL to 0x4c, KeyEvent.KEYCODE_MOVE_END to 0x4d, KeyEvent.KEYCODE_PAGE_DOWN to 0x4e,
    KeyEvent.KEYCODE_DPAD_RIGHT to 0x4f, KeyEvent.KEYCODE_DPAD_LEFT to 0x50, KeyEvent.KEYCODE_DPAD_DOWN to 0x51,
    KeyEvent.KEYCODE_DPAD_UP to 0x52, KeyEvent.KEYCODE_CTRL_LEFT to 0xe0, KeyEvent.KEYCODE_SHIFT_LEFT to 0xe1,
    KeyEvent.KEYCODE_ALT_LEFT to 0xe2, KeyEvent.KEYCODE_META_LEFT to 0xe3, KeyEvent.KEYCODE_CTRL_RIGHT to 0xe4,
    KeyEvent.KEYCODE_SHIFT_RIGHT to 0xe5, KeyEvent.KEYCODE_ALT_RIGHT to 0xe6, KeyEvent.KEYCODE_META_RIGHT to 0xe7
)

@Composable
internal fun PhotoCropEditor(uri: Uri, initial: PhotoCrop?, dismiss: () -> Unit, save: (PhotoCrop) -> Unit) {
    val context = LocalContext.current
    var crop by remember(uri) { mutableStateOf(initial ?: PhotoCrop()) }
    val current by rememberUpdatedState(crop)
    var failed by remember(uri) { mutableStateOf(false) }
    val bitmap by produceState<Bitmap?>(null, uri) {
        value = withContext(Dispatchers.IO) { runCatching { DisplayEncoder.loadPhoto(context, uri, 1024) }.getOrNull() }
        failed = value == null
    }
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(stringResource(R.string.custom_crop)) },
        text = {
            val photo = bitmap
            if (photo == null) {
                if (failed) Text(stringResource(R.string.custom_still_photo)) else CircularProgressIndicator()
            } else {
                val image = remember(photo) { photo.asImageBitmap() }
                Column {
                    Canvas(Modifier.fillMaxWidth().aspectRatio(1f).clipToBounds().pointerInput(photo) {
                        detectDragGestures { change, delta ->
                            change.consume()
                            val scale = size.width * current.zoom / minOf(photo.width, photo.height)
                            crop = current.copy(x = current.x - delta.x / (scale * photo.width),
                                y = current.y - delta.y / (scale * photo.height)).clamped(photo.width, photo.height)
                        }
                    }) {
                        val bounds = crop.bounds(photo.width, photo.height)
                        drawImage(image, srcOffset = IntOffset(bounds.x, bounds.y), srcSize = IntSize(bounds.side, bounds.side),
                            dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()))
                    }
                    Text(stringResource(R.string.custom_zoom))
                    Slider(crop.zoom, { crop = crop.copy(zoom = it).clamped(photo.width, photo.height) }, valueRange = 1f..8f)
                    TextButton(onClick = { crop = PhotoCrop() }) { Text(stringResource(R.string.custom_reset_crop)) }
                }
            }
        },
        confirmButton = { TextButton(onClick = { save(crop); dismiss() }, enabled = bitmap != null) { Text(stringResource(android.R.string.ok)) } },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } }
    )
}
