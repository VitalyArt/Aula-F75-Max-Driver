import AulaCore
import SwiftUI

/// RGB lighting on the dark keyboard stage. Every control updates the live
/// preview at once; nothing reaches the keyboard until Apply to Keyboard,
/// because the keyboard takes the whole lighting profile in one command.
struct LightingView: View {
    @EnvironmentObject private var model: AppViewModel
    @Binding var section: Section

    enum Section: Hashable { case effects, perKey, reactive }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(L10n.text("Lighting"), selection: $section) {
                    Text(L10n.text("Effects")).tag(Section.effects)
                    Text(L10n.text("Per Key")).tag(Section.perKey)
                    Text(L10n.text("Reactive")).tag(Section.reactive)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch section {
                case .effects:
                    DeviceRequirementNote(.keyboardConfiguration)
                    stage
                    DisclosureGroup(L10n.text("Direction") + " · " + L10n.text("Colour")) {
                        controls.padding(.top, 10)
                    }
                    ProfilesPanel()
                case .perKey:
                    PerKeyLightingView()
                case .reactive:
                    ReactiveLightingView()
                }
            }
            .pageColumn()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if section == .effects {
                actionRow
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(AulaPalette.panel)
            } else if section == .perKey {
                Button(L10n.text("Apply to Keyboard")) { model.applyPerKeyColors() }
                    .buttonStyle(IndustrialActionStyle())
                    .disabled(!model.canConnectKeyboardConfiguration || model.isWorking)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(AulaPalette.panel)
            }
        }
        .onChange(of: section) { _, _ in model.operationResult = nil }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(SidebarPage.lighting.title)
    }

    // MARK: - Stage

    private var stage: some View {
        StageBackdrop {
            VStack(spacing: 14) {
                HStack {
                    if model.hasUnappliedLighting {
                        Label(L10n.text("Preview · not applied"), systemImage: "eye")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.orange.opacity(0.22), in: Capsule())
                            .foregroundStyle(.orange)
                            .transition(.opacity)
                    }
                    Spacer()
                    Text(L10n.text("Preview is an approximation of the keyboard's effect"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .animation(.easeInOut(duration: 0.2), value: model.hasUnappliedLighting)

                DisclosureGroup(L10n.text("Effects") + " · " + WirelessAulaLabels.rgbModeTitle(model.rgbMode)) {
                    effectStrip.padding(.top, 10)
                }

                KeyboardStageView(settings: model.lightingSettings)
                    .frame(maxHeight: 355)
            }
        }
    }

    /// All effects at once in a wrapping grid: no sideways scrolling, which
    /// a normal mouse wheel cannot do and which cut tiles off at the edges.
    private var effectStrip: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 10)], spacing: 12) {
            ForEach(WirelessAulaLabels.rgbModes) { mode in
                EffectTile(
                    title: mode.title,
                    settings: preview(of: mode.id),
                    isSelected: model.rgbMode == mode.id
                ) {
                    model.rgbMode = mode.id
                }
            }
        }
    }

    /// The current settings with a different effect, for a tile's thumbnail.
    private func preview(of mode: Int) -> LightingSettings {
        var settings = model.lightingSettings
        settings.mode = mode
        settings.brightness = 5
        return settings
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ControlCard(title: L10n.text("Direction"), systemImage: "arrow.left.and.right") {
                Picker(L10n.text("Direction"), selection: $model.rgbDirection) {
                    ForEach(0...3, id: \.self) { value in
                        Text(WirelessAulaLabels.directionTitle(value)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ControlCard(title: L10n.text("Colour"), systemImage: "paintpalette") {
                HStack {
                    Picker(L10n.text("Colour"), selection: $model.rgbColorful) {
                        Text(L10n.text("Rainbow")).tag(true)
                        Text(L10n.text("Single colour")).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    ColorPicker(L10n.text("Pick a colour"), selection: $model.rgbColor, supportsOpacity: false)
                        .labelsHidden()
                        .disabled(model.rgbColorful)
                        .opacity(model.rgbColorful ? 0.4 : 1)
                }
            }
        }
        // Previewing works without the receiver; only sending needs it.
        .disabled(model.isWorking)
    }

    private func level(_ title: String, _ value: Binding<Int>) -> some View {
        Slider(value: Binding(get: { Double(value.wrappedValue) },
                              set: { value.wrappedValue = Int($0.rounded()) }),
               in: 1...5, step: 1) { Text(L10n.text(title)) }
            .frame(minWidth: 100)
            .disabled(model.isWorking)
    }

    private var actionRow: some View {
        HStack {
            Menu(WirelessAulaLabels.rgbModeTitle(model.rgbMode)) {
                ForEach(WirelessAulaLabels.rgbModes) { mode in
                    Button(mode.title) { model.rgbMode = mode.id }
                }
            }
            .frame(maxWidth: 140)
            .disabled(model.isWorking)
            level("Brightness", $model.rgbBrightness)
            level("Speed", $model.rgbSpeed)
            Button(L10n.text("Revert")) {
                if let applied = model.lastAppliedLighting {
                    model.loadLighting(applied)
                }
            }
            .disabled(model.lastAppliedLighting == nil || !model.hasUnappliedLighting || model.isWorking)

            Button {
                model.applyRGB()
            } label: {
                Text(L10n.text("Apply"))
            }
            .buttonStyle(IndustrialActionStyle())
            .help(L10n.text("Apply to Keyboard"))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(model.isWorking || !model.canConnectKeyboardConfiguration)
        }
    }
}

/// A titled card holding one group of lighting controls.
private struct ControlCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        GroupBox {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
        }
    }
}

/// One effect in the horizontal strip: a colour thumbnail and its name.
private struct EffectTile: View {
    let title: String
    let settings: LightingSettings
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                EffectSwatch(settings: settings)
                    .frame(width: 86, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? AulaPalette.accent : .clear, lineWidth: isSelected ? 2 : 1)
                    )
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(width: 92)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
