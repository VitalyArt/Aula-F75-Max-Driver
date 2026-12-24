import Foundation
import IOKit.ps

// These IOKit entry points are private. Missing symbols disable only widget support.
final class DongleBatteryPublisher {
    typealias Create = @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> IOReturn
    typealias Update = @convention(c) (OpaquePointer, CFDictionary) -> IOReturn
    typealias Release = @convention(c) (OpaquePointer) -> IOReturn

    private let create: (UnsafeMutablePointer<OpaquePointer?>) -> IOReturn
    private let update: (OpaquePointer, CFDictionary) -> IOReturn
    private let release: (OpaquePointer) -> IOReturn
    private var source: OpaquePointer?

    convenience init?() {
        let scope = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let create = dlsym(scope, "IOPSCreatePowerSource"),
              let update = dlsym(scope, "IOPSSetPowerSourceDetails"),
              let release = dlsym(scope, "IOPSReleasePowerSource") else { return nil }
        self.init(create: unsafeBitCast(create, to: Create.self),
                  update: unsafeBitCast(update, to: Update.self),
                  release: unsafeBitCast(release, to: Release.self))
    }

    init(create: @escaping (UnsafeMutablePointer<OpaquePointer?>) -> IOReturn,
         update: @escaping (OpaquePointer, CFDictionary) -> IOReturn,
         release: @escaping (OpaquePointer) -> IOReturn) {
        self.create = create
        self.update = update
        self.release = release
    }

    deinit { clear() }

    func publish(_ percent: Int?) {
        guard let percent, (0...100).contains(percent) else {
            clear()
            return
        }
        if source == nil {
            var newSource: OpaquePointer?
            guard create(&newSource) == kIOReturnSuccess else { return }
            source = newSource
        }
        guard let source else { return }
        let details: [String: Any] = [
            kIOPSTypeKey: "Accessory Source", kIOPSNameKey: "AULA F75 Max",
            "Accessory Category": "Keyboard", "Accessory Identifier": "AULA-F75-Max-2.4G",
            kIOPSTransportTypeKey: kIOPSUSBTransportType,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSIsPresentKey: true, kIOPSIsChargingKey: false,
            kIOPSMaxCapacityKey: 100, kIOPSCurrentCapacityKey: percent
        ]
        if update(source, details as CFDictionary) != kIOReturnSuccess { clear() }
    }

    private func clear() {
        if let source { _ = release(source) }
        source = nil
    }
}
