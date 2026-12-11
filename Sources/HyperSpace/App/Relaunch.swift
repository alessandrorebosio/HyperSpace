import AppKit

/// *Restart HyperSpace*: quits as the menu's Quit does (keyboards, DPI buttons and parked
/// windows put back), then opens the bundle again once this process is gone. A shell left
/// behind waits for the exit: `open` on a copy still running would only bring it forward.
enum Relaunch {
    static func now() {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", script, "relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do {
            try waiter.run()
        } catch {
            log.error("restart: cannot start the relaunch (\(error.localizedDescription, privacy: .public)); not quitting")
            NSSound.beep()
            return
        }
        NSApp.terminate(nil)
    }

    /// `$1` the pid to wait for, `$2` the bundle; gives up after 30 s rather than opening a
    /// second copy next to one that never quit.
    static let script = """
    i=0
    while kill -0 "$1" 2>/dev/null; do
      i=$((i+1)); [ "$i" -gt 150 ] && exit 1
      sleep 0.2
    done
    exec /usr/bin/open "$2"
    """
}
