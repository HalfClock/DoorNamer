import AppKit
import SwiftUI
import Carbon

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var model: DeskModel!
    private var overlays: Overlays!
    private var keys: Hotkeys!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let listDismissal = DeskListDismissal()
    private weak var listAnchor: NSView?
    private var windows: [String: NSWindow] = [:]
    private var lastExternal: NSRunningApplication?
    private var restoreApp: [ObjectIdentifier: NSRunningApplication] = [:]
    private var wakeBlocks: Set<String> = []
    private var tick = 0
    private var ready = false
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        model = DeskModel(file: LibraryFile(url: dir.appendingPathComponent("doornamer/library.json")))
        overlays = Overlays(model)
        keys = Hotkeys()
        lastExternal = NSWorkspace.shared.frontmostApplication
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self; item.button?.action = #selector(statusClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .applicationDefined; popover.animates = false
        popover.delegate = self
        overlays.statusButtonFrame = { [weak self] in
            guard let self, self.item.isVisible, let button = self.item.button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
        overlays.openList = { [weak self] v in self?.list(from: v) }
        overlays.statusObscured = { [weak self] in
            guard let item = self?.item, item.isVisible, let window = item.button?.window else { return false }
            return !window.occlusionState.contains(.visible)
        }
        overlays.notchVisibility = { [weak self] hide in
            guard let item = self?.item, item.isVisible == hide else { return }
            item.isVisible = !hide
        }
        overlays.go = { [weak self] s, a in self?.model.jump(s, app: a) }
        keys.fire = { [weak self] action in self?.runAction(action) }
        model.onError = { [weak self] msg in self?.overlays.notify(msg, space: nil, error: true) }
        model.changed = { [weak self] in self?.drawStatus(); self?.overlays.update() }
        model.didLand = { [weak self] space in
            guard let self, self.model.prefs.switchTag else { return }
            self.overlays.notify("", space: space)
        }
        model.shortcutsChanged = { [weak self] in self?.installKeys() }
        observeWorkspace()
        model.refresh(); model.refreshApps(); drawStatus(); installKeys()
        overlays.start()
        let timer = Timer.scheduledTimer(timeInterval: 1.5, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        timer.tolerance = 0.25
        ready = true
        for url in pendingURLs { if let command = Command(url: url) { run(command) } }
        pendingURLs.removeAll()
    }
    private func installKeys() {
        var bindings = model.library.shortcuts.filter { pair in
            !pair.key.hasPrefix("space/") || model.spaces.contains { "space/" + $0.key == pair.key }
        }
        if model.prefs.numericShortcuts {
            let codes: [UInt32] = [18,19,20,21,23,22,26,28,25,29]
            for (i, code) in codes.enumerated() {
                guard let space = model.spaces.first(where: { $0.number == i + 1 }),
                      bindings["space/" + space.key] == nil,
                      !bindings.values.contains(where: { $0.code == code && $0.modifiers == UInt32(controlKey | optionKey) }) else { continue }
                bindings["number/\(i + 1)"] = KeyBinding(code: code, modifiers: UInt32(controlKey | optionKey), label: "⌃⌥\((i + 1) % 10)")
            }
        }
        let failures = keys.install(bindings)
        if !failures.isEmpty { model.message = "快捷键已被占用：" + failures.joined(separator: "、") }
    }
    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(spaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(power(_:)), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked","com.apple.screenIsUnlocked"] {
            distributed.addObserver(self, selector: #selector(power(_:)), name: .init(name), object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(spaceChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func power(_ n: Notification) {
        switch n.name {
        case NSWorkspace.willSleepNotification: wakeBlocks.insert("sleep")
        case NSWorkspace.didWakeNotification: wakeBlocks.remove("sleep")
        case NSWorkspace.screensDidSleepNotification: wakeBlocks.insert("screen")
        case NSWorkspace.screensDidWakeNotification: wakeBlocks.remove("screen")
        case NSWorkspace.sessionDidResignActiveNotification: wakeBlocks.insert("session")
        case NSWorkspace.sessionDidBecomeActiveNotification: wakeBlocks.remove("session")
        case .init("com.apple.screenIsLocked"): wakeBlocks.insert("lock")
        default: wakeBlocks.remove("lock")
        }
        if !wakeBlocks.isEmpty { popover.performClose(nil) }
        model.suspend(!wakeBlocks.isEmpty); overlays.suspend(!wakeBlocks.isEmpty)
    }
    @objc private func poll() {
        guard wakeBlocks.isEmpty else { return }
        let old = model.spaces.map(\.key)
        model.checkIdle(); model.refresh(); overlays.updateNotch()
        if old != model.spaces.map(\.key) { installKeys() }
        tick += 1
        if tick % 4 == 0, !model.isIdle, !overlays.missionVisible { model.refreshApps() }
        if tick % 40 == 0 { model.flush(); model.save() }
    }
    @objc private func spaceChanged(_ notification: Notification) {
        let old = Set(model.spaces.filter(\.current).map(\.id))
        poll()
        if notification.name == NSWorkspace.activeSpaceDidChangeNotification,
           old != Set(model.spaces.filter(\.current).map(\.id)) {
            popover.performClose(nil)
            overlays.missionLayoutChanged()
        }
    }
    @objc private func activated(_ n: Notification) {
        if let process = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           process.processIdentifier != getpid(), process.activationPolicy == .regular { lastExternal = process }
        model.refresh()
    }
    private func drawStatus() {
        guard let b = item.button else { return }
        guard let s = model.active else { b.title = "doornamer"; b.image = nil; b.toolTip = "尚未读取到桌面"; return }
        let style = model.style(s), badge = model.remoteBadges
        let mark = NSHostingView(rootView: SpaceMark(style: style, number: s.number, size: 18))
        mark.frame = NSRect(x: 0, y: 0, width: 18, height: 18)
        if let rep = mark.bitmapImageRepForCachingDisplay(in: mark.bounds) {
            mark.cacheDisplay(in: mark.bounds, to: rep)
            let img = NSImage(size: mark.frame.size); img.addRepresentation(rep)
            b.image = img; b.imagePosition = .imageLeading
        }
        b.title = " " + String(style.name.prefix(22)) + (badge > 0 ? "  ●\(badge)" : "")
        b.toolTip = "\(style.name) · doornamer"
        b.setAccessibilityLabel(b.toolTip)
    }
    @objc private func statusClick() {
        guard let b = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            if popover.isShown { popover.performClose(nil) }
            let menu = NSMenu()
            for (title, action) in [("编辑当前桌面…","rename"),("搜索桌面…","search"),("返回上一个桌面","back"),
                                    ("演示模式","presentation"),("设置…","settings"),("退出 doornamer","quit")] {
                let entry = menu.addItem(withTitle: title, action: #selector(contextClick(_:)), keyEquivalent: "")
                entry.target = self; entry.representedObject = action
                if action == "presentation" { entry.state = model.prefs.presentation ? .on : .off }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: b)
        } else { list(from: b) }
    }
    @objc private func contextClick(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { runAction(key) }
    }
    private func frontApp() -> NSRunningApplication? {
        if let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != getpid(), a.activationPolicy == .regular { return a }
        return lastExternal
    }
    private func list(from anchor: NSView) {
        if popover.isShown { popover.performClose(nil); return }
        model.refresh(); model.refreshApps()
        let owner = frontApp()
        let view = DeskList(model: model, go: { s, a in self.popover.performClose(nil); self.model.jump(s, app: a) },
                            edit: { s in self.popover.performClose(nil); self.edit(s) },
                            move: { s in
                                let window = Accessibility.frontWindow(of: owner)
                                self.popover.performClose(nil); self.model.move(window, to: s)
                            }, search: { self.search() }, settings: { self.settings(nil) })
        listAnchor = anchor
        popover.contentViewController = NSHostingController(rootView: view)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
    func popoverWillShow(_ notification: Notification) {
        overlays.setListShown(true)
    }
    func popoverDidShow(_ notification: Notification) {
        if let listAnchor { listDismissal.start(popover, anchor: listAnchor) }
    }
    func popoverDidClose(_ notification: Notification) {
        listDismissal.stop()
        listAnchor = nil
        overlays.setListShown(false)
    }
    private func window<V: View>(_ id: String, title: String, restore: Bool, content: V) {
        popover.performClose(nil)
        let owner = frontApp()
        let controller = NSHostingController(rootView: content)
        let win = windows[id] ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let fresh = windows[id] == nil
        win.title = title; win.isReleasedWhenClosed = false; win.delegate = self
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.contentViewController = controller; win.setContentSize(controller.view.fittingSize)
        if fresh { win.center() }
        if restore, let owner { restoreApp[ObjectIdentifier(win)] = owner }
        windows[id] = win
        NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil)
    }
    private func close(_ id: String, restore: Bool = true) {
        guard let win = windows[id] else { return }
        if !restore { restoreApp.removeValue(forKey: ObjectIdentifier(win)) }
        win.close()
    }
    func windowWillClose(_ n: Notification) {
        guard let win = n.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== win }
        if let app = restoreApp.removeValue(forKey: ObjectIdentifier(win)), NSApp.isActive,
           !windows.values.contains(where: { $0.isVisible && $0 !== win }) { app.activate(options: []) }
    }
    private func search(moving: Bool = false) {
        if windows["search"] != nil { close("search"); return }
        model.refreshApps()
        let owner = moving ? Accessibility.frontWindow(of: frontApp()) : nil
        let view = SearchPanel(model: model, choose: { match in
            self.close("search", restore: !moving && match.app == nil && self.model.active?.key == match.space.key)
            if moving { self.model.move(owner, to: match.space) } else { self.model.jump(match.space, app: match.app) }
        }, cancel: { self.close("search") })
        window("search", title: moving ? "将前台窗口移至…" : "搜索桌面", restore: true, content: view)
    }
    private func edit(_ s: Space) {
        guard s.number != nil else { model.report("全屏空间使用应用名称。"); return }
        let view = EditPanel(model: model, space: s, done: { self.close("edit") }, draft: model.library.profiles[s.key] ?? Profile())
        window("edit", title: "桌面名称与外观", restore: true, content: view)
    }
    private func settings(_ page: String?) {
        let aliases = ["timeTracking": SettingsPage.time, "missionControl": .mission]
        let selected = page.flatMap { aliases[$0] ?? SettingsPage(rawValue: $0) } ?? .general
        let view = SettingsView(model: model, page: selected, edit: edit, previewStrip: { self.overlays.showStrip() })
        window("settings", title: "doornamer 设置", restore: false, content: view)
    }
    private func runAction(_ action: String) {
        if action.hasPrefix("space/"), let s = model.spaces.first(where: { "space/" + $0.key == action }) { model.jump(s); return }
        if action.hasPrefix("number/") { run(.go(String(action.dropFirst(7)))); return }
        switch action {
        case "quit": NSApp.terminate(nil)
        case "move": search(moving: true)
        default: if let u = URL(string: "doornamer://" + action), let c = Command(url: u) { run(c) }
        }
    }
    private func run(_ command: Command) {
        switch command {
        case .search: search()
        case .settings(let page): settings(page)
        case .strip:
            if popover.isShown { popover.performClose(nil) }
            overlays.showStrip()
        case .menu: if let b = item.button, item.isVisible { list(from: b) } else { overlays.openNotchMenu() }
        case .presentation: model.set(\.presentation, !model.prefs.presentation)
        case .rename:
            if windows["edit"] != nil { close("edit") } else if let s = model.active { edit(s) }
        default:
            if let s = model.destination(command) { model.jump(s) } else { model.report("没有找到唯一匹配的桌面。") }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard ready else { pendingURLs.append(contentsOf: urls); return }
        urls.compactMap(Command.init).forEach(run)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready { settings(nil) }; return false
    }
    func applicationWillTerminate(_ notification: Notification) { model?.flush(); model?.save() }
}
