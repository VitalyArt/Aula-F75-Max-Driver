package com.vitalyart.aulaf75maxdriver

import android.net.Uri
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.Image as ComposeImage
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Monitor
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Troubleshoot
import androidx.compose.material.icons.automirrored.outlined.ReceiptLong
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import kotlin.math.roundToInt

internal val LocalKeyboardTilt = compositionLocalOf { 0f }

internal enum class AulaDestination(@StringRes val label: Int, val icon: ImageVector) {
    HOME(R.string.tab_home, Icons.Outlined.Home),
    LIGHTING(R.string.lighting, Icons.Outlined.AutoAwesome),
    KEYMAP(R.string.tab_keys, Icons.Outlined.Keyboard),
    DISPLAY(R.string.tab_display, Icons.Outlined.Monitor),
    PERFORMANCE(R.string.tab_performance, Icons.Outlined.Speed),
    SETTINGS(R.string.nav_settings, Icons.Outlined.Settings),
    GUIDE(R.string.nav_help, Icons.AutoMirrored.Outlined.MenuBook),
    DIAGNOSTICS(R.string.tab_diagnostics, Icons.Outlined.Troubleshoot),
    LOG(R.string.activity_log, Icons.AutoMirrored.Outlined.ReceiptLong)
}

@Composable
fun AulaApp(viewModel: AulaViewModel = viewModel()) {
    val updates: UpdatesViewModel = androidx.lifecycle.viewmodel.compose.viewModel()
    val state by viewModel.state.collectAsStateWithLifecycle()
    val updateState by updates.state.collectAsStateWithLifecycle()
    val updateAvailable = updateState.release?.let { it.tag != updateState.dismissed } == true
    UpdateInstallCoordinator(updates, !state.isWorking)
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
        viewModel.refresh()
        updates.checkIfDue()
    }
    val availableLanguages = viewModel.availableLanguages
    var destination by rememberSaveable { mutableStateOf(AulaDestination.HOME) }
    var guideOrigin by rememberSaveable { mutableStateOf(AulaDestination.HOME) }
    val screenState = rememberSaveableStateHolder()
    androidx.activity.compose.BackHandler(enabled = destination == AulaDestination.GUIDE) {
        destination = guideOrigin
    }
    var showResetDialog by remember { mutableStateOf(false) }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        uri?.let(viewModel::setSelectedImage)
    }

    if (showResetDialog) {
        ResetDialog(
            onDismiss = { showResetDialog = false },
            onConfirm = {
                showResetDialog = false
                viewModel.factoryReset()
            }
        )
    }

    val drawer = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val selectPage: (AulaDestination) -> Unit = { page ->
        if (page == AulaDestination.GUIDE && destination != page) guideOrigin = destination
        destination = page
    }
    val compactHeight = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < 480
    val header: @Composable (Boolean) -> Unit = { inContent ->
        AppHeader(
            destination = destination,
            state = state,
            availableLanguages = availableLanguages,
            onOpenGuide = {
                guideOrigin = destination
                destination = AulaDestination.GUIDE
            },
            onOpenMenu = { scope.launch { drawer.open() } },
            onRefresh = viewModel::refresh,
            onLanguageSelected = viewModel::setLanguage,
            onRequestPermission = viewModel::requestUsbPermission,
            compactHeight = compactHeight,
            inContent = inContent
        )
    }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth >= 720.dp && maxHeight >= 480.dp
        val workspace: @Composable () -> Unit = {
            Scaffold(
                modifier = Modifier.fillMaxSize(),
                containerColor = MaterialTheme.colorScheme.background,
                topBar = { if (!wide) header(false) }
            ) { padding ->
                Row(Modifier.fillMaxSize().padding(padding)) {
                    if (wide) {
                        AppSidebar(destination, updateAvailable, onSelect = selectPage)
                    }
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        if (wide) Box(Modifier.widthIn(max = AulaSpacing.pageWidth).fillMaxWidth()) {
                            header(true)
                        }
                        HorizontalDivider()
                        if (!compactHeight) Text(
                            if (destination == AulaDestination.HOME) "F75 Max" else stringResource(destination.label),
                            style = MaterialTheme.typography.headlineSmall,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).semantics { heading() }
                        )
                        val tilt by animateFloatAsState(
                            if (destination == AulaDestination.HOME || destination == AulaDestination.LIGHTING) 1f else 0f,
                            label = "Keyboard tilt"
                        )
                        CompositionLocalProvider(LocalKeyboardTilt provides tilt) {
                            screenState.SaveableStateProvider(destination.name) {
                                when (destination) {
                                    AulaDestination.GUIDE -> KeyboardGuideScreen()
                                    AulaDestination.HOME -> HomeScreen(
                                        state, viewModel,
                                        onOpenLighting = { destination = AulaDestination.LIGHTING },
                                        onOpenDisplay = { destination = AulaDestination.DISPLAY }
                                    )
                                    AulaDestination.LIGHTING -> ControlScreen(state, viewModel)
                                    AulaDestination.DISPLAY -> DisplayScreen(state, viewModel::setSlot, viewModel::setFitMode,
                                        { filePicker.launch("image/*") }, viewModel::uploadSelectedImage, viewModel::requestUsbPermission, viewModel::setPhotoCrop)
                                    AulaDestination.PERFORMANCE -> ScreenColumn(footer = {
                                        AulaButton(stringResource(R.string.apply_performance), viewModel::applyPerformance,
                                            Modifier.fillMaxWidth(), enabled = !state.isWorking, action = AulaAction.PRIMARY)
                                    }) { PerformanceCard(state, viewModel) }
                                    AulaDestination.SETTINGS -> ScreenColumn {
                                        LanguageSettings(availableLanguages, state.selectedLanguageCode, viewModel::setLanguage)
                                        SectionCard {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                                Icon(Icons.Outlined.Usb, null)
                                                when {
                                                    state.needsConfigurationPermission -> AulaButton(
                                                        stringResource(R.string.grant_access), viewModel::requestConfigurationPermission
                                                    )
                                                    state.isWiredConnected || state.isReceiverConnected -> Text(
                                                        stringResource(if (state.wiredPermissionGranted || state.receiverPermissionGranted)
                                                            R.string.permission_ready else R.string.permission_needed)
                                                    )
                                                    else -> Text(stringResource(R.string.no_endpoints))
                                                }
                                            }
                                        }
                                        UpdateBanner(updates)
                                        UpdatesCard(updates)
                                        ResetSection(state) { showResetDialog = true }
                                    }
                                    AulaDestination.DIAGNOSTICS -> ScreenColumn(footer = {
                                        AulaButton(stringResource(R.string.refresh), viewModel::refresh, Modifier.fillMaxWidth(),
                                            enabled = !state.isWorking, action = AulaAction.PRIMARY)
                                    }) {
                                        DiagnosticsSection(state, viewModel::queryBattery, viewModel::syncTime)
                                        TextButton(onClick = { selectPage(AulaDestination.SETTINGS) }) {
                                            Text(stringResource(R.string.nav_settings))
                                        }
                                    }
                                    AulaDestination.LOG -> ScreenColumn(footer = { CopyLogButton(state) }) {
                                        ActivityLogSection(state)
                                    }
                                    AulaDestination.KEYMAP -> KeymapScreen(state, viewModel)
                                }
                            }
                        }
                    }
                }
            }
        }
        if (wide) {
            workspace()
        } else {
            androidx.activity.compose.BackHandler(enabled = drawer.isOpen) {
                scope.launch { drawer.close() }
            }
            ModalNavigationDrawer(
                drawerState = drawer,
                gesturesEnabled = true,
                drawerContent = {
                    ModalDrawerSheet(drawerContainerColor = MaterialTheme.colorScheme.surfaceContainerLow) {
                        AppSidebar(destination, updateAvailable, width = 288.dp) { page ->
                            selectPage(page)
                            scope.launch { drawer.close() }
                        }
                    }
                },
                content = workspace
            )
        }
    }
}

@Composable
private fun AppSidebar(
    destination: AulaDestination,
    updateAvailable: Boolean,
    width: Dp = 208.dp,
    onSelect: (AulaDestination) -> Unit
) {
    Surface(
        modifier = Modifier.width(width).fillMaxHeight(),
        color = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(AulaSpacing.control)) {
            Row(
                Modifier.padding(horizontal = 4.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("A  U  L  A    /    F75 Max", style = MaterialTheme.typography.titleLarge)
            }
            Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                AulaDestination.entries.forEach { item ->
                    HorizontalDivider()
                    val current = destination == item
                    val tint = if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 48.dp)
                            .clip(MaterialTheme.shapes.medium)
                            .selectable(selected = current, role = Role.Tab, onClick = { onSelect(item) })
                            .padding(horizontal = AulaSpacing.control, vertical = AulaSpacing.inline),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        androidx.compose.runtime.CompositionLocalProvider(
                            androidx.compose.material3.LocalContentColor provides tint
                        ) { DestinationIcon(item, updateAvailable) }
                        Text(
                            stringResource(item.label),
                            color = tint,
                            style = MaterialTheme.typography.labelLarge
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DestinationIcon(destination: AulaDestination, updateAvailable: Boolean) {
    BadgedBox(badge = {
        if (destination == AulaDestination.SETTINGS && updateAvailable) {
            val description = stringResource(R.string.update_available)
            Badge(Modifier.semantics { contentDescription = description })
        }
    }) { Icon(destination.icon, contentDescription = null) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AppHeader(
    destination: AulaDestination,
    state: AulaUiState,
    availableLanguages: List<AppLanguage>,
    onOpenGuide: () -> Unit,
    onOpenMenu: () -> Unit,
    onRefresh: () -> Unit,
    onLanguageSelected: (String) -> Unit,
    onRequestPermission: () -> Unit,
    compactHeight: Boolean,
    inContent: Boolean
) {
    var menuExpanded by remember { mutableStateOf(false) }
    var languageMenuExpanded by remember { mutableStateOf(false) }
    val title = when {
        !compactHeight -> "A  U  L  A"
        destination == AulaDestination.HOME -> "AULA   /   F75 Max"
        else -> stringResource(destination.label)
    }
    val canRequestPermission = !state.usbPermissionGranted ||
        (state.endpoints.any { it.vendorID == AulaConstants.dongleVendorID } && !state.receiverPermissionGranted)

    TopAppBar(
        windowInsets = if (inContent) WindowInsets(0, 0, 0, 0) else TopAppBarDefaults.windowInsets,
        title = {
            Text(
                title,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.titleMedium
            )
        },
        navigationIcon = {
            if (!inContent) {
                IconButton(onClick = onOpenMenu) {
                    Icon(Icons.Outlined.Menu, stringResource(R.string.nav_menu))
                }
            }
        },
        actions = {
            Text(
                listOfNotNull(
                    "USB".takeIf { state.isWiredConnected },
                    "2.4G".takeIf { state.isReceiverConnected },
                    state.batteryPercent?.let { "$it%" }
                ).joinToString("  ").ifEmpty { "—" },
                style = MaterialTheme.typography.labelMedium
            )
            if (destination != AulaDestination.GUIDE) {
                if (canRequestPermission) {
                    IconButton(onClick = onRequestPermission, enabled = !state.isWorking) {
                        Icon(
                            Icons.Outlined.Usb,
                            contentDescription = stringResource(R.string.grant_access)
                        )
                    }
                }
                Box {
                    IconButton(onClick = { menuExpanded = true }) {
                        Icon(Icons.Outlined.MoreVert, stringResource(R.string.app_menu))
                    }
                    DropdownMenu(menuExpanded, onDismissRequest = { menuExpanded = false }) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.guide_title)) },
                            leadingIcon = { Icon(Icons.AutoMirrored.Outlined.MenuBook, null) },
                            onClick = { menuExpanded = false; onOpenGuide() }
                        )
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.app_language)) },
                            leadingIcon = { Icon(Icons.Outlined.Language, null) },
                            onClick = { menuExpanded = false; languageMenuExpanded = true }
                        )
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.refresh)) },
                            leadingIcon = { Icon(Icons.Outlined.Refresh, null) },
                            enabled = !state.isWorking,
                            onClick = { menuExpanded = false; onRefresh() }
                        )
                    }
                    DropdownMenu(languageMenuExpanded, onDismissRequest = { languageMenuExpanded = false }) {
                        availableLanguages.forEach { language ->
                            DropdownMenuItem(
                                text = { Text("${language.flag} ${stringResource(language.titleResId)}") },
                                onClick = {
                                    languageMenuExpanded = false
                                    onLanguageSelected(language.code)
                                }
                            )
                        }
                    }
                }
            }
        }
    )
}

@Composable
internal fun ScreenColumn(
    modifier: Modifier = Modifier,
    footer: (@Composable () -> Unit)? = null,
    content: @Composable () -> Unit
) {
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val docked = maxHeight >= 370.dp && androidx.compose.ui.platform.LocalDensity.current.fontScale <= 1.5f
        Column(Modifier.widthIn(max = AulaSpacing.pageWidth).fillMaxSize()) {
            Column(
                modifier = Modifier.weight(1f).fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = AulaSpacing.pageInset)
                    .padding(top = AulaSpacing.inline, bottom = AulaSpacing.section),
                verticalArrangement = Arrangement.spacedBy(AulaSpacing.section)
            ) {
                content()
                if (!docked) footer?.invoke()
            }
            if (docked && footer != null) {
                HorizontalDivider()
                Box(Modifier.fillMaxWidth().padding(16.dp)) { footer() }
            }
        }
    }
}

@Composable
internal fun DeviceRequirementNote(@StringRes message: Int) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.small,
        color = ConnectionWarning.copy(alpha = 0.15f),
        contentColor = MaterialTheme.colorScheme.onSurface
    ) {
        Row(
            Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(Icons.Filled.Warning, contentDescription = null, tint = ConnectionWarning)
            Text(stringResource(message), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
internal fun WorkspaceColumns(
    preview: @Composable () -> Unit,
    controls: @Composable () -> Unit
) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth >= 720.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(AulaSpacing.columnGap)) {
                Column(Modifier.weight(1.1f), verticalArrangement = Arrangement.spacedBy(AulaSpacing.section)) { preview() }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(AulaSpacing.section)) { controls() }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.section)) {
                preview()
                controls()
            }
        }
    }
}

@Composable
private fun ControlScreen(state: AulaUiState, viewModel: AulaViewModel) {
    var perKey by rememberSaveable { mutableStateOf(false) }
    val apply: @Composable () -> Unit = {
        AulaButton(
            stringResource(R.string.apply_lighting), viewModel::applyRgb,
            Modifier.fillMaxWidth(), enabled = state.canApplyLighting, action = AulaAction.PRIMARY
        )
    }
    ScreenColumn(footer = if (perKey) null else apply) {
        AulaChoices(listOf(false, true), perKey, { perKey = it }, label = {
            stringResource(if (it) R.string.custom_per_key else R.string.custom_effects)
        })
        if (perKey) {
            PerKeyLighting(state, viewModel)
        } else {
            if (!state.isWiredConnected && !state.isReceiverConnected) {
                DeviceRequirementNote(R.string.custom_per_key_connect)
            }
            WorkspaceColumns(
                preview = {
                    StagePanel {
                        val pending = state.lighting != state.lastAppliedLighting
                        Text(
                            stringResource(if (pending) R.string.preview_pending else R.string.preview_approximation),
                            style = MaterialTheme.typography.labelMedium,
                            color = if (pending) ConnectionWarning else StageSecondary
                        )
                        KeyboardStage(state.lighting)
                        EffectStrip(state, viewModel::setRgbMode)
                    }
                },
                controls = { LightingCard(state, viewModel) }
            )
            ProfilesPanel(state, viewModel)
        }
    }
}

@Composable
private fun LightingCard(state: AulaUiState, viewModel: AulaViewModel) {
    SectionCard {
        when {
            state.needsConfigurationPermission ->
                AulaButton(stringResource(R.string.grant_access), viewModel::requestConfigurationPermission)
            state.isWorking ->
                Text(stringResource(R.string.working), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        LevelSlider(R.string.brightness, state.rgbBrightness, viewModel::setRgbBrightness)
        HorizontalDivider()
        LevelSlider(R.string.speed, state.rgbSpeed, viewModel::setRgbSpeed)
        HorizontalDivider()
        Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
            Text(stringResource(R.string.direction), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            DirectionSelector(selected = state.rgbDirection, onSelected = viewModel::setRgbDirection)
        }
        HorizontalDivider()
        Surface(color = MaterialTheme.colorScheme.background) {
            Row(Modifier.fillMaxWidth().padding(horizontal = AulaSpacing.control, vertical = AulaSpacing.compact), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.colorful), modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                Switch(checked = state.rgbColorful, onCheckedChange = viewModel::setRgbColorful)
            }
        }
        ColorPalette(selected = state.rgbColor, enabled = !state.rgbColorful, onSelected = { viewModel.setRgbColor("%06X".format(it and 0xffffff)) })
        var colorHex by rememberSaveable(state.rgbColor) { mutableStateOf("%06X".format(state.rgbColor)) }
        OutlinedTextField(value = colorHex, onValueChange = { value ->
            val clean = value.removePrefix("#").take(6)
            if (clean.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) {
                colorHex = clean
                if (clean.length == 6) viewModel.setRgbColor(clean)
            }
        }, enabled = !state.rgbColorful, label = { Text(stringResource(R.string.fixed_color) + " · HEX") },
            singleLine = true, modifier = Modifier.fillMaxWidth())
        state.lightingError?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
    }
}

@Composable
internal fun LevelSlider(@StringRes title: Int, value: Int, onValueChanged: (Int) -> Unit) {
    val label = stringResource(title)
    Column {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(label, style = MaterialTheme.typography.titleMedium)
            Text(
                if (title == R.string.brightness || title == R.string.speed) "${value * 20}%" else value.toString(),
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Slider(
            value = value.toFloat(),
            onValueChange = { onValueChanged(it.roundToInt()) },
            valueRange = 1f..5f,
            steps = 3,
            modifier = Modifier.fillMaxWidth().semantics { contentDescription = label }
        )
    }
}

@Composable
private fun DirectionSelector(selected: Int, onSelected: (Int) -> Unit) {
    AulaChoices(options = (0..3).toList(), selected = selected, onSelect = onSelected, label = { directionLabel(it) })
}

@Composable
internal fun ColorPalette(selected: Int, enabled: Boolean, onSelected: (Int) -> Unit) {
    val colors = listOf(0xFF3366FF.toInt(), 0xFF00BFA5.toInt(), 0xFF6ECB63.toInt(), 0xFFFFC857.toInt(), 0xFFFF7043.toInt(), 0xFFE85D9E.toInt(), 0xFFB388FF.toInt(), 0xFFF5F5F5.toInt())
    Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
        Text(stringResource(R.string.fixed_color), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            colors.forEach { color ->
                val isSelected = selected == (color and 0xffffff)
                Surface(onClick = { onSelected(color) }, enabled = enabled, shape = RoundedCornerShape(14.dp), color = Color(color), border = if (isSelected) androidx.compose.foundation.BorderStroke(3.dp, MaterialTheme.colorScheme.onSurface) else null, modifier = Modifier.size(48.dp).semantics { contentDescription = "#%06X".format(color and 0xffffff); this.selected = isSelected }) {}
            }
        }
    }
}

@Composable
internal fun rgbModeLabel(mode: Int): String = stringResource(
    listOf(R.string.rgb_off, R.string.rgb_static, R.string.rgb_single_on, R.string.rgb_single_off, R.string.rgb_glittering, R.string.rgb_falling, R.string.rgb_colourful, R.string.rgb_breath, R.string.rgb_spectrum, R.string.rgb_outward, R.string.rgb_scrolling, R.string.rgb_rolling, R.string.rgb_rotating, R.string.rgb_explode, R.string.rgb_launch, R.string.rgb_ripples, R.string.rgb_flowing, R.string.rgb_pulsating, R.string.rgb_tilt, R.string.rgb_shuttle)[mode.coerceIn(0, 19)]
)

@Composable
private fun directionLabel(direction: Int): String = stringResource(
    listOf(R.string.direction_right, R.string.direction_down, R.string.direction_left, R.string.direction_up)[direction.coerceIn(0, 3)]
)

@Composable
private fun PerformanceCard(state: AulaUiState, viewModel: AulaViewModel) {
    SectionCard {
        Text(stringResource(R.string.performance_description), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
            LevelSlider(R.string.response, state.keyResponseLevel, viewModel::setKeyResponseLevel)
            HorizontalDivider()
            ChoiceSection(
                label = stringResource(R.string.sleep),
                values = (0..3).toList(),
                selected = state.sleepTime,
                onSelected = viewModel::setSleepTime,
                labelForValue = { value -> listOf("∞", "1 min", "5 min", "30 min")[value] }
            )
        }
        HorizontalDivider()
        Surface(color = MaterialTheme.colorScheme.background) {
            Row(Modifier.fillMaxWidth().padding(horizontal = AulaSpacing.control, vertical = AulaSpacing.compact), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.game_mode), modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                Switch(checked = state.gameModeEnabled, onCheckedChange = viewModel::setGameModeEnabled)
            }
        }
        AulaButton(stringResource(R.string.game_mode), viewModel::setGameMode, Modifier.fillMaxWidth(), enabled = !state.isWorking)
    }
}

@Composable
private fun ChoiceSection(
    label: String,
    values: List<Int>,
    selected: Int,
    onSelected: (Int) -> Unit,
    labelForValue: (Int) -> String
) {
    Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        AulaChoices(options = values, selected = selected, onSelect = onSelected, label = { labelForValue(it) })
    }
}

@Composable
private fun DisplayScreen(state: AulaUiState, onSlotChanged: (Int) -> Unit, onFitModeChanged: (ScreenFitMode) -> Unit, onPickFile: () -> Unit, onUpload: () -> Unit, onRequestPermission: () -> Unit, onCrop: (android.net.Uri, PhotoCrop?) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val uri = state.selectedImageUri
    var editingCrop by remember(uri) { mutableStateOf(false) }
    val canCrop = uri != null && context.contentResolver.getType(uri) != "image/gif" &&
        !state.selectedImageName.orEmpty().endsWith(".gif", ignoreCase = true)
    if (editingCrop && uri != null) {
        PhotoCropEditor(uri, state.photoCrop, { editingCrop = false }) { onCrop(uri, it) }
    }
    val bitmap by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, state.selectedImageUri, state.fitMode, state.photoCrop) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            state.selectedImageUri?.let { uri -> runCatching {
                DisplayEncoder.previewImage(context, uri, state.fitMode, state.photoCrop)
            }.getOrNull() }
        }
    }
    ScreenColumn(footer = {
        AulaButton(stringResource(R.string.upload_image), onUpload, Modifier.fillMaxWidth(),
            enabled = state.canUploadDisplay, action = AulaAction.PRIMARY)
    }) {
        if (!state.isWiredConnected) DeviceRequirementNote(R.string.wired_required)
        WorkspaceColumns(
            preview = { DisplayPreview(bitmap) },
            controls = {
                DisplayControls(state, onSlotChanged, onFitModeChanged, onPickFile, onRequestPermission,
                    if (canCrop) ({ editingCrop = true }) else null,
                    if (uri != null && state.photoCrop != null) ({ onCrop(uri, null) }) else null)
            }
        )
    }
}

@Composable
private fun DisplayPreview(bitmap: android.graphics.Bitmap?) {
    StagePanel {
        KeyboardStage(settings = LightingSettings(mode = 0), displayDetail = true, displayFrame = bitmap)
        if (bitmap == null) return@StagePanel
        Box(
            Modifier.fillMaxWidth().padding(vertical = 8.dp),
            contentAlignment = Alignment.Center
        ) {
            Box(
                Modifier.widthIn(max = 108.dp).fillMaxWidth()
                    .aspectRatio(AulaConstants.displayWidth.toFloat() / AulaConstants.displayHeight)
                    .background(Color(0xFF323232), MaterialTheme.shapes.large)
                    .padding(8.dp)
                    .clip(MaterialTheme.shapes.medium)
                    .background(Color(0xFF101214)),
                contentAlignment = Alignment.Center
            ) {
                ComposeImage(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = stringResource(R.string.display_preview),
                    modifier = Modifier.fillMaxSize()
                )
            }
        }
    }
}

@Composable
private fun DisplayControls(
    state: AulaUiState, onSlotChanged: (Int) -> Unit, onFitModeChanged: (ScreenFitMode) -> Unit,
    onPickFile: () -> Unit, onRequestPermission: () -> Unit,
    onEditCrop: (() -> Unit)?, onClearCrop: (() -> Unit)?
) {
    SectionCard {
        SectionTitle(R.string.display_upload, R.string.display_description)
        if (state.isWiredConnected && !state.wiredPermissionGranted) {
            Text(stringResource(R.string.wired_access_required), color = MaterialTheme.colorScheme.primary)
            AulaButton(stringResource(R.string.grant_access), onRequestPermission, enabled = !state.isWorking)
        }
        Surface(
            onClick = onPickFile,
            color = MaterialTheme.colorScheme.surfaceContainerHighest,
            shape = MaterialTheme.shapes.medium
        ) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = AulaSpacing.control, vertical = AulaSpacing.inline),
                horizontalArrangement = Arrangement.spacedBy(AulaSpacing.control),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Outlined.Image, null, tint = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.choose_file), style = MaterialTheme.typography.titleMedium)
                    Text(
                        state.selectedImageName ?: stringResource(R.string.no_image),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
        if (onEditCrop != null) {
            Row {
                TextButton(onClick = onEditCrop, enabled = !state.isWorking) { Text(stringResource(R.string.custom_crop)) }
                if (onClearCrop != null) TextButton(onClick = onClearCrop, enabled = !state.isWorking) {
                    Text(stringResource(R.string.custom_reset_crop))
                }
            }
        }
        NumberField(R.string.slot, state.slot, onSlotChanged, 1..255, Modifier.fillMaxWidth())
        Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
            Text(stringResource(R.string.fit_mode), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            AulaChoices(
                options = ScreenFitMode.entries,
                selected = state.fitMode,
                onSelect = onFitModeChanged,
                label = { fitModeLabel(it) }, enabled = state.photoCrop == null
            )
        }
        if (state.progress.totalChunks > 0 && state.displayUploadError == null) {
            Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                LinearProgressIndicator(progress = { state.progress.fraction.toFloat() }, modifier = Modifier.fillMaxWidth())
                Text(if (!state.isWorking && state.progress.sentChunks == state.progress.totalChunks) stringResource(R.string.upload_complete)
                    else stringResource(R.string.upload_progress, state.progress.sentChunks, state.progress.totalChunks), style = MaterialTheme.typography.bodySmall)
            }
        }
        state.displayUploadError?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
    }
}

@Composable
private fun LanguageSettings(languages: List<AppLanguage>, selected: String, onSelect: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    SectionCard {
        Box {
            TextButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Outlined.Language, null, tint = MaterialTheme.colorScheme.onSurface)
                Text(stringResource(R.string.app_language), Modifier.weight(1f).padding(start = 12.dp),
                    color = MaterialTheme.colorScheme.onSurface, style = MaterialTheme.typography.titleMedium)
                languages.firstOrNull { it.code == selected }?.let {
                    Text(stringResource(it.titleResId) + "  ▾", color = MaterialTheme.colorScheme.onSurface)
                }
            }
            DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                languages.forEach { language ->
                    DropdownMenuItem(
                        text = { Text("${language.flag} ${stringResource(language.titleResId)}") },
                        onClick = {
                            expanded = false
                            onSelect(language.code)
                        }
                    )
                }
            }
        }
    }
}

@Composable
private fun DiagnosticsSection(state: AulaUiState, onQueryBattery: () -> Unit, onSyncTime: () -> Unit) {
    SectionCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(Icons.Outlined.Usb, null, Modifier.size(40.dp))
            SectionTitle(R.string.device_diagnostics, R.string.endpoint_description)
        }
        HorizontalDivider()
        if (state.endpoints.isEmpty()) {
            Text(stringResource(R.string.no_endpoints), color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            state.endpoints.forEach { endpoint ->
                Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
                    Text(endpoint.role, style = MaterialTheme.typography.titleMedium)
                    Text(endpoint.product, style = MaterialTheme.typography.bodySmall)
                    Text(endpoint.summary, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(AulaSpacing.inline)) {
            AulaButton(stringResource(R.string.battery), onQueryBattery, Modifier.weight(1f).fillMaxHeight(), enabled = !state.isWorking)
            AulaButton(stringResource(R.string.sync_time), onSyncTime, Modifier.weight(1f).fillMaxHeight(), enabled = !state.isWorking)
        }
    }
}

@Composable
private fun ResetSection(state: AulaUiState, onReset: () -> Unit) {
    SectionCard(spacing = AulaSpacing.inline) {
        SectionTitle(R.string.danger_zone, R.string.reset_description)
        AulaButton(stringResource(R.string.factory_reset), onReset, enabled = !state.isWorking, action = AulaAction.DESTRUCTIVE)
    }
}

@Composable
private fun ActivityLogSection(state: AulaUiState) {
    SectionCard(spacing = AulaSpacing.inline) {
        if (state.logs.isEmpty()) {
            Text(stringResource(R.string.no_logs), color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            state.logs.forEach { line ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(Modifier.size(7.dp).background(MaterialTheme.colorScheme.primary, androidx.compose.foundation.shape.CircleShape))
                    Text(line, modifier = Modifier.padding(vertical = 10.dp), style = MaterialTheme.typography.bodyLarge)
                }
                HorizontalDivider()
            }
        }
    }
}

@Composable
private fun CopyLogButton(state: AulaUiState) {
    val context = androidx.compose.ui.platform.LocalContext.current
    AulaButton(stringResource(android.R.string.copy), {
        val clipboard = context.getSystemService(android.content.ClipboardManager::class.java)
        clipboard?.setPrimaryClip(android.content.ClipData.newPlainText(
            context.getString(R.string.activity_log), state.logs.joinToString("\n")
        ))
    }, Modifier.fillMaxWidth(), enabled = state.logs.isNotEmpty(), action = AulaAction.PRIMARY)
}

@Composable
internal fun SectionCard(
    spacing: Dp = AulaSpacing.control,
    content: @Composable ColumnScope.() -> Unit
) {
    Column(Modifier.fillMaxWidth()) {
        HorizontalDivider()
        Column(
            Modifier.padding(vertical = AulaSpacing.inline),
            verticalArrangement = Arrangement.spacedBy(spacing),
            content = content
        )
    }
}

@Composable
private fun SectionTitle(@StringRes title: Int, @StringRes description: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(AulaSpacing.compact)) {
        Text(stringResource(title), style = MaterialTheme.typography.titleLarge)
        Text(stringResource(description), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun NumberField(@StringRes label: Int, value: Int, onValueChanged: (Int) -> Unit, range: IntRange, modifier: Modifier = Modifier) {
    OutlinedTextField(value = value.toString(), onValueChange = { it.toIntOrNull()?.coerceIn(range)?.let(onValueChanged) }, label = { Text(stringResource(label)) }, singleLine = true, modifier = modifier)
}

@Composable
private fun fitModeLabel(mode: ScreenFitMode): String = stringResource(
    when (mode) {
        ScreenFitMode.CONTAIN -> R.string.fit_contain
        ScreenFitMode.COVER -> R.string.fit_cover
        ScreenFitMode.STRETCH -> R.string.fit_stretch
    }
)

@Composable
private fun ResetDialog(onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text(stringResource(R.string.reset_title)) }, text = { Text(stringResource(R.string.reset_message)) }, dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }, confirmButton = { TextButton(onClick = onConfirm) { Text(stringResource(R.string.confirm_reset), color = MaterialTheme.colorScheme.error) } })
}
