import SwiftUI

struct TrayMenu: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: AppViewModel
    @ObservedObject var profiles: LightingProfileStore
    var openMainWindow: @MainActor (OpenWindowAction) -> Void

    var body: some View {
        Button(L10n.text("Open Aula")) { openMainWindow(openWindow) }
        Divider()
        if model.isWiredControlPresent { Text("USB-C") }
        if let battery = model.displayedBatteryLabel { Text(battery) }
        if !model.isWiredControlPresent && !model.isDonglePresent && !model.bluetoothBattery.connected {
            Text(L10n.text("Not connected"))
        }
        Divider()
        Menu(L10n.text("Brightness")) {
            ForEach(1...5, id: \.self) { level in
                Button {
                    model.setTrayBrightness(level)
                } label: {
                    if level == model.trayBrightness {
                        Label(String(level), systemImage: "checkmark")
                    } else {
                        Text(String(level))
                    }
                }
            }
        }
        .disabled(!model.canAdjustTrayLighting || model.isTrayLightingOff)
        Button(L10n.text(model.isTrayLightingOff ? "Turn Lighting On" : "Turn Lighting Off")) {
            model.toggleTrayLighting()
        }
        .disabled(!model.canAdjustTrayLighting)
        Menu(L10n.text("Apply profile now")) {
            ForEach(profiles.profiles) { profile in
                Button(profile.name) {
                    model.applyTrayLighting(profile.settings) {
                        profiles.selectedID = profile.id
                    }
                }
            }
        }
        .disabled(!model.canAdjustTrayLighting || profiles.profiles.isEmpty)
        if let error = model.trayLightingError { Text(error) }
        if let mode = model.reactiveMode {
            Divider()
            Text(L10n.format("Reactive: %@", mode.title))
            Button(L10n.text("Stop Reactive Lighting")) { Task { await model.stopReactiveLighting() } }
        }
        Divider()
        Button(L10n.text("Quit")) { NSApp.terminate(nil) }
    }
}
