import AppKit
import IOKit

/// Calls `onChange` on the main thread when an IOKit service of a class appears or goes away (a
/// keyboard or a trackpad connected over USB or Bluetooth, reconnected or unplugged) and when the
/// Mac wakes. Nothing is polled: IOKit match notifications. Watching stops when the watcher is
/// released.
final class DeviceWatcher {
    private let onChange: () -> Void
    private var notifyPort: IONotificationPortRef?
    /// The services that appeared, and those that went away: a list of connected devices
    /// (the keyboards Settings offers) must lose one that is unplugged.
    private var iterators: [io_iterator_t] = []
    private var wakeObserver: NSObjectProtocol?

    init(matching serviceClass: String, onChange: @escaping () -> Void) {
        self.onChange = onChange
        if let port = IONotificationPortCreate(kIOMainPortDefault) {
            notifyPort = port
            IONotificationPortSetDispatchQueue(port, .main)
            for (notification, change) in [(kIOFirstMatchNotification, "connected"), (kIOTerminatedNotification, "unplugged")] {
                var iterator: io_iterator_t = 0
                let result = IOServiceAddMatchingNotification(
                    port, notification, IOServiceMatching(serviceClass),
                    { refcon, iterator in
                        DeviceWatcher.drain(iterator)
                        guard let refcon else { return }
                        Unmanaged<DeviceWatcher>.fromOpaque(refcon).takeUnretainedValue().onChange()
                    },
                    Unmanaged.passUnretained(self).toOpaque(), &iterator
                )
                // A notification only arms once its iterator has been drained.
                if result == KERN_SUCCESS {
                    Self.drain(iterator)
                    iterators.append(iterator)
                } else {
                    log.error("device watcher: \(serviceClass, privacy: .public) devices \(change, privacy: .public) later go unnoticed (IOKit error \(result))")
                }
            }
        } else {
            log.error("device watcher: no IOKit notification port; devices connected or unplugged later go unnoticed")
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onChange() }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        if let notifyPort { IONotificationPortDestroy(notifyPort) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }
}
