import AulaCore
import SwiftUI

struct KeymapView: View {
    @EnvironmentObject private var model: AppViewModel
    @State private var layer = KeymapLayer.base
    @State private var keyID = "Q"
    @State private var confirmApply = false

    private var assignment: Binding<KeymapAction?> {
        Binding(
            get: { model.keymapProfile[layer][keyID] },
            set: { model.setKeymapAction($0, for: keyID, in: layer) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.text("Experimental · USB-C · standard ANSI layout"))
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Picker(L10n.text("Layer"), selection: $layer) {
                    ForEach(KeymapLayer.allCases, id: \.self) { layer in
                        Text(layer.displayName).tag(layer)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel(L10n.text("Layer"))

                KeyboardStageView(
                    settings: model.lightingSettings,
                    isAnimating: false,
                    selectedKeyID: keyID,
                    canSelectKey: { F75MaxKeymap.index(for: $0.id) != nil },
                    onSelectKey: { keyID = $0.id }
                )

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(L10n.format("Action for %@", Self.keyName(keyID)), selection: assignment) {
                            Text(L10n.text("Factory action")).tag(nil as KeymapAction?)
                            Section(L10n.text("Keyboard")) {
                                ForEach(Self.keyboardActions) { option in
                                    Text(option.name).tag(Optional(option.action))
                                }
                            }
                            Section(L10n.text("Media")) {
                                ForEach(Self.mediaActions) { option in
                                    Text(option.name).tag(Optional(option.action))
                                }
                            }
                        }

                        HStack {
                            Button(L10n.text("Restore Factory Action")) {
                                assignment.wrappedValue = nil
                            }
                            .disabled(assignment.wrappedValue == nil)
                            Spacer()
                            Button(L10n.text("Apply Layer…")) { confirmApply = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(!model.isKeymapDevicePresent)
                        }
                    }
                }

                Text(L10n.text("The editor shows your local profile. Applying writes the entire selected layer to the keyboard."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !model.isKeymapDevicePresent {
                    Text(L10n.text("Connect exactly one AULA F75 Max by USB-C."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let status = model.keymapStatus {
                    Text(status)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
            .disabled(model.isWorking)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .confirmationDialog(
            L10n.format("Replace the %@ layer on the keyboard?", layer.displayName),
            isPresented: $confirmApply,
            titleVisibility: .visible
        ) {
            Button(L10n.text("Apply Layer"), role: .destructive) {
                model.applyKeymap(layer: layer)
            }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("Confirm that your keyboard matches the preview. Applying the local profile may overwrite assignments made in other apps."))
        }
    }

    private struct ActionOption: Identifiable {
        let name: String
        let action: KeymapAction
        var id: KeymapAction { action }
    }

    private static var keyboardActions: [ActionOption] {
        let physicalKeys = KeyboardLayout.f75Max.keys.compactMap { key -> ActionOption? in
            guard let usage = F75MaxKeymap.usage(for: key.id) else { return nil }
            return ActionOption(name: keyName(key.id), action: .key(usage))
        }
        let extendedKeys = (13...24).map { ActionOption(name: "F\($0)", action: .key(UInt8(0x68 + $0 - 13))) }
        return physicalKeys + extendedKeys + [
            ActionOption(name: "Right Ctrl", action: .key(0xe4)),
            ActionOption(name: "Right Win", action: .key(0xe7)),
        ]
    }

    private static var mediaActions: [ActionOption] {
        [
            ActionOption(name: L10n.text("Play / Pause"), action: .media(0x00cd)),
            ActionOption(name: L10n.text("Next track"), action: .media(0x00b5)),
            ActionOption(name: L10n.text("Previous track"), action: .media(0x00b6)),
            ActionOption(name: L10n.text("Mute"), action: .media(0x00e2)),
            ActionOption(name: L10n.text("Volume up"), action: .media(0x00e9)),
            ActionOption(name: L10n.text("Volume down"), action: .media(0x00ea)),
        ]
    }

    private static func keyName(_ id: String) -> String {
        switch id {
        case "Caps": return "Caps Lock"
        case "Ctrl": return "Left Ctrl"
        case "Win": return "Left Win"
        case "LAlt": return "Left Alt"
        case "RAlt": return "Right Alt"
        case "LShift": return "Left Shift"
        case "RShift": return "Right Shift"
        case "Up": return "↑"
        case "Down": return "↓"
        case "Left": return "←"
        case "Right": return "→"
        default: return id
        }
    }
}

extension KeymapLayer {
    var displayName: String {
        switch self {
        case .base: return L10n.text("Base")
        case .fn: return "Fn"
        }
    }
}
