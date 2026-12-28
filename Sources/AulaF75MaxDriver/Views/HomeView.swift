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
                DisclosureGroup(L10n.text("Connections")) {
                    quickActions.padding(.top, 8)
                }
            }
            .pageColumn()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                Divider()
                HStack(spacing: 18) {
                    ProfileSwitcherRow()
                    Slider(value: Binding(get: { Double(model.rgbBrightness) },
                                          set: { model.rgbBrightness = Int($0) }), in: 1...5, step: 1) {
                        Text(L10n.text("Brightness"))
                    }
                    Button { selection = .lighting } label: {
                        Label(L10n.text("Open Lighting"), systemImage: "arrow.right")
                    }
                    .buttonStyle(IndustrialActionStyle())
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 18)
            .background(AulaPalette.canvas)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(SidebarPage.home.title)
    }

    private static let idleLighting = LightingSettings(
        mode: 7, brightness: 2, speed: 2, direction: 0, colorful: false, red: 255, green: 255, blue: 255
    )

    private var summaryCard: some View {
        StageBackdrop {
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: -8) {
                        Text("F75").font(.system(size: 66, weight: .bold))
                        Text("Max").font(.system(size: 45, weight: .medium))
                    }
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    KeyboardStageView(settings: model.lastAppliedLighting ?? Self.idleLighting)
                        .frame(maxWidth: .infinity, maxHeight: 420)
                        .padding(.top, 38)
                }
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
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
        ResponsiveColumns(breakpoint: 630, spacing: 12) {
            QuickActionTile(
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
    let caption: String
    let systemImage: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            action
                .help(caption)
                .accessibilityHint(Text(caption))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
