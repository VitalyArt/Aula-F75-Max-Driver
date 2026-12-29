import AulaCore
import SwiftUI

struct KeyboardStageView: View {
    let settings: LightingSettings
    var scrollsPage = false
    var isScreenPreview = false
    var screenFrames: [ScreenPreviewFrame] = []
    var isAnimating: Bool = true
    var selectedKeyID: String? = nil
    var selectedKeyIDs: Set<String> = []
    var customColors: [String: Color]? = nil
    var illuminatesKeycaps: Bool = false
    var canSelectKey: (KeyboardKey) -> Bool = { _ in true }
    var onSelectKey: ((KeyboardKey) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    @State private var isWindowVisible = true

    private let layout = KeyboardLayout.f75Max
    /// Lighting effects are slow, smooth gradients, so 20 redraws a second
    /// looks the same as 30 and costs a third less work.
    private static let framesPerSecond: Double = 20
    /// Room around the keys for the case, in key units.
    private let padding = CGSize(width: 0.55, height: 0.5)

    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        if scrollsPage {
            GeometryReader { proxy in
                // Scale the composited scene without reallocating its render target
                // on every scroll event.
                let height = min(252, proxy.size.width * caseSize.height / caseSize.width)
                let scale = min(1, max(0, proxy.size.height - 28) / max(1, height))
                preview
                    .frame(width: proxy.size.width, height: height)
                    .scaleEffect(scale)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        } else {
            preview
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var preview: some View {
        TimelineView(.periodic(from: .now, by: screenFrames.count > 1 ? 1.0 / 30 : (animate ? 1 / Self.framesPerSecond : 1))) { tick in
            Keyboard3D(isScreenPreview: isScreenPreview, scrollsPage: scrollsPage, colors: glowColors(time: animate ? tick.date.timeIntervalSinceReferenceDate : 1.7),
                       selected: selectedKeyIDs.union([selectedKeyID].compactMap { $0 }),
                       frames: screenFrames, battery: model.displayedBatteryPercent,
                       panel: PanelStatus(usb: model.isWiredDevicePresent,
                                          bluetooth: model.bluetoothBattery.connected,
                                          receiver: model.isDonglePresent,
                                          gameLock: model.isDonglePresent ? model.lastGameLock : nil,
                                          caps: NSEvent.modifierFlags.contains(.capsLock),
                                          num: PanelStatus.readNumLock())) { key in
                if canSelectKey(key) { onSelectKey?(key) }
            }
        }
        .aspectRatio(caseSize.width / caseSize.height, contentMode: .fit)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .trackingWindowVisibility($isWindowVisible)
        .accessibilityLabel(L10n.text("Aula F75 Max keyboard preview"))
        .accessibilityChildren {
            if let onSelectKey {
                ForEach(layout.keys.filter(canSelectKey)) { key in
                    Button(key.label.isEmpty ? key.id : key.label) { onSelectKey(key) }
                        .accessibilityAddTraits((key.id == selectedKeyID || selectedKeyIDs.contains(key.id)) ? .isSelected : [])
                }
            }
        }
    }

    private var animate: Bool {
        !isPaused && customColors == nil && ![0, 1, 6].contains(settings.mode)
    }

    private var isPaused: Bool {
        !isAnimating || reduceMotion || !isVisible || !isWindowVisible
    }
    private var caseSize: CGSize {
        CGSize(width: layout.size.width + padding.width * 2, height: layout.size.height + padding.height * 2)
    }

    // MARK: - Drawing

    /// One colour per key id, from the effect renderer.
    private func glowColors(time: TimeInterval) -> [String: Color] {
        if let customColors { return customColors }
        // Breath and Spectrum are independent of key position.
        if settings.mode == 7 || settings.mode == 8 {
            let rgb = LightingEffectRenderer.color(for: settings, at: .zero, time: time)
            let color = Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
            return Dictionary(uniqueKeysWithValues: layout.keys.map { ($0.id, color) })
        }
        var colors: [String: Color] = [:]
        for key in layout.keys {
            let centre = CGPoint(
                x: key.frame.midX / layout.size.width,
                y: key.frame.midY / layout.size.height
            )
            let rgb = LightingEffectRenderer.color(for: settings, at: centre, time: time)
            colors[key.id] = Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
        }
        return colors
    }
}
struct StageBackdrop<Content: View>: View {
    var showsEffectsBackground = false
    @ViewBuilder let content: Content

    var body: some View {
        let panel = content
            .padding(20)
            .frame(maxWidth: .infinity)
        if showsEffectsBackground {
            panel
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.16), Color(white: 0.05)],
                                center: .init(x: 0.5, y: 0.35),
                                startRadius: 10,
                                endRadius: 520
                            )
                        )
                }
                .environment(\.colorScheme, .dark)
        } else {
            panel
        }
    }
}
