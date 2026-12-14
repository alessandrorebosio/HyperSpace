import Foundation

/// The parts of Logitech's HID++ 2.0 protocol the DPI presets use: building requests, telling
/// their replies (and errors) apart, the receiver's connection notices, and the DPI a mouse
/// takes. Pure, so it is tested; the device I/O is `MouseDPI`'s.
enum HIDPP {
    static let vendorID = 0x046D
    /// The usage pages of the HID++ collection: of a receiver or a USB device (0xFF00), and of a
    /// device paired over Bluetooth (0xFF43).
    static let usagePages = [0xFF00, 0xFF43]
    static let shortReportID: UInt8 = 0x10
    static let longReportID: UInt8 = 0x11
    static let longReportLength = 20
    /// Ours, so replies to another app's requests (Logi Options+) are not taken for ours.
    static let softwareID: UInt8 = 0x0B
    /// The device index of a device that is not behind a receiver (Bluetooth, USB cable).
    static let directIndex: UInt8 = 0xFF
    /// The device indexes behind a receiver.
    static let receiverIndexes: ClosedRange<UInt8> = 1...6

    enum Feature: UInt16 {
        case root = 0x0000
        case deviceName = 0x0005
        case adjustableDPI = 0x2201
        /// Reprogrammable controls v4: which buttons the mouse has, and diverting them.
        case reprogControls = 0x1B04
    }

    /// The control id of the DPI button (on the Lift, the one under the wheel), which the
    /// mouse handles itself (cycling its own DPI levels) unless diverted to the host.
    static let dpiSwitchControl = 0x00FD
    /// A control's flag: it can be diverted (its presses sent to the host instead).
    static let divertableFlag: UInt8 = 0x20

    /// A control from `getCidInfo`'s reply: its id and flags.
    static func control(in reply: [UInt8]) -> (id: Int, flags: UInt8)? {
        guard let id = uint16(reply, at: 0), reply.count > 4 else { return nil }
        return (id, reply[4])
    }

    /// `setCidReporting`'s parameters: diverted (its presses come to us), or back to the
    /// mouse. The flags byte sets "divert" (bit 0) with its "valid" bit (bit 1).
    static func reporting(control: Int, divert: Bool) -> [UInt8] {
        uint16(control) + [divert ? 0x03 : 0x02]
    }

    /// The controls held down, from a diverted-buttons event of the feature at
    /// `featureIndex`: function 0 with software id 0 (an event, not a reply), up to four ids.
    static func heldControls(in report: [UInt8], featureIndex: UInt8) -> [Int]? {
        guard report.count >= 12, report[0] == longReportID, report[2] == featureIndex, report[3] == 0x00 else { return nil }
        return stride(from: 4, to: 12, by: 2).compactMap { uint16(report, at: $0) }.filter { $0 != 0 }
    }

    /// An error answering a request. The two protocol versions number their errors apart: the
    /// same code means another thing from a receiver than from the mouse itself.
    enum Failure: Equatable {
        /// HID++ 1.0 (0x8F), from a receiver, about its device or itself.
        case receiver(UInt8)
        /// HID++ 2.0 (0xFF), from the mouse.
        case device(UInt8)

        /// The device is paired but not connected (asleep, off): the connection failed, or the
        /// receiver has no link to it (some answer this for an index with nothing paired too).
        static let notConnected = Failure.receiver(0x04)
        static let unreachable = Failure.receiver(0x09)
        /// Nothing is paired at that index.
        static let unknownDevice = Failure.receiver(0x08)

        /// Asleep or off: waited for (its connection notice) rather than reported as a failure.
        var isAsleep: Bool { self == .notConnected || self == .unreachable }
        /// Too busy to answer now: worth asking again.
        var isBusy: Bool { self == .receiver(0x07) || self == .device(0x08) }
    }

    /// How a request to a mouse went: a mouse asleep (or not answering) is not a failure.
    enum Outcome {
        case done, asleep, rejected

        init(_ reply: Reply?) {
            switch reply {
            case .ok?: self = .done
            case .error(let failure)?: self = failure.isAsleep ? .asleep : .rejected
            case nil: self = .asleep
            }
        }
    }

    /// HID++ 1.0: a short report reading or writing the receiver's notification flags (its
    /// register 0x00, three bytes).
    static let readNotifications: [UInt8] = [shortReportID, directIndex, 0x81, 0x00, 0, 0, 0]
    static func writeNotifications(_ flags: [UInt8]) -> [UInt8] { [shortReportID, directIndex, 0x80, 0x00] + flags }

    /// The flags (a `readNotifications` reply) with the wireless notices on: those telling
    /// that a device connected or went away. Nil when they already are, or it is no such reply.
    static func wirelessNotices(addedTo flags: [UInt8]) -> [UInt8]? {
        guard flags.count >= 3, flags[1] & 0x01 == 0 else { return nil }
        return [flags[0], flags[1] | 0x01, flags[2]]
    }

    /// A long report asking `function` of the feature at `featureIndex` of device `index`.
    static func request(index: UInt8, featureIndex: UInt8, function: UInt8, params: [UInt8] = []) -> [UInt8] {
        var report = [longReportID, index, featureIndex, (function & 0x0F) << 4 | softwareID] + params.prefix(longReportLength - 4)
        report += [UInt8](repeating: 0, count: longReportLength - report.count)
        return report
    }

    enum Reply: Equatable {
        /// The reply's parameters.
        case ok([UInt8])
        case error(Failure)
    }

    /// What `report` says about `request`: its reply, an error answering it, or nil when it is
    /// about something else.
    static func reply(to request: [UInt8], in report: [UInt8]) -> Reply? {
        guard request.count >= 4, report.count >= 4, report[1] == request[1],
              report[0] == shortReportID || report[0] == longReportID else { return nil }
        if report[2] == request[2], report[3] == request[3] { return .ok(Array(report[4...])) }
        // HID++ 2.0 errors (0xFF) and HID++ 1.0 ones (0x8F, from a receiver about its device).
        if report[2] == 0xFF || report[2] == 0x8F, report.count >= 6, report[3] == request[2], report[4] == request[3] {
            return .error(report[2] == 0xFF ? .device(report[5]) : .receiver(report[5]))
        }
        return nil
    }

    /// A receiver's notice about the device at one of its indexes.
    struct Connection: Equatable {
        let index: UInt8
        /// Connected (woke up, switched on); false when the link went down.
        let linked: Bool
        /// The device's wireless product id: another one at the same index is another device.
        let wirelessPID: Int?
    }

    /// A receiver's notice that device `index` connected or went away: a short report with
    /// sub id 0x41, bit 6 of its flags set while the link is down, then the wireless product
    /// id (little-endian).
    static func connection(in report: [UInt8]) -> Connection? {
        guard report.count >= 5, report[0] == shortReportID, report[2] == 0x41, receiverIndexes.contains(report[1]) else { return nil }
        let pid = report.count >= 7 ? Int(report[6]) << 8 | Int(report[5]) : nil
        return Connection(index: report[1], linked: report[4] & 0x40 == 0, wirelessPID: pid)
    }

    /// A receiver's notice that the device at an index was unpaired (sub id 0x40, address
    /// 0x02): that index.
    static func unpaired(in report: [UInt8]) -> UInt8? {
        guard report.count >= 4, report[0] == shortReportID, report[2] == 0x40, report[3] == 0x02,
              receiverIndexes.contains(report[1]) else { return nil }
        return report[1]
    }

    static func uint16(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    static func uint16(_ bytes: [UInt8], at offset: Int) -> Int? {
        bytes.count >= offset + 2 ? Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) : nil
    }
}

/// The DPI a mouse sensor takes, as its `getSensorDpiList` describes it: single values, or
/// ranges with a step.
struct DPIRange: Equatable {
    enum Part: Equatable {
        case value(Int)
        case range(low: Int, high: Int, step: Int)
    }

    let parts: [Part]

    /// Parses the reply's parameters: the sensor index, then big-endian 16-bit values up to
    /// a 0. A value of 0xE000 or more is a step (its low 13 bits), between the values before
    /// and after it, which are the ends of a range. Nil when it lists nothing.
    init?(listReply bytes: [UInt8]) {
        var values: [Int] = []
        var offset = 1
        while let value = HIDPP.uint16(bytes, at: offset), value != 0 {
            values.append(value)
            offset += 2
        }
        var parts: [Part] = []
        var index = 0
        while index < values.count {
            let value = values[index]
            if value >= 0xE000 {
                // A step needs a low end (the value before it) and a high end (the one after).
                guard case .value(let low)? = parts.last, index + 1 < values.count, values[index + 1] < 0xE000 else { return nil }
                let step = value & 0x1FFF
                guard step > 0 else { return nil }
                parts[parts.count - 1] = .range(low: low, high: values[index + 1], step: step)
                index += 2
            } else {
                parts.append(.value(value))
                index += 1
            }
        }
        guard !parts.isEmpty else { return nil }
        self.parts = parts
    }

    var minimum: Int {
        parts.map { part -> Int in
            switch part {
            case .value(let value): return value
            case .range(let low, _, _): return low
            }
        }.min() ?? 0
    }

    var maximum: Int {
        parts.map { part -> Int in
            switch part {
            case .value(let value): return value
            case .range(_, let high, _): return high
            }
        }.max() ?? 0
    }

    /// The step of its first range: what a field of the settings steps by.
    var step: Int? {
        for case .range(_, _, let step) in parts { return step }
        return nil
    }

    /// The supported DPI closest to `dpi` (the lower one on a tie).
    func nearest(_ dpi: Int) -> Int {
        let candidates = parts.map { part -> Int in
            switch part {
            case .value(let value): return value
            case .range(let low, let high, let step):
                let clamped = min(max(dpi, low), high)
                let below = low + (clamped - low) / step * step
                let above = min(below + step, high)
                return clamped - below <= above - clamped ? below : above
            }
        }
        return candidates.min { (abs($0 - dpi), $0) < (abs($1 - dpi), $1) } ?? dpi
    }

    /// "400–4000 DPI, steps of 100", for the settings.
    var summary: String {
        let low = minimum, high = maximum
        let span = low == high ? "\(low) DPI" : "\(low)–\(high) DPI"
        return step.map { "\(span), steps of \($0)" } ?? span
    }
}
