import CoreGraphics

/// What the event tap decides about keys, mouse buttons, clicks and the modifier-drag, apart from the events themselves:
/// which presses run an action, which key-ups and button-ups are swallowed with them, the
/// modifiers of the combinations held, the overview key, and suspension while Settings records.
/// Pure and owned by the tap thread (`EventTap`), so every decision can be tested.
/// No allocation on the hot path: plain arrays sized once per config.
struct TapState {
    /// What to do with a key or button event.
    enum Decision: Equatable {
        /// Let it through (to the app in front).
        case pass
        /// Drop it.
        case swallow
        /// Drop it and run the action.
        case run(Action)
        /// Drop it and show (true) or hide the workspace overview.
        case overview(Bool)
        /// Drop it and post this key with these modifiers instead (a combination's carrier).
        /// `isRepeat`: the carrier's autorepeat, posted as the key's own.
        case postKey(keyCode: UInt16, modifiers: Modifiers, down: Bool, isRepeat: Bool)
    }

    /// What to do with a left or right click.
    enum ClickDecision: Equatable {
        case pass, swallow
        /// Drop it: it starts the modifier-drag, or ends it.
        case beginDrag, endDrag
    }

    /// In `pressedActions`: the key is not held by a binding.
    private static let notPressed: Int16 = -1

    private(set) var config = TapConfig()
    /// Modifiers of the modifier-only combinations currently held (e.g. caps lock → ⌃⌥⇧).
    private(set) var heldModifiers: Modifiers = []
    private var carrierDown: [Bool] = []
    /// By key code: the index in `config.actions` of the binding a held key pressed, or
    /// `notPressed`. Its autorepeat and its key-up belong to that binding, whatever the
    /// modifiers are by then, and are swallowed with it.
    private var pressedActions = [Int16](repeating: TapState.notPressed, count: TapConfig.keyCodeCount)
    private var swallowedButtons = [Bool](repeating: false, count: TapConfig.buttonCount)
    /// The modifier-drag in progress: its mode says its button (left moves, right resizes).
    private(set) var drag: DragMode?
    /// The left (0) and right (1) button downs dropped (a tap in a trackpad corner, the other
    /// button during a drag): their ups are dropped too, whenever they come.
    private var droppedClicks = (false, false)
    /// The key code holding the workspace overview open, or -1.
    private var overviewKey = -1
    /// Set while the settings window captures a mouse button: buttons reach the app unmapped.
    private(set) var buttonsSuspended = false
    /// Set while the settings window captures a shortcut: key bindings are ignored
    /// (combination keys still work, so caps lock → ⌃⌥⇧ can be part of the shortcut).
    private(set) var keyBindingsSuspended = false

    /// A new config: everything held or swallowed is forgotten. True when the overview was
    /// open and must close.
    mutating func setConfig(_ newConfig: TapConfig) -> Bool {
        config = newConfig
        clearButtons()
        return resetKeys()
    }

    /// Forgets the keys, carriers and modifiers held or swallowed, so nothing stays stuck
    /// (a new config, the lock). True when the overview was open and must close.
    mutating func resetKeys() -> Bool {
        if carrierDown.count == config.carriers.count {
            for i in carrierDown.indices { carrierDown[i] = false }
        } else {
            carrierDown = [Bool](repeating: false, count: config.carriers.count)
        }
        heldModifiers = []
        return releasePressedKeys()
    }

    /// The button-ups still owed to a swallowed press are not swallowed any more.
    mutating func clearButtons() {
        for i in swallowedButtons.indices { swallowedButtons[i] = false }
    }

    /// True when the overview was open and must close.
    mutating func setKeyBindingsSuspended(_ suspended: Bool) -> Bool {
        keyBindingsSuspended = suspended
        return releasePressedKeys()
    }

    mutating func setButtonsSuspended(_ suspended: Bool) {
        buttonsSuspended = suspended
        clearButtons()
    }

    /// The key-ups still owed to a binding are not swallowed any more, and the overview is
    /// released. True when it was open and must close.
    private mutating func releasePressedKeys() -> Bool {
        for i in pressedActions.indices { pressedActions[i] = Self.notPressed }
        guard overviewKey >= 0 else { return false }
        overviewKey = -1
        return true
    }

    /// A key down or up. `modifiers`: the event's, held combinations included; `isRepeat`:
    /// the key's autorepeat.
    mutating func key(code: Int, modifiers: Modifiers, down: Bool, isRepeat: Bool) -> Decision {
        guard (0..<TapConfig.keyCodeCount).contains(code) else { return .pass }

        let carrierIndex = Int(config.carrierTable[code])
        if carrierIndex >= 0 {
            let carrier = config.carriers[carrierIndex]
            guard let keyCode = carrier.keyCode else {
                return holdCarrier(carrierIndex, down: down)
            }
            // A combination with a key is first a shortcut like the one typed by hand
            // (f5 → hyper+1 switches the workspace bound to hyper+1); otherwise its key is posted.
            let combined = modifiers.union(carrier.modifiers)
            let decision = binding(code: code, lookup: Int(keyCode), modifiers: combined, down: down, isRepeat: isRepeat)
            guard decision == .pass else { return decision }
            // Held, the carrier repeats: said so on the key posted, or an app would take each
            // repeat for a new press (a toggle such as ⌘Space would flap).
            return .postKey(keyCode: keyCode, modifiers: combined, down: down, isRepeat: down && isRepeat)
        }
        return binding(code: code, lookup: code, modifiers: modifiers, down: down, isRepeat: isRepeat)
    }

    /// The binding of the key `code`, looked up as `lookup` with `modifiers` (the same key,
    /// or the key a carrier stands for). Its autorepeat and key-up are the physical key's.
    private mutating func binding(code: Int, lookup: Int, modifiers: Modifiers, down: Bool, isRepeat: Bool) -> Decision {
        let pressed = pressedActions[code]
        if !down {
            guard pressed != Self.notPressed else { return .pass }
            pressedActions[code] = Self.notPressed
            if code == overviewKey {
                overviewKey = -1
                return .overview(false)
            }
            return .swallow
        }
        if isRepeat {
            // The autorepeat of a key belongs to its press: a binding's is swallowed (and runs
            // it again if it moves in steps) even after a modifier is released; the repeats of
            // a key the app got stay with the app. (The overview does not repeat: held open.)
            guard pressed != Self.notPressed else { return .pass }
            let action = config.actions[Int(pressed)]
            return action.repeats ? .run(action) : .swallow
        }
        if keyBindingsSuspended { return .pass }
        let index = config.keyTable[TapConfig.slot(lookup, modifiers)]
        guard index >= 0 else {
            // A new press of a key whose key-up was missed: it is the app's now.
            pressedActions[code] = Self.notPressed
            return .pass
        }
        pressedActions[code] = index
        let action = config.actions[Int(index)]
        if action == .workspaceOverview {
            // Open while the key is down: the key up closes it.
            guard overviewKey != code else { return .swallow }
            overviewKey = code
            return .overview(true)
        }
        // A disabled key: dropped, with nothing to hand to the main thread.
        return action == .none ? .swallow : .run(action)
    }

    /// A carrier of a modifier-only combination: its modifiers are held while it is down.
    private mutating func holdCarrier(_ index: Int, down: Bool) -> Decision {
        guard carrierDown[index] != down else { return .swallow } // autorepeat
        carrierDown[index] = down
        var held: Modifiers = []
        for (i, isDown) in carrierDown.enumerated() where isDown { held.formUnion(config.carriers[i].modifiers) }
        heldModifiers = held
        return .swallow
    }

    /// A mouse button (other than left and right) down or up.
    mutating func button(_ button: Int, modifiers: Modifiers, down: Bool) -> Decision {
        guard (0..<TapConfig.buttonCount).contains(button), !buttonsSuspended else { return .pass }
        if down {
            let index = config.buttonTable[TapConfig.slot(button, modifiers)]
            guard index >= 0 else {
                // A new press of a button whose up was missed: it is the app's now, its up too.
                swallowedButtons[button] = false
                return .pass
            }
            swallowedButtons[button] = true
            let action = config.actions[Int(index)]
            // A disabled button: dropped, with nothing to hand to the main thread.
            return action == .none ? .swallow : .run(action)
        }
        guard swallowedButtons[button] else { return .pass }
        swallowedButtons[button] = false
        return .swallow
    }

    /// Whether `button` is held with its press swallowed: the app must not see its drags.
    func swallowsDrag(of button: Int) -> Bool {
        swallowedButtons.indices.contains(button) && swallowedButtons[button]
    }

    /// The left (`.move`) or right (`.resize`) button down or up. `cornerTap`: clicks now come
    /// from a tap in a trackpad corner.
    mutating func click(_ button: DragMode, modifiers: Modifiers, down: Bool, cornerTap: Bool) -> ClickDecision {
        if down {
            if let drag {
                // During a drag the window keeps its gesture: another press neither restarts nor
                // ends it, and the app sees neither it nor its release, even after the drag.
                if drag != button { setDropped(button, true) }
                return .swallow
            }
            // A press that gets through owes nothing to one whose up was missed.
            setDropped(button, cornerTap)
            if cornerTap { return .swallow }
            guard let required = config.dragModifier, modifiers == required else { return .pass }
            drag = button
            return .beginDrag
        }
        if button == .move ? droppedClicks.0 : droppedClicks.1 {
            setDropped(button, false)
            return .swallow
        }
        guard drag == button else { return .pass }
        drag = nil
        return .endDrag
    }

    private mutating func setDropped(_ button: DragMode, _ dropped: Bool) {
        if button == .move { droppedClicks.0 = dropped } else { droppedClicks.1 = dropped }
    }

    /// Forgets the clicks dropped and the drag. True when a drag was in progress and must end.
    mutating func clearClicks() -> Bool {
        droppedClicks = (false, false)
        defer { drag = nil }
        return drag != nil
    }
}
