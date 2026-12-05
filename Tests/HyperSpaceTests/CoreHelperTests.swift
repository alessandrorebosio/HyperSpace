import Foundation
import Testing
@testable import HyperSpace

/// The pure parts of the event tap, the battery menu and the shell action.
@Suite struct ScrollDeltasTests {
    @Test func reversedFlipsEveryDeltaOnBothAxes() {
        let deltas = ScrollDeltas(lines: (3, -1), points: (30, -10), fixed: (2.5, -0.75))
        #expect(deltas.reversed == ScrollDeltas(lines: (-3, 1), points: (-30, 10), fixed: (-2.5, 0.75)))
        #expect(deltas.reversed.reversed == deltas)
    }

    @Test func noScrollStaysNone() {
        let none = ScrollDeltas(lines: (0, 0), points: (0, 0), fixed: (0, 0))
        #expect(none.reversed == none)
    }
}
