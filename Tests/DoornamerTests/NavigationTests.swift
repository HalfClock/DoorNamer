import XCTest
@testable import Doornamer

@MainActor final class NavigationTests: XCTestCase {
    /// A second display and a dozen spaces, with no reference to WindowServer.
    private final class Session {
        var active: UInt64 = 1
        var keys: [Int] = []
        var fallbacks = 0
        var enabled: Set<Int> = []
        var ignoresEvents = false
        var spaces: [Space] {
            (1...12).map {
                Space(id: UInt64($0), key: "s\($0)", display: "A", slot: $0 - 1, number: $0,
                      current: UInt64($0) == active, ownerPID: nil)
            } + [Space(id: 13, key: "s13", display: "B", slot: 0, number: 13, current: true, ownerPID: nil)]
        }
        func press(_ key: Int) -> Bool {
            keys.append(key)
            guard enabled.contains(key) else { return false }
            if !ignoresEvents {
                switch key {
                case 79: active -= 1
                case 81: active += 1
                default: active = UInt64(key - 117)
                }
            }
            return true
        }
        @MainActor func go(_ number: Int) async throws {
            let target = spaces[number - 1]
            try await SwitchRoute.activate(target, current: { self.spaces.first { $0.id == self.active } },
                                           snapshot: { self.spaces }, press: press, wait: { self.active == $0.id }) {
                self.fallbacks += 1
                self.active = target.id
            }
        }
    }

    func testSystemShortcutLandsWithoutMissionControl() async throws {
        let session = Session(); session.enabled = [120]
        try await session.go(3)
        XCTAssertEqual(session.keys, [120]); XCTAssertEqual(session.active, 3); XCTAssertEqual(session.fallbacks, 0)
    }

    func testPastTenthDesktopUsesVerifiedStepsInEitherDirection() async throws {
        let session = Session(); session.active = 9; session.enabled = [79, 81]
        try await session.go(12)
        XCTAssertEqual(session.keys, [81,81,81]); XCTAssertEqual(session.active, 12)
        try await session.go(11)
        XCTAssertEqual(session.keys.last, 79); XCTAssertEqual(session.fallbacks, 0)
    }

    func testUnconfiguredNumberCanUseNormalArrowShortcut() async throws {
        let session = Session(); session.active = 3; session.enabled = [79]
        try await session.go(1)
        XCTAssertEqual(session.keys, [118,79,79]); XCTAssertEqual(session.fallbacks, 0)
    }

    func testMissingOrIgnoredHotkeysGoThroughMissionControlOnlyOnce() async throws {
        let missing = Session()
        try await missing.go(3)
        XCTAssertEqual(missing.fallbacks, 1); XCTAssertEqual(missing.active, 3)
        let ignored = Session(); ignored.enabled = [120]; ignored.ignoresEvents = true
        try await ignored.go(3)
        XCTAssertEqual(ignored.fallbacks, 1); XCTAssertEqual(ignored.keys, [120])
    }

    func testSameSpaceIsANoopAndOtherDisplayDoesNotReceiveKeystrokes() async throws {
        let session = Session()
        try await session.go(1)
        XCTAssertEqual(session.keys, []); XCTAssertEqual(session.fallbacks, 0)
        try await session.go(13)
        XCTAssertEqual(session.keys, []); XCTAssertEqual(session.fallbacks, 1)
    }
}
