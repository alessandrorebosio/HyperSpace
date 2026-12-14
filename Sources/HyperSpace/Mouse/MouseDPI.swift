import AppKit
import IOKit.hid
import os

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
/// DPI). The mice are looked for from launch; the active preset is set on every such mouse
/// found, and again when one connects (a mouse waking up, a receiver plugged in) and after the
/// Mac wakes. Mice without onboard memory keep only the DPI they were last given; this is what
/// gives it back.
///
/// All device I/O is on `work` (one request at a time, each waiting for its reply); the
/// reports come in on `reports`. With no presets the mice are found but never written to.
final class MouseDPI {
    /// The DPI presets, the active one or the mice found changed (main thread).
    static let didChange = Notification.Name("HyperSpace.mouseDPIDidChange")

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
    private static let busyRetries = 2
    private static let busyDelay: TimeInterval = 0.1
    private static let reconnectSettle: DispatchTimeInterval = .milliseconds(600)
    private static let wakeSettle: DispatchTimeInterval = .seconds(3)
    /// The longest quitting waits for the DPI buttons to go back: a logout must not stall on
    /// a mouse that does not answer.
    private static let releaseDeadline: DispatchTimeInterval = .seconds(2)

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
        /// The receiver's id for the mouse, from its connection notices: another one at the
        /// same index is another mouse.
        var wirelessPID: Int?
        /// Asleep or out of reach, as far as known: quitting does not wait for it.
        var asleep = false

        /// Whether it is the mouse at `index` of `device`. A receiver may show as more than one
        /// HID device, which share its location.
        func isAt(_ device: IOHIDDevice, location: Int, index: UInt8) -> Bool {
            self.index == index && (CFEqual(self.device, device) || location != 0 && self.location == location)
        }
    }
    private var targets: [Target] = []
    /// The DPI to set: nil while stopped. Work queue only.
    private var wanted: Int?
    /// Set on quit: probes still queued are dropped and one in progress stops at its next
    /// request, so the buttons' release does not wait behind them.
    private let quitting = OSAllocatedUnfairLock(initialState: false)
    private var isQuitting: Bool { quitting.withLock { $0 } }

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

    init() {}

    // MARK: - Pure

    /// The active preset: the one saved, within the presets there are (0 with none).
    static func activePreset(saved: Int, count: Int) -> Int {
        min(max(saved, 0), max(count - 1, 0))
    }

    /// A diverted-buttons event for a DPI button that was `held` (nil: not diverted to us, so
    /// not ours to read), with `controls` held now: the button's new state, and whether this
    /// event pressed it (down, and not held from before). Nil when the event is not about it.
    static func dpiButtonEvent(held: Bool?, controls: @autoclosure () -> [Int]?) -> (down: Bool, pressed: Bool)? {
        guard let held, let controls = controls() else { return nil }
        let down = controls.contains(HIDPP.dpiSwitchControl)
        return (down, down && !held)
    }

    /// The name a mouse reports (feature 0x0005) made readable; `product` when it is empty.
    static func displayName(_ bytes: [UInt8], product: String) -> String {
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .controlCharacters.union(.whitespaces))
        // Some report it in capitals ("LIFT VERTICAL ERGONOMIC MOUSE").
        return name.isEmpty ? product : name == name.uppercased() ? name.capitalized : name
    }

    // MARK: - Main thread

    /// The presets of the config: with none the mice keep the DPI they have.
    func apply(_ presets: [Int]) {
        let changed = presets != self.presets
        self.presets = presets
        active = Self.activePreset(saved: UserDefaults.standard.integer(forKey: Self.activeKey), count: presets.count)
        if changed {
            push()
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    /// The `dpi` action: only with a mouse found, which then shows the indicator.
    func perform(_ step: DPIStep) {
        guard !mice.isEmpty, let index = step.index(from: active, count: presets.count) else { return }
        select(index)
        onSwitch?(presets[index], index, presets.count)
    }

    /// Makes preset `index` of `presets`, just saved by the settings, the active one: at once,
    /// not from the presets known before, whose value there may be another (the config's
    /// reload then brings the same ones).
    func select(_ index: Int, of presets: [Int]) {
        guard presets.indices.contains(index) else { return }
        self.presets = presets
        select(index)
    }

    /// Makes preset `index` the active one (the settings' choice, or an action).
    func select(_ index: Int) {
        guard presets.indices.contains(index) else { return }
        active = index
        UserDefaults.standard.set(index, forKey: Self.activeKey)
        push()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    var debugLine: String {
        let found = mice.isEmpty ? "no mouse with adjustable DPI found" : mice.map { "\($0.name) (\($0.range.summary))" }.joined(separator: ", ")
        guard !presets.isEmpty else { return "Mouse DPI: no presets; \(found)" }
        return "Mouse DPI: \(presets[active]) (preset \(active + 1) of \(presets.count)); \(found)"
    }

    /// On quit: the DPI buttons go back to the mice, which would otherwise ignore them until
    /// they reconnect. Waits for it, `releaseDeadline` at most: mice known to be asleep are
    /// skipped, and probes still to run are dropped.
    func releaseButtons() {
        quitting.withLock { $0 = true }
        let done = DispatchSemaphore(value: 0)
        work.async { [self] in
            defer { done.signal() }
            guard wanted != nil else { return }
            for target in targets where !target.asleep { divert(target, false) }
        }
        if done.wait(timeout: .now() + Self.releaseDeadline) == .timedOut {
            log.error("mouse DPI: quitting before every DPI button went back to its mouse")
        }
    }

    /// The active preset goes to every mouse found; none (no presets) leaves them alone.
    private func push() {
        let dpi = presets.isEmpty ? nil : presets[active]
        work.async { [self] in
            guard !isQuitting else { return }
            let was = wanted
            wanted = dpi
            guard let dpi else {
                // No presets: the DPI button goes back to the mouse.
                if was != nil { targets.forEach { divert($0, false) } }
                return
            }
            for index in targets.indices { give(index, dpi, divertButton: was == nil) }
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
        // Only the wake, not a `DeviceWatcher`: the HID manager above already reports the
        // receivers and mice appearing and going away, which a watcher would match again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            work.asyncAfter(deadline: .now() + Self.wakeSettle) {
                guard !self.isQuitting, let dpi = self.wanted else { return }
                for index in self.targets.indices { self.give(index, dpi, divertButton: true) }
            }
        }
    }

    // MARK: - Reports queue

    private func added(_ device: IOHIDDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        // Behind a receiver (Unifying, Bolt, Lightspeed) a device has an index of its own.
        let isReceiver = product.localizedCaseInsensitiveContains("receiver")
        let indexes = isReceiver ? Array(HIDPP.receiverIndexes) : [HIDPP.directIndex]
        log.info("mouse DPI: looking behind \(product, privacy: .public)")
        work.async { [self] in
            if isReceiver { askForNotices(device) }
            for index in indexes { probe(device, index: index) }
        }
    }

    private func removed(_ device: IOHIDDevice) {
        work.async { [self] in
            targets.removeAll { CFEqual($0.device, device) }
            let gone = ObjectIdentifier(device)
            buttons.withLock { $0 = $0.filter { $0.key.device != gone } }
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
            let pressed: Bool = buttons.withLock { buttons in
                guard let event = Self.dpiButtonEvent(held: buttons[source],
                                                      controls: HIDPP.heldControls(in: report, featureIndex: source.feature)) else { return false }
                buttons[source] = event.down
                return event.pressed
            }
            if pressed { DispatchQueue.main.async { [self] in perform(.next) } }
        }
        // A mouse that connected (woke up, switched on) gets the DPI again, once its link settled.
        if let notice = HIDPP.connection(in: report) {
            work.asyncAfter(deadline: .now() + (notice.linked ? Self.reconnectSettle : .seconds(0))) { [self] in
                guard !isQuitting else { return }
                connected(device, notice)
            }
        }
        if let index = HIDPP.unpaired(in: report) {
            work.async { [self] in forget(device, index: index) }
        }
    }

    // MARK: - Work queue

    /// Has a receiver tell when its devices connect and go away: without it a mouse waking up
    /// would not get its DPI back. The receiver's other notices stay as they are; it forgets
    /// this when unplugged.
    private func askForNotices(_ receiver: IOHIDDevice) {
        guard !isQuitting, case .ok(let flags)? = send(receiver, HIDPP.readNotifications) else {
            log.info("mouse DPI: the receiver does not tell its notices")
            return
        }
        guard let wanted = HIDPP.wirelessNotices(addedTo: flags) else { return }
        let reply = send(receiver, HIDPP.writeNotifications(wanted))
        log.info("mouse DPI: the receiver's connection notices \(HIDPP.Outcome(reply) == .done ? "switched on" : "stay off", privacy: .public)")
    }

    /// Asks device `index` for its Adjustable DPI feature: a mouse that has one is a target,
    /// and gets the wanted DPI.
    private func probe(_ device: IOHIDDevice, index: UInt8, wirelessPID: Int? = nil) {
        let first = ask(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.adjustableDPI.rawValue)))
        switch first {
        case .error(.unknownDevice)?:
            // Nothing paired at this index: no more requests to it.
            return
        case .error(let failure)? where failure.isAsleep:
            // Asleep, off, or nothing paired: probed when its connection notice comes.
            log.info("mouse DPI: device \(index) is not reachable (asleep, off or none paired); looked at when it connects")
            return
        default:
            log.debug("mouse DPI: device \(index) answers \(String(describing: first), privacy: .public)")
        }
        guard case .ok(let found)? = first,
              let feature = found.first, feature != 0,
              case .ok(let count)? = ask(device, index, feature, function: 0),
              case .ok(let list)? = ask(device, index, feature, function: 1, [0]),
              let range = DPIRange(listReply: list) else { return }
        let location = Self.location(of: device)
        let target = Target(device: device, location: location, index: index, feature: feature,
                            sensors: max(Int(count.first ?? 1), 1), name: name(of: device, index: index), range: range,
                            buttonFeature: dpiButtonFeature(of: device, index: index), wirelessPID: wirelessPID)
        // Cut short by quitting: its name and button may be missing.
        guard !isQuitting else { return }
        // One per mouse: a receiver may show as more than one HID device.
        targets.removeAll { $0.isAt(device, location: location, index: index) }
        targets.append(target)
        publish()
        if let dpi = wanted { give(targets.count - 1, dpi, divertButton: true) }
    }

    /// A receiver's notice about one of its mice. A mouse already known only gets its button
    /// and DPI again: Logitech mice send one at every wake from idle, and a probe is 20 to 30
    /// requests. One not known yet, or another mouse now at that index, is probed.
    private func connected(_ device: IOHIDDevice, _ notice: HIDPP.Connection) {
        let location = Self.location(of: device)
        guard let index = targets.firstIndex(where: { $0.isAt(device, location: location, index: notice.index) }) else {
            if notice.linked { probe(device, index: notice.index, wirelessPID: notice.wirelessPID) }
            return
        }
        guard notice.linked else {
            targets[index].asleep = true
            releaseButton(of: targets[index])
            return
        }
        if let known = targets[index].wirelessPID, let pid = notice.wirelessPID, known != pid {
            forget(device, index: notice.index)
            return probe(device, index: notice.index, wirelessPID: pid)
        }
        targets[index].wirelessPID = targets[index].wirelessPID ?? notice.wirelessPID
        targets[index].asleep = false
        guard let dpi = wanted else { return }
        if give(index, dpi, divertButton: true) == .rejected {
            // It answers, but not as the mouse known there: found again from the start.
            forget(device, index: notice.index)
            probe(device, index: notice.index, wirelessPID: notice.wirelessPID)
        }
    }

    /// The mouse at `index` of `device` is gone (unpaired): no longer a target.
    private func forget(_ device: IOHIDDevice, index: UInt8) {
        let location = Self.location(of: device)
        let gone = targets.filter { $0.isAt(device, location: location, index: index) }
        guard !gone.isEmpty else { return }
        targets.removeAll { $0.isAt(device, location: location, index: index) }
        let sources = Set(gone.map { ObjectIdentifier($0.device) })
        buttons.withLock { $0 = $0.filter { !(sources.contains($0.key.device) && $0.key.index == index) } }
        publish()
    }

    /// Gives target `index` the DPI, diverting its button first when `divertButton`, and
    /// notes whether it answered.
    @discardableResult
    private func give(_ index: Int, _ dpi: Int, divertButton: Bool) -> HIDPP.Outcome {
        let target = targets[index]
        let diverted = divertButton ? divert(target, true) : .done
        // Asleep: the DPI would only time out too; it is set when the mouse connects.
        let outcome = diverted == .asleep ? .asleep : set(target, dpi)
        targets[index].asleep = outcome == .asleep
        // The DPI's: a button refused (logged) leaves the mouse known as it was.
        return outcome
    }

    /// The index of the reprogrammable controls feature, when the mouse has a DPI button that
    /// can be diverted.
    private func dpiButtonFeature(of device: IOHIDDevice, index: UInt8) -> UInt8? {
        guard case .ok(let found)? = ask(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.reprogControls.rawValue))),
              let feature = found.first, feature != 0,
              case .ok(let count)? = ask(device, index, feature, function: 0), let controls = count.first else { return nil }
        for control in 0..<controls {
            guard case .ok(let info)? = ask(device, index, feature, function: 1, [control]),
                  let (id, flags) = HIDPP.control(in: info) else { continue }
            if id == HIDPP.dpiSwitchControl { return flags & HIDPP.divertableFlag != 0 ? feature : nil }
        }
        return nil
    }

    /// The link went down: the button's release will not be heard, so it counts as up.
    private func releaseButton(of target: Target) {
        guard let feature = target.buttonFeature else { return }
        let source = ButtonSource(device: ObjectIdentifier(target.device), index: target.index, feature: feature)
        buttons.withLock { if $0[source] != nil { $0[source] = false } }
    }

    /// Sends the DPI button's presses to us (`on`), or gives it back to the mouse. Not kept by
    /// the mouse: done again whenever it gets the DPI after connecting.
    @discardableResult
    private func divert(_ target: Target, _ on: Bool) -> HIDPP.Outcome {
        guard let feature = target.buttonFeature else { return .done }
        let source = ButtonSource(device: ObjectIdentifier(target.device), index: target.index, feature: feature)
        let reply = send(target.device, target.index, feature, function: 3, HIDPP.reporting(control: HIDPP.dpiSwitchControl, divert: on))
        let outcome = HIDPP.Outcome(reply)
        switch outcome {
        case .done:
            buttons.withLock { buttons in
                // Up: a release missed while the link was down must not eat the next press.
                buttons[source] = on ? false : nil
            }
            log.info("mouse DPI: \(target.name, privacy: .public) DPI button \(on ? "switches the presets" : "back to the mouse", privacy: .public)")
        case .asleep:
            log.info("mouse DPI: \(target.name, privacy: .public) does not answer (asleep): its DPI button waits for it to connect")
        case .rejected:
            log.error("mouse DPI: \(target.name, privacy: .public) kept its DPI button (\(String(describing: reply), privacy: .public))")
        }
        return outcome
    }

    private func set(_ target: Target, _ dpi: Int) -> HIDPP.Outcome {
        let value = target.range.nearest(dpi)
        for sensor in 0..<target.sensors {
            let reply = send(target.device, target.index, target.feature, function: 3, [UInt8(sensor)] + HIDPP.uint16(value))
            let outcome = HIDPP.Outcome(reply)
            switch outcome {
            case .done: continue
            case .asleep:
                log.info("mouse DPI: \(target.name, privacy: .public) does not answer (asleep): gets \(value) DPI when it connects")
            case .rejected:
                log.error("mouse DPI: \(target.name, privacy: .public) did not take \(value) DPI (\(String(describing: reply), privacy: .public))")
            }
            return outcome
        }
        log.info("mouse DPI: \(target.name, privacy: .public) set to \(value) DPI")
        return .done
    }

    /// The device's name (feature 0x0005), else the HID product name.
    private func name(of device: IOHIDDevice, index: UInt8) -> String {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Mouse"
        guard case .ok(let found)? = ask(device, index, 0, function: 0, HIDPP.uint16(Int(HIDPP.Feature.deviceName.rawValue))),
              let feature = found.first, feature != 0,
              case .ok(let count)? = ask(device, index, feature, function: 0), let length = count.first, length > 0 else { return product }
        var bytes: [UInt8] = []
        while bytes.count < Int(length), case .ok(let part)? = ask(device, index, feature, function: 1, [UInt8(bytes.count)]), !part.isEmpty {
            bytes += part.prefix(Int(length) - bytes.count)
        }
        return Self.displayName(bytes, product: product)
    }

    private static func location(of device: IOHIDDevice) -> Int {
        IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int ?? 0
    }

    /// `send` for a probe: nothing once quitting, so a probe never holds up the release.
    private func ask(_ device: IOHIDDevice, _ index: UInt8, _ feature: UInt8, function: UInt8, _ params: [UInt8] = []) -> HIDPP.Reply? {
        isQuitting ? nil : send(device, index, feature, function: function, params)
    }

    /// Sends one request and waits for its reply, asking again (`busyRetries` times) a device
    /// that is busy; nil when it does not answer.
    private func send(_ device: IOHIDDevice, _ index: UInt8, _ feature: UInt8, function: UInt8, _ params: [UInt8] = []) -> HIDPP.Reply? {
        let request = HIDPP.request(index: index, featureIndex: feature, function: function, params: params)
        var reply = send(device, request)
        for _ in 0..<Self.busyRetries {
            guard case .error(let failure)? = reply, failure.isBusy, !isQuitting else { break }
            Thread.sleep(forTimeInterval: Self.busyDelay)
            reply = send(device, request)
        }
        return reply
    }

    /// Sends `request`, a whole report, once.
    private func send(_ device: IOHIDDevice, _ request: [UInt8]) -> HIDPP.Reply? {
        let waiting = Pending(device: device, request: request)
        pending.withLock { $0 = waiting }
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(request[0]), request, request.count)
        guard result == kIOReturnSuccess else {
            log.error("mouse DPI: send to device \(request[1]) failed (IOKit error \(result))")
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
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }
}
