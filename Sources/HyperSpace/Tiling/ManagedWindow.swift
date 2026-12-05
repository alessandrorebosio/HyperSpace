import AppKit
import os

final class ManagedWindow {
    let id: CGWindowID
    let element: AXUIElement
    let pid: pid_t
    let bundleID: String?
    /// The app, for log lines.
    var appLabel: String { bundleID ?? "?" }
    var isFloating = false
    /// A dialog (or dialog-like window: no zoom, no full screen): always floats unless toggled by hand.
    var isDialog = false
    /// The window a dialog belongs to: it shares its workspace and comes to the front with it.
    var parent: CGWindowID?
    /// A floating window just opened: centered on its display the first time a retile finds
    /// it on screen (see `WindowManager.retile`).
    var centersWhenShown = false
    /// Set once the user toggles floating by hand; config reloads then leave it alone.
    var userOverride = false
    var workspace = 0
    /// Where the window was before its workspace was hidden.
    var hiddenFrame: CGRect?
    /// Counts the moves we ask of the window (`setFrame`, parking). Read from the app's AX
    /// queue: a write that follows up on one move (the scratchpad refit) is skipped once
    /// another move was asked meanwhile.
    let moves = OSAllocatedUnfairLock(initialState: 0)
    /// Share of the split it is in (stack or columns), changed by resizing.
    var weight: CGFloat = 1
    /// When we last moved it: the moves this causes are ours, not the user's.
    var movedByUs = Date.distantPast
    /// Moved by us a moment ago (`WindowManager.Delay.ownMoveSettle`): a move it reports now is ours.
    var movedByUsRecently: Bool { Date().timeIntervalSince(movedByUs) <= WindowManager.Delay.ownMoveSettle }
    /// The tile on another display it was last sent to with a look again a moment later (see
    /// `WindowManager.setFrame`): not looked at again for that same tile until it got there, so
    /// a window that cannot go (its app hung, a minimum size keeping it on the other display)
    /// is not retiled for ever.
    var crossDisplayTarget: CGRect?
    /// Out of the tiling and the workspaces: shown centered above the others on demand.
    var scratchpad = false
    /// A scratchpad window on screen (a workspace switch hides it).
    var scratchpadShown = false
    /// The display a shown scratchpad window was put on: its dialogs come back there, while
    /// the move taking it there (from its parking corner, maybe on another display) is on its way.
    var scratchpadDisplay: CGDirectDisplayID?
    /// When it last had the focus: tells which window of its app you work in.
    var focusedAt = Date.distantPast
    /// The title as last read (when found, then on every title change notification), so the
    /// menu and the floating rules need no AX round trip on the main thread.
    var title: String?

    /// A move we are about to ask of it (`setFrame`, parking): the moves it reports next are
    /// ours, and a follow-up of an earlier move (see `moves`) is dropped.
    func noteOwnMove() {
        movedByUs = Date()
        moves.withLock { $0 += 1 }
    }

    init(id: CGWindowID, element: AXUIElement, pid: pid_t, bundleID: String?) {
        self.id = id
        self.element = element
        self.pid = pid
        self.bundleID = bundleID
    }
}
