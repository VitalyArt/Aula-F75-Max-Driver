import Foundation
import XCTest
@testable import AulaCore

final class CustomKeyboardSettingsTests: XCTestCase {
    func testMacroLibraryEncodesPausesAndKeymapReferences() throws {
        let macro = KeyboardMacro(name: "A", events: [
            .init(usage: 4, pressed: true, delayMilliseconds: 10),
            .init(usage: 4, pressed: false, delayMilliseconds: 500)
        ])
        let payload = try F75MaxMacros.payload(for: [macro])
        XCTAssertEqual(Array(payload.prefix(4)), [0x90, 1, 0, 0])
        XCTAssertEqual(Array(payload[400..<402]), [4, 0])
        XCTAssertEqual(Array(payload[416..<424]), [0, 0, 4, 0x30, 0xf4, 1, 0, 0x50])
        XCTAssertEqual(payload.count % 64, 0)
        XCTAssertEqual(Array(payload.suffix(2)), [0xaa, 0x55])

        let actions: [String: KeymapAction] = ["Q": .macro(macro.id), "A": .key(4)]
        XCTAssertThrowsError(try F75MaxKeymap.transaction(for: .base, assignments: actions))
        let table = try F75MaxKeymap.transaction(for: .base, assignments: actions, macroSlots: [macro.id: 0]).pages.flatMap { $0 }
        XCTAssertEqual(Array(table[152..<156]), [6, 0, 0, 1])
        XCTAssertEqual(Array(table[224..<228]), [2, 0, 4, 0])
        XCTAssertThrowsError(try F75MaxMacros.payload(for: [macro, macro]))
    }

    func testWirelessKeymapUsesTheSelectedLayerAndKeepsMacroSlots() throws {
        let macro = UUID()
        let assignments: [String: KeymapAction] = ["PgDn": .key(4), "PgUp": .macro(macro)]
        let layers: [(KeymapLayer, UInt8)] = [(.base, 0x10), (.fn, 0x12)]
        for (layer, command) in layers {
            let transaction = try F75MaxKeymap.transaction(for: layer, assignments: assignments, macroSlots: [macro: 1])
            let reports = transaction.wirelessReports
            XCTAssertEqual(reports.count, 21)
            XCTAssertEqual(Array(reports[0].prefix(3)), [command, 28, 0])
            XCTAssertEqual(Array(reports[20].prefix(3)), [command, 16, 20])
            let table = reports.flatMap { $0[3..<3 + Int($0[1])] }
            XCTAssertEqual(table, transaction.pages.flatMap { $0 })
            XCTAssertEqual(Array(table[472..<476]), [6, 1, 0, 1])
            XCTAssertEqual(Array(table[484..<488]), [2, 0, 4, 0])
        }
    }

    func testWirelessMacroUsesPaddedTerminalReportForAlignedAndUnalignedData() throws {
        let events: [KeyboardMacro.Event] = [
            .init(usage: 4, pressed: true, delayMilliseconds: 40),
            .init(usage: 4, pressed: false, delayMilliseconds: 40)
        ]
        let macros = [KeyboardMacro(events: events), KeyboardMacro(events: events)]
        let cases: [(Int, UInt8)] = [(1, 4), (2, 0)]
        for (count, tail) in cases {
            let library = Array(macros.prefix(count))
            let reports = try F75MaxMacros.wirelessReports(for: library)
            XCTAssertEqual(reports.count, 17)
            XCTAssertEqual(Array(reports[0].prefix(3)), [0x09, 28, 0])
            XCTAssertEqual(Array(reports[16].prefix(3)), [0x09, tail, 16])
            XCTAssertEqual(Array(reports[16][29...30]), [0xaa, 0x55])
            let used = 400 + 24 * count
            let payload = reports.flatMap { $0[3..<31] }
            let wired = try F75MaxMacros.payload(for: library)
            XCTAssertEqual(Array(payload.prefix(used)), Array(wired.prefix(used)))
            for report in reports {
                XCTAssertEqual(report[31], report.prefix(31).reduce(0, &+))
            }
        }
    }

    func testPersistentAndLiveLightingKeepDistinctLayouts() {
        let indices = F75MaxLighting.orderedLEDs
        XCTAssertEqual(indices.count, Set(indices).count)
        XCTAssertEqual(Array(indices.suffix(8)), [94, 95, 96, 97, 98, 99, 100, 102])
        let table = F75MaxLighting.persistentTable(colors: [95: 0xff0000, 96: 0x00ff00])
        XCTAssertEqual(Array(table[380..<388]), [95, 255, 0, 0, 96, 0, 255, 0])
        XCTAssertEqual(Array(table.suffix(2)), [0xaa, 0x55])
        let frame = F75MaxLighting.realtimeFrame(color: 0x012345)
        XCTAssertEqual(frame.count, 512)
        XCTAssertEqual(Array(frame.prefix(8)), [1, 1, 0x23, 0x45, 2, 1, 0x23, 0x45])
        XCTAssertTrue(frame.dropFirst(indices.count * 4).allSatisfy { $0 == 0 })
    }

    func testWirelessPerKeyReportsCarryThePersistentTableInOrder() {
        let colors: [Int: UInt32] = [1: 0xff00ff, 95: 0x012345]
        let reports = AulaWirelessReports.perKeyReports(colors: colors, brightness: 3)
        XCTAssertEqual(reports.count, 22)
        XCTAssertEqual(Array(reports[0].prefix(4)), [0x05, 0x10, 0, 0x80])
        XCTAssertEqual(reports[0][12], 3)
        XCTAssertEqual(Array(reports[21].prefix(3)), [0x14, 0x10, 20])
        let chunks = reports.dropFirst().enumerated().flatMap { index, report in
            XCTAssertEqual(report[2], UInt8(index))
            return report[3..<3 + Int(report[1])]
        }
        XCTAssertEqual(chunks, F75MaxLighting.persistentTable(colors: colors))
        for report in reports {
            XCTAssertEqual(report.count, 32)
            XCTAssertEqual(report[31], report.prefix(31).reduce(0, &+))
        }
    }

    func testWirelessPerKeyStopsWhenAChunkIsNotAcknowledged() {
        var headers: [[UInt8]] = []
        XCTAssertThrowsError(try AulaWirelessReports.writePerKey(colors: [:], brightness: 3, send: {
            headers.append(Array($0.prefix(3)))
        }, waitFor: { $0[0] == 0x05 }))
        XCTAssertEqual(headers, [[0x20, 0x01, 0], [0x05, 0x10, 0]] +
            Array(repeating: [0x14, 0x1c, 0], count: 4))
    }

    func testCPUColorsClampAtThresholds() {
        XCTAssertEqual(F75MaxLighting.cpuColor(load: 0), 0x00ff00)
        XCTAssertEqual(F75MaxLighting.cpuColor(load: 0.20), 0x00ff00)
        XCTAssertEqual(F75MaxLighting.cpuColor(load: 0.55), 0xffff00)
        XCTAssertEqual(F75MaxLighting.cpuColor(load: 0.90), 0xff0000)
        XCTAssertEqual(F75MaxLighting.cpuColor(load: 1), 0xff0000)
    }

    func testCPUJumpFollowsPaletteAndStopsSendingWhenStable() {
        var lighting = CPULighting()
        XCTAssertNil(lighting.nextColor(load: nil, at: -2))
        XCTAssertEqual(lighting.nextColor(load: 0.20, at: -1), 0x00ff00)
        XCTAssertNil(lighting.nextColor(load: 0.90, at: 0))
        XCTAssertEqual(lighting.nextColor(load: nil, at: 0.1), 0x50ff00)
        XCTAssertEqual(lighting.nextColor(load: nil, at: 0.2), 0xffff00)
        XCTAssertEqual(lighting.nextColor(load: 1, at: 0.3), 0xff5000)
        XCTAssertEqual(lighting.nextColor(load: nil, at: 0.4), 0xff0000)
        XCTAssertNil(lighting.nextColor(load: 1, at: 1))
    }

    func testCPUTransitionReversesFromCurrentColor() {
        var lighting = CPULighting()
        XCTAssertEqual(lighting.nextColor(load: 0, at: -1), 0x00ff00)
        XCTAssertNil(lighting.nextColor(load: 1, at: 0))
        XCTAssertEqual(lighting.nextColor(load: nil, at: 0.1), 0x50ff00)
        XCTAssertNil(lighting.nextColor(load: 0, at: 0.1))
        XCTAssertEqual(lighting.nextColor(load: .nan, at: 0.3), 0x28ff00)
        XCTAssertEqual(lighting.nextColor(load: nil, at: 0.6), 0x00ff00)
    }

    func testWirelessCPUCoalescesUpdatesAndGraduallyCrossesThePalette() {
        var lighting = WirelessCPULighting()
        XCTAssertNil(lighting.nextColor(load: .nan, at: 0))
        XCTAssertEqual(lighting.nextColor(load: 0.2, at: 0), 0x00ff00)
        XCTAssertNil(lighting.nextColor(load: 0.9, at: 0.9))
        XCTAssertEqual(lighting.nextColor(load: 0.9, at: 1), 0x92ff00)
        XCTAssertEqual(lighting.nextColor(load: 0.9, at: 2), 0xffdb00)
        XCTAssertEqual(lighting.nextColor(load: 0.9, at: 3), 0xff4900)
        XCTAssertEqual(lighting.nextColor(load: 0.9, at: 4), 0xff0000)
        XCTAssertNil(lighting.nextColor(load: 0.88, at: 5))
    }

    func testWirelessCPULightingRestoresPerKeyModeAfterFailedUpdate() {
        let perKey = LightingSettings(mode: 0x80, brightness: 3, speed: 0, direction: 0,
                                     colorful: false, red: 0, green: 0, blue: 0)
        var reports: [[UInt8]] = []
        var colors = [UInt32(0x00ff00)].makeIterator()
        XCTAssertThrowsError(try AulaWirelessReports.runCPULighting(
            restore: perKey, brightness: 5, nextColor: { colors.next() }
        ) { report in
            reports.append(report)
            if reports.count == 1 { throw AulaError.hidFailed("test update", -1) }
        })
        XCTAssertEqual(reports.map { Array($0.prefix(7)) },
                       [[0x05, 0x10, 0, 1, 0, 255, 0], [0x05, 0x10, 0, 0x80, 0, 0, 0]])
        XCTAssertEqual(reports.last?[12], 3)
    }
}
