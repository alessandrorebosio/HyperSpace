import CoreGraphics
import Foundation

/// Posts synthetic key strokes (the `key <combo>` action and key combinations).
enum KeyEmitter {
    /// Private sources so physically held keys don't leak into the stroke: one for the event
    /// tap thread (a combination's carrier), one for the main thread (actions). A source is
    /// not documented as safe to share between threads.
    private static let tapSource = CGEventSource(stateID: .privateState)
    private static let mainSource = CGEventSource(stateID: .privateState)

    /// Main thread: symbol keys are translated to the current keyboard layout.
    static func post(_ combo: KeyCombo) {
        let keyCode = KeyboardLayout.keyCode(for: combo.keyCode)
        post(keyCode: keyCode, flags: combo.modifiers.cgFlags, down: true)
        post(keyCode: keyCode, flags: combo.modifiers.cgFlags, down: false)
    }

    /// Safe to call from the event tap thread.
    static func post(keyCode: UInt16, flags: CGEventFlags, down: Bool, isRepeat: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: Thread.isMainThread ? mainSource : tapSource, virtualKey: keyCode, keyDown: down) else { return }
        event.flags = flags
        if isRepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.postAsOurs()
    }
}
