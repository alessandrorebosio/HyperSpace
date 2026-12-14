import Foundation
import IOKit

/// Battery level of a wireless keyboard, mouse or trackpad.
struct PeripheralBattery: Equatable {
    /// In the order the menu lists them.
    enum Kind: Int, Comparable {
        case keyboard, mouse, trackpad, other

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    let name: String
    let kind: Kind
    let percent: Int
    let charging: Bool

    var isLow: Bool { percent <= 15 && !charging }

    /// SF Symbol for the device.
    var symbol: String {
        switch kind {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
}

/// Reads the battery of Bluetooth input devices from the IOKit registry: Apple's devices report
/// it on their `AppleDeviceManagementHIDEventService`, other Bluetooth LE devices (the HID battery
/// service) on their `IOHIDDevice`. Read on demand (when the menu opens); nothing is polled.
enum Peripherals {
    static func batteries() -> [PeripheralBattery] {
        var found: [PeripheralBattery] = []
        // An Apple device shows under both classes: one entry per device, by serial number
        // (or name, when it has none), so two identical devices both show.
        var seen = Set<String>()
        for serviceClass in ["AppleDeviceManagementHIDEventService", "IOHIDDevice"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(serviceClass), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                guard let battery = battery(of: service) else { continue }
                let key = property(service, "SerialNumber") as? String ?? property(service, "DeviceAddress") as? String ?? battery.name
                guard seen.insert(key).inserted else { continue }
                found.append(battery)
            }
        }
        return found.sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
    }

    private static func battery(of service: io_object_t) -> PeripheralBattery? {
        battery(percent: (property(service, "BatteryPercent") as? NSNumber)?.intValue,
                name: property(service, "Product") as? String,
                usagePage: (property(service, "PrimaryUsagePage") as? NSNumber)?.intValue,
                usage: (property(service, "PrimaryUsage") as? NSNumber)?.intValue,
                statusFlags: (property(service, "BatteryStatusFlags") as? NSNumber)?.intValue)
    }

    /// A battery from what the registry says of a device; nil without a level that makes sense.
    static func battery(percent: Int?, name: String?, usagePage: Int?, usage: Int?, statusFlags: Int?) -> PeripheralBattery? {
        guard let percent, (0...100).contains(percent) else { return nil }
        let name = name ?? "Wireless device"
        // BatteryStatusFlags: bit 1 (value 2) means charging on Apple devices.
        return PeripheralBattery(name: name, kind: kind(name: name, usagePage: usagePage, usage: usage),
                                 percent: percent, charging: (statusFlags ?? 0) & 2 != 0)
    }

    /// What a device is, by its name first (a trackpad is a pointer too), else by its HID usage:
    /// Generic Desktop (page 1) keyboard (6) or mouse (2).
    static func kind(name: String, usagePage: Int?, usage: Int?) -> PeripheralBattery.Kind {
        if name.localizedCaseInsensitiveContains("trackpad") { return .trackpad }
        if name.localizedCaseInsensitiveContains("keyboard") || (usagePage == 1 && usage == 6) { return .keyboard }
        if name.localizedCaseInsensitiveContains("mouse") || (usagePage == 1 && usage == 2) { return .mouse }
        return .other
    }

    /// A property of the service or, failing that, of the devices above it.
    private static func property(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }
}
