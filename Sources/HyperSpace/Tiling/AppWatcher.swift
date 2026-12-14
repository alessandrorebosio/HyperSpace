import AppKit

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

    /// The app's own notifications (see `register`).
    static let appNotifications = [kAXWindowCreatedNotification, kAXWindowMiniaturizedNotification,
                                   kAXWindowDeminiaturizedNotification, kAXFocusedWindowChangedNotification]
    /// Each window's: closed, moved or resized (by hand, to snap it back), and retitled (for
    /// title floating rules).
    static let windowNotifications = [kAXUIElementDestroyedNotification, kAXMovedNotification,
                                      kAXResizedNotification, kAXTitleChangedNotification]

    /// What asking for notifications gave: how many were added, the ones worth asking for
    /// again (the app did not answer: hung, still launching) and the last error.
    struct Registration {
        var added = 0
        var missing: [String] = []
        var error = AXError.success
    }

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

    /// Asks the app for its notifications (`names`, all of them by default): one round trip
    /// each, so it runs on the app's AX queue. Nothing added: the app is still launching (AX
    /// not ready yet), the caller tries again; some missing: the caller asks for those again.
    func register(_ names: [String] = appNotifications) -> Registration {
        add(names, to: element)
    }

    /// Main thread, once registered: the notifications arrive on the main run loop.
    func attach() {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// Asks for a window's notifications (`names`, all of them by default). On the app's AX
    /// queue: each waits for the app.
    func watch(_ window: AXUIElement, _ names: [String] = windowNotifications) -> Registration {
        add(names, to: window)
    }

    private func add(_ names: [String], to target: AXUIElement) -> Registration {
        var registration = Registration()
        for (index, name) in names.enumerated() {
            let result = AXObserverAddNotification(observer, target, name as CFString, refcon)
            switch result {
            case .success, .notificationAlreadyRegistered:
                registration.added += 1
            case .cannotComplete:
                // Not answering (hung, still launching): the others would each wait for the
                // timeout too. Asked for again later, with this one.
                registration.error = result
                registration.missing += names[index...]
                return registration
            default:
                // Not supported, or the element is gone: asking again changes nothing.
                registration.error = result
            }
        }
        return registration
    }

    func invalidate() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

/// Per-app AX facts worth not asking again, confined to the app's serial AX queue.
final class AXAppState {
    /// Whether the app has AXEnhancedUserInterface on; nil until read (and after a failed move).
    var enhancedUI: Bool?
}

private let axCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    Unmanaged<WindowManager>.fromOpaque(refcon).takeUnretainedValue()
        .handle(notification as String, element: element)
}
