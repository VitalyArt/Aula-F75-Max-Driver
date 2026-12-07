import AulaCore
import SwiftUI

struct PerKeyLightingView: View {
    @EnvironmentObject private var model: AppViewModel
    @State private var selected: Set<String> = []
    @State private var color = Color.green

    private var availableKeys: Set<String> {
        Set(KeyboardLayout.f75Max.keys.map(\.id).filter { F75MaxLighting.ledIndex(for: $0) != nil })
    }

    var body: some View {
        let colors = model.perKeyColors.mapValues { value in
            Color(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
        }
        DeviceRequirementNote(.keyboardConfiguration)
        StageBackdrop {
            KeyboardStageView(settings: model.lightingSettings, isAnimating: false,
                              selectedKeyIDs: selected, customColors: colors,
                              canSelectKey: { availableKeys.contains($0.id) }) { key in
                if selected.remove(key.id) == nil { selected.insert(key.id) }
            }
        }
        GroupBox {
            ViewThatFits(in: .horizontal) {
                HStack { colorControls }
                VStack(alignment: .leading) { colorControls }
            }
        }
        HStack {
            LightingTransferNote()
            Spacer()
            Button(L10n.text("Apply to Keyboard")) { model.applyPerKeyColors() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canConnectKeyboardConfiguration || model.isWorking)
        }
    }

    @ViewBuilder private var colorControls: some View {
        Button(L10n.text("Select All")) { selected = availableKeys }
        Button(L10n.text("Clear Selection")) { selected.removeAll() }
            .disabled(selected.isEmpty)
        ColorPicker(L10n.text("Colour"), selection: $color, supportsOpacity: false)
        Button(L10n.text("Set Colour")) { model.setPerKeyColors(UInt32(color.rgbInteger), for: selected) }
            .disabled(selected.isEmpty)
    }
}

struct ReactiveLightingView: View {
    @EnvironmentObject private var model: AppViewModel
    @State private var mode = ReactiveLightingMode.music

    var body: some View {
        DeviceRequirementNote(mode == .music ? .usbCable : .keyboardConfiguration)
        if mode == .music {
            MusicEffectPreview(effect: model.musicEffect, settings: model.lightingSettings)
        }
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Picker(L10n.text("Reactive Lighting"), selection: $mode) {
                    ForEach(ReactiveLightingMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.reactiveMode != nil)
                if mode == .music {
                    CardRow(title: L10n.text("Music Effect")) {
                        Picker(L10n.text("Music Effect"), selection: $model.musicEffect) {
                            ForEach(MusicLightingEffect.allCases, id: \.self) { effect in
                                Text(L10n.text(effect.title)).tag(effect)
                            }
                        }
                        .labelsHidden()
                        .disabled(model.reactiveMode != nil)
                    }
                    CardRow(title: L10n.text("Brightness Limit")) {
                        Picker(L10n.text("Brightness Limit"), selection: $model.rgbBrightness) {
                            ForEach(1...5, id: \.self) { level in Text("\(level)").tag(level) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(model.reactiveMode != nil)
                    }
                    if #unavailable(macOS 14.2) {
                        CardFootnote(L10n.text("Music lighting requires macOS 14.2 or later."))
                    } else {
                        CardFootnote(L10n.text("Music lighting uses system audio while the app is running."))
                    }
                } else {
                    CardFootnote(L10n.text("20% green · 55% yellow · 90% red"))
                }
                HStack {
                    if let active = model.reactiveMode {
                        Label(active == .music && !model.musicHasSignal
                              ? L10n.text("Waiting for system audio…")
                              : L10n.format("%@ is running", active.title),
                              systemImage: "circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.reactiveMode != nil {
                        Button(L10n.text("Stop")) { Task { await model.stopReactiveLighting() } }
                    } else {
                        Button(L10n.text("Start")) { model.startReactiveLighting(mode) }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canStart)
                    }
                }
            }
        }
        .onAppear { if let active = model.reactiveMode { mode = active } }
        LightingTransferNote()
    }

    private var canStart: Bool {
        return model.canStartReactiveLighting(mode) && !model.isWorking
    }
}

private struct MusicEffectPreview: View {
    private struct Playback: Equatable {
        let effect: MusicLightingEffect
        let reduceMotion: Bool
    }

    let effect: MusicLightingEffect
    let settings: LightingSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isWindowVisible = true
    @State private var colors: [Int: UInt32] = [:]

    var body: some View {
        StageBackdrop {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text("Preview · simulated music"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                KeyboardStageView(settings: settings, isAnimating: false, customColors: keyColors,
                                  illuminatesKeycaps: true)
                    .frame(maxHeight: 300)
            }
        }
        .trackingWindowVisibility($isWindowVisible)
        .task(id: Playback(effect: effect, reduceMotion: reduceMotion)) { await animate() }
    }

    private var keyColors: [String: Color] {
        let brightness = Double(settings.brightness) / 5 / 255
        return Dictionary(uniqueKeysWithValues: KeyboardLayout.f75Max.keys.compactMap { key in
            guard let led = F75MaxLighting.ledIndex(for: key.id) else { return nil }
            let rgb = colors[led, default: 0]
            return (key.id, Color(.sRGB, red: Double(rgb >> 16) * brightness,
                                  green: Double(rgb >> 8 & 255) * brightness,
                                  blue: Double(rgb & 255) * brightness))
        })
    }

    private func animate() async {
        var preview = MusicLightingPreview(effect: effect)
        colors = preview.nextFrame().colors
        guard !reduceMotion else { return }
        let clock = ContinuousClock()
        while !Task.isCancelled {
            let deadline = clock.now.advanced(by: .milliseconds(isWindowVisible ? 50 : 250))
            do { try await clock.sleep(until: deadline) } catch { return }
            if isWindowVisible {
                colors = preview.nextFrame().colors
            }
        }
    }
}

private struct LightingTransferNote: View {
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        if let status = model.lightingTransferStatus {
            CardFootnote(status)
        }
    }
}
