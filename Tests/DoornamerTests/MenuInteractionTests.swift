import AppKit
import XCTest
@testable import Doornamer

@MainActor final class MenuInteractionTests: XCTestCase {
    func testOutsideClickPreservesListControlsAndAnchorToggle() {
        let panel = CGRect(x: -600, y: 350, width: 360, height: 500)
        let home = CGRect(x: -460, y: 850, width: 74, height: 24)
        XCTAssertFalse(DeskListDismissal.isOutside(CGPoint(x: -390, y: 525), panel: panel, anchor: home))
        XCTAssertFalse(DeskListDismissal.isOutside(CGPoint(x: -450, y: 862), panel: panel, anchor: home))
        XCTAssertTrue(DeskListDismissal.isOutside(CGPoint(x: -700, y: 500), panel: panel, anchor: home))
        XCTAssertTrue(DeskListDismissal.isOutside(CGPoint(x: 900, y: 500), panel: panel, anchor: nil))
    }

    func testTopCenterIncludesExactEdgeOnEitherDisplay() {
        for screen in [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                       CGRect(x: -1080, y: -400, width: 1080, height: 1920)] {
            XCTAssertTrue(StripHover.isAtTrigger(CGPoint(x: screen.midX, y: screen.maxY), screen: screen))
            XCTAssertTrue(StripHover.isAtTrigger(CGPoint(x: screen.midX + 100, y: screen.maxY - 20), screen: screen))
            XCTAssertFalse(StripHover.isAtTrigger(CGPoint(x: screen.minX + 15, y: screen.maxY - 1), screen: screen))
            XCTAssertFalse(StripHover.isAtTrigger(CGPoint(x: screen.midX, y: screen.maxY - 30), screen: screen))
        }
    }

    func testTimeThresholdDoesNotDependOnPointerMotion() {
        var hover = StripHover()
        XCTAssertEqual(hover.step(trigger: 1, shownOn: nil, inside: false, now: 0, delay: 0.15), .none)
        XCTAssertEqual(hover.step(trigger: 1, shownOn: nil, inside: false, now: 0.13, delay: 0.15), .none)
        XCTAssertEqual(hover.step(trigger: 1, shownOn: nil, inside: false, now: 0.15, delay: 0.15), .show(1))
    }

    func testLeavingOrChangingDisplaysRestartsDwellAndZeroDelayIsImmediate() {
        var hover = StripHover()
        _ = hover.step(trigger: 1, shownOn: nil, inside: false, now: 0, delay: 0.15)
        _ = hover.step(trigger: nil, shownOn: nil, inside: false, now: 0.12, delay: 0.15)
        XCTAssertEqual(hover.step(trigger: 1, shownOn: nil, inside: false, now: 0.4, delay: 0.15), .none)
        XCTAssertEqual(hover.step(trigger: 2, shownOn: nil, inside: false, now: 0.5, delay: 0.15), .none)
        XCTAssertEqual(hover.step(trigger: 2, shownOn: nil, inside: false, now: 0.66, delay: 0.15), .show(2))
        XCTAssertEqual(hover.step(trigger: 1, shownOn: nil, inside: false, now: 1, delay: 0), .show(1))
    }

    func testPointerCanCrossGapAndStationaryOutsidePointerClosesStrip() {
        var hover = StripHover()
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let strip = CGRect(x: 480, y: 975, width: 960, height: 76)
        XCTAssertTrue(StripHover.keepsStripOpen(CGPoint(x: 960, y: 1054), strip: strip, screen: screen))
        XCTAssertTrue(StripHover.keepsStripOpen(CGPoint(x: 550, y: 990), strip: strip, screen: screen))
        XCTAssertFalse(StripHover.keepsStripOpen(CGPoint(x: 1700, y: 1070), strip: strip, screen: screen))
        _ = hover.step(trigger: nil, shownOn: 1, inside: false, now: 1, delay: 0)
        XCTAssertEqual(hover.step(trigger: nil, shownOn: 1, inside: true, now: 1.10, delay: 0), .none)
        XCTAssertEqual(hover.step(trigger: nil, shownOn: 1, inside: false, now: 1.3, delay: 0), .none)
        XCTAssertEqual(hover.step(trigger: nil, shownOn: 1, inside: false, now: 1.46, delay: 0), .hide)
    }
}
