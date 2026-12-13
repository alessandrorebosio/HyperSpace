import SwiftUI

/// Where the page is scrolled to, as its title bar needs it. The hero tells its place, the bar
/// alone observes this: scrolling redraws neither the page nor the window.
final class PageScroll: ObservableObject {
    /// Something of the page is under the title bar: it needs its background.
    @Published private(set) var isUnderBar = false
    /// The hero's title went under it: the bar shows the page's name instead.
    @Published private(set) var hidesHero = false

    /// Where the hero's content starts, in the window: a wide window insets the cards.
    @Published private(set) var leading: CGFloat = 0

    /// The title bar's height, from the window's safe area.
    var barHeight: CGFloat = 0 {
        didSet { if barHeight != oldValue { update() } }
    }
    /// The hero's content, in the window's coordinates.
    private var hero: CGRect?

    func heroMoved(to frame: CGRect) {
        hero = frame
        update()
    }

    private func update() {
        guard let hero else { return }
        let state = Self.state(hero: hero, barHeight: barHeight)
        assignIfChanged(state.underBar, to: &isUnderBar)
        assignIfChanged(state.heroHidden, to: &hidesHero)
        assignIfChanged(hero.minX, to: &leading)
    }

    /// What the bar shows with the hero's content at `hero`: its card reaches `cardMargin` above
    /// it, and its title is in the upper half.
    static func state(hero: CGRect, barHeight: CGFloat) -> (underBar: Bool, heroHidden: Bool) {
        (hero.minY - cardMargin < barHeight, hero.midY < barHeight)
    }

    /// From the hero's content to the edge of its card.
    private static let cardMargin: CGFloat = 12
}

private struct PageScrollKey: EnvironmentKey {
    static let defaultValue: PageScroll? = nil
}

extension EnvironmentValues {
    /// The scroll of the page shown, for its hero to report to.
    var pageScroll: PageScroll? {
        get { self[PageScrollKey.self] }
        set { self[PageScrollKey.self] = newValue }
    }
}

/// On the hero: tells the title bar where it is while the page scrolls.
struct HeroTracker: ViewModifier {
    @Environment(\.pageScroll) private var scroll

    func body(content: Content) -> some View {
        content.background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            Color.clear
                .onAppear { scroll?.heroMoved(to: frame) }
                .onChange(of: frame) { scroll?.heroMoved(to: $0) }
        })
    }
}

/// The title bar over a page. With the page at its top it shows nothing, the hero saying where
/// you are; once the page scrolls under it, it gets the system's bar material and, with the
/// hero gone, the page's icon and name. Clicks go through to the window's own title bar.
struct PageBar: View {
    @ObservedObject var scroll: PageScroll
    let page: SettingsNavigation.Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.safeAreaInsets.top
            HStack(spacing: Metrics.ruleSpacing) {
                PageIcon(symbol: page.symbol, color: page.color)
                Text(page.title).font(.headline)
                Spacer(minLength: 0)
            }
            .opacity(scroll.hidesHero ? 1 : 0)
            .offset(y: scroll.hidesHero || reduceMotion ? 0 : 6)
            // In line with what the cards hold.
            .padding(.leading, max(0, scroll.leading - proxy.frame(in: .global).minX))
            .frame(height: height)
            .background(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    Rectangle().fill(.bar)
                    Divider()
                }
                .opacity(scroll.isUnderBar ? 1 : 0)
            }
            .clipped()
            .ignoresSafeArea(edges: .top)
            .animation(.easeOut(duration: 0.18), value: scroll.hidesHero)
            .animation(.easeOut(duration: 0.12), value: scroll.isUnderBar)
            .onAppear { scroll.barHeight = height }
            .onChange(of: height) { scroll.barHeight = $0 }
        }
        .allowsHitTesting(false)
        // The window's title already says it.
        .accessibilityHidden(true)
    }
}
