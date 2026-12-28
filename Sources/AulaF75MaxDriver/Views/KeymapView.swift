import AulaCore
import SwiftUI

struct KeymapView: View {
    @EnvironmentObject private var model: AppViewModel
    @Binding var layer: KeymapLayer
    @Binding var keyID: String
    @State private var confirmApply = false
    @State private var editingMacro: KeyboardMacro?

    private var assignment: Binding<KeymapAction?> {
        Binding(
            get: { model.keymapProfile[layer][keyID] },
            set: { model.setKeymapAction($0, for: keyID, in: layer) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DeviceRequirementNote(.keyboardConfiguration)

                HStack {
                    Text(L10n.text("Standard ANSI layout")).foregroundStyle(.secondary)
                    Spacer()
                    Picker(L10n.text("Layer"), selection: $layer) {
                        ForEach(KeymapLayer.allCases, id: \.self) { layer in
                            Text(layer.displayName).tag(layer)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 230)
                    .accessibilityLabel(L10n.text("Layer"))
                }

                VStack(spacing: 12) {
                    KeyboardStageView(
                        settings: LightingSettings(mode: 0, brightness: 1, speed: 1, direction: 0, colorful: false, red: 0, green: 0, blue: 0),
                        isAnimating: false,
                        selectedKeyID: keyID,
                        canSelectKey: { F75MaxKeymap.index(for: $0.id) != nil },
                        onSelectKey: { keyID = $0.id }
                    )

                    GroupBox {
                        HStack(spacing: 12) {
                            Picker(SidebarPage.keymap.title, selection: $keyID) {
                                ForEach(KeyboardLayout.f75Max.keys.filter { F75MaxKeymap.index(for: $0.id) != nil }, id: \.id) { key in
                                    Text(Self.keyName(key.id)).tag(key.id)
                                }
                            }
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
                                if !model.macros.isEmpty {
                                    Section(L10n.text("Macros")) {
                                        ForEach(model.macros) { macro in
                                            Text(macro.name).tag(Optional(KeymapAction.macro(macro.id)))
                                        }
                                    }
                                }
                            }

                            Menu {
                                Button(L10n.text("New Macro…")) { editingMacro = KeyboardMacro() }
                                if case let .macro(id)? = assignment.wrappedValue,
                                   let macro = model.macros.first(where: { $0.id == id }) {
                                    Button(L10n.text("Edit Macro…")) { editingMacro = macro }
                                }
                            } label: {
                                Label(L10n.text("Macros"), systemImage: "ellipsis.circle")
                            }
                            Button { assignment.wrappedValue = nil } label: {
                                Image(systemName: "arrow.counterclockwise")
                            }
                                .help(L10n.text("Restore Factory Action"))
                                .accessibilityLabel(L10n.text("Restore Factory Action"))
                                .disabled(assignment.wrappedValue == nil)
                        }
                    }
                    .frame(maxWidth: .infinity)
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.text(model.hasMacroAssignments(layer)
                    ? "Applying replaces the selected layer and the keyboard’s macro library with your local profile."
                    : "The editor shows your local profile. Applying writes the entire selected layer to the keyboard."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L10n.text("Apply Layer…")) { confirmApply = true }
                    .buttonStyle(IndustrialActionStyle())
                    .disabled(model.isWorking || !model.canConnectKeyboardConfiguration)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .background(AulaPalette.panel)
        }
        .sheet(item: $editingMacro) { macro in
            let targetKey = keyID
            let targetLayer = layer
            MacroEditor(macro: macro) { edited in
                guard model.saveMacro(edited) else { return false }
                model.setKeymapAction(.macro(edited.id), for: targetKey, in: targetLayer)
                return true
            }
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
            if model.hasMacroAssignments(layer) {
                Text(L10n.text("Applying replaces the selected layer and the keyboard’s macro library with your local profile."))
            } else {
                Text(L10n.text("Confirm that your keyboard matches the preview. Applying the local profile may overwrite assignments made in other apps."))
            }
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
