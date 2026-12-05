import AppKit
import IOKit.hid
import os

extension Notification.Name {
    /// The DPI presets, the active one or the mice found changed (main thread).
    static let mouseDPIChanged = Notification.Name("HyperSpace.mouseDPIChanged")
}

/// A move between the DPI presets: the `dpi` action.
enum DPIStep: Equatable {
    case next, previous
    /// 0-based.
    case preset(Int)

    /// The preset it goes to from `active`, among `count`; nil when there is none.
    func index(from active: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        switch self {
        case .next: return (active + 1) % count
        case .previous: return (active - 1 + count) % count
        case .preset(let index): return index < count ? index : nil
        }
    }
}

/// The DPI presets of `mouse.dpi`, set on Logitech mice over HID++ (feature 0x2201, Adjustable
/// DPI). The mice are looked for from launch; the active preset is set on every such mouse found, and again when one connects (a
/// mouse waking up, a receiver plugged in) and after the Mac wakes. Mice without onboard
/// memory keep only the DPI they were last given; this is what gives it back.
///
/// All device I/O is on `work` (one request at a time, each waiting for its reply); the
/// reports come in on `reports`. With no presets the mice are found but never written to.
final class MouseDPI {
    static let shared = MouseDPI()

    /// A mouse whose DPI can be set.
    struct Mouse: Equatable {
        let name: String
        let range: DPIRange
    }

    /// Main thread state.
    private(set) var presets: [Int] = []
    private(set) var active = 0
    private(set) var mice: [Mouse] = []
    /// Called with the DPI, the preset index and their count when a `dpi` action switches.
    var onSwitch: ((Int, Int, Int) -> Void)?

    private static let activeKey = "mouseDPIPreset"
    private static let replyTimeout: DispatchTimeInterval = .milliseconds(1500)
    private static let reconnectSettle: DispatchTimeInterval = .milliseconds(600)
    private static let wakeSettle: DispatchTimeInterval = .seconds(3)

    private let work = DispatchQueue(label: "HyperSpace.dpi")
    private let reports = DispatchQueue(label: "HyperSpace.dpi.reports")
    private var manager: IOHIDManager?
    private var wakeObserver: NSObjectProtocol?

    /// A mouse found, with what setting its DPI takes. Work queue only.
    private struct Target {
        let device: IOHIDDevice
        let location: Int
        let index: UInt8
        let feature: UInt8
        let sensors: Int
        let name: String
        let range: DPIRange
        /// The index of its reprogrammable controls feature, when it has a DPI button that
        /// can be diverted: with presets, the button moves to the next one.
        let buttonFeature: UInt8?
    }
    private var targets: [Target] = []
    /// The DPI to set: nil while stopped. Work queue only.
    private var wanted: Int?

    /// The request waiting for its reply, answered from the reports queue.
    private final class Pending {
        let device: IOHIDDevice
        let request: [UInt8]
        let done = DispatchSemaphore(value: 0)
        var reply: HIDPP.Reply?

        init(device: IOHIDDevice, request: [UInt8]) {
            self.device = device
            self.request = request
        }
    }
    private let pending = OSAllocatedUnfairLock<Pending?>(initialState: nil)

    /// A mouse whose DPI button is diverted to us, as its events name it.
    private struct ButtonSource: Hashable {
        let device: ObjectIdentifier
        let index: UInt8
        let feature: UInt8
    }
    /// The diverted DPI buttons, and whether each is held: written on the work queue, read
    /// by the reports queue.
    private let buttons = OSAllocatedUnfairLock<[ButtonSource: Bool]>(initialState: [:])

    private init() {}

    // MARK: - Main thread

    /// The presets of the config: with none the mice keep the DPI they have.
    func apply(_ presets: [Int]) {
        let changed = presets != self.presets
        self.presets = presets
        active = min(max(UserDefaults.standard.integer(forKey: Self.activeKey), 0), max(presets.count - 1, 0))
        if changed {
            push()
            NotificationCenter.default.post(name: .mouseDPIChanged, object: self)
        }
    }

    /// The `dpi` action: only with a mouse found, which then shows the indicator.
    func perform(_ step: DPIStep) {
        guard !mice.isEmpty, let index = step.index(from: active, count: presets.count) else { return }
        select(index)
        onSwitch?(presets[index], index, presets.count)
    }

    /// Makes preset `index` the active one (the settings' choice, or an action).
    func select(_ index: Int) {
        guard presets.indices.contains(index) else { return }
        active = index
        UserDefaults.standard.set(index, forKey: Self.activeKey)
        push()
        NotificationCenter.default.post(name: .mouseDPIChanged, object: self)
    }

    var debugLine: String {
        let found = mice.isEmpty ? "no Logitech mouse found" : mice.map { "\($0.name) (\($0.range.summary))" }.joined(separator: ", ")
        guard !presets.isEmpty else { return "Mouse DPI: no presets; \(found)" }
        return "Mouse DPI: \(presets[active]) (preset \(active + 1) of \(presets.count)); \(found)"
    }

    /// On quit: the DPI buttons go back to the mice, which would otherwise ignore them until
    /// they reconnect. Waits for it (a second or so at most per mouse).
    func releaseButtons() {
        work.sync { [self] in
            guard wanted != nil else { return }
            targets.forEach { divert($0, false) }
        }
    }

    /// The active preset goes to every mouse found; none (no presets) leaves them alone.
    private func push() {
        let dpi = presets.isEmpty ? nil : presets[active]
        work.async { [self] in
            let was = wanted
            wanted = dpi
            guard let dpi else {
                // No presets: the DPI button goes back to the mouse.
                if was != nil { targets.forEach { divert($0, false) } }
                return
            }
            for target in targets {
                if was == nil { divert(target, true) }
                set(target, dpi)
            }
        }
    }

    /// Starts looking for Logitech mice (at launch): they are only asked what they are until
    /// there are presets. Nothing is polled: IOKit tells when a receiver or a mouse appears.
    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = HIDPP.usagePages.map {
            [kIOHIDVendorIDKey: HIDPP.vendorID, kIOHIDPrimaryUsagePageKey: $0] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        // The shared instance lives as long as the app.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseDPI>.fromOpaque(context).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseDPI>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, sender, _, _, report, length in
            guard let context, let sender else { return }
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            Unmanaged<MouseDPI>.fromOpaque(context).takeUnretainedValue().received(bytes, from: device)
        }, context)
        IOHIDManagerSetDispatchQueue(manager, reports)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess { log.error("mouse DPI: cannot open the Logitech devices (IOKit error \(result))") }
        IOHIDManagerActivate(manager)
        self.manager = manager
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            work.asyncAfter(deadline: .now() + Self.wakeSettle) {
                guard let dpi = self.wanted else { return }
                for target in self.targets {
                    self.divert(target, true)
                    self.set(target, dpi)
                }
            }
        }
    }

    // MARK: - Reports queue

    private func added(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        // Behind a receiver (Unifying, Bolt, Lightspeed) a device has an index of its own.
        let indexes = product.localizedCaseInsensitiveContains("receiver") ? Array(HIDPP.receiverIndexes) : [HIDPP.directIndex]
        log.info("mouse DPI: looking behind \(product, privacy: .public)")
        work.async { [self] in
            for index in indexes { probe(device, index: index) }
        }
    }

    private func removed(_ device: IOHIDDevice) {
        work.async { [self] in
            targets.removeAll { CFEqual($0.device, device) }
            buttons.withLock { $0 = $0.filter { $0.key.device != ObjectIdentifier(device) } }
            publish()
        }
    }

    private func received(_ report: [UInt8], from device: IOHIDDevice) {
        pending.withLock { pending in
            guard let waiting = pending, CFEqual(waiting.device, device),
                  let reply = HIDPP.reply(to: waiting.request, in: report) else { return }
            waiting.reply = reply
            pending = nil
            waiting.done.signal()
        }
        // The diverted DPI button: pressed (not held from before) moves to the next preset.
        if report.count > 3, report[0] == HIDPP.longReportID {
            let source = ButtonSource(device: ObjectIdentifier(device), index: report[1], feature: report[2])
            let pressed: Bool? = buttons.withLock { buttons in
                guard let held = buttons[source], let controls = HIDPP.heldControls(in: report, featureIndex: source.feature) else { return nil }
                let down = controls.contains(HIDPP.dpiSwitchControl)
                buttons[source] = down
                return down && !held
            }
            if pressed == true { DispatchQueue.main.async { [self] in perform(.next) } }
        }
        // A mouse that connected (woke up, switched on) gets the DPI again, once its link settled.
        if let notice = HIDPP.connection(in: report), notice.linked {
            work.asyncAfter(deadline: .now() + Self.reconnectSettle) { [self] in
                probe(device, index: notice.index)
            }
        }
    }

    // MARK: - Work queue

    /// Asks device `index` for its Adjustable DPI feature: a mouse that has one is a target,
    /// and gets the wanted DPI.
    private func probe(_ device: IOHIDDevice, index: UInt8) {
        let first = send(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.adjustableDPI.rawValue)))
        log.debug("mouse DPI: device \(index) answers \(String(describing: first), privacy: .public)")
        guard case .ok(let found)? = first,
              let feature = found.first, feature != 0,
              case .ok(let count)? = send(device, index, feature, function: 0),
              case .ok(let list)? = send(device, index, feature, function: 1, [0]),
              let range = DPIRange(listReply: list) else { return }
        let location = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int ?? 0
        let target = Target(device: device, location: location, index: index, feature: feature,
                            sensors: max(Int(count.first ?? 1), 1), name: name(of: device, index: index), range: range,
                            buttonFeature: dpiButtonFeature(of: device, index: index))
        // One per mouse: a receiver may show as more than one HID device.
        targets.removeAll { CFEqual($0.device, device) && $0.index == index || $0.location == location && location != 0 && $0.index == index }
        targets.append(target)
        publish()
        if let dpi = wanted {
            divert(target, true)
            set(target, dpi)
        }
    }

    /// The index of the reprogrammable controls feature, when the mouse has a DPI button that
    /// can be diverted.
    private func dpiButtonFeature(of device: IOHIDDevice, index: UInt8) -> UInt8? {
        guard case .ok(let found)? = send(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.reprogControls.rawValue))),
              let feature = found.first, feature != 0,
              case .ok(let count)? = send(device, index, feature, function: 0), let controls = count.first else { return nil }
        for control in 0..<controls {
            guard case .ok(let info)? = send(device, index, feature, function: 1, [control]),
                  let (id, flags) = HIDPP.control(in: info) else { continue }
            if id == HIDPP.dpiSwitchControl { return flags & HIDPP.divertableFlag != 0 ? feature : nil }
        }
        return nil
    }

    /// Sends the DPI button's presses to us (`on`), or gives it back to the mouse. Not kept by
    /// the mouse: done again whenever it gets the DPI after connecting.
    private func divert(_ target: Target, _ on: Bool) {
        guard let feature = target.buttonFeature else { return }
        let source = ButtonSource(device: ObjectIdentifier(target.device), index: target.index, feature: feature)
        let reply = send(target.device, target.index, feature, function: 3, HIDPP.reporting(control: HIDPP.dpiSwitchControl, divert: on))
        guard case .ok? = reply else {
            log.info("mouse DPI: \(target.name, privacy: .public) kept its DPI button (\(String(describing: reply), privacy: .public))")
            return
        }
        buttons.withLock { buttons in
            if on { buttons[source] = buttons[source] ?? false } else { buttons[source] = nil }
        }
        log.info("mouse DPI: \(target.name, privacy: .public) DPI button \(on ? "switches the presets" : "back to the mouse", privacy: .public)")
    }

    private func set(_ target: Target, _ dpi: Int) {
        let value = target.range.nearest(dpi)
        for sensor in 0..<target.sensors {
            let reply = send(target.device, target.index, target.feature, function: 3, [UInt8(sensor)] + HIDPP.uint16(value))
            guard case .ok? = reply else {
                log.info("mouse DPI: \(target.name, privacy: .public) did not take \(value) DPI (\(String(describing: reply), privacy: .public))")
                return
            }
        }
        log.info("mouse DPI: \(target.name, privacy: .public) set to \(value) DPI")
    }

    /// The device's name (feature 0x0005), else the HID product name.
    private func name(of device: IOHIDDevice, index: UInt8) -> String {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Logitech mouse"
        guard case .ok(let found)? = send(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.deviceName.rawValue))),
              let feature = found.first, feature != 0,
              case .ok(let count)? = send(device, index, feature, function: 0), let length = count.first, length > 0 else { return product }
        var bytes: [UInt8] = []
        while bytes.count < Int(length), case .ok(let part)? = send(device, index, feature, function: 1, [UInt8(bytes.count)]) {
            bytes += part.prefix(Int(length) - bytes.count)
        }
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .controlCharacters.union(.whitespaces))
        // Some report it in capitals ("LIFT VERTICAL ERGONOMIC MOUSE").
        return name.isEmpty ? product : name == name.uppercased() ? name.capitalized : name
    }

    /// Sends one request and waits for its reply; nil when the device does not answer.
    private func send(_ device: IOHIDDevice, _ index: UInt8, _ feature: UInt8, function: UInt8, _ params: [UInt8] = []) -> HIDPP.Reply? {
        let request = HIDPP.request(index: index, featureIndex: feature, function: function, params: params)
        let waiting = Pending(device: device, request: request)
        pending.withLock { $0 = waiting }
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(HIDPP.longReportID), request, request.count)
        guard result == kIOReturnSuccess else {
            log.debug("mouse DPI: send failed (IOKit error \(result))")
            pending.withLock { $0 = nil }
            return nil
        }
        _ = waiting.done.wait(timeout: .now() + Self.replyTimeout)
        return pending.withLock { pending in
            if pending === waiting { pending = nil }
            return waiting.reply
        }
    }

    private func publish() {
        let mice = targets.map { Mouse(name: $0.name, range: $0.range) }
        DispatchQueue.main.async { [self] in
            guard self.mice != mice else { return }
            self.mice = mice
            NotificationCenter.default.post(name: .mouseDPIChanged, object: self)
        }
    }
}
