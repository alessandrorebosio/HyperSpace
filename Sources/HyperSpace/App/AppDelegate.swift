import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigStore()
    private let remapper = KeyboardRemapper()
    private let windowManager = WindowManager()
    private let mouseDPI = MouseDPI()
    /// Made with the Accessibility permission (`applyTrusted`), not before: quitting without
    /// it must not create the tap and the sliders just to stop them.
    private var madeEdgeSliders: EdgeSliders?
    private var edgeSliders: EdgeSliders {
        if let madeEdgeSliders { return madeEdgeSliders }
        // The tap is captured here, on the main thread: the holds are set from the multitouch thread.
        let sliders = EdgeSliders(
            onHoldChange: { [eventTap] held in eventTap.setPointerHeld(held) },
            onCornerClicksHeld: { [eventTap] held, grace in eventTap.setCornerClicksHeld(held, grace: grace) },
            onAction: { [weak self] action in self?.runner.run(action) }
        )
        madeEdgeSliders = sliders
        return sliders
    }
    private lazy var overview = WorkspaceOverview(host: WorkspaceOverview.Host(
        workspaces: { [unowned self] in windowManager.summaries() },
        focused: { [unowned self] in windowManager.focusedWorkspace },
        switchKeys: { [unowned self] in config?.tiling.switchKeys ?? [:] }
    ))
    private lazy var runner = ActionRunner(
        windowManager: windowManager, overview: overview, mouseDPI: mouseDPI,
        reload: { [weak self] in self?.store.reload() },
        toggleTiling: { [weak self] in
            guard let self else { return }
            setTilingEnabled(!statusMenu.tilingEnabled)
        }
    )
    private lazy var eventTap = EventTap(
        drag: DragController(windowManager: windowManager),
        onAction: { [weak self] action in self?.runner.run(action) },
        onOverview: { [weak self] shown in
            guard let self else { return }
            if shown { overview.show() } else { overview.hide() }
        }
    )
    private lazy var settingsWindow = SettingsWindowController(
        remapper: remapper, eventTap: eventTap, mouseDPI: mouseDPI,
        actions: GeneralModel.Actions(
            openConfig: { [unowned self] in store.openInEditor() },
            relocateConfig: { [unowned self] url, moving in try store.relocate(to: url, moving: moving) },
            // The permission has its own row and notice there.
            configProblem: { [unowned self] in statusMenu.configError.map { StatusMenu.Problem.config($0).text } }
        )
    )
    private var statusMenu: StatusMenu!
    private var permissionTimer: Timer?
    /// SIGTERM and SIGINT (`killall`, a logout script) quit like the menu does, so the key
    /// remaps are reset and parked windows come back.
    private var signalSources: [DispatchSourceSignal] = []
    private var trusted = false
    /// The error of a write of `tiling.enabled` that failed, while the menu bar shows it as
    /// the config error: it goes with the next write that succeeds, not only with a load.
    private var tilingWriteError: String?
    private var config: Config?
    private let dpiIndicator = DPIIndicator()

    /// Opened by macOS at login rather than by the user.
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Only readable here: the open-application event says whether it is a login launch.
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Double-clicking the app while it runs opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(settings: #selector(showSettings(_:)), target: self)
        statusMenu = StatusMenu(host: StatusMenu.Host(
            openSettings: { [unowned self] in settingsWindow.show() },
            openConfig: { [unowned self] in store.openInEditor() },
            workspaces: { [unowned self] in windowManager.summaries() },
            showWorkspace: { [unowned self] in windowManager.switchWorkspace($0) },
            setTilingEnabled: { [unowned self] in setTilingEnabled($0) },
            batteries: { Peripherals.batteries() },
            setKeyboardLocked: { [unowned self] in eventTap.setKeyboardLocked($0) },
            keyboardUnlocksAt: { [unowned self] in eventTap.keyboardUnlocksAt },
            debugInfo: { [unowned self] in debugInfo() }
        ))
        NotificationCenter.default.addObserver(forName: EventTap.keyboardLockDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            statusMenu.keyboardLocked = eventTap.isKeyboardLocked
        }
        NotificationCenter.default.addObserver(forName: EventTap.tapAvailabilityDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            statusMenu.tapUnavailable = eventTap.isTapUnavailable
        }
        mouseDPI.onSwitch = { [dpiIndicator] dpi, index, count in dpiIndicator.show(dpi: dpi, index: index, count: count) }
        mouseDPI.start()
        store.onChange = { [weak self] in self?.apply($0) }
        windowManager.onWorkspaceChange = { [weak self] in
            self?.statusMenu.workspaces = $0
            self?.overview.refresh()
        }
        windowManager.onEnabledChange = { [weak self] in self?.statusMenu.tilingEnabled = $0 }
        // At login macOS reopens apps for a while (also after a logout, unlike a boot check).
        if launchedAtLogin { windowManager.revealAfter = Date().addingTimeInterval(90) }

        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }

        trusted = Permissions.isTrusted(prompt: true)
        if !trusted { waitForPermission() }
        // Key remapping lives in the HID layer and needs no permission, so it starts right away.
        store.start()
    }

    /// From the menu bar or the `tiling` action: saved in the config, so it lasts and an open
    /// Settings window follows. The reload that follows the write applies it.
    private func setTilingEnabled(_ on: Bool) {
        if let error = ConfigWriter.save(section: "tiling", { $0["enabled"] = on }) {
            // The file cannot be written (a syntax error): tiling still follows, until a reload.
            // The parse error already shown (with its line and column) says more than this one.
            if statusMenu.configError == nil {
                statusMenu.configError = error
                tilingWriteError = error
                settingsWindow.configProblemChanged()
            }
            windowManager.setEnabled(on)
            return
        }
        // Written: an earlier failure to write no longer holds (a load error stays reported).
        if let shown = tilingWriteError, statusMenu.configError == shown {
            statusMenu.configError = nil
            settingsWindow.configProblemChanged()
        }
        tilingWriteError = nil
        // The file is written but does not load (an error the app reports, like an unknown
        // layout): the reload keeps the last valid config, so the engine is told directly,
        // as when the file cannot be written. Otherwise the menu would say one thing and
        // the windows do another.
        if statusMenu.configError != nil {
            windowManager.setEnabled(on)
            return
        }
        statusMenu.tilingEnabled = on
    }

    @objc private func showSettings(_ sender: Any?) {
        settingsWindow.show()
    }

    private func debugInfo() -> String {
        var lines = [
            "HyperSpace \(AppInfo.version) — \(Date().formatted(date: .numeric, time: .standard))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString), up \(Int(ProcessInfo.processInfo.systemUptime / 60)) min",
            "Accessibility: \(Permissions.isTrusted(prompt: false) ? "granted" : "missing"), launched at login: \(launchedAtLogin)",
            "Event tap: \(eventTap.isTapUnavailable ? "unavailable (cannot be created, retried every \(Int(EventTap.tapRetryInterval)) s)" : "available")",
            "Devices: " + (Peripherals.batteries().map { "\($0.name) \($0.percent)%\($0.charging ? " charging" : "")" }.joined(separator: ", ").nilIfEmpty ?? "none with a battery"),
            "Keyboard: \(eventTap.isKeyboardLocked ? "locked" : "active"); keyboards: " +
                remapper.connectedKeyboards().map { $0.product.isEmpty ? "?" : $0.product }.joined(separator: ", ")
                + (remapper.refused.isEmpty ? "" : "; remaps refused by: " + remapper.refused.joined(separator: ", ")),
        ]
        lines.insert(contentsOf: eventTap.debugLines(), at: 4)
        let trackpad = config?.trackpad ?? TrackpadConfig()
        let corners = TrackpadCorner.allCases.compactMap { corner in trackpad.corners[corner].map { _ in corner.rawValue } }
        lines.append("Trackpad edge sliders: " + (trackpad.edgeSliders
            ? "left \(trackpad.leftEdge.rawValue), right \(trackpad.rightEdge.rawValue), top \(trackpad.topEdge.rawValue), bottom \(trackpad.bottomEdge.rawValue)"
            : "off")
            + "; corners: " + (corners.isEmpty ? "none" : corners.joined(separator: ", "))
            + (trackpad.isActive
                ? "; " + (madeEdgeSliders.map { $0.isAvailable ? "\($0.deviceCount) trackpad(s)" : "MultitouchSupport not available" } ?? "not started")
                : ""))
        lines.append(mouseDPI.debugLine)
        for problem in statusMenu.problems { lines.append("Problem: \(problem.text)") }
        lines.append(windowManager.debugReport())
        return lines.joined(separator: "\n")
    }

    func applicationWillTerminate(_ notification: Notification) {
        remapper.reset()
        mouseDPI.releaseButtons()
        madeEdgeSliders?.stop()
        windowManager.saveState()
        windowManager.restoreHiddenWindows()
    }

    /// Accessibility is granted outside the app; poll cheaply until it shows up.
    private func waitForPermission() {
        statusMenu.permissionMissing = true
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, Permissions.isTrusted(prompt: false) else { return }
            timer.invalidate()
            permissionTimer = nil
            trusted = true
            // A config error, if any, stays reported: only the permission is fixed.
            statusMenu.permissionMissing = false
            if let config { applyTrusted(config) }
        }
    }

    private func apply(_ result: Result<Config, Error>) {
        switch result {
        case .success(let config):
            tilingWriteError = nil
            self.config = config
            statusMenu.tilingEnabled = config.tiling.enabled
            remapper.apply(config.remaps)
            mouseDPI.apply(config.dpiPresets)
            if config.tap.suppressCapsLock { CapsLock.turnOff() }
            if trusted { applyTrusted(config) }
            // Ends a config error only: a missing permission stays reported until it is granted.
            statusMenu.configError = nil
            log.info("config applied")
        case .failure(let error):
            statusMenu.configError = error.localizedDescription
            log.error("config error: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The parts that need Accessibility: the event tap, window control and the trackpad
    /// edges and corners (their holds are the tap's, their keys and actions synthetic events).
    private func applyTrusted(_ config: Config) {
        eventTap.apply(config.tap)
        edgeSliders.apply(config.trackpad)
        windowManager.apply(config.tiling)
    }
}
