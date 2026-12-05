import AppKit

/// The commands behind shortcuts: focus, swap, resize, float, accordion, layout, and moving the focus between displays.
extension WindowManager {
    // MARK: - Commands

    /// Windows in view, with their frames: those of the displayed workspaces and the shown
    /// scratchpad windows (parked ones never); `tiledOnly` keeps only the tiled ones.
    func visible(_ bounds: [CGWindowID: CGRect], tiledOnly: Bool = false) -> [(ManagedWindow, CGRect)] {
        let shown = Set(displayed.values)
        return windows.values.compactMap { window in
            guard window.hiddenFrame == nil, belongsOnScreen(window, shown: shown),
                  !tiledOnly || takesTile(window) else { return nil }
            return bounds[window.id].map { (window, $0) }
        }
    }

    func focus(_ direction: Direction) {
        scoped {
            guard running else { return }
            let bounds = currentBounds()
            // On an empty workspace holding the focus, the window left behind is not where you
            // are (`focused` is nil then): the move starts from the display.
            if let current = focused(), let origin = bounds[current.id] {
                // Accordion: left and right go through the stack in order (the windows overlap, so
                // their centers say little); past either end, on to the next display.
                if let next = stackNeighbor(of: current, direction, bounds) {
                    focus(next)
                    return
                }
                let candidates = visible(bounds).filter { $0.0.id != current.id }
                if let target = Layout.neighbor(of: origin, direction, among: candidates) {
                    focus(target)
                    return
                }
            }
            focusDisplay(direction)
        }
    }

    /// No window that way: the focus goes to the display there, empty or not.
    private func focusDisplay(_ direction: Direction) {
        focusDisplay { screens, current in screens.neighbor(of: current, direction) }
    }

    /// Focuses what the display `pick` chooses (among the displays, from the focused one's id) shows.
    private func focusDisplay(_ pick: ([ScreenInfo], CGDirectDisplayID) -> ScreenInfo?) {
        let screens = currentScreens()
        guard screens.count > 1, let current = focusedScreen(), let next = pick(screens, current.id) else { return }
        focusShownWorkspace(on: next)
    }

    /// Focuses what a display shows (its workspace's last focused window, else the display).
    private func focusShownWorkspace(on screen: ScreenInfo) {
        guard let workspace = displayed[screen.id] else { return notifyWorkspace() }
        focusWorkspace(workspace)
    }

    /// The previous or next tiled window of an accordion, for left and right; of a monocle
    /// too, whose windows cover each other just the same. Windows out of sight are passed over.
    private func stackNeighbor(of window: ManagedWindow, _ direction: Direction, _ bounds: [CGWindowID: CGRect]) -> ManagedWindow? {
        let kind = layout(of: window.workspace)
        guard direction == .left || direction == .right, takesTile(window),
              inAccordion(window, layout: kind) || kind == .monocle else { return nil }
        let tiled = tiledWindows(in: window.workspace, bounds: bounds)
        if kind == .columns {
            return columns[window.workspace]?
                .accordionNeighbor(of: window.id, direction == .right ? 1 : -1, among: Set(tiled.map(\.id)))
                .flatMap { windows[$0] }
        }
        guard let index = tiled.firstIndex(where: { $0 === window }) else { return nil }
        let next = index + (direction == .right ? 1 : -1)
        return tiled.indices.contains(next) ? tiled[next] : nil
    }

    /// Whether a tiled window is shown in an accordion: the accordion layout, a workspace
    /// stacked with `accordion`, or (columns) an accordion column.
    func inAccordion(_ window: ManagedWindow, layout kind: LayoutKind) -> Bool {
        switch kind {
        case .accordion: return true
        case .columns: return columns[window.workspace]?.isInAccordion(window.id) ?? false
        case .tall, .wide, .monocle: return accordionWorkspaces.contains(window.workspace)
        }
    }

    /// An accordion brings its focused window to the front, in the middle: `window`, on
    /// `display` (the one showing its workspace). True when it is in one (a retile shows it).
    func bringToAccordionFront(_ window: ManagedWindow, on display: CGDirectDisplayID) -> Bool {
        guard takesTile(window), inAccordion(window, layout: state(forDisplay: display).layout) else { return false }
        columns[window.workspace]?.setFront(window.id)
        return true
    }

    /// Stacks the focused window's workspace as an accordion, or unstacks it. In columns the
    /// windows become one accordion column: move a window left or right (`swap`) to take it
    /// out into a column of its own, up or down to reorder the stack. In tall, wide and monocle
    /// the whole workspace is stacked, and any move puts it back in its layout.
    func toggleAccordion() {
        scoped {
            let bounds = currentBounds()
            guard running, let window = focused(), isTiled(window, bounds: bounds) else { return }
            let workspace = window.workspace
            focusState.lastFocused[workspace] = window.id
            switch layout(of: workspace) {
            case .accordion:
                return
            case .columns:
                var layout = columns[workspace] ?? ColumnLayout()
                // Its windows out of sight (minimized, hidden) keep their place too.
                layout.sync(with: tileMembers(of: workspace).map(\.id))
                let on = layout.toggleAccordion(around: window.id)
                columns[workspace] = layout
                log.debug("accordion \(on ? "on" : "off", privacy: .public) in workspace \(workspace)")
            case .tall, .wide, .monocle:
                if accordionWorkspaces.remove(workspace) == nil { accordionWorkspaces.insert(workspace) }
            }
            retile()
            focus(window)
        }
    }

    /// The layout of the display showing a workspace.
    func layout(of workspace: Int) -> LayoutKind {
        state(forDisplay: display(showing: workspace)).layout
    }

    func swap(_ direction: Direction) {
        scoped {
            let bounds = currentBounds()
            guard running, let current = focused(), takesTile(current), let origin = bounds[current.id] else { return }
            if layout(of: current.workspace) == .columns, columns[current.workspace]?.locate(current.id) != nil {
                // Columns: stack, unstack and reorder (see ColumnLayout.move); new arrangement, even shares.
                // Among the windows on screen, as the retile lays them out.
                let shown = Set(tiledWindows(in: current.workspace, bounds: bounds).map(\.id))
                columns[current.workspace]?.move(current.id, direction, among: shown)
                current.weight = 1
                retile()
                return
            }
            if accordionWorkspaces.contains(current.workspace), layout(of: current.workspace) != .columns {
                // Stacked on top of tall, wide or monocle: a move puts the windows back in the layout.
                accordionWorkspaces.remove(current.workspace)
                retile()
                return
            }
            if let neighbor = stackNeighbor(of: current, direction, bounds) {
                exchange(current, neighbor)
                retile()
                return
            }
            let candidates = visible(bounds, tiledOnly: true).filter { $0.0.id != current.id }
            guard let target = Layout.neighbor(of: origin, direction, among: candidates) else { return }
            // Their order, column and workspace traded: the retile takes each to the other's
            // tile, across displays too.
            exchange(current, target)
            retile()
        }
    }

    func swapMaster() {
        scoped {
            let bounds = currentBounds()
            guard running, let current = focused(), isTiled(current, bounds: bounds),
                  let master = tiledWindows(in: current.workspace, bounds: bounds).first, master !== current else { return }
            swapOrder(current.id, master.id)
            retile()
        }
    }

    /// Two tiled windows trade places (`swap`, and a drag dropping one on the other): their
    /// place in the tiling order, their share of the split, their column slot and their
    /// workspace (with their dialogs), so either can cross to another display.
    func exchange(_ a: ManagedWindow, _ b: ManagedWindow) {
        swapOrder(a.id, b.id)
        Swift.swap(&a.weight, &b.weight)
        let (workspaceA, workspaceB) = (a.workspace, b.workspace)
        if workspaceA == workspaceB {
            columns[workspaceA]?.swap(a.id, b.id)
        } else {
            columns[workspaceA]?.replace(a.id, with: b.id)
            columns[workspaceB]?.replace(b.id, with: a.id)
            setWorkspace(workspaceB, of: a)
            setWorkspace(workspaceA, of: b)
        }
    }

    func swapOrder(_ a: CGWindowID, _ b: CGWindowID) {
        guard let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return }
        order.swapAt(i, j)
    }

    func setLayout(_ kind: LayoutKind) {
        updateActiveScreen { $0.layout = kind }
    }

    func adjustRatio(_ delta: CGFloat) {
        updateActiveScreen { $0.adjustRatio(by: delta) }
    }

    /// Grows or shrinks the focused window by `delta` points. Floating windows are
    /// resized directly; tiled ones move the master/stack split or change their share
    /// of the stack (or of the columns).
    func resizeFocused(width isWidth: Bool, by delta: CGFloat) {
        scoped {
            let bounds = currentBounds()
            guard running, let window = focused(), let frame = bounds[window.id] else { return }
            if window.isFloating {
                var resized = frame
                if isWidth {
                    resized.size.width = max(Self.minimumWindowSize.width, frame.width + delta)
                } else {
                    resized.size.height = max(Self.minimumWindowSize.height, frame.height + delta)
                }
                setFrame(window, resized, from: frame)
                return
            }
            guard let screen = currentScreens().screen(for: frame) else { return }
            let tiled = tiledWindows(in: window.workspace, bounds: bounds)
            guard let position = tiled.firstIndex(where: { $0 === window }), tiled.count > 1 else { return }
            let area = area(of: screen)
            var state = state(for: screen)
            // Stacked as an accordion over its layout: nothing to resize, as in an accordion.
            if state.layout != .columns, accordionWorkspaces.contains(window.workspace) { return }

            switch state.layout {
            case .tall, .wide:
                let splitIsHorizontal = state.layout == .tall
                if isWidth == splitIsHorizontal {
                    // Across the master/stack split: the master grows, a stack window grows by shrinking it.
                    let change = Self.ratioShare(of: delta, in: area, layout: state.layout, gap: config.gap)
                    state.adjustRatio(by: position == 0 ? change : -change)
                    setState(state, for: screen)
                } else {
                    // Along the stack; the master always spans the whole length.
                    guard position > 0, tiled.count > 2 else { return }
                    let stack = Array(tiled.dropFirst())
                    window.weight = Self.weight(at: position - 1, of: stack.map(\.weight), growingBy: delta,
                                                length: splitIsHorizontal ? area.height : area.width, gap: config.gap)
                }
            case .columns:
                // Sized among the windows on screen, as the retile lays them out.
                guard var layout = columns[window.workspace], let (c, _) = layout.locate(window.id) else { return }
                let shown = layout.restricted(to: Set(tiled.map(\.id)))
                guard let (shownColumn, row) = shown.locate(window.id) else { return }
                if isWidth {
                    let weights = shown.columns.map(\.weight)
                    guard weights.count > 1 else { return }
                    layout.setColumnWeight(c, Self.weight(at: shownColumn, of: weights, growingBy: delta, length: area.width, gap: config.gap))
                    columns[window.workspace] = layout
                } else {
                    let stack = shown.columns[shownColumn].windows.compactMap { windows[$0] }
                    guard stack.count > 1 else { return }
                    window.weight = Self.weight(at: row, of: stack.map(\.weight), growingBy: delta, length: area.height, gap: config.gap)
                }
            case .monocle, .accordion:
                return
            }
            retile()
        }
    }

    /// `points` along the master/stack split of `layout` (tall: the width, wide: the height),
    /// as the share of the ratio: `Layout.frames` sizes the master as that share of the length
    /// less the gap (when it fits), so `points` here are as many points there.
    static func ratioShare(of points: CGFloat, in area: CGRect, layout: LayoutKind, gap: CGFloat) -> CGFloat {
        let length = layout == .tall ? area.width : area.height
        let usable = length - Layout.fittingGap(gap, count: 2, length: length)
        return usable > 0 ? points / usable : 0
    }

    /// The new weight for item `index` so that it gains `delta` points along `length`,
    /// with the other items keeping their weights (and sharing the difference). The gaps are
    /// the ones `Layout.split` leaves (none when they do not fit), so the points are its points.
    static func weight(at index: Int, of weights: [CGFloat], growingBy delta: CGFloat, length: CGFloat, gap: CGFloat) -> CGFloat {
        let gap = Layout.fittingGap(gap, count: weights.count, length: length)
        let usable = length - gap * CGFloat(weights.count - 1)
        let total = weights.reduce(0, +)
        guard total > 0, usable > 0 else { return weights[index] }
        let others = total - weights[index]
        let minimum = min(minimumTileLength, usable / CGFloat(weights.count))
        let current = usable * weights[index] / total
        let target = min(usable - minimum * CGFloat(weights.count - 1), max(minimum, current + delta))
        guard others > 0, usable - target > 0 else { return weights[index] }
        return max(minimumWeight, target * others / (usable - target))
    }

    func toggleFloat() {
        scoped {
            guard running, let window = focused() else { return }
            window.isFloating.toggle()
            window.userOverride = true
            if window.isFloating { focus(window) }
            retile()
        }
    }

    /// Moves the focused workspace, windows and arrangement, to the next display, where it
    /// replaces the workspace shown there. That one stays intact, hidden, and keeps living on
    /// that display: it never comes over to the display left behind, so the two workspaces
    /// are not swapped. The display left behind goes back to the last of its own workspaces it
    /// showed, or to none.
    func moveWorkspaceToNextDisplay() {
        scoped {
            let screens = currentScreens()
            guard running, screens.count > 1, let source = focusedScreen(), let workspace = displayed[source.id],
                  let target = screens.next(after: source.id) else { return }
            // Pinned in the config: it stays on its display.
            if pinnedDisplay(of: workspace, screens) != nil {
                log.debug("workspace \(workspace) is pinned to display \(source.id): not moved")
                NSSound.beep()
                return
            }
            ignoreFocusChanges()
            if let window = focused(), window.workspace == workspace { focusState.lastFocused[workspace] = window.id }

            // The workspace it replaces stays on the target display, even if it was moved there
            // from the source display earlier (it would otherwise come back: a swap).
            let displaced = displayed[target.id]
            if let displaced, displaced != workspace, home(of: displaced, screens)?.id != target.id,
               pinnedDisplay(of: displaced, screens) == nil {
                homeOverride[displaced] = target.uuid
            }
            homeOverride[workspace] = target.uuid
            showWorkspace(workspace, on: target.id)
            let remaining = (0..<workspaceCount).filter {
                $0 != workspace && $0 != displaced && home(of: $0, screens)?.id == source.id
            }
            let back = Self.workspaceLeftBehind(remaining: remaining, shownBefore: shownBefore[source.id])
            showWorkspace(back, on: source.id)
            log.debug("move workspace \(workspace) from display \(source.id) to \(target.id); display \(source.id) now shows \(back ?? -1)")
            carryFloating(windows.values.filter { $0.workspace == workspace }, screens: screens)
            retile()
            focusWorkspace(workspace)
        }
    }

    /// What a display shows once its workspace moved away: the last of its own it showed, or
    /// its first, or nothing when no workspace lives there any more.
    static func workspaceLeftBehind(remaining: [Int], shownBefore: Int?) -> Int? {
        shownBefore.flatMap { remaining.contains($0) ? $0 : nil } ?? remaining.first
    }

    /// Focuses the workspace shown on the next display.
    func focusNextDisplay() {
        scoped {
            guard running else { return }
            focusDisplay { screens, current in screens.next(after: current) }
        }
    }
}
