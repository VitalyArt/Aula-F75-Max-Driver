package com.vitalyart.aulaf75maxdriver

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

internal enum class AulaAction { PRIMARY, SECONDARY, DESTRUCTIVE }

@Composable
internal fun AulaButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    action: AulaAction = AulaAction.SECONDARY
) {
    val colors = MaterialTheme.colorScheme
    Button(
        onClick = onClick,
        modifier = modifier.heightIn(min = if (action == AulaAction.PRIMARY) 54.dp else 48.dp),
        enabled = enabled,
        shape = if (action == AulaAction.PRIMARY) androidx.compose.foundation.shape.CircleShape else MaterialTheme.shapes.medium,
        colors = when (action) {
            AulaAction.PRIMARY -> ButtonDefaults.buttonColors()
            AulaAction.SECONDARY -> ButtonDefaults.buttonColors(
                containerColor = colors.surfaceContainerHighest,
                contentColor = colors.onSurface
            )
            AulaAction.DESTRUCTIVE -> ButtonDefaults.buttonColors(
                containerColor = colors.errorContainer,
                contentColor = colors.onErrorContainer
            )
        },
        contentPadding = PaddingValues(horizontal = AulaSpacing.control, vertical = AulaSpacing.inline)
    ) {
        Text(label, textAlign = TextAlign.Center, style = if (action == AulaAction.PRIMARY) MaterialTheme.typography.titleMedium else MaterialTheme.typography.labelLarge)
    }
}

@Composable
internal fun <T> AulaChoices(
    options: List<T>,
    selected: T,
    onSelect: (T) -> Unit,
    label: @Composable (T) -> String,
    modifier: Modifier = Modifier,
    enabled: Boolean = true
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier.fillMaxWidth().height(IntrinsicSize.Min).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        options.forEach { option ->
            val active = option == selected
            Surface(
                selected = active,
                onClick = { onSelect(option) },
                modifier = Modifier.weight(1f).fillMaxHeight(),
                enabled = enabled,
                shape = MaterialTheme.shapes.medium,
                color = if (active) colors.primary else colors.background,
                contentColor = if (active) colors.onPrimary else colors.onSurface,
                border = BorderStroke(1.dp, if (active) colors.primary else colors.outlineVariant)
            ) {
                Box(
                    Modifier.heightIn(min = 48.dp).padding(AulaSpacing.inline),
                    contentAlignment = Alignment.Center
                ) {
                    Text(label(option), style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

@Composable
internal fun AulaSelector(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        color = colors.background,
        border = BorderStroke(1.dp, colors.outlineVariant)
    ) {
        Row(
            Modifier.heightIn(min = 48.dp).padding(horizontal = AulaSpacing.control, vertical = AulaSpacing.inline),
            horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
            Icon(icon, contentDescription = null, tint = colors.onSurfaceVariant)
        }
    }
}
