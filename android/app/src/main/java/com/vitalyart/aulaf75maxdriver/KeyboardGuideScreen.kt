package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun KeyboardGuideScreen() {
    var mode by rememberSaveable { mutableStateOf("windows") }
    var openChapter by rememberSaveable { mutableIntStateOf(guideGroups.first().title) }
    val uriHandler = LocalUriHandler.current
    ScreenColumn {
        SectionCard {
            AulaChoices(
                options = listOf("windows", "mac"),
                selected = mode,
                onSelect = { mode = it },
                label = { if (it == "windows") "Windows" else "Mac" }
            )
            Text(
                stringResource(R.string.guide_intro) + " " + stringResource(R.string.guide_mode_note),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        val example = guideGroups.firstOrNull { it.title == openChapter }?.entries
            ?.firstOrNull { it.mode == "all" || it.mode == mode }
        if (example != null) {
            KeyboardStage(
                settings = LightingSettings(mode = 0),
                modifier = Modifier.widthIn(max = 500.dp),
                selectedKeys = KeyboardLayout.keys.filter { it.label in example.keys || it.id in example.keys }
                    .map { it.id }.toSet()
            )
        }
        SectionCard {
            guideGroups.forEach { group ->
                val expanded = openChapter == group.title
                AulaSelector(
                    label = stringResource(group.title),
                    icon = if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                    onClick = { openChapter = if (expanded) 0 else group.title },
                    modifier = Modifier.semantics { selected = expanded }
                )
                if (expanded) {
                    Column(
                        Modifier.padding(horizontal = AulaSpacing.control),
                        verticalArrangement = Arrangement.spacedBy(AulaSpacing.control)
                    ) {
                        Text(
                            stringResource(group.note),
                            style = MaterialTheme.typography.bodyMedium,
                            color = if (group.title == R.string.guide_reset_section) MaterialTheme.colorScheme.error
                                else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        group.entries.filter { it.mode == "all" || it.mode == mode }.forEach { entry ->
                            GuideRow(entry)
                        }
                    }
                }
            }
        }
        AulaButton(stringResource(R.string.guide_manual), onClick = { uriHandler.openUri(GUIDE_MANUAL_URL) })
    }
}

@Composable
private fun GuideRow(entry: GuideEntry) {
    val action = if (entry.action == 0) entry.fallback else stringResource(entry.action)
    val hold = if (entry.hold) stringResource(R.string.guide_hold) else ""
    val knob = stringResource(R.string.guide_knob)
    val spoken = entry.keys.joinToString(" + ") { if (it == "Knob") knob else it } + ": " + action + if (hold.isEmpty()) "" else ". $hold"
    BoxWithConstraints(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = spoken }) {
        val keys: @Composable () -> Unit = {
            Row(horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline), verticalAlignment = Alignment.CenterVertically) {
                entry.keys.forEachIndexed { index, key ->
                    if (index > 0) Text("+", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    KeyboardKeycap(key, key == "Knob")
                }
            }
        }
        val description: @Composable () -> Unit = {
            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                Text(action)
                if (entry.hold) Text(hold, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (maxWidth >= 480.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(AulaSpacing.section), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(180.dp)) { keys() }
                Box(Modifier.weight(1f)) { description() }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) { keys(); description() }
        }
    }
}

/** A decorative key, using the Home preview's cap dimensions and palette. */
@Composable
internal fun KeyboardKeycap(label: String, isKnob: Boolean = false) {
    val width = if (isKnob) 48.dp else maxOf(48, label.length * 10 + 22).dp
    Box(Modifier.size(width, 48.dp), contentAlignment = Alignment.Center) {
        if (isKnob) {
            Box(Modifier.fillMaxSize().clip(CircleShape).background(
                Brush.radialGradient(listOf(Color(0xff6b6b6b), Color(0xff1f1f1f)), radius = 100f)), contentAlignment = Alignment.Center) {
                Text("◉", color = Color.White, fontSize = 24.sp)
            }
        } else {
            Box(Modifier.fillMaxSize().clip(RoundedCornerShape(7.dp)).background(
                Brush.verticalGradient(listOf(KeycapPalette.skirtTop, KeycapPalette.skirtBottom))))
            Box(Modifier.fillMaxSize().padding(start = 5.dp, end = 5.dp, top = 3.dp, bottom = 9.dp)
                .clip(RoundedCornerShape(5.dp)).background(Brush.verticalGradient(listOf(KeycapPalette.faceTop, KeycapPalette.faceBottom))),
                contentAlignment = Alignment.Center) {
                Text(label, color = Color(0xff2e2e2e), fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
            }
        }
    }
}

internal object KeycapPalette {
    val skirtTop = Color(0xffa8a8a8)
    val skirtBottom = Color(0xff808080)
    val faceTop = Color(0xffdbdbdb)
    val faceBottom = Color(0xffbdbdbd)
}
