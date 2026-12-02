import AulaCore
import Foundation

enum LinuxKeymapProfile {
    static var file: URL {
        let directory = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return directory.appendingPathComponent("aula-f75-max-driver/keymap.json")
    }

    static func load() throws -> KeymapProfile {
        do {
            return try JSONDecoder().decode(KeymapProfile.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return KeymapProfile()
        }
    }

    static func save(_ profile: KeymapProfile) throws {
        let file = self.file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(profile).write(to: file, options: .atomic)
    }
}

private func physicalKey(_ index: Int32) -> KeyboardKey? {
    let keys = KeyboardLayout.f75Max.keys
    guard keys.indices.contains(Int(index)) else { return nil }
    let key = keys[Int(index)]
    return F75MaxKeymap.index(for: key.id) == nil ? nil : key
}

private func keyName(_ key: KeyboardKey) -> String {
    switch key.id {
    case "Caps": return "Caps Lock"
    case "Ctrl": return "Left Ctrl"
    case "Win": return "Left Win"
    case "LAlt": return "Left Alt"
    case "RAlt": return "Right Alt"
    case "LShift": return "Left Shift"
    case "RShift": return "Right Shift"
    default: return key.label.isEmpty ? key.id : key.label
    }
}

@_cdecl("aula_keymap_key")
func linuxKeymapKey(_ index: Int32, _ label: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32 {
    guard let key = physicalKey(index), let usage = F75MaxKeymap.usage(for: key.id) else { return 0 }
    writeCString(keyName(key), to: label, capacity: capacity)
    return Int32(usage)
}

@_cdecl("aula_keymap_current")
func linuxKeymapCurrent(_ layer: Int32, _ index: Int32) -> Int32 {
    guard let key = physicalKey(index),
          let profile = try? LinuxKeymapProfile.load(),
          let action = profile[layer == 0 ? .base : .fn][key.id] else { return 0 }
    switch action {
    case .key(let usage): return Int32(usage)
    case .media(let usage): return -Int32(usage)
    }
}

@_cdecl("aula_keymap_edit")
func linuxKeymapEdit(
    _ layer: Int32, _ index: Int32, _ value: Int32,
    _ errorBuffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32
) -> Int32 {
    guard let key = physicalKey(index) else { return 0 }
    let action: KeymapAction?
    switch value {
    case 0: action = nil
    case 1...255: action = .key(UInt8(value))
    case -65535 ... -1: action = .media(UInt16(-value))
    default: return 0
    }
    let selectedLayer: KeymapLayer = layer == 0 ? .base : .fn
    do {
        var profile = try LinuxKeymapProfile.load()
        profile[selectedLayer][key.id] = action
        _ = try F75MaxKeymap.transaction(for: selectedLayer, assignments: profile[selectedLayer])
        try LinuxKeymapProfile.save(profile)
        return 1
    } catch {
        writeCString(error.localizedDescription, to: errorBuffer, capacity: capacity)
        return 0
    }
}
