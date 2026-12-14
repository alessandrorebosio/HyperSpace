import AppKit
import SwiftUI

/// A small panel in the middle of the display under the pointer, shown for a moment when a
/// `dpi` action switches the preset: the DPI and which preset it is. Never takes the focus
/// or the clicks.
final class DPIIndicator {
    private static let shownFor: TimeInterval = 1.0
    private let panel = HUDPanel<IndicatorView>()
    private var hideWork: DispatchWorkItem?

    func show(dpi: Int, index: Int, count: Int) {
        let size = panel.update(IndicatorView(dpi: dpi, index: index, count: count))
        if let area = HUDPanel<IndicatorView>.screenArea() {
            panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + area.height * 0.2,
                                  width: size.width, height: size.height))
        }
        // At once; shown again while fading out, it comes back and stays.
        panel.show(fadeIn: 0)
        hideWork?.cancel()
        let work = DispatchWorkItem { [panel] in panel.hide(fadeOut: 0.2) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.shownFor, execute: work)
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
