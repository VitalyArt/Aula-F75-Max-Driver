import AppKit
import AulaCore
import SwiftUI

struct MacroEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var macro: KeyboardMacro
    @State private var monitor: Any?
    @State private var held: Set<UInt8> = []
    @State private var previousTime: TimeInterval?
    @State private var error: String?
    let onSave: (KeyboardMacro) -> Bool

    init(macro: KeyboardMacro, onSave: @escaping (KeyboardMacro) -> Bool) {
        _macro = State(initialValue: macro)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Keyboard Macro")).font(.headline)
            TextField(L10n.text("Name"), text: $macro.name)
                .disabled(monitor != nil)
            HStack {
                Button(monitor == nil ? L10n.text("Record") : L10n.text("Stop Recording")) {
                    if monitor == nil { startRecording() } else { stopRecording() }
                }
                Button(L10n.text("Clear Recording")) { macro.events.removeAll() }
                    .disabled(monitor != nil || macro.events.isEmpty)
            }
            if macro.events.isEmpty {
                Text(L10n.text("Record the keys for this macro, then adjust the pauses if needed."))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(macro.events.indices, id: \.self) { index in
                            let event = macro.events[index]
                            HStack {
                                Text(Self.name(for: event.usage))
                                Text(event.pressed ? L10n.text("Pressed") : L10n.text("Released"))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField(L10n.text("Delay"), value: $macro.events[index].delayMilliseconds, format: .number.grouping(.never))
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 72)
                                    .accessibilityLabel(L10n.text("Delay in milliseconds"))
                                Text(L10n.text("ms")).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxHeight: 200)
                .disabled(monitor != nil)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Save and assign")) { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(monitor != nil || !macro.hasBalancedEvents || macro.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if monitor != nil { stopRecording() }
        }
    }

    private func save() {
        macro.name = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if onSave(macro) {
            dismiss()
        } else {
            error = L10n.text("The keyboard has no space for this macro. Shorten the recording and try again.")
        }
    }

    private func startRecording() {
        macro.events.removeAll()
        previousTime = nil
        error = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            guard let usage = Self.usages[event.keyCode], !event.isARepeatForKeyDown else { return nil }
            let pressed = event.type == .flagsChanged ? !held.contains(usage) : event.type == .keyDown
            guard held.contains(usage) != pressed else { return nil }
            if macro.events.count + held.count + (pressed ? 2 : 0) >= F75MaxMacros.recordBudget {
                stopRecording()
                return nil
            }
            let delay = previousTime.map { max(10, min(65_535, (event.timestamp - $0) * 1000)) } ?? 10
            if pressed { held.insert(usage) } else { held.remove(usage) }
            macro.events.append(.init(usage: usage, pressed: pressed, delayMilliseconds: UInt16(delay)))
            previousTime = event.timestamp
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        for usage in held.sorted() {
            macro.events.append(.init(usage: usage, pressed: false, delayMilliseconds: 10))
        }
        held.removeAll()
    }

    private static func name(for usage: UInt8) -> String {
        let modifiers = ["Left Ctrl", "Left Shift", "Left Alt", "Left Command",
                         "Right Ctrl", "Right Shift", "Right Alt", "Right Command"]
        if (0xe0...0xe7).contains(usage) { return modifiers[Int(usage - 0xe0)] }
        if let key = KeyboardLayout.f75Max.keys.first(where: { F75MaxKeymap.usage(for: $0.id) == usage }) {
            return key.label.isEmpty ? key.id : key.label
        }
        return String(format: "HID %02X", usage)
    }

    // AppKit physical key codes translated to the USB keyboard usage page.
    private static let usages: [UInt16: UInt8] = [
        0: 0x04, 1: 0x16, 2: 0x07, 3: 0x09, 4: 0x0b, 5: 0x0a, 6: 0x1d, 7: 0x1b,
        8: 0x06, 9: 0x19, 11: 0x05, 12: 0x14, 13: 0x1a, 14: 0x08, 15: 0x15, 16: 0x1c,
        17: 0x17, 18: 0x1e, 19: 0x1f, 20: 0x20, 21: 0x21, 22: 0x23, 23: 0x22, 24: 0x2e,
        25: 0x26, 26: 0x24, 27: 0x2d, 28: 0x25, 29: 0x27, 30: 0x30, 31: 0x12, 32: 0x18,
        33: 0x2f, 34: 0x0c, 35: 0x13, 36: 0x28, 37: 0x0f, 38: 0x0d, 39: 0x34, 40: 0x0e,
        41: 0x33, 42: 0x31, 43: 0x36, 44: 0x38, 45: 0x11, 46: 0x10, 47: 0x37, 48: 0x2b,
        49: 0x2c, 50: 0x35, 51: 0x2a, 53: 0x29, 54: 0xe7, 55: 0xe3, 56: 0xe1, 58: 0xe2,
        59: 0xe0, 60: 0xe5, 61: 0xe6, 62: 0xe4, 96: 0x3e, 97: 0x3f, 98: 0x40, 99: 0x3c,
        100: 0x41, 101: 0x42, 103: 0x44, 109: 0x43, 111: 0x45, 115: 0x4a, 116: 0x4b,
        117: 0x4c, 118: 0x3d, 119: 0x4d, 120: 0x3b, 121: 0x4e, 122: 0x3a, 123: 0x50,
        124: 0x4f, 125: 0x51, 126: 0x52
    ]
}

private extension NSEvent {
    var isARepeatForKeyDown: Bool { type == .keyDown && isARepeat }
}
