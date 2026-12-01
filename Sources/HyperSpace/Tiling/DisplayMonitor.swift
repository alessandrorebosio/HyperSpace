import CoreGraphics
import Foundation

/// Notices displays that are still connected but show nothing: asleep (standby) or switched
/// to another input, which macOS keeps listing. After `grace` of that, the display counts as
/// unplugged (`ScreenInfo.current(leavingOut:)` leaves it out): its workspaces move to the
/// displays that are left, and come back as soon as it wakes. Polls every few seconds while
/// tiling runs and two or more displays are connected; with a single one nothing could be
/// left out, so it does not poll at all until `displaysChanged` sees another. It never takes
/// away every display (the whole Mac asleep is not a display gone).
final class DisplayMonitor {
    /// Displays left out of the layout. Main thread only.
    private(set) var absent: Set<CGDirectDisplayID> = []

    static let grace: TimeInterval = 60
    static let interval: TimeInterval = 5

    /// Called when a display is left out or comes back.
    var onChange: (() -> Void)?

    private var running = false
    private var timer: Timer?
    /// Since when each display has shown nothing.
    private var darkSince: [CGDirectDisplayID: Date] = [:]

    func start() {
        running = true
        displaysChanged()
    }

    func stop() {
        running = false
        stopPolling()
        if !absent.isEmpty {
            absent.removeAll()
            onChange?()
        }
    }

    /// A display was connected or disconnected (the screen parameters changed): polls only
    /// while there is more than one. The caller rereads the displays itself, so `onChange`
    /// is not called here.
    func displaysChanged() {
        guard running else { return }
        if Self.needsPolling(displays: Self.onlineDisplays().count) {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.poll() }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            stopPolling()
            absent.removeAll()
        }
    }

    /// With one display (or one plus its mirrors) there is nothing another could take over.
    static func needsPolling(displays: Int) -> Bool { displays >= 2 }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
        darkSince.removeAll()
    }

    private func poll(now: Date = Date()) {
        let displays = Self.onlineDisplays()
        let dark = Set(displays.filter(Self.showsNothing))
        darkSince = Self.darkTimes(previous: darkSince, dark: dark, displays: displays, now: now)
        let absent = Self.absentDisplays(previous: absent, displays: displays, darkSince: darkSince, now: now)
        guard absent != self.absent else { return }
        log.info("displays left out: \(absent.sorted(), privacy: .public)")
        self.absent = absent
        onChange?()
    }

    /// Since when each of the `dark` displays counts as dark: since it was first seen so, but
    /// from `now` while every display is dark (the Mac asleep, the lid closed). That time is
    /// not a display gone: one that wakes a moment after the others gets its whole grace.
    static func darkTimes(previous: [CGDirectDisplayID: Date], dark: Set<CGDirectDisplayID>,
                          displays: [CGDirectDisplayID], now: Date) -> [CGDirectDisplayID: Date] {
        let allDark = !displays.isEmpty && dark.count == displays.count
        return Dictionary(uniqueKeysWithValues: dark.map { ($0, allDark ? now : previous[$0] ?? now) })
    }

    /// The displays to leave out, given those left out so far (`previous`) and since when each
    /// dark display (asleep or inactive) of `displays` has been dark (`darkSince`):
    /// - a display awake again is back at once;
    /// - one dark for `grace` is left out, unless every display is dark (the Mac itself
    ///   sleeps: nothing is to move anywhere), which leaves the choice as it was.
    static func absentDisplays(previous: Set<CGDirectDisplayID>, displays: [CGDirectDisplayID],
                               darkSince: [CGDirectDisplayID: Date], now: Date,
                               grace: TimeInterval = grace) -> Set<CGDirectDisplayID> {
        let dark = Set(displays.filter { darkSince[$0] != nil })
        var absent = previous.intersection(dark)
        if dark.count < displays.count {
            absent.formUnion(dark.filter { id in darkSince[id].map { now.timeIntervalSince($0) >= grace } ?? false })
        }
        return absent
    }

    private static func showsNothing(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayIsAsleep(id) != 0 || CGDisplayIsActive(id) == 0
    }

    private static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 1 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        // Mirrored displays show the same picture as their main one.
        return Array(ids.prefix(Int(count))).filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
    }
}
