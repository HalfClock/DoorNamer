import XCTest
import SwiftUI
@testable import Doornamer

private func member(_ id: Int, _ uuid: String, _ type: Int = 0) -> [String: Any] {
    ["ManagedSpaceID": id, "uuid": uuid, "type": type]
}
private func display(_ name: String, _ active: Int, _ members: [[String: Any]]) -> [String: Any] {
    ["Display Identifier": name, "Current Space": ["ManagedSpaceID": active], "Spaces": members]
}
private func fixture(_ active: Int = 1) -> [Space] {
    Topology.read([display("A", active, [member(1, ""), member(9, "Video", 4), member(2, "Research")]),
                   display("B", 3, [member(3, "Mail"), member(4, "Draw")])])
}

final class DesktopTests: XCTestCase {
    func testDesktopNumbersSkipFullscreenButAXSlotsIncludeIt() {
        let spaces = fixture()
        XCTAssertEqual(spaces.map(\.number), [1, nil, 2, 3, 4])
        XCTAssertEqual(spaces.map(\.slot), [0, 1, 2, 0, 1])
        XCTAssertEqual(spaces.filter(\.current).map(\.id), [1, 3])
    }

    func testIdentitySurvivesReorderAndRuntimeIDChange() {
        let next = Topology.read([display("A", 50, [member(50, "Research"), member(44, "")])])
        XCTAssertEqual(next[0].key, fixture()[2].key)
        XCTAssertEqual(next[1].key, fixture()[0].key)
        XCTAssertNotEqual(next[1].key, next[0].key)
    }

    func testMalformedTopologyAndRelativeWrap() {
        XCTAssertTrue(Topology.read([[:], ["Spaces": []]]).isEmpty)
        let spaces = fixture()
        XCTAssertEqual(Topology.relative(to: spaces[0], in: spaces, by: -1)?.key, "Research")
        XCTAssertEqual(Topology.relative(to: spaces[4], in: spaces, by: 1)?.key, "Mail")
        XCTAssertNil(Topology.relative(to: spaces[0], in: [], by: 1))
    }

    func testPrivacyStyleClearsNameImageAndColor() {
        let s = fixture()[0], p = Profile(name: "产品设计", symbol: "book", emoji: "🐦", image: Data([2]), color: .rose)
        let anonymous = Style(s, p, presentation: true)
        XCTAssertEqual(anonymous.name, "桌面 1")
        XCTAssertEqual(anonymous.icon, Profile())
        XCTAssertEqual(anonymous.color, .slate)
        XCTAssertEqual(Style(s, p, presentation: false).name, "产品设计")
        XCTAssertEqual(Style(fixture()[1], nil, presentation: false, owner: "演示应用").name, "演示应用")
    }

    func testNameNumberAndApplicationSearchAcrossDisplays() {
        let spaces = fixture()
        let app = AppEntry(id: 101, name: "Preview", windows: [83])
        func results(_ text: String) -> [Match] {
            SpaceSearch.results(text, spaces: spaces, style: {
                Style($0, $0.id == 4 ? Profile(name: "图纸") : nil, presentation: false)
            }, apps: { $0.id == 2 ? [app] : [] })
        }
        XCTAssertEqual(results("纸").first?.space.id, 4)
        XCTAssertEqual(results("4").first?.space.id, 4)
        XCTAssertEqual(results("view").first?.app?.windows, [83])
        XCTAssertTrue(results("not present").isEmpty)
        XCTAssertEqual(results(" ").count, 5)
    }

    func testCommandsUseAnIndependentSchemeAndDecodeOnce() {
        func command(_ value: String) -> Command? { URL(string: value).flatMap(Command.init) }
        XCTAssertEqual(command("doornamer://go/%E5%86%99%E4%BD%9C"), .go("写作"))
        XCTAssertEqual(command("doornamer://space/11"), .go("11"))
        XCTAssertEqual(command("doornamer://go/A%2520B"), .go("A%20B"))
        XCTAssertEqual(command("doornamer://settings/shortcuts"), .settings("shortcuts"))
        XCTAssertEqual(command("doornamer://switcher"), .search)
        XCTAssertEqual(command("doornamer://presentation"), .presentation)
        XCTAssertNil(command("doornamer://go/"))
        XCTAssertNil(command("doorplate://go/3"))
        XCTAssertNil(command("doornamer://unknown"))
    }

    func testGeometryWithScreenAboveAndToLeftOfPrimary() {
        let ax = CGRect(x: -970, y: -700, width: 150, height: 90)
        let frame = MissionControl.cocoaFrame(ax, primaryHeight: 900)
        XCTAssertEqual(frame, CGRect(x: -970, y: 1510, width: 150, height: 90))
        XCTAssertEqual(MissionControl.cocoaFrame(.init(x: 80, y: 20, width: 100, height: 20), primaryHeight: 900).minY, 860)
    }

    func testTimeAcrossMidnightAndCSVQuoting() throws {
        var lib = Library()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 59, second: 50)))
        lib.credit("abc", from: start, to: start.addingTimeInterval(35), calendar: cal)
        XCTAssertEqual(lib.usage["2026-12-01"]?["abc"], 10)
        XCTAssertEqual(lib.usage["2026-12-02"]?["abc"], 25)
        let csv = lib.csv(names: ["abc": "A,\"B\""])
        XCTAssertTrue(csv.contains("\"A,\"\"B\"\"\",25"))
        XCTAssertTrue(lib.csv(names: ["abc": "=X"]).contains("\"'=X\""))
        lib.credit("bad", from: start, to: start.addingTimeInterval(-1), calendar: cal)
        XCTAssertFalse(lib.csv(names: [:]).contains("bad"))
    }

    func testElapsedTimeAcrossDaylightSavingChange() throws {
        var lib = Library()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let end = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: start))
        lib.credit("a", from: start, to: end, calendar: cal)
        XCTAssertEqual(lib.usage["2026-11-01"]?["a"], 25 * 3600)
    }
}

@MainActor final class ModelTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("doornamer-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private var file: LibraryFile { LibraryFile(url: directory.appendingPathComponent("library.json")) }
    private func model() -> DeskModel {
        let model = DeskModel(file: file), spaces = fixture()
        model.apply(spaces: spaces, active: spaces[0], trusted: false)
        return model
    }

    func testRenameReloadAndPresentationPreserveStoredProfileAndBinding() throws {
        let m = model(), s = fixture()[2]
        let p = Profile(name: "编译", emoji: "🛠", color: .indigo)
        m.edit(s, profile: p)
        m.bind("space/" + s.key, to: .init(code: 19, modifiers: 4096, label: "⌃2"))
        m.set(\.presentation, true)
        let reopened = DeskModel(file: file)
        XCTAssertEqual(reopened.style(s).name, "桌面 2")
        reopened.set(\.presentation, false)
        XCTAssertEqual(reopened.style(s).icon, p)
        XCTAssertEqual(try file.load().shortcuts["space/" + s.key]?.code, 19)
    }

    func testPreviousSpaceAndSameNameAmbiguity() {
        let m = model(), next = fixture(2)
        m.apply(spaces: next, active: next[2], trusted: false)
        XCTAssertEqual(m.destination(.back)?.id, 1)
        m.edit(next[0], profile: .init(name: "同名")); m.edit(next[2], profile: .init(name: "同名"))
        XCTAssertNil(m.destination(.go("同名")))
        XCTAssertEqual(m.destination(.go("2"))?.id, 2)
    }

    func testMissingSpaceDoesNotReceiveOldShortcutOrName() {
        let m = model(), s = fixture()[2]
        m.edit(s, profile: .init(name: "实验"))
        let replacement = Topology.read([display("A", 2, [member(2, "Different")])])
        m.apply(spaces: replacement, active: replacement.first, trusted: false)
        XCTAssertNil(m.destination(.go("实验")))
        XCTAssertEqual(m.style(replacement[0]).name, "桌面 1")
    }

    func testBadgesCountBackgroundApplicationsOnlyOnce() {
        let m = model()
        let here = AppEntry(id: 101, name: "本地", windows: [1], badge: 4)
        let remote = AppEntry(id: 102, name: "远端", windows: [2], badge: 3)
        let visible = AppEntry(id: 103, name: "副屏", windows: [3], badge: 7)
        m.apply(apps: [1: [here], 3: [visible], 2: [remote, here], 4: [remote, visible]])
        XCTAssertEqual(m.remoteBadges, 3)
        m.set(\.dockBadges, false); XCTAssertEqual(m.remoteBadges, 0)
    }

    func testIdleAndSleepPauseAccounting() {
        let m = model(), s = fixture()[0]
        m.checkIdle(gap: 3600)
        XCTAssertTrue(m.isIdle)
        let initial = m.seconds(s)
        m.flush(now: Date().addingTimeInterval(12))
        XCTAssertEqual(m.seconds(s), initial, accuracy: 0.01)
        m.checkIdle(gap: 0); m.suspend(true)
        let before = m.seconds(s)
        m.flush(now: Date().addingTimeInterval(900))
        XCTAssertEqual(m.seconds(s), before, accuracy: 0.01)
    }

    func testConflictingBindingsAndFullscreenEdits() {
        let m = model()
        m.bind("rename", to: KeyBinding.defaults["search"])
        XCTAssertNil(m.library.shortcuts["rename"])
        XCTAssertFalse(m.message.isEmpty)
        m.edit(fixture()[1], profile: .init(name: "忽略"))
        XCTAssertNil(m.library.profiles["Video"])
    }

    func testPartialPreferencesMigrateAndFutureFormatsArePreserved() throws {
        let old = Data(#"{"preferences":{"hover":false},"shortcuts":{}}"#.utf8)
        try old.write(to: file.url)
        let migrated = try file.load()
        XCTAssertFalse(migrated.preferences.hover)
        XCTAssertTrue(migrated.preferences.tracking)
        XCTAssertTrue(migrated.shortcuts.isEmpty)
        let newer = Data(#"{"formatVersion":2,"preferences":{}}"#.utf8)
        try newer.write(to: file.url)
        XCTAssertThrowsError(try file.load())
        let m = DeskModel(file: file)
        m.save()
        XCTAssertEqual(try Data(contentsOf: file.url), newer)
    }

    func testMenuCanRenderWithoutShowingAWindow() throws {
        var sample = Library()
        sample.usage[Library.day(Date())] = ["system-original-desktop": 4736, "Video": 165, "Research": 2115, "Mail": 708, "Draw": 1370]
        try file.save(sample)
        let m = model()
        m.edit(fixture()[0], profile: .init(name: "开发", symbol: "terminal", color: .jade))
        m.edit(fixture()[2], profile: .init(name: "阅读", symbol: "book", color: .indigo))
        m.edit(fixture()[3], profile: .init(name: "收件箱", symbol: "tray", color: .rust))
        m.edit(fixture()[4], profile: .init(name: "设计", symbol: "pencil", color: .ocean))
        let view = DeskList(model: m, go: { _,_ in }, edit: { _ in }, move: { _ in }, search: {}, settings: {})
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(bytes.count, 3000)
        XCTAssertFalse(window.isVisible)
        if let path = ProcessInfo.processInfo.environment["DOORNAMER_MENU_PREVIEW"] {
            try bytes.write(to: URL(fileURLWithPath: path))
        }
    }

    func testCorruptSettingsRemainRecoverable() throws {
        let invalid = Data("{unfinished".utf8)
        try invalid.write(to: file.url)
        let m = DeskModel(file: file)
        m.set(\.hover, false)
        XCTAssertFalse(m.message.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file.url), invalid)
    }

    func testDesktopViewsLayOutOffscreen() {
        let m = model(), s = fixture()[0]
        m.edit(s, profile: .init(name: "测试桌面"))
        let screens: [AnyView] = [
            AnyView(DeskList(model: m, go: { _,_ in }, edit: { _ in }, move: { _ in }, search: {}, settings: {})),
            AnyView(SearchPanel(model: m, choose: { _ in }, cancel: {})),
            AnyView(EditPanel(model: m, space: s, done: {}, draft: .init(name: "测试桌面")))
        ] + SettingsPage.allCases.map { AnyView(SettingsView(model: m, page: $0, edit: { _ in }, previewStrip: {})) }
        for screen in screens {
            let host = NSHostingView(rootView: screen)
            XCTAssertNil(host.window)
            XCTAssertGreaterThanOrEqual(host.fittingSize.width, 300)
            XCTAssertGreaterThan(host.fittingSize.height, 100)
        }
    }
}
