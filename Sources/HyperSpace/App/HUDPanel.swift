import AppKit
import SwiftUI

/// A panel floating over everything on the display under the pointer, showing a SwiftUI
/// view: the workspace overview and the DPI indicator. It never takes the focus or the clicks.
/// Made the first time it is shown.
final class HUDPanel<Content: View> {
    private var panel: NSPanel?
    private var hosting: NSHostingView<Content>?
    /// Counts the shows: a fade out ends with the panel ordered out only if no show came since.
    private var shown = 0
    /// Whether it should be on screen (shown, not hidden since).
    private(set) var wanted = false

    var isVisible: Bool { panel?.isVisible == true }

    /// The visible area of the display under the pointer (AppKit coordinates).
    static func screenArea() -> NSRect? {
        let mouse = NSEvent.mouseLocation
        return (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame
    }

    /// Sets what it shows (each assignment makes the hosting view update the whole tree);
    /// returns the size it wants.
    @discardableResult
    func update(_ view: Content) -> NSSize {
        if let hosting {
            hosting.rootView = view
            return hosting.fittingSize
        }
        let hosting = NSHostingView(rootView: view)
        makePanel().contentView = hosting
        self.hosting = hosting
        return hosting.fittingSize
    }

    func setFrame(_ frame: NSRect) {
        panel?.setFrame(frame, display: true)
    }

    /// Fades in over `duration`, or appears at once with 0. Also brings back a panel still
    /// fading out (its fade is replaced, and its end no longer orders it out).
    func show(fadeIn duration: TimeInterval) {
        guard let panel else { return }
        wanted = true
        shown += 1
        if !panel.isVisible {
            panel.alphaValue = duration > 0 ? 0 : 1
            panel.orderFrontRegardless()
            if duration == 0 { return }
        }
        // A fade out in progress is only replaced by another animation of the alpha.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = max(duration, 0.05)
            panel.animator().alphaValue = 1
        }
    }

    func hide(fadeOut duration: TimeInterval) {
        wanted = false
        guard let panel, panel.isVisible else { return }
        let generation = shown
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Shown again meanwhile: stays.
            guard let self, shown == generation else { return }
            panel.orderOut(nil)
        })
    }

    private func makePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.panel = panel
        return panel
    }
}
