import SwiftUI

/// The first page: is the keyboard connected, how much battery is left, and
/// shortcuts to the things people do most.
struct HomeView: View {
    @EnvironmentObject private var model: AppViewModel
    @Binding var selection: SidebarPage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryCard
                if model.bluetoothBattery.connected && !model.canConnectKeyboardConfiguration {
                    Text(L10n.text("Bluetooth only reports battery. Use USB-C or switch to 2.4G to edit the keyboard.")).foregroundStyle(.secondary)
                }
                ProfileSwitcherRow()
                quickActions
            }
            .pageColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(SidebarPage.home.title)
    }

    private var summaryCard: some View {
        StageBackdrop {
            VStack(spacing: 16) {
                KeyboardStageView(settings: model.lastAppliedLighting ?? model.lightingSettings)
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Aula F75 Max")
                            .font(.title2.weight(.semibold))
                        ConnectionRow(
                            isConnected: model.isWiredDevicePresent,
                            connectedText: L10n.text("USB cable connected"),
                            disconnectedText: L10n.text("USB cable not connected")
                        )
                        if model.bluetoothBattery.connected {
                            ConnectionRow(isConnected: true, connectedText: L10n.text("Bluetooth connected"),
                                          disconnectedText: L10n.text("Not connected"))
                        } else {
                            ConnectionRow(
                                isConnected: model.isDonglePresent,
                                connectedText: L10n.text("2.4G receiver connected"),
                                disconnectedText: L10n.text("2.4G receiver not connected")
                            )
                        }
                    }

                    Spacer(minLength: 12)

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(model.displayedBatteryText)
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(model.batteryStatusColor)
                        if model.bluetoothBattery.connected || model.isDonglePresent {
                            Text(model.bluetoothBattery.connected ? "Bluetooth" : "2.4G").font(.caption)
                        }
                        Button {
                            model.queryBattery()
                        } label: {
                            Label(L10n.text("Refresh battery"), systemImage: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .disabled(model.isWorking || (!model.isDonglePresent && !model.bluetoothBattery.connected))
                    }
                }
            }
        }
    }

    private var quickActions: some View {
        HStack(alignment: .top, spacing: 12) {
            QuickActionTile(
                title: L10n.text("Screen clock"),
                caption: model.isWiredDevicePresent
                    ? L10n.text("Set the keyboard clock to this Mac's time")
                    : L10n.text("Needs the USB cable"),
                systemImage: "clock.arrow.circlepath"
            ) {
                Button(L10n.text("Sync Clock")) {
                    model.syncTime()
                }
                .disabled(model.isWorking || !model.isWiredDevicePresent)
            }

            QuickActionTile(
                title: SidebarPage.lighting.title,
                caption: L10n.text("Effects, colour and brightness"),
                systemImage: SidebarPage.lighting.systemImage
            ) {
                Button(L10n.text("Open Lighting")) {
                    selection = .lighting
                }
            }

            QuickActionTile(
                title: L10n.text("Screen image"),
                caption: L10n.text("Show a picture or GIF on the keyboard display"),
                systemImage: "photo"
            ) {
                Button(L10n.text("Open Screen")) {
                    selection = .screen
                }
            }
        }
    }
}

/// A coloured dot and a sentence saying whether one connection is up.
private struct ConnectionRow: View {
    let isConnected: Bool
    let connectedText: String
    let disconnectedText: String

    var body: some View {
        Label {
            Text(isConnected ? connectedText : disconnectedText)
                .foregroundStyle(.secondary)
        } icon: {
            Circle()
                .fill(isConnected ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
        }
        .font(.callout)
    }
}

/// One equal-width tile on the Home page: icon, title, caption, one button.
private struct QuickActionTile<Action: View>: View {
    let title: String
    let caption: String
    let systemImage: String
    @ViewBuilder let action: Action

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.headline)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                action
            }
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .padding(6)
        }
    }
}
