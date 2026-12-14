import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import HyperSpace

/// How a window is read, placed when it floats, and focused by a click.
/// Which new windows open in the middle of their display.
@Suite struct CenteredFloatingTests {
    @Test func onlyFloatingWindowsJustOpenedAreCentered() {
        #expect(WindowManager.centersNewWindow(floating: true, scratchpad: false, restored: false, atStart: false))
        #expect(!WindowManager.centersNewWindow(floating: false, scratchpad: false, restored: false, atStart: false))
        // A scratchpad window is placed by the scratchpad; a restored or found-at-start one keeps its place.
        #expect(!WindowManager.centersNewWindow(floating: true, scratchpad: true, restored: false, atStart: false))
        #expect(!WindowManager.centersNewWindow(floating: true, scratchpad: false, restored: true, atStart: false))
        #expect(!WindowManager.centersNewWindow(floating: true, scratchpad: false, restored: false, atStart: true))
    }
}

/// Which accessibility elements the window manager never tiles.
@Suite struct WindowProbeTests {
    @Test func elementsNeverManagedAreToldFromWindowsNotMovableNow() {
        func probe(_ role: String?, _ subrole: String?, _ kind: AX.WindowProbe.Kind) -> AX.WindowProbe {
            AX.WindowProbe(element: AXUIElementCreateSystemWide(), id: 1, role: role, subrole: subrole, kind: kind,
                           dialogLike: false, title: nil, frame: nil, mainWindow: nil)
        }
        #expect(probe(kAXWindowRole, "AXSheet", .other).isNeverManaged)
        #expect(probe(kAXScrollAreaRole, nil, .other).isNeverManaged)
        // A standard window whose position cannot be set right now may be movable later.
        #expect(!probe(kAXWindowRole, kAXStandardWindowSubrole, .other).isNeverManaged)
        #expect(!probe(kAXWindowRole, kAXStandardWindowSubrole, .standard).isNeverManaged)
        #expect(!probe(kAXWindowRole, nil, .pending).isNeverManaged)
    }
}

/// What a click lands on, and which focus report right after it is an old one.
@Suite struct ClickFocusTests {
    let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let visible = CGRect(x: 0, y: 30, width: 1000, height: 700)

    @Test func clicksAreToldApartByWhatTheyLandOn() {
        let window = WindowList.Entry(id: 7, layer: 0, bounds: CGRect(x: 100, y: 100, width: 300, height: 300), owner: "Safari", pid: 42)
        let dock = WindowList.Entry(id: 8, layer: 20, bounds: CGRect(x: 0, y: 730, width: 1000, height: 70), owner: "Dock", pid: 50)
        let overlay = WindowList.Entry(id: 9, layer: 25, bounds: frame, owner: "Tint", pid: 60)
        let windows = [overlay, window, dock]
        #expect(WindowManager.clickTarget(at: CGPoint(x: 200, y: 200), frame: frame, visible: visible, windows: windows)
            == .window(pid: 42, id: 7))
        // A transparent overlay over the whole display is not what was clicked: the desktop is.
        #expect(WindowManager.clickTarget(at: CGPoint(x: 600, y: 400), frame: frame, visible: visible, windows: windows) == .desktop)
        #expect(WindowManager.clickTarget(at: CGPoint(x: 600, y: 760), frame: frame, visible: visible, windows: windows) == .other)
        // The menu bar is outside the visible area.
        #expect(WindowManager.clickTarget(at: CGPoint(x: 600, y: 10), frame: frame, visible: visible, windows: []) == .other)
    }

    @Test func anotherHiddenWindowOfTheAppClickedIsAnOldFocus() {
        let now = Date()
        let click = UserClick(at: now, pid: 42, window: 7)
        #expect(WindowManager.isStaleAfterClick(click, window: 8, pid: 42, workspaceShown: false, now: now.addingTimeInterval(0.2)))
        // The window clicked, a window in view, another app's (a link opened in the browser), or later: followed.
        #expect(!WindowManager.isStaleAfterClick(click, window: 7, pid: 42, workspaceShown: false, now: now))
        #expect(!WindowManager.isStaleAfterClick(click, window: 8, pid: 42, workspaceShown: true, now: now))
        #expect(!WindowManager.isStaleAfterClick(click, window: 8, pid: 43, workspaceShown: false, now: now))
        #expect(!WindowManager.isStaleAfterClick(click, window: 8, pid: 42, workspaceShown: false, now: now.addingTimeInterval(2)))
        #expect(!WindowManager.isStaleAfterClick(nil, window: 8, pid: 42, workspaceShown: false, now: now))
        // A click on the desktop: any hidden Finder window reported is an old focus.
        let desktop = UserClick(at: now, pid: 42, window: nil)
        #expect(WindowManager.isStaleAfterClick(desktop, window: 8, pid: 42, workspaceShown: false, now: now))
    }
}
