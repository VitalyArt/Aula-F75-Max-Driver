import AppKit
import AulaCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    struct AppLanguage: Identifiable, Hashable {
        let code: String
        let flag: String
        let name: String

        var id: String { code }
    }

    private enum DeviceRefreshReason {
        case initial
        case hidEvent
        case manual
        case operationFinished
    }

    private struct DeviceEndpointSnapshot: Equatable {
        let wiredCount: Int
        let dongleCount: Int
    }

    @Published var endpoints: [HIDEndpointInfo] = []
    @Published var wirelessEndpoints: [HIDEndpointInfo] = []
    @Published var operationResult: String?
    @Published var logLines: [String] = []
    @Published var isWorking = false
    @Published var selectedFile: URL? {
        didSet {
            photoCrop = nil
            refreshScreenPreview()
        }
    }
    @Published private(set) var photoCrop: PhotoCrop?
    @Published var slot = 1
    @Published var fitMode: ScreenFitMode = .contain {
        didSet { refreshScreenPreview() }
    }
    /// The selected image exactly as the keyboard screen will show it.
    @Published private(set) var screenPreviewFrames: [ScreenPreviewFrame] = []
    @Published private(set) var isPreparingScreenPreview = false
    private var screenPreviewTask: Task<Void, Never>?
    @Published var progress = DisplayUploadProgress(sentChunks: 0, totalChunks: 0)
    private let dongleBatteryPublisher = DongleBatteryPublisher()
    @Published private(set) var batteryPercent: Int? {
        didSet { dongleBatteryPublisher?.publish(isDonglePresent ? batteryPercent : nil) }
    }
    @Published private(set) var bluetoothBattery = BluetoothKeyboardBattery()
    @Published var rgbMode = 11
    @Published var rgbBrightness = 5
    @Published var rgbSpeed = 3
    @Published var rgbDirection = 0
    @Published var rgbColor = Color.blue
    @Published var rgbColorful = true
    /// The lighting last sent successfully in this session, or nil if none
    /// was sent yet. Drives the "not applied" badge and the Revert button.
    @Published private(set) var lastAppliedLighting: LightingSettings?
    /// The lighting controls' values when the app started, so "has the user
    /// edited anything yet?" can be answered before anything is applied.
    private(set) var launchLighting: LightingSettings?
    @Published var keyResponseLevel = 1
    @Published var sleepTime = 1
    @Published private(set) var lastGameLock: Bool?
    var gameModeEnabled: Bool { lastGameLock == true }
    @Published var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    @Published var selectedLanguageCode: String
    @Published var isInputMonitoring = false
    @Published var keymapTestPageIndex = 8
    @Published var keymapTestByteOffset = 0
    @Published var keymapTestLength = 32
    @Published var keymapTestValue = 0xcd
    @Published private(set) var keymapProfile: KeymapProfile
    @Published private(set) var keymapStatus: String?
    @Published private(set) var macros: [KeyboardMacro] = []
    @Published private(set) var perKeyColors: [String: UInt32] = [:]
    @Published private(set) var lightingTransferStatus: String?
    @Published private(set) var trayLightingError: String?
    @Published private(set) var reactiveMode: ReactiveLightingMode?
    @Published var musicEffect = MusicLightingEffect.hybridBeatWave
    @Published private(set) var musicHasSignal = false
    private var reactiveTask: Task<Void, Never>?
    private var reactiveSessionID: UUID?
    private var reactiveUsesReceiver = false
    @Published private(set) var lastPerKeyBrightness: Int?
    private var lightingBeforeOff: (settings: LightingSettings, perKey: Bool)?

    private static let macroLibraryKey = "keymap.f75max.macros"
    private static let perKeyColorsKey = "lighting.f75max.perKeyColors"

    private static let keymapProfileKey = "keymap.f75max.localProfile"
    private let batteryRefreshIntervalNanoseconds: UInt64 = 300_000_000_000
    private let batteryNotificationService = BatteryNotificationService.shared
    private var deviceMonitor: HIDDeviceMonitor?
    private var inputMonitor: HIDInputMonitor?
    private var batteryRefreshTask: Task<Void, Never>?
    private var bluetoothBatteryTask: Task<Void, Never>?
    private var bluetoothMonitor: BluetoothBatteryMonitor?
    private var bluetoothGATT = BluetoothKeyboardBattery()
    private var bluetoothHID = BluetoothKeyboardBattery()
    private var lastEndpointSnapshot: DeviceEndpointSnapshot?

    let availableLanguages: [AppLanguage] = [
        AppLanguage(code: "system", flag: "🌐", name: "System default"),
        AppLanguage(code: "en", flag: "🇺🇸", name: "English"),
        AppLanguage(code: "ru", flag: "🇷🇺", name: "Русский"),
        AppLanguage(code: "es", flag: "🇪🇸", name: "Español"),
        AppLanguage(code: "uz", flag: "🇺🇿", name: "O'zbekcha"),
        AppLanguage(code: "kk", flag: "🇰🇿", name: "Қазақша"),
        AppLanguage(code: "pt", flag: "🇵🇹", name: "Português"),
        AppLanguage(code: "zh-Hans", flag: "🇨🇳", name: "简体中文")
    ]

    var sortedAvailableLanguages: [AppLanguage] {
        availableLanguages.sorted { lhs, rhs in
            if lhs.code == "system" { return true }
            if rhs.code == "system" { return false }
            return lhs.code < rhs.code
        }
    }

    init() {
        keymapProfile = UserDefaults.standard.data(forKey: Self.keymapProfileKey)
            .flatMap { try? JSONDecoder().decode(KeymapProfile.self, from: $0) } ?? KeymapProfile()
        macros = UserDefaults.standard.data(forKey: Self.macroLibraryKey)
            .flatMap { try? JSONDecoder().decode([KeyboardMacro].self, from: $0) } ?? []
        perKeyColors = UserDefaults.standard.data(forKey: Self.perKeyColorsKey)
            .flatMap { try? JSONDecoder().decode([String: UInt32].self, from: $0) } ?? [:]
        let storedCode = UserDefaults.standard.string(forKey: "app.language.code") ?? "system"
        selectedLanguageCode = L10n.configure(languageCode: storedCode)
        launchLighting = lightingSettings
    }

    var isWiredDevicePresent: Bool {
        !endpoints.isEmpty
    }

    var isDonglePresent: Bool {
        !bluetoothBattery.connected && wirelessEndpoints.contains {
            $0.transport == "USB" && $0.usagePage == AulaConstants.wirelessRawUsagePage
        }
    }

    var connectionSummary: String {
        var connections: [String] = []
        if isWiredDevicePresent { connections.append("USB-C") }
        if isDonglePresent { connections.append("2.4G") }
        if bluetoothBattery.connected { connections.append("Bluetooth") }
        return connections.isEmpty ? L10n.text("Not connected") : connections.joined(separator: " · ")
    }

    var displayedBatteryPercent: Int? {
        bluetoothBattery.connected ? bluetoothBattery.percent : batteryPercent
    }

    var displayedBatteryText: String {
        displayedBatteryPercent.map { "\($0)%" } ?? "--"
    }

    var displayedBatteryConnection: String? {
        if bluetoothBattery.connected { return "Bluetooth" }
        return isDonglePresent ? "2.4G" : nil
    }

    var displayedBatteryLabel: String? {
        displayedBatteryConnection.map { L10n.format("%@: %@", $0, displayedBatteryText) }
    }

    var selectedLanguageName: String {
        if selectedLanguageCode == "system" {
            return L10n.text("System default")
        }
        return availableLanguages.first { $0.code == selectedLanguageCode }?.name ?? L10n.text("System default")
    }

    var selectedLanguageFlag: String {
        availableLanguages.first { $0.code == selectedLanguageCode }?.flag ?? "🌐"
    }

    var batteryStatusColor: Color {
        guard let percent = displayedBatteryPercent else {
            return (isDonglePresent || bluetoothBattery.connected) ? .orange : .secondary
        }
        if percent <= 20 {
            return .red
        }
        if percent <= 50 {
            return .orange
        }
        return .green
    }

    var isWiredControlPresent: Bool {
        endpoints.contains { $0.usagePage == AulaConstants.wiredCommandUsagePage }
    }

    var isKeymapDevicePresent: Bool {
        endpoints.filter {
            $0.usagePage == AulaConstants.wiredCommandUsagePage && $0.usage == 1
                && $0.transport == "USB" && F75MaxKeymap.matchesProduct($0.product)
        }.count == 1
    }

    var canConnectKeyboardConfiguration: Bool {
        isKeymapDevicePresent || hasWirelessConfigurationReceiver
    }

    private var hasWirelessConfigurationReceiver: Bool {
        isDonglePresent && wirelessEndpoints.filter {
            $0.usagePage == AulaConstants.wirelessRawUsagePage && $0.maxOutputReportSize == 32
        }.count == 1
    }

    func canStartReactiveLighting(_ mode: ReactiveLightingMode) -> Bool {
        if mode == .cpu { return canConnectKeyboardConfiguration }
        if #available(macOS 14.2, *) { return isKeymapDevicePresent }
        return false
    }

    var selectedFileName: String {
        selectedFile?.lastPathComponent ?? "No file selected"
    }

    func startMonitoring() {
        guard deviceMonitor == nil else { return }
        batteryNotificationService.requestAuthorization()
        bluetoothHID = BluetoothKeyboardBattery.read()
        updateBluetoothBattery()
        refreshDeviceState(reason: .initial)

        let monitor = HIDDeviceMonitor()
        monitor.onDevicesChanged = { [weak self] in
            self?.refreshBluetooth(hid: BluetoothKeyboardBattery.read())
            self?.refreshDeviceState(reason: .hidEvent)
        }
        monitor.start()
        deviceMonitor = monitor
        let bluetooth = BluetoothBatteryMonitor()
        bluetooth.onChange = { [weak self] battery in
            self?.bluetoothGATT = battery
            self?.updateBluetoothBattery()
        }
        bluetoothMonitor = bluetooth
        bluetooth.start()
        bluetoothBatteryTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let battery = BluetoothKeyboardBattery.read()
                guard !Task.isCancelled, self != nil else { return }
                await self?.refreshBluetooth(hid: battery)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stopMonitoring() {
        batteryPercent = nil
        deviceMonitor?.stop()
        deviceMonitor = nil
        inputMonitor?.stop()
        inputMonitor = nil
        isInputMonitoring = false
        stopBatteryRefreshTimer()
        bluetoothBatteryTask?.cancel()
        bluetoothBatteryTask = nil
        bluetoothMonitor?.stop()
        bluetoothMonitor = nil
    }

    private func refreshBluetooth(hid: BluetoothKeyboardBattery) {
        bluetoothHID = hid
        bluetoothMonitor?.refresh()
        updateBluetoothBattery()
    }

    private func updateBluetoothBattery() {
        let update = BluetoothKeyboardBattery(connected: bluetoothHID.connected || bluetoothGATT.connected,
                                              percent: bluetoothGATT.percent ?? bluetoothHID.percent)
        guard bluetoothBattery != update else { return }
        let connectionChanged = bluetoothBattery.connected != update.connected
        bluetoothBattery = update
        guard connectionChanged else { return }
        batteryPercent = nil
        if update.connected {
            stopBatteryRefreshTimer()
            if reactiveUsesReceiver { reactiveTask?.cancel() }
        } else if isDonglePresent {
            startBatteryRefreshTimer()
            requestBattery(logActivity: false)
        }
    }

    func toggleInputMonitoring() {
        if isInputMonitoring {
            inputMonitor?.stop()
            inputMonitor = nil
            isInputMonitoring = false
            appendLog(L10n.text("Input monitor stopped."))
            return
        }

        let monitor = HIDInputMonitor()
        monitor.onReport = { [weak self] report in
            guard let self, self.isInputMonitoring else { return }
            self.appendLog(self.formatInputReport(report))
        }
        monitor.onOpenFailure = { [weak self] label, result in
            self?.appendLog(L10n.format("Input monitor: failed to open %@ (IOReturn 0x%08x).", L10n.text(label), UInt32(bitPattern: result)))
        }

        let (opened, total) = monitor.start()
        inputMonitor = monitor
        isInputMonitoring = true
        appendLog(L10n.format("Input monitor started: %d/%d interface(s) opened. Press keys or the knob to see raw reports below.", opened, total))
    }

    func setLanguage(_ languageCode: String) {
        guard selectedLanguageCode != languageCode else { return }
        selectedLanguageCode = L10n.configure(languageCode: languageCode)
    }

    func manualRefresh() {
        refreshDeviceState(reason: .manual)
    }

    func refresh() {
        manualRefresh()
    }

    /// Image types the keyboard screen upload accepts.
    static let screenImageTypes: [UTType] = [
        .png,
        .jpeg,
        .gif,
        .bmp,
        .tiff,
        UTType(filenameExtension: "webp") ?? .image
    ]

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.screenImageTypes

        if panel.runModal() == .OK {
            selectedFile = panel.url
            appendLog(L10n.format("Selected %@.", panel.url?.lastPathComponent ?? L10n.text("image")))
        }
    }

    /// Selects an image dropped onto the Screen page, if it is a supported type.
    func selectImage(at url: URL) {
        let type = UTType(filenameExtension: url.pathExtension)
        guard let type, Self.screenImageTypes.contains(where: { type.conforms(to: $0) }) else {
            appendLog(L10n.format("%@ is not a supported image.", url.lastPathComponent))
            return
        }
        selectedFile = url
        appendLog(L10n.format("Selected %@.", url.lastPathComponent))
    }

    func setPhotoCrop(_ crop: PhotoCrop?) {
        photoCrop = crop
        refreshScreenPreview()
    }

    /// Re-encodes the selected image with the current fit mode, off the main
    /// thread, and decodes it back so the preview matches the upload exactly.
    func refreshScreenPreview() {
        screenPreviewTask?.cancel()
        guard let url = selectedFile else {
            screenPreviewFrames = []
            isPreparingScreenPreview = false
            return
        }

        let fit = fitMode
        let crop = photoCrop
        isPreparingScreenPreview = true
        screenPreviewTask = Task { @MainActor [weak self] in
            let frames = await Task.detached(priority: .userInitiated) {
                do {
                    let stream = try DisplayEncoder.encodeImage(at: url, fitMode: fit, crop: crop)
                    return ScreenPreviewDecoder.frames(from: stream)
                } catch {
                    return [ScreenPreviewFrame]()
                }
            }.value
            // A newer preview may have cancelled this task while encoding.
            guard !Task.isCancelled else { return }
            self?.screenPreviewFrames = frames
            self?.isPreparingScreenPreview = false
        }
    }

    func syncTime() {
        runTask(startMessage: L10n.text("Syncing keyboard clock...")) {
            let device = try AulaDevice.connect()
            try device.syncTime()
            return L10n.text("Keyboard clock synced.")
        }
    }

    func dumpKeymap() {
        runTask(startMessage: L10n.text("Reading keymap pages (read-only, no write)...")) {
            let device = try AulaDevice.connect()
            let pages = try device.inspectKeymapPages()
            let lines = pages.enumerated().map { index, page in
                "  page \(index): \(page.map { String(format: "%02x", $0) }.joined(separator: " "))"
            }
            return L10n.format("Keymap dump (%d pages):\n%@", pages.count, lines.joined(separator: "\n"))
        }
    }

    func setKeymapAction(_ action: KeymapAction?, for keyID: String, in layer: KeymapLayer) {
        var profile = keymapProfile
        profile[layer][keyID] = action
        do {
            let data = try JSONEncoder().encode(profile)
            UserDefaults.standard.set(data, forKey: Self.keymapProfileKey)
            keymapProfile = profile
            keymapStatus = nil
        } catch {
            keymapStatus = L10n.format("Could not save the local keymap: %@", error.localizedDescription)
        }
    }

    func saveMacro(_ macro: KeyboardMacro) -> Bool {
        var library = macros
        if let index = library.firstIndex(where: { $0.id == macro.id }) {
            library[index] = macro
        } else {
            library.append(macro)
        }
        do {
            _ = try F75MaxMacros.payload(for: library)
            UserDefaults.standard.set(try JSONEncoder().encode(library), forKey: Self.macroLibraryKey)
            macros = library
            return true
        } catch {
            keymapStatus = error.localizedDescription
            return false
        }
    }

    func hasMacroAssignments(_ layer: KeymapLayer) -> Bool {
        keymapProfile[layer].values.contains { if case .macro = $0 { true } else { false } }
    }

    func applyKeymap(layer: KeymapLayer) {
        guard canConnectKeyboardConfiguration, !isWorking else { return }
        let useCable = isKeymapDevicePresent
        let macroLibrary = hasMacroAssignments(layer) ? macros : nil
        let transaction: KeymapTransaction
        do {
            let slots = Dictionary(uniqueKeysWithValues: macros.prefix(F75MaxMacros.slotCount).enumerated()
                .map { ($0.element.id, UInt8($0.offset)) })
            transaction = try F75MaxKeymap.transaction(for: layer, assignments: keymapProfile[layer], macroSlots: slots)
        } catch {
            keymapStatus = L10n.format("Could not prepare the keymap: %@", error.localizedDescription)
            return
        }

        keymapStatus = nil
        let layerName = layer.displayName
        runTask(startMessage: L10n.format("Sending %@ keymap…", layerName), onCompletion: { success in
            self.operationResult = nil
            self.keymapStatus = success
                ? L10n.format("%@ keymap sent. Test the changed keys.", layerName)
                : L10n.format("The %@ layer on the keyboard is unverified. Your local profile is saved. Reconnect the keyboard and apply it again.", layerName)
        }) {
            if useCable {
                let payload = try macroLibrary.map { try F75MaxMacros.payload(for: $0) }
                let device = try AulaDevice.connectForKeymap()
                if let payload { try device.uploadMacros(payload) }
                try device.applyKeymap(transaction)
            } else {
                try WirelessAulaDevice.connectForConfiguration().applyKeymap(transaction, macros: macroLibrary)
            }
            return L10n.format("%@ keymap sent. Test the changed keys.", layerName)
        }
    }

    func testKeymapByteWrite() {
        let pageIndex = keymapTestPageIndex
        let byteOffset = keymapTestByteOffset
        let length = max(1, keymapTestLength)
        let end = min(byteOffset + length, AulaConstants.commandLength)
        let value = UInt8(clamping: keymapTestValue)

        runTask(startMessage: L10n.format("Writing keymap page %d bytes %d-%d = 0x%02x (rest of all 9 pages zero)...", pageIndex, byteOffset, end - 1, value)) {
            var pages = (0..<9).map { _ in [UInt8](repeating: 0, count: AulaConstants.commandLength) }
            for i in byteOffset..<end {
                pages[pageIndex][i] = value
            }

            let device = try AulaDevice.connect()
            try device.writeKeymapPages(pages)
            return L10n.format("Wrote page %d bytes %d-%d = 0x%02x. Click the knob now and check the log above.", pageIndex, byteOffset, end - 1, value)
        }
    }

    func uploadSelectedImage() {
        guard let selectedFile else {
            appendLog(L10n.text("Select an image or GIF first."))
            return
        }

        let targetSlot = slot
        let targetFit = fitMode
        let crop = photoCrop
        progress = DisplayUploadProgress(sentChunks: 0, totalChunks: 0)

        runTask(startMessage: L10n.format("Encoding %@...", selectedFile.lastPathComponent)) {
            let encoded = try DisplayEncoder.encodeImage(at: selectedFile, fitMode: targetFit, crop: crop)
            await MainActor.run {
                self.appendLog(L10n.format("Encoded %d frame(s), %d chunk(s).", encoded.frameCount, encoded.chunkCount))
                self.progress = DisplayUploadProgress(sentChunks: 0, totalChunks: encoded.chunkCount)
            }

            let device = try AulaDevice.connect()
            try device.uploadDisplayStream(encoded.data, slot: targetSlot) { progress in
                Task { @MainActor in
                    self.progress = progress
                }
            }
            return L10n.format("Uploaded %d frame(s) to slot %d.", encoded.frameCount, targetSlot)
        }
    }

    func factoryReset() {
        let target: UInt64
        do { target = try AulaDevice.resetTarget() }
        catch { appendLog(error.localizedDescription); return }
        let alert = NSAlert()
        alert.messageText = L10n.text("Factory reset Aula F75 Max?")
        alert.informativeText = L10n.text("This clears display slots and resets keyboard configuration blocks used by the current CLI implementation.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.text("Reset"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            appendLog(L10n.text("Factory reset cancelled."))
            return
        }

        runTask(startMessage: L10n.text("Starting factory reset..."), onCompletion: { success in
            if success {
                self.lastGameLock = nil
                self.lastAppliedLighting = nil
                self.lastPerKeyBrightness = nil
                self.lightingBeforeOff = nil
            }
        }) {
            let device = try AulaDevice.connectForReset(expected: target)
            try device.factoryReset { message in
                Task { @MainActor in
                    self.appendLog(message)
                }
            }
            return L10n.text("Factory reset complete.")
        }
    }

    func queryBattery() {
        if bluetoothBattery.connected {
            bluetoothMonitor?.refresh(force: true)
        } else {
            requestBattery(logActivity: true)
        }
    }

    /// The lighting controls' current values as one comparable value.
    var lightingSettings: LightingSettings {
        let packed = rgbColor.rgbInteger
        return LightingSettings(
            mode: rgbMode,
            brightness: rgbBrightness,
            speed: rgbSpeed,
            direction: rgbDirection,
            colorful: rgbColorful,
            red: (packed >> 16) & 0xff,
            green: (packed >> 8) & 0xff,
            blue: packed & 0xff
        )
    }

    /// True when the controls differ from what was last sent to the keyboard.
    var hasUnappliedLighting: Bool {
        lastPerKeyBrightness != nil || lastAppliedLighting != lightingSettings
    }

    /// Puts saved lighting values (a profile, or Revert) into the controls.
    /// Sends nothing; call `applyRGB()` for that.
    func loadLighting(_ settings: LightingSettings) {
        rgbMode = settings.mode
        rgbBrightness = settings.brightness
        rgbSpeed = settings.speed
        rgbDirection = settings.direction
        rgbColorful = settings.colorful
        rgbColor = Color(
            .sRGB,
            red: Double(settings.red) / 255,
            green: Double(settings.green) / 255,
            blue: Double(settings.blue) / 255
        )
    }

    func applyRGB() {
        applyRGB(lightingSettings)
    }

    private func applyRGB(
        _ applied: LightingSettings,
        perKey: Bool = false,
        onCompletion: (@MainActor @Sendable (Bool) -> Void)? = nil
    ) {
        guard canConnectKeyboardConfiguration else { return }
        let useCable = isKeymapDevicePresent
        let mode = applied.mode
        let brightness = applied.brightness
        let speed = applied.speed
        let direction = applied.direction
        let colorful = applied.colorful
        let color = applied.rgbInteger

        runTask(startMessage: L10n.text("Applying RGB lighting..."), onCompletion: onCompletion) {
            if perKey && useCable {
                try AulaDevice.connectForKeymap().restorePerKeyLighting(brightness: brightness)
            } else if perKey {
                try WirelessAulaDevice.connectForConfiguration().restorePerKeyLighting(brightness: brightness)
            } else if useCable {
                try AulaDevice.connectForKeymap().restoreLighting(applied)
            } else {
                try WirelessAulaDevice.connectForConfiguration().applyRGB(
                    mode: mode,
                    brightness: brightness,
                    speed: speed,
                    direction: direction,
                    colorful: colorful,
                    color: color
                )
            }
            await MainActor.run {
                if !perKey { self.lastAppliedLighting = applied }
                self.lastPerKeyBrightness = perKey ? brightness : nil
            }
            if perKey { return L10n.text("Per-key lighting sent.") }
            let colorText = colorful ? L10n.text("Colorful") : String(format: "#%06X", color)
            return L10n.format(
                "RGB set: %@ B%d S%d %@ %@.",
                WirelessAulaLabels.rgbModeTitle(mode),
                brightness,
                speed,
                WirelessAulaLabels.directionTitle(direction),
                colorText
            )
        }
    }

    var canAdjustTrayLighting: Bool {
        canConnectKeyboardConfiguration && !isWorking && reactiveMode == nil
    }

    // Never use unsent editor values as the base of a hardware command.
    private var quickLighting: LightingSettings {
        lastAppliedLighting ?? launchLighting ?? lightingSettings
    }

    var trayBrightness: Int {
        lastPerKeyBrightness ?? quickLighting.brightness
    }

    var isTrayLightingOff: Bool {
        lastPerKeyBrightness == nil && quickLighting.mode == 0
    }

    func setTrayBrightness(_ brightness: Int) {
        var settings = quickLighting
        settings.brightness = brightness
        applyTrayLighting(settings, perKey: lastPerKeyBrightness != nil)
    }

    func toggleTrayLighting() {
        var settings = quickLighting
        if isTrayLightingOff {
            let restore = lightingBeforeOff ?? (launchLighting ?? settings, false)
            applyTrayLighting(restore.settings, perKey: restore.perKey)
        } else {
            settings.brightness = trayBrightness
            let restore = (settings, lastPerKeyBrightness != nil)
            settings.mode = 0
            applyTrayLighting(settings, restoreAfterOff: restore)
        }
    }

    func applyTrayLighting(
        _ settings: LightingSettings, perKey: Bool = false,
        restoreAfterOff: (settings: LightingSettings, perKey: Bool)? = nil,
        onEditorUpdate: (@MainActor @Sendable () -> Void)? = nil
    ) {
        guard canAdjustTrayLighting else { return }
        let baseline = quickLighting
        trayLightingError = nil
        applyRGB(settings, perKey: perKey) { success in
            if success {
                if let restoreAfterOff { self.lightingBeforeOff = restoreAfterOff }
                // Preserve edits made before or during the asynchronous write.
                if self.lightingSettings == baseline {
                    if perKey { self.rgbBrightness = settings.brightness } else { self.loadLighting(settings) }
                    onEditorUpdate?()
                }
            } else {
                self.trayLightingError = L10n.text("Could not apply lighting. See the activity log.")
            }
        }
    }

    func setPerKeyColors(_ color: UInt32, for keys: Set<String>) {
        var colors = perKeyColors
        for key in keys { colors[key] = color }
        perKeyColors = colors
        if let data = try? JSONEncoder().encode(colors) {
            UserDefaults.standard.set(data, forKey: Self.perKeyColorsKey)
        }
    }

    func applyPerKeyColors() {
        guard canConnectKeyboardConfiguration, !isWorking else { return }
        let useCable = isKeymapDevicePresent
        let colors = Dictionary(uniqueKeysWithValues: perKeyColors.compactMap { key, color in
            F75MaxLighting.ledIndex(for: key).map { ($0, color) }
        })
        let brightness = rgbBrightness
        lightingTransferStatus = nil
        runTask(startMessage: L10n.text("Applying per-key lighting…"), onCompletion: { success in
            self.lightingTransferStatus = success ? L10n.text("Per-key lighting sent.") : L10n.text("Could not apply per-key lighting. Reconnect the keyboard and try again.")
            if success { self.lastPerKeyBrightness = brightness }
        }) {
            if useCable {
                try AulaDevice.connectForKeymap().applyPerKeyLighting(colors, brightness: brightness)
            } else {
                try WirelessAulaDevice.connectForConfiguration().applyPerKeyColors(colors, brightness: brightness)
            }
            return L10n.text("Per-key lighting sent.")
        }
    }

    func startReactiveLighting(_ mode: ReactiveLightingMode) {
        guard canStartReactiveLighting(mode), !isWorking, reactiveTask == nil else { return }

        let id = UUID()
        let useReceiver = !isKeymapDevicePresent
        let restore = quickLighting
        let perKeyBrightness = lastPerKeyBrightness
        let brightnessLevel = rgbBrightness
        let brightness = Double(brightnessLevel) / 5
        let effect = musicEffect
        reactiveSessionID = id
        reactiveUsesReceiver = useReceiver
        reactiveMode = mode
        musicHasSignal = false
        lightingTransferStatus = nil
        reactiveTask = Task.detached(priority: .utility) { [weak self] in
            do {
                if useReceiver {
                    var wirelessRestore = restore
                    if let perKeyBrightness {
                        wirelessRestore = LightingSettings(mode: 0x80, brightness: perKeyBrightness, speed: 0,
                                                           direction: 0, colorful: false, red: 0, green: 0, blue: 0)
                    }
                    try Self.runWirelessCPULighting(restore: wirelessRestore, brightness: brightnessLevel)
                } else {
                    let device = try AulaDevice.connectForKeymap()
                    let capture = if #available(macOS 14.2, *), mode == .music {
                        try SystemAudioCapture()
                    } else {
                        nil as SystemAudioCapture?
                    }
                    try Task.checkCancellation()
                    defer {
                        do {
                            if let perKeyBrightness {
                                try device.restorePerKeyLighting(brightness: perKeyBrightness)
                            } else {
                                try device.restoreLighting(restore)
                            }
                        } catch {
                            let message = error.localizedDescription
                            Task { @MainActor [weak self] in self?.appendLog(message) }
                        }
                    }
                    try device.beginLiveLighting()
                    if #available(macOS 14.2, *), let capture {
                        var music = MusicLighting(sampleRate: capture.sampleRate, effect: effect)
                        var hadSignal = false
                        let clock = ContinuousClock()
                        while !Task.isCancelled {
                            let nextFrame = clock.now.advanced(by: .milliseconds(50))
                            let frame = music.frame(from: capture.pcm, at: ProcessInfo.processInfo.systemUptime,
                                                    brightness: brightness)
                            if hadSignal != frame.hasSignal {
                                hadSignal = frame.hasSignal
                                await self?.updateMusicSignal(frame.hasSignal, for: id)
                            }
                            try device.sendLiveFrame(F75MaxLighting.realtimeFrame(colors: frame.colors))
                            try await clock.sleep(until: nextFrame)
                        }
                    } else {
                        var sampler = CPULoadSampler()
                        var lighting = CPULighting()
                        let clock = ContinuousClock()
                        var nextSample = clock.now
                        while !Task.isCancelled {
                            let now = clock.now
                            var load: Double?
                            if now >= nextSample {
                                load = sampler.sample()
                                nextSample = now.advanced(by: .milliseconds(250))
                            }
                            if let color = lighting.nextColor(load: load, at: ProcessInfo.processInfo.systemUptime) {
                                try device.sendLiveFrame(F75MaxLighting.realtimeFrame(color: color))
                            }
                            try await clock.sleep(until: now.advanced(by: .milliseconds(50)))
                        }
                    }
                }
            } catch is CancellationError {
            } catch {
                await self?.reportLightingError(error.localizedDescription, for: id)
            }
            await self?.finishReactiveLighting(id)
        }
    }

    private nonisolated static func runWirelessCPULighting(restore: LightingSettings, brightness: Int) throws {
        var sampler = CPULoadSampler()
        var lighting = WirelessCPULighting()
        try WirelessAulaDevice.connectForConfiguration().runCPULighting(restore: restore, brightness: brightness) {
            while !Task.isCancelled {
                if let load = sampler.sample(),
                   let color = lighting.nextColor(load: load, at: ProcessInfo.processInfo.systemUptime) {
                    return color
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            return nil
        }
    }

    private func updateMusicSignal(_ hasSignal: Bool, for id: UUID) {
        guard reactiveSessionID == id else { return }
        musicHasSignal = hasSignal
    }

    private func reportLightingError(_ message: String, for id: UUID) {
        guard reactiveSessionID == id else { return }
        lightingTransferStatus = message
        appendLog(message)
    }

    private func finishReactiveLighting(_ id: UUID) {
        guard reactiveSessionID == id else { return }
        reactiveTask = nil
        reactiveSessionID = nil
        reactiveUsesReceiver = false
        reactiveMode = nil
        musicHasSignal = false
    }

    func stopReactiveLighting() async {
        let task = reactiveTask
        task?.cancel()
        await task?.value
    }

    func applyPerformance() {
        guard isDonglePresent else { return }
        let level = keyResponseLevel
        let sleep = sleepTime
        runTask(startMessage: L10n.text("Applying performance settings...")) {
            let device = try WirelessAulaDevice.connect()
            try device.applyPerformance(level: level, sleepTime: sleep)
            await MainActor.run { self.lastGameLock = false }
            return L10n.format(
                "Performance set: %@, sleep %@.",
                WirelessAulaLabels.keyResponseTitle(level),
                WirelessAulaLabels.sleepTitle(sleep)
            )
        }
    }

    func restoreCommandKey() {
        guard isDonglePresent else { return }
        let level = keyResponseLevel
        let sleep = sleepTime
        runTask(startMessage: L10n.text("Restoring Command key / clearing lock...")) {
            let device = try WirelessAulaDevice.connect()
            try device.applyPerformance(level: level, sleepTime: sleep)
            await MainActor.run { self.lastGameLock = false }
            return L10n.text("Command key restore sent; Fn layer unlocked.")
        }
    }

    func setGameMode(_ enabled: Bool) {
        guard isDonglePresent else { return }
        let level = keyResponseLevel
        let sleep = sleepTime
        runTask(startMessage: L10n.format("Setting Game Mode %@...", enabled ? L10n.text("On") : L10n.text("Off"))) {
            let device = try WirelessAulaDevice.connect()
            try device.setGameMode(enabled: enabled, level: level, sleepTime: sleep)
            await MainActor.run {
                self.lastGameLock = enabled
            }
            return enabled ? L10n.text("Game Mode enabled.") : L10n.text("Game Mode disabled.")
        }
    }

    func toggleLaunchAtLogin() {
        do {
            let message = try LaunchAtLogin.setEnabled(!launchAtLoginEnabled)
            launchAtLoginEnabled = LaunchAtLogin.isEnabled
            appendLog(message)
        } catch {
            appendLog(L10n.format("Launch at Login error: %@.", error.localizedDescription))
        }
    }

    private func runTask(
        startMessage: String,
        onCompletion: (@MainActor @Sendable (Bool) -> Void)? = nil,
        operation: @escaping @Sendable () async throws -> String
    ) {
        guard !isWorking else {
            appendLog(L10n.text("Another operation is already running."))
            return
        }

        operationResult = nil
        isWorking = true
        appendLog(startMessage)

        Task.detached(priority: .userInitiated) {
            await self.stopReactiveLighting()
            do {
                let message = try await operation()
                await MainActor.run {
                    self.operationResult = message
                    self.appendLog(message)
                    onCompletion?(true)
                    self.isWorking = false
                    self.refreshDeviceState(reason: .operationFinished)
                }
            } catch {
                await MainActor.run {
                    let message = L10n.format("Error: %@.", error.localizedDescription)
                    self.operationResult = message
                    self.appendLog(message)
                    onCompletion?(false)
                    self.isWorking = false
                    self.refreshDeviceState(reason: .operationFinished)
                }
            }
        }
    }

    private func refreshDeviceState(reason: DeviceRefreshReason) {
        let wasDonglePresent = isDonglePresent
        endpoints = AulaDevice.scanEndpoints()
        wirelessEndpoints = WirelessAulaDevice.scanEndpoints()
        if !isDonglePresent { lastGameLock = nil }
        if !(reactiveUsesReceiver ? hasWirelessConfigurationReceiver : isKeymapDevicePresent) {
            reactiveTask?.cancel()
        }
        launchAtLoginEnabled = LaunchAtLogin.isEnabled

        let snapshot = DeviceEndpointSnapshot(
            wiredCount: endpoints.count,
            dongleCount: wirelessEndpoints.count
        )
        let changed = snapshot != lastEndpointSnapshot
        let dongleAppeared = !wasDonglePresent && isDonglePresent
        let dongleDisappeared = wasDonglePresent && !isDonglePresent

        switch reason {
        case .initial:
            appendLog(L10n.format("Device monitor started. %@.", deviceStateSummary(snapshot)))
        case .manual:
            appendLog(L10n.format("Manual rescan complete. %@.", deviceStateSummary(snapshot)))
        case .hidEvent, .operationFinished:
            if changed {
                appendLog(L10n.format("Device status changed. %@.", deviceStateSummary(snapshot)))
            }
        }

        lastEndpointSnapshot = snapshot

        if dongleDisappeared {
            batteryPercent = nil
            stopBatteryRefreshTimer()
        }

        if isDonglePresent {
            startBatteryRefreshTimer()
            if reason != .operationFinished && (dongleAppeared || batteryPercent == nil) {
                requestBattery(logActivity: false)
            }
        }
    }

    private func deviceStateSummary(_ snapshot: DeviceEndpointSnapshot) -> String {
        let wired = snapshot.wiredCount == 0
            ? L10n.text("wired disconnected")
            : L10n.format("wired %d endpoint(s)", snapshot.wiredCount)
        let dongle = snapshot.dongleCount == 0
            ? L10n.text("2.4G disconnected")
            : L10n.format("2.4G %d endpoint(s)", snapshot.dongleCount)
        return L10n.format("%@, %@.", wired, dongle)
    }

    private func startBatteryRefreshTimer() {
        guard batteryRefreshTask == nil else { return }
        batteryRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self?.batteryRefreshIntervalNanoseconds ?? 300_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.isDonglePresent else {
                    self.stopBatteryRefreshTimer()
                    return
                }
                guard !self.isWorking else { continue }
                self.requestBattery(logActivity: false)
            }
        }
    }

    private func stopBatteryRefreshTimer() {
        batteryRefreshTask?.cancel()
        batteryRefreshTask = nil
    }

    private func requestBattery(logActivity: Bool) {
        guard !isWorking, !reactiveUsesReceiver else {
            if logActivity {
                appendLog(L10n.text("Another operation is already running."))
            }
            return
        }
        guard isDonglePresent else {
            batteryPercent = nil
            if logActivity {
                appendLog(L10n.text("Connect the 2.4G dongle before querying battery."))
            }
            return
        }

        isWorking = true
        if logActivity {
            appendLog(L10n.text("Querying keyboard battery..."))
        }

        Task.detached(priority: logActivity ? .userInitiated : .utility) {
            do {
                let device = try WirelessAulaDevice.connect()
                let percent = try device.queryBattery()
                await MainActor.run {
                    guard self.deviceMonitor != nil, self.isDonglePresent else {
                        self.isWorking = false
                        return
                    }
                    let previousPercent = self.batteryPercent
                    self.batteryPercent = percent
                    self.batteryNotificationService.handleBatteryUpdate(
                        previousPercent: previousPercent,
                        currentPercent: percent
                    )
                    if logActivity {
                        if let percent {
                            self.appendLog(L10n.format("Battery: %d%%.", percent))
                        } else {
                            self.appendLog(L10n.text("Battery query sent, but no percentage report was received."))
                        }
                    } else if let percent, let previousPercent, percent != previousPercent {
                        self.appendLog(L10n.format("Battery changed: %d%%.", percent))
                    }
                    self.isWorking = false
                    self.refreshDeviceState(reason: .operationFinished)
                }
            } catch {
                await MainActor.run {
                    self.batteryPercent = nil
                    if logActivity {
                        self.appendLog(L10n.format("Battery error: %@.", error.localizedDescription))
                    }
                    self.isWorking = false
                    self.refreshDeviceState(reason: .operationFinished)
                }
            }
        }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logLines.append("[\(formatter.string(from: Date()))] \(message)")
        if logLines.count > 200 {
            logLines.removeFirst(logLines.count - 200)
        }
    }

    private func formatInputReport(_ report: HIDInputMonitor.Report) -> String {
        let limit = 32
        var hex = report.bytes.isEmpty
            ? "(empty)"
            : report.bytes.prefix(limit).map { String(format: "%02x", $0) }.joined(separator: " ")
        if report.bytes.count > limit {
            hex += " …(\(report.bytes.count)B)"
        }
        return L10n.format("Input: %@ rid=%d %@", L10n.text(report.deviceLabel), report.reportID, hex)
    }
}

extension Color {
    var rgbInteger: Int {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? .blue
        let red = max(0, min(255, Int((nsColor.redComponent * 255.0).rounded())))
        let green = max(0, min(255, Int((nsColor.greenComponent * 255.0).rounded())))
        let blue = max(0, min(255, Int((nsColor.blueComponent * 255.0).rounded())))
        return (red << 16) | (green << 8) | blue
    }
}
