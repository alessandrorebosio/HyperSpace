import AppKit

/// Tracking: the apps watched over AX, their windows found and followed (created, closed,
/// moved, refocused, retitled), and where each new window goes.
extension WindowManager {
    func addApp(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        guard running, app.activationPolicy == .regular, pid != getpid(), apps[pid] == nil,
              !discovery.registering.contains(pid), !app.isTerminated else { return }
        guard let watcher = AppWatcher(app: app, refcon: refcon) else { return retryAddApp(app, after: attempt) }
        // Registered on the app's AX queue (each notification waits for the app), and counted
        // as a lookup: the first look at the running apps waits for it.
        let run = discovery.run
        discovery.registering.insert(pid)
        discovery.pending += 1
        axQueues.read(pid, { watcher.register() }, then: { [weak self] registration in
            guard let self, run == discovery.run else { return }
            discovery.registering.remove(pid)
            defer { discoveryFinished() }
            guard running, apps[pid] == nil, !app.isTerminated else { return }
            guard registration.added > 0 else {
                log.debug("watch \(watcher.appLabel, privacy: .public) failed: AX error \(registration.error.rawValue)")
                return retryAddApp(app, after: attempt)
            }
            watcher.attach()
            apps[pid] = watcher
            log.debug("watch \(watcher.appLabel, privacy: .public)")
            if !registration.missing.isEmpty { registerAgain(registration, of: watcher) }
            discover(watcher)
        })
    }

    /// The notifications an app did not answer for (busy a moment): asked for again on its
    /// AX queue a moment later, a bounded number of times. Without them a window created,
    /// minimized or focused would go unseen until the next look.
    private func registerAgain(_ registration: AppWatcher.Registration, of watcher: AppWatcher, attempt: Int = 1) {
        let pid = watcher.pid
        guard attempt < Self.watchAttempts else {
            return note("\(watcher.appLabel) never answered for \(registration.missing.joined(separator: ", ")): AX error \(registration.error.rawValue)")
        }
        if attempt == 1 { note("\(watcher.appLabel) did not answer for \(registration.missing.joined(separator: ", ")) yet: AX error \(registration.error.rawValue)") }
        let run = discovery.run
        DispatchQueue.main.asyncAfter(deadline: .now() + Delay.watchRetry) { [weak self] in
            guard let self, running, run == discovery.run, apps[pid] === watcher else { return }
            axQueues.read(pid, { watcher.register(registration.missing) }, then: { [weak self] next in
                guard let self, running, run == discovery.run, apps[pid] === watcher, !next.missing.isEmpty else { return }
                registerAgain(next, of: watcher, attempt: attempt + 1)
            })
        }
    }

    /// A window's notifications (closed, moved, resized, retitled), asked for on its app's AX
    /// queue; the ones the app did not answer for are asked for again a moment later, a
    /// bounded number of times, while the window is still tracked.
    private func watchWindow(_ window: ManagedWindow, of watcher: AppWatcher,
                             _ names: [String] = AppWatcher.windowNotifications, attempt: Int = 0) {
        let pid = watcher.pid
        let element = window.element
        axQueues.read(pid, { watcher.watch(element, names) }, then: { [weak self] registration in
            guard let self, running, !registration.missing.isEmpty, windows[window.id] === window else { return }
            guard attempt + 1 < Self.watchAttempts else {
                return note("\(watcher.appLabel) never answered for the notifications of window \(window.id): AX error \(registration.error.rawValue)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Delay.watchRetry) { [weak self] in
                guard let self, running, windows[window.id] === window, apps[pid] === watcher else { return }
                watchWindow(window, of: watcher, registration.missing, attempt: attempt + 1)
            }
        })
    }

    private func retryAddApp(_ app: NSRunningApplication, after attempt: Int) {
        guard attempt < Self.watchAttempts else { return }
        if attempt == 0 || attempt == Self.watchAttempts - 1 { note("cannot watch \(app.bundleIdentifier ?? "?") yet (attempt \(attempt + 1))") }
        DispatchQueue.main.asyncAfter(deadline: .now() + Delay.watchRetry) { [weak self] in
            self?.addApp(app, attempt: attempt + 1)
        }
    }

    func removeApp(_ pid: pid_t) {
        apps.removeValue(forKey: pid)?.invalidate()
        axQueues.forget(pid)
        focusState.focusedIn[pid] = nil
        focusState.refreshing.remove(pid)
        focusState.focusEpoch[pid] = nil
        discovery.rejected[pid] = nil
        for id in windowIDs[pid] ?? [] { untrack(id) }
        scheduleRetile()
    }

    /// Looks for windows not tracked yet. The app is asked on its own AX queue (a slow app
    /// does not hold up the others or the shortcuts); new windows are tracked on the main
    /// thread and retiled. The app's focused window is read along (see `refreshFocused`).
    func discover(_ watcher: AppWatcher) {
        let pid = watcher.pid
        let app = watcher.element
        // Windows already tracked are not described again (`track` would skip them anyway),
        // nor the ones found to be nothing to manage: only their id is read, which spares a
        // busy app most of the round trips.
        let known = Set(windowIDs[pid] ?? []).union(discovery.rejected[pid] ?? [])
        let generation = discovery.run
        let epoch = focusState.focusEpoch[pid, default: 0]
        discovery.pending += 1
        axQueues.read(pid, {
            let focused = AX.focusedWindowID(of: app)
            let unknown = AX.elements(app, kAXWindowsAttribute).filter { element in
                AX.windowID(element).map { !known.contains($0) } ?? true
            }
            // The main window tells a dialog's parent: asked only when there is a window to
            // describe (most looks find none, and a busy app is slow to answer each question).
            guard !unknown.isEmpty else { return ([], focused) }
            let main = AX.mainWindowID(of: app)
            return (unknown.map { AX.probe($0, pid: pid, main: .some(main)) }, focused)
        }, then: { [weak self] (probes: [AX.WindowProbe], focused: CGWindowID?) in
            guard let self, generation == discovery.run else { return }
            discovered(probes, focused: focused, epoch: epoch, watcher: watcher)
        })
    }

    /// The answer of a lookup of this run (one of an earlier run, tiling turned off and on
    /// meanwhile, is dropped before it gets here and is not counted).
    /// `epoch` counted the app's focus notifications when the look started.
    private func discovered(_ probes: [AX.WindowProbe], focused: CGWindowID?, epoch: Int, watcher: AppWatcher) {
        let pid = watcher.pid
        scoped {
            var found = false
            if running, apps[pid] === watcher {
                if focusState.focusedIn[pid, default: .unknown] == .unknown {
                    // Known from here on (a notification since then knows better).
                    focusState.focusedIn[pid] = AppFocus(focused)
                } else if focusState.focusEpoch[pid, default: 0] == epoch, focusState.focusedIn[pid] != AppFocus(focused) {
                    // A focus change the app did not announce: followed like a notification.
                    noteFocused(focused, of: pid)
                    scheduleFocusUpdate()
                }
                for probe in probes {
                    guard let (window, reveals) = track(probe, in: watcher) else { continue }
                    found = true
                    // A window of an app still opening that was found by this look, not
                    // announced: it gets what an announced one gets (it stays in the workspace
                    // the app was opened from without taking the focus there).
                    if !discovery.adopting, launches.contains(pid) { windowTracked(window, reveals: reveals, watcher: watcher) }
                }
            }
            if found { scheduleRetile() }
            discoveryFinished()
        }
    }

    private func discoveryFinished() {
        discovery.pending = max(0, discovery.pending - 1)
        guard discovery.pending == 0, !discovery.waiting.isEmpty else { return }
        let waiting = discovery.waiting
        discovery.waiting.removeAll()
        waiting.forEach { $0() }
    }

    /// Runs `block` once the window lookups in flight are done (at most 3 s later: a hung app
    /// must not keep the others from tiling).
    func whenDiscovered(_ block: @escaping () -> Void) {
        guard discovery.pending > 0 else { return block() }
        // Only in this run: tiling turned off and on meanwhile starts its own lookups.
        let run = discovery.run
        var ran = false
        let once = { [weak self] in
            guard let self, !ran, run == discovery.run else { return }
            ran = true
            block()
        }
        discovery.waiting.append(once)
        DispatchQueue.main.asyncAfter(deadline: .now() + Delay.discoveryTimeout, execute: once)
    }

    /// Starts managing a window; nil when it is already known or not a window to manage.
    /// `reveals`: it takes you to its workspace (see `revealsWorkspace`), which `reveal` does.
    @discardableResult
    private func track(_ probe: AX.WindowProbe, in watcher: AppWatcher) -> (window: ManagedWindow, reveals: Bool)? {
        let element = probe.element
        let appID = watcher.appLabel
        let role = probe.role ?? "-"
        guard let id = probe.id else {
            // The Finder desktop (a scroll area) is listed among its windows: not worth a line.
            guard probe.role != kAXScrollAreaRole, probe.kind != .pending else { return nil }
            note("no window id for a window of \(appID) (role \(role))")
            return nil
        }
        guard windows[id] == nil else { return nil }
        guard probe.kind == .standard || probe.kind == .dialog else {
            if probe.isNeverManaged { discovery.rejected[watcher.pid, default: []].insert(id) }
            log.debug("skip window of \(appID, privacy: .public): role \(role, privacy: .public) subrole \(probe.subrole ?? "-", privacy: .public)")
            return nil
        }
        let window = ManagedWindow(id: id, element: element, pid: watcher.pid, bundleID: watcher.bundleID)
        window.isDialog = probe.kind == .dialog || probe.dialogLike
        window.title = probe.title
        window.isFloating = shouldFloat(window) { probe.title }
        // There before this run and found where no display shows it: left in a parking corner
        // by a run that did not end well (a crash), or on a display that is gone or left out.
        // It counts as parked, so it comes back with its workspace (and on quit) like any
        // parked window, centered. (A new window is its app's business, wherever it opens.)
        if discovery.windowsAtStart.contains(id), let frame = probe.frame, case let screens = currentScreens(), Self.isParked(frame, on: screens),
           let screen = screens.screen(for: frame) {
            window.hiddenFrame = screen.centered(frame.size)
        }
        // A dialog belongs to the window it was opened from: the app's main window, else the
        // app's window focused last, else any of its windows.
        let parent = window.isDialog ? dialogParent(of: watcher.pid, main: probe.mainWindow, excluding: id) : nil
        window.parent = parent?.id
        // Right after start, the window this one was before HyperSpace (or the Mac) restarted.
        var restored: WorkspaceState.Window?
        if parent == nil, let app = watcher.bundleID,
           let index = restoreSession.restorer?.claim(app: app, title: probe.title, window: id, pid: watcher.pid),
           let saved = restoreSession.restorer?.window(index) {
            restored = saved
            restoreSession.index[id] = index
            if let floating = saved.floating {
                window.isFloating = floating
                window.userOverride = true
            }
            window.scratchpad = saved.scratchpad ?? false
        }
        // The app was opened by its scratchpad shortcut: this window is the scratchpad one.
        if parent == nil, let app = watcher.bundleID, let until = pendingScratchpad[app] {
            pendingScratchpad[app] = nil
            if Date() < until {
                window.scratchpad = true
                DispatchQueue.main.async { [weak self] in self?.showScratchpad(window) }
            }
        }
        // Opened while you work in a scratchpad window of its app (⌘N, or ⌘T in a terminal):
        // it joins the scratchpad instead of the tiling.
        if parent == nil, !window.scratchpad, restored == nil,
           frontmostPID == watcher.pid,
           let current = windows.values.filter({ $0.pid == watcher.pid }).max(by: { $0.focusedAt < $1.focusedAt }),
           current.scratchpad, current.scratchpadShown {
            log.debug("window \(id) opened from scratchpad window \(current.id): joins the scratchpad")
            window.scratchpad = true
            window.focusedAt = Date()
            DispatchQueue.main.async { [weak self] in self?.showScratchpad(window) }
        }
        // A window joins its parent's workspace (a dialog), its app's assigned workspace, the
        // one it had before a restart, the one the app was opened from (you may have moved on
        // while it loaded), or the one shown where it appears.
        let launch = launches.workspace(for: watcher.pid)
        let assigned = watcher.bundleID.flatMap { config.assignments[$0] }
        if let parent {
            window.workspace = parent.workspace
        } else {
            window.workspace = Self.newWindowWorkspace(assigned: assigned, restored: restored?.workspace, launch: launch,
                                                       workspaces: workspaceCount) { [self] in
                if let frame = probe.frame, let screen = currentScreens().screen(for: frame) {
                    return displayed[screen.id]
                }
                return focusedWorkspace
            }
        }
        // A floating window opened now (not one found at start or after a restart, which keeps
        // its place) comes up in the middle of its display.
        window.centersWhenShown = Self.centersNewWindow(floating: window.isFloating, scratchpad: window.scratchpad,
                                                        restored: restored != nil,
                                                        atStart: discovery.adopting || discovery.windowsAtStart.contains(id))
        // An app with a rule you just opened takes you to its workspace, however its first
        // window was found (an app slow to answer is picked up by a later look).
        let reveals = Self.revealsWorkspace(assigned: assigned, workspaces: workspaceCount, launched: launch != nil,
                                            restored: restored != nil, scratchpad: window.scratchpad,
                                            dialog: parent != nil, now: Date(), revealAfter: revealAfter)
        if reveals { reveal(window) }
        windows[id] = window
        scope?.bounds = nil // a new window: what a command read before may lack it
        windowIDs[window.pid, default: []].append(id)
        order.append(id)
        // A saved window found after the first look (an app reopening a while after login):
        // its saved order and column now. The first look places all of its own at its end.
        if restored != nil, !discovery.adopting { applyRestoredLayout() }
        watchWindow(window, of: watcher)
        // Already the focused one of its app (its focus notification came before it was
        // known, and found no window to follow): followed now.
        if !discovery.adopting, focusState.focusedIn[window.pid] == .window(id), frontmostPID == window.pid { scheduleFocusUpdate() }
        log.debug("track \(watcher.appLabel, privacy: .public) window \(id) workspace \(window.workspace) floating \(window.isFloating)\(parent.map { " dialog of \($0.id)" } ?? "", privacy: .public)")
        return (window, reveals)
    }

    /// Whether a newly tracked window is centered on its display once it shows: a floating
    /// one (a dialog, a window that cannot be resized, a floating rule) that just opened.
    static func centersNewWindow(floating: Bool, scratchpad: Bool, restored: Bool, atStart: Bool) -> Bool {
        floating && !scratchpad && !restored && !atStart
    }

    /// The window a new dialog of `pid` belongs to.
    private func dialogParent(of pid: pid_t, main: CGWindowID?, excluding id: CGWindowID) -> ManagedWindow? {
        let mine = orderedWindows.filter { $0.pid == pid && $0.id != id && $0.parent == nil }
        if let main, let window = mine.first(where: { $0.id == main }) { return window }
        if let window = mine.first(where: { focusState.lastFocused[$0.workspace] == $0.id && display(showing: $0.workspace) != nil }) { return window }
        return mine.first { display(showing: $0.workspace) != nil } ?? mine.first
    }

    /// The workspace of a new window: its app's rule, the one it had before a restart, the one
    /// its app was opened from, else the one shown where it appears (`whereItAppears`, only
    /// asked then). Out-of-range choices are skipped.
    static func newWindowWorkspace(assigned: Int?, restored: Int?, launch: Int?, workspaces: Int,
                                   whereItAppears: () -> Int?) -> Int {
        for choice in [assigned, restored, launch] {
            if let choice, choice < workspaces { return choice }
        }
        return whereItAppears() ?? 0
    }

    /// Whether a new window takes you to its workspace: a window of an app with a rule (to a
    /// workspace that exists) that you just opened. Not a dialog (it follows its window), not
    /// a scratchpad window, not a window found again after a restart, and not before
    /// `revealAfter`: apps opened together with the Mac at login must not flip through their
    /// workspaces.
    static func revealsWorkspace(assigned: Int?, workspaces: Int, launched: Bool, restored: Bool, scratchpad: Bool,
                                 dialog: Bool, now: Date, revealAfter: Date) -> Bool {
        guard let assigned, assigned < workspaces else { return false }
        return launched && !restored && !scratchpad && !dialog && now > revealAfter
    }

    /// Shows the workspace of a window just tracked, once tracking is done.
    private func reveal(_ window: ManagedWindow) {
        DispatchQueue.main.async { [weak self] in
            guard let self, windows[window.id] === window, display(showing: window.workspace) == nil else { return }
            log.debug("reveal workspace \(window.workspace) for opened app \(window.appLabel, privacy: .public)")
            focusState.lastFocused[window.workspace] = window.id
            switchWorkspace(window.workspace)
            // The window may reach the screen a moment later: focus it then.
            DispatchQueue.main.asyncAfter(deadline: .now() + Delay.revealFocus) { [weak self] in
                guard let self, windows[window.id] === window, display(showing: window.workspace) != nil,
                      focused()?.id != window.id, currentBounds()[window.id] != nil else { return }
                focus(window)
            }
        }
    }

    private func untrack(_ id: CGWindowID) {
        if let pid = windows[id]?.pid {
            if var ids = windowIDs[pid] {
                ids.removeAll { $0 == id }
                windowIDs[pid] = ids.isEmpty ? nil : ids
            }
            if focusState.focusedIn[pid] == .window(id) { focusState.focusedIn[pid] = AppFocus.none }
        }
        windows[id] = nil
        order.removeAll { $0 == id }
        focusState.lastFocused = focusState.lastFocused.filter { $0.value != id }
        restoreSession.index[id] = nil
        restoreSession.applied.remove(id)
        if focusState.movedAway == id { focusState.movedAway = nil }
        // Its dialogs left open are on their own now.
        for dialog in windows.values where dialog.parent == id { dialog.parent = nil }
    }

    /// Space switch: pick up windows AX could not see before and drop dead ones.
    func rescan() {
        guard running else { return }
        forgetClosedWindows()
        // What was nothing to manage may be a window by now: looked at again.
        discovery.rejected.removeAll()
        for watcher in apps.values { discover(watcher) }
        whenDiscovered { [weak self] in
            self?.applyRestoredLayout()
            self?.scheduleRetile()
        }
    }

    /// Drops the windows that no longer exist (an app does not always say a window closed);
    /// returns whether there were any.
    @discardableResult
    func forgetClosedWindows() -> Bool {
        // (CGWindowListCreate, which returns only the ids, is not available from Swift.)
        let alive = WindowList.allIDs()
        // An empty list is a failed query, not every window gone.
        guard !alive.isEmpty else { return false }
        let closed = windows.keys.filter { !alive.contains($0) }
        closed.forEach(untrack)
        return !closed.isEmpty
    }

    func handle(_ notification: String, element: AXUIElement) {
        guard running else { return }
        let pid = AX.pid(element)
        switch notification {
        case kAXWindowCreatedNotification:
            windowCreated(element, pid: pid)
        case kAXUIElementDestroyedNotification:
            guard let id = managed(element, pid: pid)?.id else { return }
            untrack(id)
            scheduleRetile()
        case kAXMovedNotification, kAXResizedNotification:
            // Moved or resized by hand: back to its tile once the mouse is released. Our own
            // moves land on the target frame, so the retile has nothing to do for them.
            guard let window = managed(element, pid: pid) else { return }
            if window.hiddenFrame != nil {
                // A parked window moved by macOS (a display went away): parked again.
                if !window.movedByUsRecently { scheduleRetile() }
                return
            }
            guard takesTile(window),
                  // A window that cannot take its tile (a minimum size) must not loop.
                  !window.movedByUsRecently else { return }
            scheduleSnapBack()
        case kAXFocusedWindowChangedNotification:
            if let window = managed(element, pid: pid) {
                noteFocused(window.id, of: pid)
            } else {
                // A window not tracked yet: none until its id comes back from the app's queue.
                noteFocused(nil, of: pid)
                refreshFocused(pid)
            }
            scheduleFocusUpdate()
        case kAXTitleChangedNotification:
            // Read on the app's AX queue: a slow app must not hold up the main thread. Many
            // windows set their title a moment after opening: title rules apply then.
            guard let window = managed(element, pid: pid) else { return }
            axQueues.read(pid, { AX.string(element, kAXTitleAttribute) }, then: { [weak self] title in
                guard let self, windows[window.id] === window else { return }
                window.title = title
                guard !config.floatingWindows.isEmpty, !window.userOverride else { return }
                let floats = shouldFloat(window) { title }
                guard floats != window.isFloating else { return }
                window.isFloating = floats
                scheduleRetile()
            })
        default:
            scheduleRetile()
        }
    }

    /// A new window: described on its app's AX queue, then tracked. A window AX does not
    /// describe yet (no subrole) is looked at again a few times.
    private func windowCreated(_ element: AXUIElement, pid: pid_t, attempt: Int = 0) {
        // (An app that quit meanwhile has no queue any more: asking would make it one again.)
        guard running, apps[pid] != nil else { return }
        axQueues.read(pid, { AX.probe(element, pid: pid) }, then: { [weak self] probe in
            self?.described(element, probe, pid: pid, attempt: attempt)
        })
    }

    private func described(_ element: AXUIElement, _ probe: AX.WindowProbe, pid: pid_t, attempt: Int) {
        guard running, let watcher = apps[pid] else { return }
        scoped {
            if probe.kind == .pending, attempt < Self.describeAttempts {
                DispatchQueue.main.asyncAfter(deadline: .now() + Delay.describeRetry * Double(1 << attempt)) { [weak self] in
                    self?.windowCreated(element, pid: pid, attempt: attempt + 1)
                }
                return
            }
            guard let (window, reveals) = track(probe, in: watcher) else { return }
            windowTracked(window, reveals: reveals, watcher: watcher)
        }
    }

    private func windowTracked(_ window: ManagedWindow, reveals: Bool, watcher: AppWatcher) {
        scoped {
            let pid = watcher.pid
            // A scratchpad window is shown where you are, whatever its workspace.
            if window.scratchpad { return }
            // A dialog of a scratchpad window comes and goes with it (see `retile`).
            if case .scratchpad = placement(of: window) { return scheduleRetile(after: [Delay.newWindowSettle]) }
            if display(showing: window.workspace) == nil, frontmostPID == pid {
                focusState.lastFocused[window.workspace] = window.id
                // An app with a rule you just opened: `reveal` shows its workspace.
                if reveals { return }
                // It finished loading after you left its workspace (or it is not one that takes
                // you there): it stays there, and the focus stays where you are.
                log.debug("window \(window.id) (\(watcher.appLabel, privacy: .public)) opened in hidden workspace \(window.workspace)")
                let here = focusedWorkspace
                ignoreFocusChanges()
                focusState.movedAway = window.id
                retile()
                if let here { focusWindow(in: here) }
                DispatchQueue.main.asyncAfter(deadline: .now() + Delay.newWindowSettle) { [weak self] in self?.scheduleRetile() }
                return
            }
            // Some apps put the window on screen a moment after announcing it.
            scheduleRetile(after: [Delay.newWindowSettle])
        }
    }

    /// The tracked window of an AX element, compared locally (asking the app for the
    /// window id would be a round trip, and a destroyed element has none left).
    private func managed(_ element: AXUIElement, pid: pid_t) -> ManagedWindow? {
        for id in windowIDs[pid] ?? [] {
            if let window = windows[id], CFEqual(window.element, element) { return window }
        }
        return nil
    }
}
