import AppKit
import SwiftUI

/// A small panel in the middle of the display under the pointer, shown for a moment when a
/// `dpi` action switches the preset: the DPI and which preset it is. Never takes the focus
/// or the clicks.
final class DPIIndicator {
    private static let shownFor: TimeInterval = 1.0
    private var panel: NSPanel?
    private var hosting: NSHostingView<IndicatorView>?
    private var hideWork: DispatchWorkItem?

    func show(dpi: Int, index: Int, count: Int) {
        let view = IndicatorView(dpi: dpi, index: index, count: count)
        let panel = self.panel ?? makePanel()
        if let hosting {
            hosting.rootView = view
        } else {
            let hosting = NSHostingView(rootView: view)
            panel.contentView = hosting
            self.hosting = hosting
        }
        let mouse = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame, let hosting {
            let size = hosting.fittingSize
            panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + area.height * 0.2,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                                 completionHandler: { if panel.alphaValue == 0 { panel.orderOut(nil) } })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.shownFor, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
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

private struct IndicatorView: View {
    let dpi: Int
    let index: Int
    let count: Int

    var body: some View {
        VStack(spacing: 8) {
            Label("\(dpi) DPI", systemImage: "computermouse")
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { preset in
                    Circle()
                        .fill(preset == index ? Color.primary : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(dpi) DPI, preset \(index + 1) of \(count)")
    }
}
