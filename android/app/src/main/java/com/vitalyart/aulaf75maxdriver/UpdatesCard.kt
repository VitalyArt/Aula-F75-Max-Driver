package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.text.DateFormat
import java.util.Date

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun UpdatesCard(model: UpdatesViewModel) {
    val s by model.state.collectAsStateWithLifecycle()
    val install by model.installer.state.collectAsStateWithLifecycle()
    val uri = LocalUriHandler.current
    SectionCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.update_title), style = MaterialTheme.typography.titleMedium)
                Text(BuildConfig.VERSION_NAME, style = MaterialTheme.typography.bodySmall)
            }
            AulaButton(stringResource(R.string.update_check), model::check,
                enabled = !s.checking, action = AulaAction.PRIMARY)
        }
        HorizontalDivider()
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.update_channel), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            Box {
                var expanded by remember { mutableStateOf(false) }
                TextButton(onClick = { expanded = true }) { Text(if (s.alpha) "Alpha  ▾" else "Stable  ▾") }
                DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                    listOf(false, true).forEach { alpha ->
                        DropdownMenuItem(text = { Text(if (alpha) "Alpha" else "Stable") }, onClick = {
                            expanded = false
                            if (alpha != s.alpha) model.setChannel(alpha)
                        })
                    }
                }
            }
        }
        Text(stringResource(if (s.alpha) R.string.update_alpha else R.string.update_stable), style = MaterialTheme.typography.bodySmall)
        Row(horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.update_auto), modifier = Modifier.weight(1f))
            Switch(checked = s.automatic, onCheckedChange = model::setAutomatic)
        }
        install.error?.let { Text(stringResource(it), color = MaterialTheme.colorScheme.error) }
        if (install.downloading) {
            val progress = install.progress
            if (progress != null) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(Modifier.fillMaxWidth())
            Text(stringResource(R.string.update_downloading))
            AulaButton(stringResource(R.string.update_cancel), model.installer::cancel)
        }
        val release = s.release
        when {
            s.checking -> {
                LinearProgressIndicator(Modifier.fillMaxWidth())
                Text(stringResource(R.string.update_checking))
            }
            s.error -> Text(stringResource(R.string.update_error), color = MaterialTheme.colorScheme.error)
            release != null -> {
                Text("${stringResource(R.string.update_available)}: ${release.tag}", style = MaterialTheme.typography.titleMedium)
                if (release.preview) Text(stringResource(R.string.update_preview), color = MaterialTheme.colorScheme.tertiary)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline),
                    verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)
                ) {
                    UpdateActionButton(model, release, install.file != null, install.downloading)
                    AulaButton(stringResource(R.string.update_notes), onClick = { runCatching { uri.openUri(release.page) } })
                }
            }
            s.checked > 0 -> Text(stringResource(R.string.update_latest))
        }
        if (s.checked > 0) Text("${stringResource(R.string.update_checked)}: ${DateFormat.getDateTimeInstance().format(Date(s.checked))}", style = MaterialTheme.typography.bodySmall)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun UpdateBanner(model: UpdatesViewModel) {
    val s by model.state.collectAsStateWithLifecycle()
    val install by model.installer.state.collectAsStateWithLifecycle()
    val release = s.release ?: return
    if (s.dismissed == release.tag) return

    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.secondaryContainer
    ) {
        Column(
            Modifier.padding(AulaSpacing.section),
            verticalArrangement = Arrangement.spacedBy(AulaSpacing.control)
        ) {
            Text(
                "${stringResource(R.string.update_available)}: ${release.tag}",
                style = MaterialTheme.typography.titleMedium
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline),
                verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)
            ) {
                UpdateActionButton(model, release, install.file != null, install.downloading)
                AulaButton(stringResource(R.string.update_dismiss), model::dismiss)
            }
        }
    }
}

@Composable
private fun UpdateActionButton(model: UpdatesViewModel, release: UpdateRelease, readyToInstall: Boolean, downloading: Boolean) {
    AulaButton(
        stringResource(if (readyToInstall) R.string.update_install else R.string.update_action),
        onClick = {
            if (readyToInstall) model.installer.requestInstall() else model.installer.download(release)
        },
        enabled = !downloading,
        action = AulaAction.PRIMARY
    )
}
