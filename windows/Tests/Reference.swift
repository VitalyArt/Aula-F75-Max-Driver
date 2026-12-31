// Regenerate on macOS from the root:
// swiftc -o /tmp/aula-reference Sources/AulaCore/*.swift windows/Tests/Reference.swift
// /tmp/aula-reference > windows/Tests/Reference.json
import Foundation

@main
enum Reference {
    static func main() throws {
        let colors: [Int: UInt32] = [38: 0xff0088, 96: 0x102030]
        let macros = [KeyboardMacro(events: [
            .init(usage: 4, pressed: true, delayMilliseconds: 5),
            .init(usage: 4, pressed: false, delayMilliseconds: 45)
        ])]
        let layer = try F75MaxKeymap.transaction(for: .fn, assignments: ["Q": .key(4), "A": .key(0xe1)])
        let expected: [String: Data] = [
            "layer": Data(layer.pages.joined()),
            "radioLayer": Data(layer.wirelessReports.joined()),
            "led": Data(F75MaxLighting.persistentTable(colors: colors)),
            "live": Data(F75MaxLighting.realtimeFrame(colors: colors)),
            "radioLED": Data(AulaWirelessReports.perKeyReports(colors: colors, brightness: 4).joined()),
            "macro": Data(try F75MaxMacros.payload(for: macros)),
            "radioMacro": Data(try F75MaxMacros.wirelessReports(for: macros).joined()),
            "game": Data(AulaWirelessReports.gameModeReport(responseLevel: 3, fnSwitch: 0, sleepTime: 2, gameMode: 1, disableAltTab: 1, disableAltF4: 1, disableWin: 1)),
            "rgb": Data(AulaWirelessReports.rgbLEDReport(mode: 1, brightness: 5, speed: 2, direction: 3, colorful: 1, color: 0xfedcba))
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(expected), as: UTF8.self))
    }
}
