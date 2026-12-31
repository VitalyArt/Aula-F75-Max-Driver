import AulaCore
import AulaLinuxHID
import CAulaLinuxGTK
import Foundation
import Glibc

let status = aula_linux_app_run(CommandLine.argc, CommandLine.unsafeArgv)
exit(status)

@_cdecl("aula_linux_refresh")
public func aulaLinuxRefresh(_ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        let endpoints = backend.scanEndpoints()
        guard !endpoints.isEmpty else {
            return L10n.text("Aula F75 Max wired USB device was not found.")
        }
        return endpoints.map { endpoint in
            "\(L10n.text(endpoint.role)): \(endpoint.product) vid=0x\(String(endpoint.vendorID, radix: 16)) pid=0x\(String(endpoint.productID, radix: 16)) \(endpoint.summary)"
        }.joined(separator: "\n")
    }
}

@_cdecl("aula_linux_query_battery")
public func aulaLinuxQueryBattery(
    _ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32, _ percent: UnsafeMutablePointer<Int32>?
) {
    percent?.pointee = -1
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        if let reading = try backend.queryBattery() {
            percent?.pointee = Int32(reading)
            return L10n.format("Battery: %d%%.", reading)
        }
        return L10n.text("Battery query sent, but no percentage report was received.")
    }
}

@_cdecl("aula_linux_sync_time")
public func aulaLinuxSyncTime(_ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        try backend.syncTime()
        return L10n.text("Keyboard clock synced.")
    }
}

@_cdecl("aula_linux_upload_display")
public func aulaLinuxUploadDisplay(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ bytes: UnsafeRawPointer?,
    _ length: Int32,
    _ slot: Int32,
    _ context: UnsafeMutableRawPointer?
) {
    writeResult(buffer, capacity) {
        guard let bytes, length > 0 else {
            throw AulaError.imageLoadFailed("encoded stream is empty")
        }
        let data = Data(bytes: bytes, count: Int(length))
        let backend = LinuxHIDBackend()
        try backend.uploadDisplayStream(data, slot: Int(slot)) { progress in
            aula_linux_report_upload_progress(context, Int32(progress.sentChunks), Int32(progress.totalChunks))
        }
        return L10n.format("Uploaded %d frame(s) to slot %d.", Int(data[0]), slot)
    }
}

@_cdecl("aula_linux_reset_target")
public func aulaLinuxResetTarget() -> UInt64 { (try? LinuxHIDBackend().resetTarget()) ?? 0 }

@_cdecl("aula_linux_factory_reset")
public func aulaLinuxFactoryReset(_ expected: UInt64, _ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        var messages: [String] = []
        try backend.factoryReset(expected: expected) { message in
            messages.append(message)
        }
        messages.append(L10n.text("Factory reset complete."))
        return messages.joined(separator: "\n")
    }
}

@_cdecl("aula_linux_endpoint_counts")
public func aulaLinuxEndpointCounts(
    _ wired: UnsafeMutablePointer<Int32>?, _ dongle: UnsafeMutablePointer<Int32>?,
    _ keymap: UnsafeMutablePointer<Int32>?, _ wirelessConfiguration: UnsafeMutablePointer<Int32>?
) {
    let backend = LinuxHIDBackend()
    let endpoints = backend.scanEndpoints()
    wired?.pointee = Int32(endpoints.filter { $0.vendorID == AulaConstants.wiredVendorID && $0.productID == AulaConstants.wiredProductID }.count)
    dongle?.pointee = Int32(endpoints.filter(LinuxHIDBackend.isWirelessConfigurationEndpoint).count)
    keymap?.pointee = Int32(endpoints.filter(LinuxHIDBackend.isKeymapEndpoint).count)
    wirelessConfiguration?.pointee = Int32(endpoints.filter(LinuxHIDBackend.isWirelessConfigurationEndpoint).count)
}

@_cdecl("aula_linux_apply_keymap")
public func aulaLinuxApplyKeymap(
    _ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32, _ selectedLayer: Int32
) {
    writeResult(buffer, capacity) {
        let layer: KeymapLayer = selectedLayer == 0 ? .base : .fn
        let profile = try LinuxKeymapProfile.load()
        let assignments = profile[layer]
        let library = try LinuxMacros.load()
        let macros = assignments.values.contains { if case .macro = $0 { true } else { false } }
            ? library : nil
        let transaction = try F75MaxKeymap.transaction(for: layer, assignments: assignments, macroSlots: LinuxMacros.slots(library))
        try LinuxHIDBackend().applyKeymap(transaction, macros: macros)
        return L10n.format("%@ keymap sent. Test the changed keys.", layer == .base ? L10n.text("Base") : "Fn")
    }
}

@_cdecl("aula_linux_apply_rgb")
public func aulaLinuxApplyRGB(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ mode: Int32,
    _ brightness: Int32,
    _ speed: Int32,
    _ direction: Int32,
    _ colorful: Int32,
    _ color: Int32
) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        try backend.applyRGB(
            mode: Int(mode),
            brightness: Int(brightness),
            speed: Int(speed),
            direction: Int(direction),
            colorful: colorful != 0,
            color: Int(color)
        )
        let modeText = L10n.format("Mode %d", mode)
        let directionText = L10n.format("Direction %d", direction)
        let colorText = colorful != 0 ? L10n.text("Colorful") : String(format: "#%06X", Int(color) & 0xffffff)
        return L10n.format("RGB set: %@ B%d S%d %@ %@.", modeText, brightness, speed, directionText, colorText)
    }
}

@_cdecl("aula_linux_apply_performance")
public func aulaLinuxApplyPerformance(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ level: Int32,
    _ sleepTime: Int32
) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        try backend.applyPerformance(level: Int(level), sleepTime: Int(sleepTime))
        let levelText = L10n.format("Level %d", level)
        let sleepText = L10n.format("Value %d", sleepTime)
        return L10n.format("Performance set: %@, sleep %@.", levelText, sleepText)
    }
}

@_cdecl("aula_linux_restore_command")
public func aulaLinuxRestoreCommand(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ level: Int32,
    _ sleepTime: Int32
) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        // Restoring the Command key only clears the Game Mode locks; the
        // level/sleep arguments (unapplied Typing widgets) are not sent.
        try backend.restoreCommandKey()
        return L10n.text("Command key restore sent; Fn layer unlocked.")
    }
}

@_cdecl("aula_linux_set_game_mode")
public func aulaLinuxSetGameMode(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ enabled: Int32,
    _ level: Int32,
    _ sleepTime: Int32
) {
    writeResult(buffer, capacity) {
        let backend = LinuxHIDBackend()
        try backend.setGameMode(enabled: enabled != 0, level: Int(level), sleepTime: Int(sleepTime))
        return enabled != 0 ? L10n.text("Game Mode enabled.") : L10n.text("Game Mode disabled.")
    }
}

private func writeResult(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ capacity: Int32,
    _ operation: () throws -> String
) {
    do {
        writeCString(try operation(), to: buffer, capacity: capacity)
    } catch {
        writeCString("Error: \(error.localizedDescription)", to: buffer, capacity: capacity)
    }
}


private func ledIndex(_ key: Int) -> Int? {
    guard KeyboardLayout.f75Max.keys.indices.contains(key) else { return nil }
    return F75MaxLighting.ledIndex(for: KeyboardLayout.f75Max.keys[key].id)
}

@_cdecl("aula_linux_led_index")
public func aulaLinuxLEDIndex(_ key: Int32) -> Int32 {
    ledIndex(Int(key)).map(Int32.init) ?? -1
}

@_cdecl("aula_linux_apply_per_key")
public func aulaLinuxApplyPerKey(_ output: UnsafeMutablePointer<CChar>?, _ capacity: Int32,
                                _ colors: UnsafePointer<UInt32>?, _ count: Int32, _ brightness: Int32) {
    writeResult(output, capacity) {
        let colors = UnsafeBufferPointer(start: colors, count: Int(count))
        let palette = Dictionary(uniqueKeysWithValues: colors.enumerated().compactMap { key, color in
            ledIndex(key).map { ($0, color) }
        })
        try LinuxHIDBackend().applyPerKeyColors(palette, brightness: Int(brightness))
        return L10n.text("Per-key lighting sent.")
    }
}

@_cdecl("aula_linux_create_music_buffer")
public func aulaLinuxCreateMusicBuffer() -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(MusicPCMBuffer(capacity: 5_760)).toOpaque()
}

@_cdecl("aula_linux_append_music")
public func aulaLinuxAppendMusic(_ buffer: UnsafeMutableRawPointer, _ samples: UnsafePointer<Float>?, _ frames: Int32) {
    Unmanaged<MusicPCMBuffer>.fromOpaque(buffer).takeUnretainedValue()
        .append(left: samples, right: samples.map { $0 + 1 }, frames: Int(frames), stride: 2)
}

@_cdecl("aula_linux_release_music_buffer")
public func aulaLinuxReleaseMusicBuffer(_ buffer: UnsafeMutableRawPointer) {
    Unmanaged<MusicPCMBuffer>.fromOpaque(buffer).release()
}

@_cdecl("aula_linux_run_reactive")
public func aulaLinuxRunReactive(
    _ output: UnsafeMutablePointer<CChar>?, _ capacity: Int32, _ mode: Int32, _ brightness: Int32,
    _ speed: Int32, _ direction: Int32, _ colorful: Int32, _ color: Int32,
    _ pcmBuffer: UnsafeMutableRawPointer?, _ brightnessLimit: Int32, _ wireless: Int32, _ musicEffect: Int32,
    _ context: UnsafeMutableRawPointer?,
    _ sample: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<Double>?) -> Int32,
    _ reportSignal: @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
) {
    writeResult(output, capacity) {
        let settings = LightingSettings(mode: Int(mode), brightness: Int(brightness), speed: Int(speed),
            direction: Int(direction), colorful: colorful != 0, red: Int(color >> 16 & 255),
            green: Int(color >> 8 & 255), blue: Int(color & 255))
        let pcm = pcmBuffer.map { Unmanaged<MusicPCMBuffer>.fromOpaque($0).takeUnretainedValue() }
        let backend = LinuxHIDBackend()
        func nextLoad() throws -> Double? {
            var load = Double.nan
            switch sample(context, &load) {
            case 1: return load
            case 0: return nil
            default: throw AulaError.openFailed(L10n.text("The reactive lighting source is unavailable."))
            }
        }
        if wireless != 0 {
            var cpu = WirelessCPULighting()
            try backend.runWirelessCPULighting(restore: settings, brightness: Int(brightnessLimit)) {
                while let load = try nextLoad() {
                    if let color = cpu.nextColor(load: load, at: ProcessInfo.processInfo.systemUptime) {
                        return color
                    }
                }
                return nil
            }
            return L10n.text("Reactive lighting stopped.")
        }

        let effect = MusicLightingEffect(rawValue: Int(musicEffect)) ?? .hybridBeatWave
        var music = pcm.map { _ in MusicLighting(sampleRate: 48_000, effect: effect) }
        var cpu = CPULighting()
        try backend.runReactiveLighting(restore: settings) {
            while let load = try nextLoad() {
                let now = ProcessInfo.processInfo.systemUptime
                if let pcm, let frame = music?.frame(from: pcm, at: now, brightness: Double(brightnessLimit) / 5) {
                    reportSignal(context, frame.hasSignal ? 1 : 0)
                    return F75MaxLighting.realtimeFrame(colors: frame.colors)
                }
                if let color = cpu.nextColor(load: load, at: now) {
                    return F75MaxLighting.realtimeFrame(color: color)
                }
            }
            return nil
        }
        return L10n.text("Reactive lighting stopped.")
    }
}
