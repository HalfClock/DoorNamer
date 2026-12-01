import AppKit
import ApplicationServices

enum DesktopError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

enum MissionControl {
    static var hostBundleID: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "com.apple.WindowManager" : "com.apple.dock"
    }

    struct Row {
        var display: AXUIElement
        var screenID: UInt32
        var tiles: [AXUIElement]
    }
    static func rows() -> [Row] {
        let modern = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        guard let root = Accessibility.root(hostBundleID) else { return [] }
        let parent = Accessibility.child(root, id: "mc") ?? (modern ? root : nil)
        guard let parent else { return [] }
        return Accessibility.children(parent).compactMap { display in
            guard Accessibility.value(display, "AXIdentifier") as? String == "mc.display",
                  let id = Accessibility.value(display, "AXDisplayID") as? UInt32,
                  let bar = Accessibility.child(display, id: "mc.spaces"),
                  let list = Accessibility.child(bar, id: "mc.spaces.list") else { return nil }
            return Row(display: display, screenID: id, tiles: Accessibility.children(list))
        }
    }
    static func tile(for target: Space, in spaces: [Space], rows: [Row]) -> AXUIElement? {
        guard let screenID = NSScreen.forSpace(target)?.displayID,
              let row = rows.first(where: { $0.screenID == screenID }),
              row.tiles.count == spaces.filter({ $0.display == target.display }).count,
              row.tiles.indices.contains(target.slot) else { return nil }
        return row.tiles[target.slot]
    }

    static func cocoaFrame(_ axFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: axFrame.minX, y: primaryHeight - axFrame.maxY, width: axFrame.width, height: axFrame.height)
    }

    static func toggle() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        try p.run()
    }
}

/// All methods that drive the UI are reached only by an explicit user action.
@MainActor final class Navigator {
    let system: MacSpaces
    private(set) var busy = false
    init(_ system: MacSpaces) { self.system = system }

    func perform(_ action: @escaping () async throws -> Void, error: @escaping (String) -> Void) {
        guard !busy else { error("上一个桌面操作仍在进行。"); return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch let failure { error(failure.localizedDescription) }
        }
    }
    private func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    private func live(_ target: Space) throws -> Space {
        guard let match = system.snapshot().first(where: { $0.key == target.key && $0.id == target.id }) else {
            throw DesktopError.message("这个桌面已关闭。")
        }
        return match
    }
    private func landed(_ target: Space) async -> Bool {
        for _ in 0..<28 {
            if (try? live(target).current) == true { return true }
            await pause(60)
        }
        return false
    }
    private func requireAccess() throws {
        guard AXIsProcessTrusted() else { throw DesktopError.message("请在 doornamer 设置中启用辅助功能，再试一次。") }
    }
    private func sendSystemShortcut(id: Int) -> Bool {
        guard let prefs = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any],
              let record = prefs[String(id)] as? [String: Any], record["enabled"] as? Bool == true,
              let value = record["value"] as? [String: Any], value["type"] as? String == "standard",
              let params = value["parameters"] as? [UInt64], params.count == 3, params[1] < 128,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: UInt16(params[1]), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: UInt16(params[1]), keyDown: false) else { return false }
        down.flags = .init(rawValue: params[2]); up.flags = down.flags
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }

    private func withMission<T>(_ body: ([MissionControl.Row]) async throws -> T) async throws -> T {
        let openedHere = MissionControl.rows().isEmpty
        if openedHere { try MissionControl.toggle(); await pause(350) }
        for _ in 0..<20 {
            let rows = MissionControl.rows()
            if !rows.isEmpty {
                do { return try await body(rows) } catch {
                    if openedHere && !MissionControl.rows().isEmpty { try? MissionControl.toggle() }
                    throw error
                }
            }
            await pause(70)
        }
        throw DesktopError.message("未取得调度中心的桌面栏。请检查辅助功能权限。")
    }

    func go(_ target: Space, app: AppEntry? = nil) async throws {
        let fresh = try live(target)
        let active = system.active(in: system.snapshot())
        let needsSwitch = !fresh.current || (active?.display != fresh.display && app == nil)
        if needsSwitch || app != nil { try requireAccess() }
        if needsSwitch {
            try await SwitchRoute.activate(fresh, current: { active }, snapshot: system.snapshot,
                                           press: sendSystemShortcut, wait: landed) {
                try await self.withMission { rows in
                    let snapshot = self.system.snapshot()
                    guard let current = snapshot.first(where: { $0.key == target.key && $0.id == target.id }),
                          let tile = MissionControl.tile(for: current, in: snapshot, rows: rows),
                          AXUIElementPerformAction(tile, kAXPressAction as CFString) == .success else {
                        throw DesktopError.message("该桌面的调度中心按钮暂不可用。")
                    }
                    guard await self.landed(target) else { throw DesktopError.message("系统未确认桌面切换。") }
                }
            }
        }
        if let app {
            await pause(120)
            guard Accessibility.focus(app, on: target, using: system) else { throw DesktopError.message("目标窗口已关闭或已移动。") }
        }
    }

    func move(_ window: Accessibility.FrontWindow?, to target: Space, follow: Bool) async throws {
        try requireAccess()
        guard let window, target.number != nil else { throw DesktopError.message("请选择有标题的普通窗口和普通桌面。") }
        let current = system.snapshot()
        let membership = system.spaces(of: window.id)
        guard membership.count == 1, let source = current.first(where: { $0.current && membership.contains($0.id) }),
              source.number != nil else { throw DesktopError.message("当前窗口没有唯一的来源桌面。") }
        if source.id == target.id { return }
        try await withMission { rows in
            guard let sourceRow = rows.first(where: { $0.screenID == NSScreen.forSpace(source)?.displayID }),
                  let tile = MissionControl.tile(for: try self.live(target), in: self.system.snapshot(), rows: rows),
                  let destination = Accessibility.frame(tile) else { throw DesktopError.message("找不到目标桌面。") }
            let container = Accessibility.child(sourceRow.display, id: "mc.windows") ?? sourceRow.display
            func matches(_ node: AXUIElement, depth: Int) -> [AXUIElement] {
                guard depth < 4 else { return [] }
                let role = Accessibility.value(node, "AXRole") as? String
                let title = Accessibility.value(node, "AXTitle") as? String
                if role == "AXButton", title == window.title { return [node] }
                return Accessibility.children(node).flatMap { matches($0, depth: depth + 1) }
            }
            let candidates = matches(container, depth: 0)
            guard candidates.count == 1, let origin = Accessibility.frame(candidates[0]) else {
                throw DesktopError.message("无法唯一识别窗口缩略图，已取消移动。")
            }
            let start = CGPoint(x: origin.midX, y: origin.midY)
            var end = CGPoint(x: destination.midX, y: destination.midY)
            var pointer = start
            let originalPointer = CGEvent(source: nil)?.location
            func post(_ type: CGEventType, at point: CGPoint) {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            func dropPoint() -> CGPoint? {
                let snapshot = self.system.snapshot()
                guard let live = snapshot.first(where: { $0.key == target.key && $0.id == target.id }),
                      let tile = MissionControl.tile(for: live, in: snapshot, rows: MissionControl.rows()),
                      let frame = Accessibility.frame(tile) else { return nil }
                return CGPoint(x: frame.midX, y: frame.midY)
            }
            var pressed = true
            defer {
                if pressed { post(.leftMouseUp, at: pointer) }
                if let originalPointer, let actual = CGEvent(source: nil)?.location,
                   hypot(actual.x - pointer.x, actual.y - pointer.y) < 4 {
                    CGWarpMouseCursorPosition(originalPointer)
                }
            }
            post(.leftMouseDown, at: start)
            await self.pause(85)
            for step in 1...12 {
                if step.isMultiple(of: 3) {
                    guard let point = dropPoint() else { throw DesktopError.message("调度中心布局已改变，已中止拖动。") }
                    end = point
                }
                let t = CGFloat(step) / 12
                pointer = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                post(.leftMouseDragged, at: pointer)
                await self.pause(22)
            }
            // Hover expands the Spaces bar. Resolve its live center before releasing the window.
            await self.pause(230)
            guard let final = dropPoint() else { throw DesktopError.message("目标桌面已关闭。") }
            pointer = final
            post(.leftMouseDragged, at: final)
            await self.pause(65)
            post(.leftMouseUp, at: final)
            pressed = false
            for _ in 0..<18 {
                if self.system.spaces(of: window.id).contains(target.id) { break }
                await self.pause(70)
            }
            guard self.system.spaces(of: window.id).contains(target.id) else { throw DesktopError.message("系统未确认窗口已移动。") }
            if !MissionControl.rows().isEmpty { try MissionControl.toggle(); await self.pause(250) }
        }
        if follow {
            let app = AppEntry(id: window.app.processIdentifier, name: window.app.localizedName ?? "", windows: [window.id])
            try await go(target, app: app)
        } else if !(try live(source).current) {
            try await go(source)
        }
    }
}
