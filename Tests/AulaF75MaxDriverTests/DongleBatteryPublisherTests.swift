import IOKit.ps
import XCTest
@testable import AulaF75MaxDriver

final class DongleBatteryPublisherTests: XCTestCase {
    func testSourceLifecycle() {
        var created = 0
        var released = 0
        var levels = [Int]()
        let publisher = DongleBatteryPublisher(create: { pointer in
            created += 1
            pointer.pointee = OpaquePointer(bitPattern: created)
            return kIOReturnSuccess
        }, update: { _, details in
            let values = details as NSDictionary
            XCTAssertEqual(values["Accessory Category"] as? String, "Keyboard")
            XCTAssertEqual(values[kIOPSNameKey] as? String, "AULA F75 Max")
            levels.append(values[kIOPSCurrentCapacityKey] as? Int ?? -1)
            return levels.count == 3 ? kIOReturnError : kIOReturnSuccess
        }, release: { _ in
            released += 1
            return kIOReturnSuccess
        })
        publisher.publish(nil)
        publisher.publish(101)
        publisher.publish(100)
        publisher.publish(0)
        XCTAssertEqual(created, 1)
        publisher.publish(nil)
        publisher.publish(nil)
        XCTAssertEqual(released, 1)
        publisher.publish(50) // Failed update must release the source.
        XCTAssertEqual(released, 2)
        publisher.publish(49)
        XCTAssertEqual(created, 3)
        publisher.publish(-1)
        XCTAssertEqual(released, 3)
        XCTAssertEqual(levels, [100, 0, 50, 49])
    }
}
