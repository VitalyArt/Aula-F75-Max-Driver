import AulaCore
@preconcurrency import CoreBluetooth
import Foundation
import IOKit
import IOKit.hid

struct BluetoothKeyboardBattery: Equatable, Sendable {
    var connected = false
    var percent: Int?

    static func read() -> Self {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"),
                                           &iterator) == KERN_SUCCESS else { return Self() }
        defer { IOObjectRelease(iterator) }

        var result = Self()
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { return result }
            defer { IOObjectRelease(device) }
            guard let transport = property(device, kIOHIDTransportKey) as? String,
                  transport.lowercased().hasPrefix("bluetooth"),
                  let product = property(device, kIOHIDProductKey) as? String,
                  F75MaxKeymap.matchesBluetoothProduct(product) else { continue }
            result.connected = true
            if let percent = batteryPercent(device) {
                result.percent = percent
                return result
            }
        }
    }

    private static func property(_ service: io_registry_entry_t, _ key: String) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func batteryPercent(_ device: io_registry_entry_t) -> Int? {
        let value = IORegistryEntrySearchCFProperty(device, kIOServicePlane, "BatteryPercent" as CFString,
                                                   kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively))
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFNumberGetTypeID(),
              (0...100).contains(number.intValue) else { return nil }
        return number.intValue
    }
}

@MainActor
final class BluetoothBatteryMonitor: NSObject, @preconcurrency CBCentralManagerDelegate,
                                      @preconcurrency CBPeripheralDelegate {
    private let batteryService = CBUUID(string: "180F")
    private let batteryLevel = CBUUID(string: "2A19")
    private let hidService = CBUUID(string: "1812")
    private var central: CBCentralManager?
    private var keyboard: CBPeripheral?
    private var level: CBCharacteristic?
    private var lastDiscovery: ContinuousClock.Instant?
    private var subscriptionStarted: ContinuousClock.Instant?
    private var readPending = false
    private var receivedNotification = false
    private var lastRead: ContinuousClock.Instant?
    private var battery = BluetoothKeyboardBattery()
    var onChange: ((BluetoothKeyboardBattery) -> Void)?

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
    }

    func stop() {
        if let keyboard { central?.cancelPeripheralConnection(keyboard) }
        reset()
        central?.delegate = nil
        central = nil
    }

    func refresh(force: Bool = false) {
        guard let central, central.state == .poweredOn else { return }
        let devices = central.retrieveConnectedPeripherals(withServices: [batteryService, hidService])
        guard let device = devices.first(where: {
            F75MaxKeymap.matchesBluetoothProduct($0.name ?? "")
        }) else {
            if let keyboard { central.cancelPeripheralConnection(keyboard) }
            reset()
            return
        }
        if let keyboard, keyboard.identifier == device.identifier {
            if let level {
                readLevel(level, on: keyboard, force: force)
            } else if keyboard.state == .connected {
                discoverBattery(on: keyboard, force: force)
            }
            return
        }
        connect(device, using: central)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { refresh() } else { reset() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === keyboard else { return }
        discoverBattery(on: peripheral, force: true)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        if peripheral === keyboard { reset() }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === keyboard { clearPeripheral() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === keyboard, error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == batteryService }) else { return }
        peripheral.discoverCharacteristics([batteryLevel], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === keyboard, error == nil,
              let characteristic = service.characteristics?.first(where: { $0.uuid == batteryLevel }) else { return }
        level = characteristic
        if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
            // The F75 Max can return a stale value on read while delivering current values as notifications.
            subscriptionStarted = ContinuousClock().now
            peripheral.setNotifyValue(true, for: characteristic)
        } else {
            readLevel(characteristic, on: peripheral, force: true)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === keyboard, characteristic === level else { return }
        let wasReading = readPending
        readPending = false
        guard error == nil, let value = characteristic.value, value.count == 1, let percent = value.first, percent <= 100 else { return }
        // CoreBluetooth delivers reads and notifications through the same callback.
        // A fallback read must not disable subsequent manual refreshes.
        if characteristic.isNotifying && !wasReading { receivedNotification = true }
        publish(BluetoothKeyboardBattery(connected: true, percent: Int(percent)))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === keyboard, characteristic === level else { return }
        if error != nil || !characteristic.isNotifying {
            receivedNotification = false
            if characteristic.properties.contains(.read) {
                readLevel(characteristic, on: peripheral, force: true)
            } else {
                level = nil
            }
        }
    }

    private func connect(_ device: CBPeripheral, using central: CBCentralManager) {
        if let keyboard { central.cancelPeripheralConnection(keyboard) }
        clearPeripheral()
        keyboard = device
        device.delegate = self
        publish(BluetoothKeyboardBattery(connected: true))
        central.connect(device)
    }

    private func readLevel(_ characteristic: CBCharacteristic, on peripheral: CBPeripheral, force: Bool) {
        let properties = characteristic.properties
        guard properties.contains(.read), !receivedNotification else { return }
        let now = ContinuousClock().now
        if !force, let previous = lastRead ?? subscriptionStarted, previous.duration(to: now) < .seconds(30) { return }
        if readPending, let lastRead, lastRead.duration(to: now) < .seconds(10) { return }
        readPending = true
        lastRead = now
        peripheral.readValue(for: characteristic)
    }

    private func discoverBattery(on peripheral: CBPeripheral, force: Bool) {
        let now = ContinuousClock().now
        if !force, let lastDiscovery, lastDiscovery.duration(to: now) < .seconds(15) { return }
        lastDiscovery = now
        peripheral.discoverServices([batteryService])
    }

    private func clearPeripheral() {
        keyboard?.delegate = nil
        keyboard = nil
        level = nil
        lastDiscovery = nil
        receivedNotification = false
        readPending = false
        subscriptionStarted = nil
        lastRead = nil
    }

    private func reset() {
        clearPeripheral()
        publish(BluetoothKeyboardBattery())
    }

    private func publish(_ update: BluetoothKeyboardBattery) {
        guard battery != update else { return }
        battery = update
        onChange?(update)
    }
}
