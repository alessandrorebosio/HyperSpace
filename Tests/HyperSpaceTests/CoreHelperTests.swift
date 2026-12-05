import Foundation
import Testing
@testable import HyperSpace

/// The pure parts of the event tap, the battery menu and the shell action.
@Suite struct ScrollDeltasTests {
    @Test func reversedFlipsEveryDeltaOnBothAxes() {
        let deltas = ScrollDeltas(lines: (3, -1), points: (30, -10), fixed: (2.5, -0.75))
        #expect(deltas.reversed == ScrollDeltas(lines: (-3, 1), points: (-30, 10), fixed: (-2.5, 0.75)))
        #expect(deltas.reversed.reversed == deltas)
    }

    @Test func noScrollStaysNone() {
        let none = ScrollDeltas(lines: (0, 0), points: (0, 0), fixed: (0, 0))
        #expect(none.reversed == none)
    }
}

@Suite struct PeripheralBatteryTests {
    private func battery(_ percent: Int?, _ name: String? = "Magic Keyboard", page: Int? = nil, usage: Int? = nil,
                         flags: Int? = nil) -> PeripheralBattery? {
        Peripherals.battery(percent: percent, name: name, usagePage: page, usage: usage, statusFlags: flags)
    }

    @Test func aLevelOutOfRangeIsNoBattery() {
        #expect(battery(nil) == nil)
        #expect(battery(-1) == nil)
        #expect(battery(101) == nil)
        #expect(battery(0)?.percent == 0)
        #expect(battery(100)?.percent == 100)
    }

    @Test func kindByNameThenByUsage() {
        #expect(Peripherals.kind(name: "Magic Trackpad", usagePage: 1, usage: 2) == .trackpad)
        #expect(Peripherals.kind(name: "Magic Keyboard with Touch ID", usagePage: nil, usage: nil) == .keyboard)
        #expect(Peripherals.kind(name: "MX Master 3", usagePage: 1, usage: 2) == .mouse)
        #expect(Peripherals.kind(name: "MX Keys", usagePage: 1, usage: 6) == .keyboard)
        #expect(Peripherals.kind(name: "Magic Mouse", usagePage: nil, usage: nil) == .mouse)
        #expect(Peripherals.kind(name: "Headphones", usagePage: 12, usage: 1) == .other)
        #expect(battery(50, nil)?.name == "Wireless device")
    }

    /// Bit 1 of the status flags says charging; a battery that charges is never low.
    @Test func chargingAndLow() {
        #expect(battery(50, flags: 2)?.charging == true)
        #expect(battery(50, flags: 3)?.charging == true)
        #expect(battery(50, flags: 1)?.charging == false)
        #expect(battery(50)?.charging == false)
        #expect(battery(15)?.isLow == true)
        #expect(battery(16)?.isLow == false)
        #expect(battery(5, flags: 2)?.isLow == false)
    }
}

@Suite struct OutputTailTests {
    @Test func keepsOnlyTheEnd() {
        let tail = OutputTail()
        tail.append(Data(String(repeating: "a", count: OutputTail.limit).utf8))
        tail.append(Data("\nsh: nope: command not found\n".utf8))
        #expect(tail.text.hasSuffix("a | sh: nope: command not found"))
        #expect(tail.text.filter { $0 == "a" }.count < OutputTail.limit)
    }

    @Test func nothingWrittenIsEmpty() {
        let tail = OutputTail()
        tail.append(Data())
        #expect(tail.text.isEmpty)
    }
}
