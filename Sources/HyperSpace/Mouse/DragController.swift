import CoreGraphics
import Foundation
import os

enum DragMode {
    case move, resize
}

/// Bridges modifier+drag from the event tap thread to the window manager.
///
/// Drag events arrive at the mouse's report rate (up to 1000 Hz on gaming mice);
/// we keep only the latest position and schedule at most one main-thread update
/// at a time, so a slow app never builds up a backlog of AX calls.
final class DragController {
    private struct Pending {
        var point: CGPoint?
        var scheduled = false
        /// Counts the drags: a point waiting from one drag is never handed to the next.
        var drag = 0
    }

    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    private unowned let windowManager: WindowManager

    init(windowManager: WindowManager) {
        self.windowManager = windowManager
    }

    func begin(_ mode: DragMode, at point: CGPoint) {
        // A point of the last drag still waiting is dropped: it is not this drag's.
        pending.withLockUnchecked { state in
            state.drag += 1
            state.point = nil
        }
        DispatchQueue.main.async { [self] in windowManager.beginDrag(mode, at: point) }
    }

    func update(_ point: CGPoint) {
        let drag = pending.withLockUnchecked { state -> Int? in
            state.point = point
            guard !state.scheduled else { return nil }
            state.scheduled = true
            return state.drag
        }
        guard let drag else { return }
        DispatchQueue.main.async { [self] in deliver(drag) }
    }

    /// Main thread: hands the latest point to the window manager, if it belongs to the drag
    /// `drag` was scheduled for. One of a drag begun meanwhile waits until that drag's begin
    /// (queued after this) has run.
    private func deliver(_ drag: Int) {
        let (latest, later) = pending.withLockUnchecked { state -> (CGPoint?, Int?) in
            guard state.drag == drag else { return (nil, state.drag) }
            state.scheduled = false
            defer { state.point = nil }
            return (state.point, nil)
        }
        if let later {
            DispatchQueue.main.async { [self] in deliver(later) }
        } else if let latest {
            windowManager.updateDrag(to: latest)
        }
    }

    func end(_ point: CGPoint) {
        DispatchQueue.main.async { [self] in windowManager.endDrag(at: point) }
    }

    /// The drag ends at the pointer: its mouse-up will never be seen.
    func cancel() {
        DispatchQueue.main.async { [self] in windowManager.endDrag(at: Pointer.location) }
    }
}
