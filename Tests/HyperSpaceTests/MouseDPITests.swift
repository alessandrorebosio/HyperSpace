import Foundation
import Testing
@testable import HyperSpace

/// HID++ requests and replies, the DPI a mouse takes, and the DPI presets of the config.
@Suite struct MouseDPITests {
    @Test func requestsAreLongReports() {
        let request = HIDPP.request(index: 2, featureIndex: 14, function: 3, params: [0, 0x04, 0xB0])
        #expect(request.count == HIDPP.longReportLength)
        #expect(Array(request.prefix(7)) == [0x11, 2, 14, 0x30 | HIDPP.softwareID, 0, 0x04, 0xB0])
        #expect(request.dropFirst(7).allSatisfy { $0 == 0 })
    }

    @Test func repliesAndErrorsAreMatchedToTheirRequest() {
        let request = HIDPP.request(index: 2, featureIndex: 14, function: 2, params: [0])
        let answer: [UInt8] = [0x11, 2, 14, 0x20 | HIDPP.softwareID, 0, 0x03, 0xE8]
        #expect(HIDPP.reply(to: request, in: answer) == .ok([0, 0x03, 0xE8]))
        // Another device, another function, or another app's software id: not ours.
        #expect(HIDPP.reply(to: request, in: [0x11, 1, 14, 0x20 | HIDPP.softwareID, 0]) == nil)
        #expect(HIDPP.reply(to: request, in: [0x11, 2, 14, 0x30 | HIDPP.softwareID, 0]) == nil)
        #expect(HIDPP.reply(to: request, in: [0x11, 2, 14, 0x21, 0]) == nil)
        // HID++ 2.0 error, and a receiver's HID++ 1.0 one (the device is asleep).
        #expect(HIDPP.reply(to: request, in: [0x11, 2, 0xFF, 14, 0x20 | HIDPP.softwareID, 0x05, 0]) == .error(.device(5)))
        #expect(HIDPP.reply(to: request, in: [0x10, 2, 0x8F, 14, 0x20 | HIDPP.softwareID, 0x04, 0])
                == .error(.notConnected))
    }

    /// The same code from a receiver (HID++ 1.0) and from the mouse (2.0) is not the same error.
    @Test func errorsOfTheTwoVersionsAreToldApart() {
        #expect(HIDPP.Failure.unknownDevice == .receiver(0x08))
        #expect(HIDPP.Outcome(.error(.receiver(0x09))) == .asleep)
        #expect(HIDPP.Outcome(.error(.receiver(0x04))) == .asleep)
        #expect(HIDPP.Outcome(.error(.device(0x09))) == .rejected)
        #expect(HIDPP.Outcome(.error(.device(0x04))) == .rejected)
        #expect(HIDPP.Outcome(nil) == .asleep)
        #expect(HIDPP.Outcome(.ok([])) == .done)
        #expect(HIDPP.Failure.receiver(0x07).isBusy && HIDPP.Failure.device(0x08).isBusy)
        #expect(!HIDPP.Failure.unknownDevice.isBusy)
    }

    @Test func wirelessNoticesAreAddedToTheReceiversFlags() {
        #expect(HIDPP.wirelessNotices(addedTo: [0x00, 0x08, 0x02]) == [0x00, 0x09, 0x02])
        #expect(HIDPP.wirelessNotices(addedTo: [0x00, 0x01, 0x00]) == nil)
        #expect(HIDPP.wirelessNotices(addedTo: [0x00]) == nil)
        let read: [UInt8] = [0x10, 0xFF, 0x81, 0x00, 0x00, 0x08, 0x02]
        #expect(HIDPP.reply(to: HIDPP.readNotifications, in: read) == .ok([0x00, 0x08, 0x02]))
        #expect(HIDPP.writeNotifications([0, 1, 0]) == [0x10, 0xFF, 0x80, 0x00, 0, 1, 0])
    }

    @Test func connectionNotices() {
        #expect(HIDPP.connection(in: [0x10, 2, 0x41, 0x10, 0x01, 0x48, 0x40])
                == HIDPP.Connection(index: 2, linked: true, wirelessPID: 0x4048))
        #expect(HIDPP.connection(in: [0x10, 2, 0x41, 0x10, 0x41, 0x48, 0x40])
                == HIDPP.Connection(index: 2, linked: false, wirelessPID: 0x4048))
        // Too short for the product id: still a notice.
        #expect(HIDPP.connection(in: [0x10, 3, 0x41, 0x10, 0x01]) == HIDPP.Connection(index: 3, linked: true, wirelessPID: nil))
        #expect(HIDPP.connection(in: [0x11, 2, 0x41, 0x10, 0x01]) == nil)
        #expect(HIDPP.connection(in: [0x10, 0xFF, 0x41, 0x10, 0x01]) == nil)
    }

    @Test func unpairedNotices() {
        #expect(HIDPP.unpaired(in: [0x10, 4, 0x40, 0x02, 0, 0, 0]) == 4)
        // Another address, a long report, or the receiver itself: not an unpairing.
        #expect(HIDPP.unpaired(in: [0x10, 4, 0x40, 0x01, 0, 0, 0]) == nil)
        #expect(HIDPP.unpaired(in: [0x11, 4, 0x40, 0x02, 0, 0, 0]) == nil)
        #expect(HIDPP.unpaired(in: [0x10, 0xFF, 0x40, 0x02, 0, 0, 0]) == nil)
    }

    /// The DPI button moves to the next preset once per press: only when it goes down, and only
    /// while it is diverted to us.
    @Test func theDPIButtonPressIsAnEdge() {
        let down = [HIDPP.dpiSwitchControl]
        #expect(MouseDPI.dpiButtonEvent(held: false, controls: down).map { [$0.down, $0.pressed] } == [true, true])
        // Held from before (a second event while down, another button joining): no new press.
        #expect(MouseDPI.dpiButtonEvent(held: true, controls: down + [0x52]).map { [$0.down, $0.pressed] } == [true, false])
        #expect(MouseDPI.dpiButtonEvent(held: true, controls: []).map { [$0.down, $0.pressed] } == [false, false])
        #expect(MouseDPI.dpiButtonEvent(held: false, controls: [0x52]).map { [$0.down, $0.pressed] } == [false, false])
        // Not diverted (no state kept for it), or not a diverted-buttons event.
        #expect(MouseDPI.dpiButtonEvent(held: nil, controls: down) == nil)
        #expect(MouseDPI.dpiButtonEvent(held: false, controls: nil) == nil)
    }

    @Test func theActivePresetStaysWithinThePresets() {
        #expect(MouseDPI.activePreset(saved: 1, count: 3) == 1)
        #expect(MouseDPI.activePreset(saved: 4, count: 3) == 2)
        #expect(MouseDPI.activePreset(saved: -1, count: 3) == 0)
        #expect(MouseDPI.activePreset(saved: 2, count: 0) == 0)
    }

    @Test func mouseNames() {
        let product = "USB Receiver"
        #expect(MouseDPI.displayName(Array("MX Master 3S".utf8), product: product) == "MX Master 3S")
        #expect(MouseDPI.displayName(Array("LIFT VERTICAL ERGONOMIC MOUSE".utf8), product: product) == "Lift Vertical Ergonomic Mouse")
        // Padding and NULs around it go; nothing left is the HID product name.
        #expect(MouseDPI.displayName(Array(" M720 ".utf8) + [0, 0], product: product) == "M720")
        #expect(MouseDPI.displayName([0, 0], product: product) == product)
        #expect(MouseDPI.displayName([], product: product) == product)
    }

    @Test func theDPIButton() {
        // getCidInfo of the Lift's DPI button: cid 0x00FD, task 0x00D2, flags 0x31 (divertable).
        let control = HIDPP.control(in: [0x00, 0xFD, 0x00, 0xD2, 0x31, 0, 3])
        #expect(control?.id == HIDPP.dpiSwitchControl)
        #expect((control?.flags ?? 0) & HIDPP.divertableFlag != 0)
        #expect(HIDPP.reporting(control: 0xFD, divert: true) == [0x00, 0xFD, 0x03])
        #expect(HIDPP.reporting(control: 0xFD, divert: false) == [0x00, 0xFD, 0x02])
        // A diverted-buttons event of feature 9: the button held, then released.
        var event: [UInt8] = [0x11, 2, 9, 0x00, 0x00, 0xFD] + [UInt8](repeating: 0, count: 14)
        #expect(HIDPP.heldControls(in: event, featureIndex: 9) == [0xFD])
        event[5] = 0
        #expect(HIDPP.heldControls(in: event, featureIndex: 9) == [])
        // A reply of ours (software id set), or another feature: not an event.
        #expect(HIDPP.heldControls(in: [0x11, 2, 9, 0x3B] + [UInt8](repeating: 0, count: 16), featureIndex: 9) == nil)
        #expect(HIDPP.heldControls(in: [0x11, 2, 8, 0x00] + [UInt8](repeating: 0, count: 16), featureIndex: 9) == nil)
    }

    @Test func aRangeWithAStepIsParsed() throws {
        // The Logitech Lift: 400 to 4000 in steps of 100 (sensor 0, then 0x0190 0xE064 0x0FA0 0).
        let range = try #require(DPIRange(listReply: [0, 0x01, 0x90, 0xE0, 0x64, 0x0F, 0xA0, 0, 0]))
        #expect(range.parts == [.range(low: 400, high: 4000, step: 100)])
        #expect(range.minimum == 400 && range.maximum == 4000 && range.step == 100)
        #expect(range.summary == "400–4000 DPI, steps of 100")
        #expect(range.nearest(1600) == 1600)
        #expect(range.nearest(1649) == 1600)
        #expect(range.nearest(1651) == 1700)
        #expect(range.nearest(100) == 400)
        #expect(range.nearest(25600) == 4000)
    }

    @Test func singleValuesAreParsed() throws {
        let range = try #require(DPIRange(listReply: [0, 0x01, 0x90, 0x03, 0x20, 0x06, 0x40, 0]))
        #expect(range.parts == [.value(400), .value(800), .value(1600)])
        #expect(range.step == nil)
        #expect(range.nearest(1000) == 800)
        #expect(range.nearest(1300) == 1600)
        #expect(range.nearest(600) == 400) // a tie goes to the lower one
        #expect(DPIRange(listReply: [0, 0, 0]) == nil)
        // A step with no range end after it.
        #expect(DPIRange(listReply: [0, 0x01, 0x90, 0xE0, 0x64, 0]) == nil)
    }

    @Test func stepsBetweenPresets() {
        #expect(DPIStep.next.index(from: 0, count: 3) == 1)
        #expect(DPIStep.next.index(from: 2, count: 3) == 0)
        #expect(DPIStep.previous.index(from: 0, count: 3) == 2)
        #expect(DPIStep.preset(1).index(from: 0, count: 3) == 1)
        #expect(DPIStep.preset(3).index(from: 0, count: 3) == nil)
        #expect(DPIStep.next.index(from: 0, count: 0) == nil)
    }

    @Test func presetsInTheConfig() throws {
        #expect(try config(#"{"mouse":{"dpi":[800,1600,3200]}}"#).dpiPresets == [800, 1600, 3200])
        #expect(try config(#"{"mouse":{}}"#).dpiPresets.isEmpty)
        #expect(throws: ConfigError.self) { try config(#"{"mouse":{"dpi":[400,800,1200,1600,2000,2400]}}"#) }
        #expect(throws: ConfigError.self) { try config(#"{"mouse":{"dpi":[10]}}"#) }
    }

    @Test func theDPIAction() throws {
        #expect(try Action.parse("dpi next") == .dpi(.next))
        #expect(try Action.parse("dpi previous") == .dpi(.previous))
        #expect(try Action.parse("dpi 2") == .dpi(.preset(1)))
        #expect(throws: ConfigError.self) { try Action.parse("dpi 6") }
        #expect(throws: ConfigError.self) { try Action.parse("dpi") }
    }

    @Test func aNewPresetDoublesTheLastWithinTheMouseRange() {
        #expect(MouseModel.newPreset(after: [], bounds: 400...4000) == 800)
        #expect(MouseModel.newPreset(after: [800], bounds: 400...4000) == 1600)
        #expect(MouseModel.newPreset(after: [3200], bounds: 400...4000) == 4000)
    }

    /// Removing a preset keeps the same one in use; the one in use removed, a neighbour takes over.
    @Test func theActivePresetStaysWhenAnotherGoes() {
        // [800, 1600, 3200], 1600 in use: 800 goes, 1600 is now the first.
        #expect(MouseModel.activeAfterRemoving(0, active: 1, remaining: 2) == 0)
        // 3200 goes: 1600 stays where it was.
        #expect(MouseModel.activeAfterRemoving(2, active: 1, remaining: 2) == 1)
        // 1600 itself goes: the next one (3200) takes its place.
        #expect(MouseModel.activeAfterRemoving(1, active: 1, remaining: 2) == 1)
        // The last one in use goes: the one before.
        #expect(MouseModel.activeAfterRemoving(2, active: 2, remaining: 2) == 1)
        #expect(MouseModel.activeAfterRemoving(0, active: 0, remaining: 0) == 0)
    }

    /// Rows keep their ids across a reload, matched by the value the file had for them.
    @Test func presetRowsKeepTheirIds() {
        let a = MouseModel.DPIPreset(value: 800), b = MouseModel.DPIPreset(value: 1650)
        // b was stepped from 1600 and not saved yet: the file still says 1600.
        let reloaded = MouseModel.presets([800, 1600, 3200], replacing: [a, b], loaded: [800, 1600])
        #expect(reloaded.map(\.value) == [800, 1600, 3200])
        #expect(reloaded[0].id == a.id && reloaded[1].id == b.id)
        #expect(![a.id, b.id].contains(reloaded[2].id))
        // Rows not lined up with what was loaded: matched by what they show.
        #expect(MouseModel.presets([800], replacing: [a, b], loaded: nil).first?.id == a.id)
    }
}
