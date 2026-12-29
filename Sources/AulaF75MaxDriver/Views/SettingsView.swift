import SwiftUI

/// App preferences, plus the factory reset in its own card where it is hard
/// to hit by accident. `factoryReset()` shows its own confirmation alert.
struct SettingsView: View {
    @EnvironmentObject private var model: AppViewModel

    @AppStorage("app.theme") private var theme: AppTheme = .system

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DeviceRequirementNote(.usbCable)
                ResponsiveColumns {
                    VStack(spacing: 16) {
                        generalCard
                        UpdatesCard()
                        GroupBox {
                            HStack {
                                Link("F75 · keshavV20", destination: URL(string: "https://sketchfab.com/3d-models/aula-f75-mechanical-keyboard-5a8f600bae924cbbb2fe9af2b0b3c5ac")!)
                                Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                                Spacer()
                            }
                        } label: {
                            Label("AULA F75 Max · 3D", systemImage: "cube")
                        }
                    }
                    dangerCard
                }
            }
            .pageColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(SidebarPage.settings.title)
    }

    private var generalCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                CardRow(title: L10n.text("Theme")) {
                    Picker(L10n.text("Theme"), selection: $theme) {
                        ForEach(AppTheme.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                CardRow(title: L10n.text("Language")) {
                    Picker(L10n.text("Language"), selection: languageBinding) {
                        ForEach(model.sortedAvailableLanguages) { language in
                            Text("\(language.flag)  \(displayName(for: language))")
                                .tag(language.code)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                CardRow(
                    title: L10n.text("Launch at Login"),
                    detail: L10n.text("Opens the app when you log in. Works without the keyboard connected.")
                ) {
                    Toggle(L10n.text("Launch at Login"), isOn: launchAtLoginBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            .disabled(model.isWorking)
        } label: {
            Label(L10n.text("General"), systemImage: "gearshape")
        }
    }

    private var dangerCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                CardFootnote(L10n.text("Clears uploaded screen images and resets keyboard settings changed by this app."))
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        model.factoryReset()
                    } label: {
                        Label(L10n.text("Factory Reset Keyboard…"), systemImage: "trash")
                    }
                    .disabled(model.isWorking || !model.isWiredDevicePresent)
                }
            }
        } label: {
            Label(L10n.text("Danger Zone"), systemImage: "exclamationmark.triangle")
        }
    }

    /// The model stores the language and has its own setter, so the picker
    /// gets a custom binding: read the stored code, write through `setLanguage`.
    private var languageBinding: Binding<String> {
        Binding(
            get: { model.selectedLanguageCode },
            set: { model.setLanguage($0) }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLoginEnabled },
            set: { _ in model.toggleLaunchAtLogin() }
        )
    }

    private func displayName(for language: AppViewModel.AppLanguage) -> String {
        language.code == "system" ? L10n.text(language.name) : language.name
    }
}
