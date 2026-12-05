import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import HyperSpace

/// Parking the windows of hidden workspaces, and bringing back the ones no display shows.
@Suite struct ParkingTests {
    private let screens = [makeScreen(1, width: 1000, height: 800, menuBar: 25)]

    @Test func parkedAtCorner() {
        #expect(WindowManager.isParked(CGRect(x: 999, y: 799, width: 400, height: 300), on: screens))
    }

    @Test func insideScreenIsNotParked() {
        #expect(!WindowManager.isParked(CGRect(x: 100, y: 100, width: 400, height: 300), on: screens))
    }

    @Test func offEveryScreenIsParked() {
        #expect(WindowManager.isParked(CGRect(x: 3000, y: 100, width: 400, height: 300), on: screens))
    }

    @Test func halfOnScreenIsNotParked() {
        #expect(!WindowManager.isParked(CGRect(x: 800, y: 100, width: 400, height: 300), on: screens))
    }
}

@Suite struct ParkingCornerTests {
    typealias W = WindowManager
    let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let size = CGSize(width: 800, height: 600)

    @Test func bottomRightWhenNothingIsThere() {
        #expect(W.parkingPoint(size: size, on: main, others: []) == CGPoint(x: 1439, y: 899))
        // A display on the left does not see the bottom-right corner.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        #expect(W.parkingPoint(size: size, on: main, others: [left]) == CGPoint(x: 1439, y: 899))
    }

    @Test func bottomLeftWhenADisplayIsBeyondTheRightCorner() {
        // A taller display on the right: a window parked bottom-right would show in its strip.
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1200)
        #expect(W.parkingPoint(size: size, on: main, others: [right]) == CGPoint(x: -799, y: 899))
    }

    @Test func aFreeCornerOfAnotherDisplayWhenBothCornersAreCovered() {
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1200)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1200)
        // Bottom-right of the right display: no display is beyond it.
        #expect(W.parkingPoint(size: size, on: main, others: [right, left]) == CGPoint(x: 3359, y: 1199))
    }

    @Test func aParkedWindowIsOnTheDisplayOfItsSliver() {
        let screens = [makeScreen(1, width: 1440, height: 900), makeScreen(2, x: 1440, width: 1920, height: 1080)]
        // Parked bottom-left of the right display: its center is nearer the main one.
        let parked = CGRect(x: 1440 - 1000 + 1, y: 1079, width: 1000, height: 700)
        #expect(W.isParked(parked, on: screens))
        #expect(W.displayIndex(of: parked, screens) == 1)
        #expect(W.displayIndex(of: CGRect(x: 100, y: 100, width: 400, height: 300), screens) == 0)
    }
}

@Suite struct OutOfSightTests {
    typealias W = WindowManager
    let main = makeScreen(1, width: 1440, height: 900, menuBar: 25)

    @Test func aFrameNoDisplayShowsIsCentered() {
        // On a display to the right that is gone (or left out while it sleeps).
        let away = CGRect(x: 2000, y: 100, width: 600, height: 400)
        #expect(W.isOutOfSight(away, on: [main]))
        #expect(W.place(away, on: main, [main]) == main.centered(away.size))
        // In view, or parked with a point in view: kept.
        let here = CGRect(x: 100, y: 100, width: 600, height: 400)
        #expect(!W.isOutOfSight(here, on: [main]))
        #expect(W.place(here, on: main, [main]) == here)
        #expect(!W.isOutOfSight(CGRect(x: 1439, y: 899, width: 600, height: 400), on: [main]))
    }

    @Test func parkedOnAnotherDisplaysCornerWhenBothOwnCornersShow() {
        // A wider display below: both bottom corners of the one above lie over it.
        let top = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let below = CGRect(x: -500, y: 900, width: 2560, height: 1440)
        let size = CGSize(width: 800, height: 600)
        #expect(W.parkingPoint(size: size, on: top, others: [below]) == CGPoint(x: 2059, y: 2339))
    }
}
