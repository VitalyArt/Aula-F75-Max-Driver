import Foundation
import XCTest
@testable import AulaCore

final class KeymapTests: XCTestCase {
    func testBluetoothProductRecognizesPairingSlots() {
        for name in ["AULA F75 Max", "AULA F75 Max-1", "AULA F75 Max-2", "AULA F75Max-3"] {
            XCTAssertTrue(F75MaxKeymap.matchesBluetoothProduct(name))
        }
        for name in ["AULA F75", "AULA F75 Max-4", "AULA F75 Max Pro"] {
            XCTAssertFalse(F75MaxKeymap.matchesBluetoothProduct(name))
        }
    }

    func testBaseLayerMatchesVendorRecordFormat() throws {
        let transaction = try F75MaxKeymap.transaction(
            for: .base,
            assignments: ["Q": .key(0x0f), "Caps": .key(0xe0), "Backspace": .media(0x0192)]
        )
        var expected = [UInt8](repeating: 0, count: 576)
        expected.replaceSubrange(152..<156, with: [0x02, 0, 0x0f, 0])
        expected.replaceSubrange(220..<224, with: [0x02, 1, 0, 0])
        expected.replaceSubrange(412..<416, with: [0x03, 0x92, 0x01, 0])
        expected.replaceSubrange(574..<576, with: [0xaa, 0x55])

        XCTAssertEqual(transaction.pages.map(\.count), Array(repeating: 64, count: 9))
        XCTAssertEqual(transaction.pages.flatMap { $0 }, expected)
        XCTAssertEqual(transaction.select, command(0x11, count: 9))
    }

    func testLocalProfileKeepsLayersIndependentAndRestoresOneKey() throws {
        var profile = KeymapProfile()
        profile[.base] = ["Q": .key(0x0f), "A": .key(0x05)]
        profile[.fn] = ["Q": .media(0x00cd)]
        profile[.base]["Q"] = nil
        let restored = try JSONDecoder().decode(KeymapProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(restored[.base], ["A": .key(0x05)])
        XCTAssertEqual(restored[.fn], ["Q": .media(0x00cd)])

        let base = try F75MaxKeymap.transaction(for: .base, assignments: restored[.base])
        XCTAssertEqual(Array(base.pages.flatMap { $0 }[152..<156]), [0, 0, 0, 0])
        XCTAssertEqual(Array(base.pages.flatMap { $0 }[224..<228]), [2, 0, 5, 0])
        let fn = try F75MaxKeymap.transaction(for: .fn, assignments: restored[.fn])
        XCTAssertEqual(fn.select, command(0x27, count: 9))
        XCTAssertEqual(Array(fn.pages.flatMap { $0 }[152..<156]), [3, 0xcd, 0, 0])
    }

    func testPhysicalLayoutExcludesLayerSwitchAndRejectsUnknownAssignments() throws {
        let ids = KeyboardLayout.f75Max.keys.map(\.id)
        let indices = ids.compactMap(F75MaxKeymap.index(for:))
        XCTAssertEqual(indices.count, ids.count - 1)
        XCTAssertEqual(Set(indices).count, indices.count)
        XCTAssertNil(F75MaxKeymap.index(for: "Fn"))
        XCTAssertThrowsError(try F75MaxKeymap.transaction(for: .base, assignments: ["Fn": .key(0x29)]))
        XCTAssertThrowsError(try F75MaxKeymap.transaction(for: .base, assignments: ["Esc": .key(0)]))
        XCTAssertTrue(F75MaxKeymap.matchesProduct("AULA F75Max"))
        XCTAssertFalse(F75MaxKeymap.matchesProduct("AULA F108Pro"))
        XCTAssertFalse(F75MaxKeymap.matchesProduct("AULA F75Max ISO"))
    }

    func testTransferAcknowledgesCommandsAndStopsBeforeCommitWhenPageFails() throws {
        let transaction = try F75MaxKeymap.transaction(for: .fn, assignments: ["Q": .key(0x0f)])
        var reports: [[UInt8]] = []
        var confirmed: [Int] = []
        func confirm(_ packet: [UInt8]) {
            confirmed.append(reports.count)
            reports.append(packet)
        }

        try transaction.write(sendConfirmed: confirm, send: { reports.append($0) })
        XCTAssertEqual(confirmed, [0, 1, 11])
        XCTAssertEqual(reports, [command(0x18), command(0x27, count: 9)]
            + transaction.pages + [command(0x02), command(0xf0)])

        reports.removeAll()
        confirmed.removeAll()
        XCTAssertThrowsError(try transaction.write(sendConfirmed: confirm, send: { _ in
            throw TestError.disconnected
        }))
        XCTAssertEqual(reports, [command(0x18), command(0x27, count: 9)])
    }

    private func command(_ opcode: UInt8, count: UInt8 = 0) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: 64)
        packet[0] = 0x04
        packet[1] = opcode
        packet[8] = count
        return packet
    }

    private enum TestError: Error {
        case disconnected
    }
}
