import AppKit
import XCTest
@testable import Doornamer

final class MissionLabelTests: XCTestCase {
    typealias Rows = MissionLabelSession.Rows
    private var row: Rows { [1: [CGRect(x: 40, y: 18, width: 160, height: 90)]] }
    private var session = MissionLabelSession()

    @discardableResult
    private func read(_ rows: Rows, at time: Double, surface: Bool? = true,
                      generation: UInt64? = nil, age: Double = 0.002) -> Rows? {
        let ticket = generation ?? session.generation
        return session.sample(rows, surface: surface, generation: ticket, started: time - age, time: time)
    }
    private func open() {
        session.enter(at: 0)
        XCTAssertEqual(read(row, at: 0), row)
        XCTAssertEqual(read(row, at: 0.18), row)
    }

    @MainActor func testLabelPanelCanJoinOtherDesktopsWithoutShowingOrSwitching() throws {
        let system = MacSpaces()
        let spaces = system.snapshot()
        let groups = Dictionary(grouping: spaces, by: \.display)
        guard let group = groups.values.first(where: { $0.compactMap(\.number).count >= 2 }),
              let screen = NSScreen.forSpace(group[0]) else {
            throw XCTSkip("Requires two desktops on one display.")
        }
        let rect = CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 72, height: 21)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        // Start without automatic all-Spaces membership, as on an affected desktop.
        panel.collectionBehavior = [.stationary, .fullScreenAuxiliary, .ignoresCycle]
        let window = try XCTUnwrap(UInt32(exactly: panel.windowNumber))
        let target = Set(group.map(\.id))
        let original = Set(system.spaces(of: window))
        XCTAssertFalse(target.isSubset(of: original))
        for _ in 0..<2 {
            system.joinSpaces(group.map(\.id), for: panel)
            XCTAssertEqual(Set(system.spaces(of: window)), original.union(target))
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testPlainSelectionCommitsOnReleaseForDesktopAndWindow() {
        let tile = CGRect(x: -500, y: -600, width: 160, height: 90)
        let window = CGRect(x: -480, y: -420, width: 320, height: 220)
        for point in [CGPoint(x: tile.midX, y: tile.midY), CGPoint(x: window.midX, y: window.midY)] {
            var click = MissionSelectionClick()
            click.begin(at: point, desktops: [tile], windows: [window], modified: false)
            XCTAssertTrue(click.end(at: point, modified: false))
            XCTAssertFalse(click.end(at: point, modified: false))
        }
    }

    func testDragModifiersAndSpacesControlsDoNotCommitSelection() {
        let tile = CGRect(x: 40, y: 20, width: 160, height: 90)
        let center = CGPoint(x: tile.midX, y: tile.midY)
        var click = MissionSelectionClick()
        for point in [CGPoint(x: 42, y: 22), CGPoint(x: 290, y: 45)] {
            click.begin(at: point, desktops: [tile], windows: [], modified: false)
            XCTAssertFalse(click.end(at: point, modified: false))
        }
        click.begin(at: center, desktops: [tile], windows: [], modified: true)
        XCTAssertFalse(click.end(at: center, modified: false))
        click.begin(at: center, desktops: [tile], windows: [], modified: false)
        XCTAssertFalse(click.end(at: center, modified: true))
        click.begin(at: center, desktops: [tile], windows: [], modified: false)
        click.moved(to: CGPoint(x: center.x + 30, y: center.y))
        XCTAssertFalse(click.end(at: center, modified: false))
    }

    func testCompletedClickHidesBeforeDockExitAndCannotRepaintFromLateReads() {
        open()
        let old = session.generation
        session.selectionClicked(at: 1)
        XCTAssertFalse(session.open)
        XCTAssertNil(read(row, at: 1.01, generation: old))
        XCTAssertEqual(read(row, at: 1.02), [:])
        session.exit(at: 1.2)
        XCTAssertEqual(read(row, at: 2.1), [:])
        XCTAssertEqual(read([:], at: 2.2, surface: false), [:])
        XCTAssertEqual(read(row, at: 2.3), row)
    }

    func testClickThatExpandsAGroupRecoversOnlyFromFreshNativeLayout() {
        open()
        session.selectionClicked(at: 1)
        XCTAssertEqual(read(row, at: 1.2), [:])
        XCTAssertEqual(read(row, at: 1.8, age: 0.4), [:])
        XCTAssertEqual(read(row, at: 1.85), row)
    }

    func testFirstConfirmedGeometryIsReadyWithoutATimer() {
        XCTAssertEqual(read(row, at: 0, age: 0.012), row)
    }

    func testOpenNotificationKeepsPollingThroughAnInitiallyEmptyLayout() {
        session.enter(at: 0)
        XCTAssertEqual(read([:], at: 0.01, surface: false), [:])
        XCTAssertTrue(session.open)
        XCTAssertEqual(read([:], at: 0.05, surface: true), [:])
        XCTAssertTrue(session.open)
        XCTAssertEqual(read(row, at: 0.08), row)
    }

    func testSwitchKeepsVisibleRowsThroughAnInFlightRead() {
        open()
        let old = session.generation
        session.layoutChanged()
        XCTAssertNil(read(row, at: 0.21, generation: old))
        XCTAssertEqual(session.whileWaiting(surface: true, time: 0.22), row)
        XCTAssertEqual(read([:], at: 0.23), row)
        XCTAssertEqual(read(row, at: 0.25), row)
        session.exit(at: 0.26)
        XCTAssertEqual(read(row, at: 0.3), [:])
    }

    func testEntrancePausesAndExpansionRevealOnlyOnce() {
        // An initial plateau, then two stages of thumbnail expansion.
        let offsets: [(Double, CGFloat)] = [(0, 0), (0.09, 0), (0.12, 7), (0.21, 7),
                                            (0.24, 20), (0.34, 20), (0.51, 20),
                                            (0.55, 24), (0.58, 31), (0.65, 31), (0.91, 31)]
        var appearances = 0
        var shown = false
        for (time, offset) in offsets {
            let tile = CGRect(x: 40, y: 18 + offset, width: 160, height: 90)
            let result = read([1: [tile]], at: time)
            let visible = result?[1] != nil
            if visible && !shown { appearances += 1 }
            if visible { XCTAssertEqual(result?[1], [tile]) }
            shown = visible
        }
        XCTAssertTrue(shown)
        XCTAssertEqual(appearances, 1)
    }

    func testOneUnavailableReadOnAnOpenSurfaceDoesNotBlink() {
        _ = read(row, at: 0)
        XCTAssertEqual(read(row, at: 0.30), row)
        XCTAssertEqual(read([:], at: 0.34), row)
        XCTAssertEqual(read(row, at: 0.39), row)
        XCTAssertEqual(read([:], at: 1.2), [:])
    }

    func testWatchdogHoldsPositionDuringRecorded268msRead() {
        open()
        XCTAssertEqual(read(row, at: 0.42), row)
        XCTAssertEqual(session.whileWaiting(surface: true, time: 0.64), row)
        let moved: Rows = [1: [CGRect(x: 60, y: 18, width: 160, height: 90)]]
        XCTAssertEqual(read(moved, at: 0.69, age: 0.268), row)
        XCTAssertEqual(read(moved, at: 0.72), moved)
        let old = session.generation
        XCTAssertEqual(session.whileWaiting(surface: false, time: 0.94), [:])
        XCTAssertNil(read(moved, at: 0.95, generation: old))
    }

    func testMissingTilesExpirePerDisplayWithoutRenewingOnEachWatchdog() {
        let upper: Rows = [2: [CGRect(x: 20, y: -200, width: 80, height: 50)]]
        let both = row.merging(upper) { first, _ in first }
        XCTAssertEqual(read(both, at: 0), both)
        XCTAssertEqual(read(both, at: 0.18), both)
        XCTAssertEqual(read(upper, at: 0.36), both)
        XCTAssertEqual(session.whileWaiting(surface: true, time: 0.58), both)
        let partial: Rows = [1: [nil], 2: upper[2]!]
        XCTAssertEqual(read(partial, at: 0.7), both)
        XCTAssertEqual(session.nextSurfaceCheck(at: 0.85), 0.08, accuracy: 0.0001)
        XCTAssertEqual(session.whileWaiting(surface: true, time: 0.94), upper)
        XCTAssertEqual(session.whileWaiting(surface: true, time: 1.46), [:])
    }

    func testExitWinsOverAnInFlightReadAndLingeringAXRows() {
        open()
        let ticket = session.generation
        session.exit(at: 0.19)
        XCTAssertNil(read(row, at: 0.20, generation: ticket))
        XCTAssertEqual(read(row, at: 0.25), [:])
        XCTAssertEqual(read(row, at: 0.8), [:])
        XCTAssertFalse(session.open)
        XCTAssertEqual(read([:], at: 1, surface: false), [:])
        XCTAssertFalse(session.tracking)
        XCTAssertEqual(read(row, at: 2), row)
        XCTAssertEqual(read(row, at: 2.20), row)
    }

    func testOneEmptyAXReadDuringExitDoesNotReopenOldRows() {
        open()
        session.exit(at: 1)
        XCTAssertEqual(read([:], at: 1.05), [:])
        XCTAssertEqual(read(row, at: 1.1), [:])
        XCTAssertEqual(read(row, at: 1.31), [:])
        XCTAssertEqual(read(row, at: 1.9), [:])
        XCTAssertFalse(session.open)
    }

    func testExitDoesNotReshowWhenTheDockRebuildsItsRowDuringDismissal() {
        open()
        session.exit(at: 0.2)
        XCTAssertEqual(read([:], at: 0.7), [:])
        XCTAssertEqual(read(row, at: 0.73), [:])
        XCTAssertEqual(read([:], at: 0.8, surface: false), [:])
        XCTAssertEqual(read(row, at: 0.9, surface: false), [:])
        XCTAssertEqual(read(row, at: 1.2), row)
    }

    func testEarlyOpenWithoutRowsEventuallyReturnsToIdle() {
        session.enter(at: 1)
        XCTAssertEqual(read([:], at: 1.04, surface: nil), [:])
        XCTAssertTrue(session.tracking)
        XCTAssertEqual(read([:], at: 1.6, surface: false), [:])
        XCTAssertFalse(session.tracking)
    }

    func testImmediateReentryDoesNotAcceptPriorVisit() {
        open()
        let old = session.generation
        session.exit(at: 0.19)
        session.enter(at: 1)
        XCTAssertNil(read(row, at: 1, generation: old))
        XCTAssertEqual(read(row, at: 1.01), row)
        XCTAssertEqual(read(row, at: 1.22), row)
    }

    func testWindowServerExitWhileAccessibilityStillListsTheRow() {
        open()
        XCTAssertEqual(read(row, at: 0.20, surface: false), [:])
        XCTAssertEqual(read(row, at: 0.3, surface: false), [:])
        // The new compositor surface distinguishes a rapid reopen even without an AX notification.
        XCTAssertEqual(read(row, at: 0.35), row)
        XCTAssertEqual(read(row, at: 0.54), row)
    }

    func testUnsupportedWindowLayerDoesNotDisableLabelsOrReviveAnExitedVisit() {
        XCTAssertEqual(read(row, at: 0, surface: false), [:])
        XCTAssertEqual(read(row, at: 0.18, surface: false), row)
        session.exit(at: 0.19)
        XCTAssertEqual(read(row, at: 1, surface: false), [:])
        session.enter(at: 1.1)
        XCTAssertEqual(read(row, at: 1.1, surface: nil), [:])
        XCTAssertEqual(read(row, at: 1.28, surface: nil), row)
    }

    func testMultipleInputsDoNotHideAnOpenRow() {
        open()
        let old = session.generation
        session.layoutChanged()
        XCTAssertNil(read(row, at: 1.01, generation: old))
        XCTAssertEqual(read(row, at: 1.02), row)
        session.layoutChanged()
        XCTAssertEqual(read(row, at: 1.18), row)
        XCTAssertEqual(read(row, at: 1.41), row)
    }

    func testMovingOnlyOneDisplayKeepsTheOtherRowInPlace() {
        let top = CGRect(x: -140, y: -990, width: 90, height: 54)
        var both = row; both[2] = [top]
        XCTAssertEqual(read(both, at: 0), both)
        XCTAssertEqual(read(both, at: 0.18), both)
        for i in 1...5 {
            both[2] = [top.offsetBy(dx: 0, dy: CGFloat(i * 7))]
            XCTAssertEqual(read(both, at: 0.18 + Double(i) * 0.035), both)
        }
        XCTAssertEqual(read(both, at: 0.40), both)
    }

    func testSubpixelJitterDoesNotMoveAnAlreadyVisiblePanel() {
        open()
        let rect = CGRect(x: 40.4, y: 17.9, width: 160, height: 90)
        XCTAssertEqual(read([1: [rect]], at: 0.2), row)
    }

    func testSlowSampleCannotPaintAnOldCoordinate() {
        open()
        XCTAssertEqual(read(row, at: 1, age: 0.5), [:])
        XCTAssertEqual(read(row, at: 1.02), row)
        XCTAssertEqual(read(row, at: 1.22), row)
    }
}
