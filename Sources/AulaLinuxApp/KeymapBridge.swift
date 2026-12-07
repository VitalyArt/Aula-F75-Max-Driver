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
    case .macro(let id):
        return (try? LinuxMacros.load().firstIndex { $0.id == id }).map { Int32($0) + 256 } ?? 0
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
    case 256..<356:
        guard let library = try? LinuxMacros.load(), library.indices.contains(Int(value - 256)) else { return 0 }
        action = .macro(library[Int(value - 256)].id)
    default: return 0
    }
    let selectedLayer: KeymapLayer = layer == 0 ? .base : .fn
    do {
        var profile = try LinuxKeymapProfile.load()
        profile[selectedLayer][key.id] = action
        let library = try LinuxMacros.load()
        _ = try F75MaxKeymap.transaction(for: selectedLayer, assignments: profile[selectedLayer],
                                         macroSlots: LinuxMacros.slots(library))
        try LinuxKeymapProfile.save(profile)
        return 1
    } catch {
        writeCString(error.localizedDescription, to: errorBuffer, capacity: capacity)
        return 0
    }
}

enum LinuxMacros {
    static var file: URL { LinuxKeymapProfile.file.deletingLastPathComponent().appendingPathComponent("macros.json") }

    static func load() throws -> [KeyboardMacro] {
        do {
            let library = try JSONDecoder().decode([KeyboardMacro].self, from: Data(contentsOf: file))
            _ = try F75MaxMacros.payload(for: library)
            return library
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    static func slots(_ macros: [KeyboardMacro]) -> [UUID: UInt8] {
        Dictionary(uniqueKeysWithValues: macros.enumerated().map { ($0.element.id, UInt8($0.offset)) })
    }
}

@_cdecl("aula_macro_name")
func aulaMacroName(_ slot: Int32, _ name: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32 {
    guard let macros = try? LinuxMacros.load(), macros.indices.contains(Int(slot)) else { return 0 }
    writeCString(macros[Int(slot)].name, to: name, capacity: capacity)
    return 1
}

@_cdecl("aula_macro_events")
func aulaMacroEvents(_ slot: Int32, _ output: UnsafeMutablePointer<UInt32>?, _ capacity: Int32) -> Int32 {
    guard let macros = try? LinuxMacros.load(), macros.indices.contains(Int(slot)), let output else { return 0 }
    let events = macros[Int(slot)].events
    for (index, event) in events.prefix(Int(capacity)).enumerated() {
        output[index] = UInt32(event.usage) | (event.pressed ? 0x100 : 0) | UInt32(event.delayMilliseconds) << 16
    }
    return Int32(min(events.count, Int(capacity)))
}

@_cdecl("aula_macro_save")
func aulaMacroSave(_ slot: Int32, _ name: UnsafePointer<CChar>?, _ records: UnsafePointer<UInt32>?, _ count: Int32) -> Int32 {
    guard let name, let records, count > 0, count <= 337 else { return -1 }
    do {
        var library = try LinuxMacros.load()
        let index = slot < 0 ? library.count : Int(slot)
        guard index <= library.count else { return -1 }
        let label = String(cString: name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return -1 }
        let macro = KeyboardMacro(id: index == library.count ? UUID() : library[index].id, name: label,
            events: UnsafeBufferPointer(start: records, count: Int(count)).map {
                .init(usage: UInt8(truncatingIfNeeded: $0), pressed: $0 & 0x100 != 0,
                      delayMilliseconds: UInt16($0 >> 16))
            })
        if index == library.count { library.append(macro) } else { library[index] = macro }
        _ = try F75MaxMacros.payload(for: library)
        let file = LinuxMacros.file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
        return Int32(index)
    } catch { return -1 }
}
