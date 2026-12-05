import AppKit

/// Scratchpad: windows kept out of the tiling and shown centered above the others on demand.
extension WindowManager {
    // MARK: - Scratchpad

    /// Shows or hides an app's scratchpad window, opening the app (or a window of it) first
    /// when needed; with no app, the windows sent to the scratchpad.
    func toggleScratchpad(app name: String?) {
        scoped {
            guard running else { return }
            let focusedID = focused()?.id
            guard let name else {
                let pad = orderedWindows.filter(\.scratchpad)
                if let shown = pad.first(where: { $0.scratchpadShown && $0.id == focusedID }) {
                    hideScratchpad([shown])
                } else if let shown = pad.first(where: \.scratchpadShown) {
                    focus(shown)
                } else if let hidden = pad.first {
                    showScratchpad(hidden)
                }
                return
            }
            guard let (bundleID, mine) = appWindows(of: name) else { return }
            let pad = mine.filter(\.scratchpad)
            if !pad.isEmpty {
                // All of the app's scratchpad windows (it may have opened more from there) come and
                // go together; the one you worked in last ends up in front.
                let shown = pad.filter(\.scratchpadShown)
                if shown.contains(where: { $0.id == focusedID }) { hideScratchpad(shown) } else { showScratchpad(pad) }
            } else if let window = mine.first(where: { $0.id == focusedID }) ?? mine.first {
                // Already open in the tiling: it moves to the scratchpad.
                sendToScratchpad(window)
            } else {
                // Not open, or no window: its next window is the scratchpad one.
                pendingScratchpad = pendingScratchpad.filter { $0.value > Date() }
                pendingScratchpad[bundleID] = Date().addingTimeInterval(Delay.scratchpadLaunch)
                AppLauncher.open(name)
            }
        }
    }

    /// The focused window, or with an app that app's window, goes into the scratchpad (shown),
    /// or from it into the tiling of the workspace you are on. An app not open is opened.
    func moveToScratchpad(app name: String?) {
        scoped {
            guard running else { return }
            guard let name else {
                // A dialog goes with its window, as with move-to-workspace.
                if let focused = focused() { toggleScratchpadTiling(focused.parent.flatMap { windows[$0] } ?? focused) }
                return
            }
            guard let (_, mine) = appWindows(of: name) else { return }
            let focusedID = focused()?.id
            if let window = mine.first(where: \.scratchpad) ?? mine.first(where: { $0.id == focusedID }) ?? mine.first {
                toggleScratchpadTiling(window)
            } else {
                AppLauncher.open(name)
            }
        }
    }

    /// The tracked windows, in tiling order, of the app a scratchpad action names (a bundle id
    /// or an app name), dialogs left out (they go with their window); nil, with a note for the
    /// debug report, when no such app is installed.
    private func appWindows(of name: String) -> (bundleID: String, windows: [ManagedWindow])? {
        guard let bundleID = AppLauncher.bundleID(for: name) else {
            note("scratchpad: app not found: \(name)")
            return nil
        }
        return (bundleID, orderedWindows.filter { $0.bundleID == bundleID && $0.parent == nil })
    }

    private func toggleScratchpadTiling(_ window: ManagedWindow) {
        if window.scratchpad {
            // Read while it is still a scratchpad window: then the display it is on, not the
            // one showing the workspace it had before, says which workspace you are on.
            let target = focusedWorkspace ?? window.workspace
            window.scratchpad = false
            window.scratchpadShown = false
            // A hidden one keeps the frame it was parked from: the retile brings a floating
            // window back through it (a tiled one is placed anyway).
            setWorkspace(target, of: window)
            log.debug("window \(window.id) (\(window.appLabel, privacy: .public)) back into workspace \(window.workspace)")
            retile()
            focus(window)
        } else {
            sendToScratchpad(window)
        }
    }

    /// A window of the tiling becomes a scratchpad window, shown; the windows it leaves take
    /// its place.
    private func sendToScratchpad(_ window: ManagedWindow) {
        window.scratchpad = true
        showScratchpad(window)
        retile()
    }

    /// Shows several scratchpad windows, the one focused last on top.
    func showScratchpad(_ windows: [ManagedWindow]) {
        let sorted = windows.sorted { $0.focusedAt < $1.focusedAt }
        for (index, window) in sorted.enumerated() { showScratchpad(window, focus: index == sorted.count - 1) }
    }

    func showScratchpad(_ window: ManagedWindow, focus takesFocus: Bool = true) {
        guard windows[window.id] === window, window.scratchpad else { return }
        scoped {
            let screens = currentScreens()
            guard let screen = focusedScreen() ?? screens.first else { return }
            ignoreFocusChanges()
            let target = Self.scratchpadFrame(in: screen.visible, size: config.scratchpadSize)
            let frame = Self.scratchpadFrame(target: target, fitted: scratchpadFitted)
            let current = currentBounds()[window.id]
            log.debug("show scratchpad window \(window.id) (\(window.appLabel, privacy: .public)) on display \(screen.id)")
            window.scratchpadShown = true
            window.scratchpadDisplay = screen.id
            window.hiddenFrame = nil
            setFrame(window, frame, from: current, screens: screens)
            // Apps that size in steps (terminals) or have a minimum size miss the exact size:
            // centered on what they took, and the other scratchpad windows take it too.
            let element = window.element
            let misses = { (size: CGSize) in !size.isClose(to: frame.size, tolerance: Self.frameTolerance) }
            // Hidden again or moved meanwhile (before the retry, `Delay.scratchpadRefit` later): left alone.
            let moves = window.moves
            let move = moves.withLock { $0 }
            let stillOurs = { moves.withLock { $0 } == move }
            axQueues.perform(window.pid, retryAfter: Delay.scratchpadRefit) { [weak self] isRetry in
                guard stillOurs(), var size = AX.size(element) else { return false }
                // Coming from another display, some apps resize themselves a moment after the
                // move (a different scale): look again a moment later (the app's queue is free
                // meanwhile) and ask once more before taking their size as their best.
                if misses(size) {
                    if !isRetry { return true }
                    AX.setSize(element, frame.size)
                    size = AX.size(element) ?? size
                }
                guard let origin = AX.position(element) else { return false }
                // Only a size near the one asked for is passed on: one far off (a move that
                // failed, a window that refused) would show every scratchpad window that way.
                if misses(size), Self.isNearFit(size, target.size) {
                    DispatchQueue.main.async { self?.scratchpadFitted = (target, size) }
                }
                let centered = target.centered(size, rounded: true)
                if stillOurs(), !origin.isClose(to: centered.origin, tolerance: Self.frameTolerance) {
                    AX.setPosition(element, centered.origin)
                }
                return false
            }
            // Where it is going, not the corner it was parked in (another display maybe).
            if takesFocus { focus(window, at: frame) }
            // Its dialogs come back with it (see `retile`).
            if !dialogWindows(of: window).isEmpty { scheduleRetile() }
            notifyWorkspace()
        }
    }

    private func hideScratchpad(_ pad: [ManagedWindow]) {
        scoped {
            ignoreFocusChanges()
            let screens = currentScreens()
            let frame = parkScratchpad(pad, screens: screens, bounds: currentBounds())
            // Back to what you were doing, on the display it was shown on: the pointer stays there.
            let here = frame.flatMap { screens.screen(for: $0)?.id } ?? focusState.activeDisplay
            if let workspace = here.flatMap({ displayed[$0] }) ?? screens.first.flatMap({ displayed[$0.id] }) {
                focusWindow(in: workspace)
            }
        }
    }

    /// Parks scratchpad windows and their dialogs without touching the focus; returns the
    /// frame of the first one that was on screen (to know which display it was on).
    @discardableResult
    func parkScratchpad(_ pad: [ManagedWindow], screens: [ScreenInfo], bounds: [CGWindowID: CGRect]) -> CGRect? {
        var frame: CGRect?
        for window in pad {
            window.scratchpadShown = false
            if let shown = bounds[window.id] {
                hide(window, from: shown, screens: screens)
                frame = frame ?? shown
            }
            log.debug("hide scratchpad window \(window.id) (\(window.appLabel, privacy: .public))")
        }
        // Its dialogs go with it.
        for dialog in pad.flatMap(dialogWindows) where dialog.hiddenFrame == nil {
            guard let shown = bounds[dialog.id] else { continue }
            hide(dialog, from: shown, screens: screens)
        }
        return frame
    }

    /// Where a scratchpad window goes: `target`, or centered on the size an earlier one took
    /// instead of it (`fitted`, for that same target) when that size is near the target.
    static func scratchpadFrame(target: CGRect, fitted: (target: CGRect, size: CGSize)?) -> CGRect {
        guard let fitted, fitted.target == target, isNearFit(fitted.size, target.size) else { return target }
        return target.centered(fitted.size, rounded: true)
    }

    /// A size missing `target` only by an app's sizing steps (a terminal's character cells):
    /// within `nearFitShare` in each dimension.
    static func isNearFit(_ size: CGSize, _ target: CGSize) -> Bool {
        abs(size.width - target.width) <= target.width * nearFitShare && abs(size.height - target.height) <= target.height * nearFitShare
    }

    /// Centered in the visible area, `size` being fractions of it.
    static func scratchpadFrame(in visible: CGRect, size: CGSize) -> CGRect {
        let fitted = CGSize(width: (visible.width * size.width).rounded(), height: (visible.height * size.height).rounded())
        return visible.centered(fitted, rounded: true)
    }
}
