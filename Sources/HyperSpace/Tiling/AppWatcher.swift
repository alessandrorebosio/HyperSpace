import AppKit

/// Per-app AX facts worth not asking again, confined to the app's serial AX queue.
final class AXAppState {
    /// Whether the app has AXEnhancedUserInterface on; nil until read (and after a failed move).
    var enhancedUI: Bool?
}

/// AX observer for one running application. Notifications are delivered on the
/// main run loop; nothing is polled.
final class AppWatcher {
    let pid: pid_t
    let bundleID: String?
    /// The app, for log lines.
    var appLabel: String { bundleID ?? "?" }
    let element: AXUIElement
    /// What the app's AX queue remembers between moves; only touched on that queue.
    let axState = AXAppState()
    private let observer: AXObserver
    private let refcon: UnsafeMutableRawPointer

    /// The observer only: nothing is asked of the app yet (see `register`).
    init?(app: NSRunningApplication, refcon: UnsafeMutableRawPointer) {
        pid = app.processIdentifier
        bundleID = app.bundleIdentifier
        element = AXUIElementCreateApplication(pid)
        self.refcon = refcon
        // A hung app must not freeze the window manager for long.
        AXUIElementSetMessagingTimeout(element, AX.messagingTimeout)

        var created: AXObserver?
        guard AXObserverCreate(pid, axCallback, &created) == .success, let created else { return nil }
        observer = created
    }

    /// Asks the app for its notifications: one round trip each, so it runs on the app's AX
    /// queue. False while the app is still launching (AX not ready yet): the caller retries.
    func register() -> Bool {
        let notifications = [kAXWindowCreatedNotification, kAXWindowMiniaturizedNotification,
                             kAXWindowDeminiaturizedNotification, kAXFocusedWindowChangedNotification]
        var registered = false
        var failure = AXError.success
        for name in notifications {
            let result = AXObserverAddNotification(observer, element, name as CFString, refcon)
            if result == .success { registered = true } else { failure = result }
            // An app that does not answer (hung, still launching) would make each of the
            // others wait for the timeout too: the caller tries again later.
            if result == .cannotComplete, !registered { break }
        }
        if !registered { log.debug("watch \(self.appLabel, privacy: .public) failed: AX error \(failure.rawValue)") }
        return registered
    }

    /// Main thread, once registered: the notifications arrive on the main run loop.
    func attach() {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// Per-window notifications: closed, moved or resized (by hand, to snap it back), and
    /// retitled (for title floating rules). On the app's AX queue: each waits for the app.
    func watch(_ window: AXUIElement) {
        for name in [kAXUIElementDestroyedNotification, kAXMovedNotification, kAXResizedNotification, kAXTitleChangedNotification] {
            // Not answering: the others would each wait for the timeout too.
            if AXObserverAddNotification(observer, window, name as CFString, refcon) == .cannotComplete { break }
        }
    }

    func invalidate() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

private let axCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    Unmanaged<WindowManager>.fromOpaque(refcon).takeUnretainedValue()
        .handle(notification as String, element: element)
}
