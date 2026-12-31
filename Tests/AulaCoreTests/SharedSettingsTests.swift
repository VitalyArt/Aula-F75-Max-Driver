import Foundation
import XCTest
@testable import AulaCore

final class SharedSettingsTests: XCTestCase {
    private func assertRestrictionBytes(_ report: [UInt8], _ expected: UInt8, file: StaticString = #filePath, line: UInt = #line) {
        for index in 4...7 {
            XCTAssertEqual(report[index], expected, "byte \(index)", file: file, line: line)
        }
    }

    func testLatencyKeepsPreviouslyAppliedGameMode() {
        var settings = AulaSharedSettings()
        settings.applyGameMode(enabled: true)

        settings.applyPerformance(responseLevel: 5, sleepTime: 0)
        let report = settings.report()

        XCTAssertEqual(report[11], 5, "response level applied")
        XCTAssertEqual(report[9], 0, "sleep time applied")
        XCTAssertEqual(report[12], 1, "Game Mode preserved")
        XCTAssertEqual(report[13], 1, "Alt+Tab lock preserved")
        XCTAssertEqual(report[14], 1, "Alt+F4 lock preserved")
        XCTAssertEqual(report[15], 1, "Win lock preserved")
        assertRestrictionBytes(report, 1)
        let checksum = report.prefix(31).reduce(UInt8(0)) { $0 &+ $1 }
        XCTAssertEqual(report[31], checksum, "checksum")
    }

    func testLatencyKeepsIndividualLocksAndFn() {
        var settings = AulaSharedSettings()
        settings.fnSwitch = 1
        settings.disableWin = 1

        settings.applyPerformance(responseLevel: 2, sleepTime: 3)
        let report = settings.report()

        XCTAssertEqual(report[8], 1, "Fn is preserved, not forced to Hold or Toggle")
        XCTAssertEqual(report[12], 0)
        XCTAssertEqual(report[13], 0)
        XCTAssertEqual(report[14], 0)
        XCTAssertEqual(report[15], 1, "individual Win lock preserved")
        assertRestrictionBytes(report, 1)
    }

    func testGameModeKeepsPreviouslyAppliedLatency() {
        var settings = AulaSharedSettings()
        settings.applyPerformance(responseLevel: 4, sleepTime: 3)

        settings.applyGameMode(enabled: true)
        let report = settings.report()

        XCTAssertEqual(report[11], 4, "response level preserved")
        XCTAssertEqual(report[9], 3, "sleep time preserved")
        XCTAssertEqual(report[12], 1)
        XCTAssertEqual(report[13], 1)
        XCTAssertEqual(report[14], 1)
        XCTAssertEqual(report[15], 1)
        assertRestrictionBytes(report, 1)
    }

    func testGameModeOffClearsRestrictionBytes() {
        var settings = AulaSharedSettings()
        settings.applyGameMode(enabled: true)
        settings.applyGameMode(enabled: false)
        let report = settings.report()

        XCTAssertEqual(report[12], 0)
        XCTAssertEqual(report[13], 0)
        XCTAssertEqual(report[14], 0)
        XCTAssertEqual(report[15], 0)
        assertRestrictionBytes(report, 0)
    }

    func testRestrictionBytesFollowEffectiveRestrictionState() {
        var settings = AulaSharedSettings()
        assertRestrictionBytes(settings.report(), 0)

        settings.disableAltTab = 1
        assertRestrictionBytes(settings.report(), 1)

        settings.disableAltTab = 0
        assertRestrictionBytes(settings.report(), 0)
    }
}
