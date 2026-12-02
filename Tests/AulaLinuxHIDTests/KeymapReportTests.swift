import XCTest
@testable import AulaLinuxHID

final class KeymapReportTests: XCTestCase {
    func testAcceptsRawAndReportIDPrefixedHidapiAcknowledgements() {
        let request: [UInt8] = [4, 0x27]
        let reply: [UInt8] = [4, 0x27, 0, 1]
        XCTAssertTrue(LinuxHIDBackend.isKeymapAcknowledgement(reply[...], for: request))
        XCTAssertTrue(LinuxHIDBackend.isKeymapAcknowledgement(([0] + reply)[...], for: request))
        XCTAssertFalse(LinuxHIDBackend.isKeymapAcknowledgement(reply.dropLast(), for: request))
        XCTAssertFalse(LinuxHIDBackend.isKeymapAcknowledgement(reply[...], for: [4, 0x11]))
        XCTAssertFalse(LinuxHIDBackend.isKeymapAcknowledgement([4, 0x27, 0, 0][...], for: request))
    }
}
