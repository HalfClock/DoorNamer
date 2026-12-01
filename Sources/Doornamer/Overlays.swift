import AppKit
import SwiftUI

private final class PassivePanel: NSPanel {
    init(clickable: Bool = false) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = !clickable; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        level = .init(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    func display<V: View>(_ view: V, at frame: CGRect) {
        prepare(view, at: frame)
        orderFrontRegardless()
    }
    func prepare<V: View>(_ view: V, at frame: CGRect) {
        contentView = NSHostingView(rootView: view)
        setFrame(frame, display: true, animate: false)
    }
}

private struct LabelBadge: View, Equatable {
    let text: String
    let style: Style
    let number: Int?
    let size: CGFloat
    var icon = true
    var body: some View {
        HStack(spacing: 4) {
            if icon { SpaceMark(style: style, number: number, size: size * 1.35) }
            if !text.isEmpty { Text(text).font(.system(size: size, weight: .semibold)).lineLimit(1) }
        }.padding(.horizontal, 7).frame(maxHeight: .infinity)
        .foregroundStyle(.white).background(Color.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 5))
        .environment(\.colorScheme, .dark)
    }
}

@MainActor final class Overlays {
    let model: DeskModel
    var go: ((Space, AppEntry?) -> Void)?
    var openList: ((NSView) -> Void)?
    var notchVisibility: ((Bool) -> Void)?
    private let tag = PassivePanel(), strip = PassivePanel(clickable: true), notch = PassivePanel(clickable: true)
    private var labels: [UInt64: PassivePanel] = [:]
    private var lastLabelSpaces: [Space] = []
    private var labelContents: [UInt64: LabelBadge] = [:]
    private var notchToken = ""
    private var lastPresentation = false
    private var notchShown = false
    var statusObscured: (() -> Bool)?
    private var tagTimeout: DispatchWorkItem?
    private var stripHover = StripHover()
    private var hoverTimer: Timer?
    private var listShown = false
    private var manualStripOrigin: CGPoint?
    private var manualStripStart: TimeInterval?
    private var lastInactivePoint: CGPoint?
    var statusButtonFrame: (() -> CGRect?)?
    private var timer: Timer?
    private var labelExpiry: DispatchWorkItem?
    private var session = MissionLabelSession()
    var missionVisible: Bool { session.open }
    private let layoutQueue = DispatchQueue(label: "local.doornamer.mission-layout", qos: .userInitiated)
    private var reading = false
    private var clickMonitor: Any?
    private var clickTimer: Timer?
    private var leftDown = false
    private var selectionClick = MissionSelectionClick()
    private var desktopTargets: [CGRect] = []
    private var windowTargets: [CGRect] = []
    private let targetQueue = DispatchQueue(label: "local.doornamer.mission-targets", qos: .userInitiated)
    private var targetSpaces: [Space]?
    private var targetRequest: UInt64 = 0
    private var exitProbe: DispatchWorkItem?
    private var nextHostCheck: TimeInterval = 0
    private lazy var missionEvents = MissionControlEvents { [weak self] entered in
        guard let self, !self.quiet else { return }
        if entered {
            self.session.enter(at: ProcessInfo.processInfo.systemUptime)
        } else {
            self.dismissMission()
            return
        }
        self.syncMissionUI()
        self.schedule(0)
    }
    private var stripDisplay: NSScreen?
    private var quiet = false

    init(_ model: DeskModel) { self.model = model }

    func openNotchMenu() {
        if notch.isVisible, let view = notch.contentView { openList?(view) }
    }
    func start() {
        updateHoverTimer()
        schedule(0)
    }
    private func schedule(_ delay: TimeInterval) {
        timer?.invalidate()
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func missionLayoutChanged() {
        guard missionVisible else { return }
        session.layoutChanged()
        schedule(0)
    }

    private func dismissMission(selection: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        if selection { session.selectionClicked(at: now) } else { session.exit(at: now) }
        hideLabels()
        syncMissionUI()
        schedule(0)
    }

    private func pointerEvent(_ event: NSEvent) {
        guard missionVisible else { return }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
            guard let point = event.cgEvent?.location else { return }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            trackButton(down: event.type != .leftMouseUp, point: point, modified: !flags.isEmpty)
        default:
            missionLayoutChanged()
        }
    }

    private func trackButton(down: Bool, point: CGPoint, modified: Bool) {
        guard down != leftDown else {
            if down { selectionClick.moved(to: point) }
            return
        }
        leftDown = down
        if down {
            selectionClick.begin(at: point, desktops: desktopTargets, windows: windowTargets, modified: modified)
        } else if selectionClick.end(at: point, modified: modified), session.hasVisibleSurface {
            dismissMission(selection: true)
        } else {
            missionLayoutChanged()
            if !modified { checkAfterRelease(until: ProcessInfo.processInfo.systemUptime + 0.55) }
        }
    }

    // The Dock can consume a mouse event before AppKit delivers a global monitor callback.
    private func pollButton() {
        let down = CGEventSource.buttonState(.combinedSessionState, button: .left)
        guard (down || leftDown), let event = CGEvent(source: nil) else { return }
        let flags = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        trackButton(down: down, point: event.location, modified: !flags.isEmpty)
    }

    // Some Dock versions expose no window buttons. In that case, check the native
    // surface separately so a slow AX read cannot delay removal after the click.
    private func checkAfterRelease(until deadline: TimeInterval) {
        exitProbe?.cancel()
        guard missionVisible, session.hasVisibleSurface else { return }
        if MissionControl.surfaceVisible() == false {
            _ = session.whileWaiting(surface: false, time: ProcessInfo.processInfo.systemUptime)
            hideLabels()
            syncMissionUI()
            schedule(0)
        } else if ProcessInfo.processInfo.systemUptime < deadline {
            let next = DispatchWorkItem { [weak self] in self?.checkAfterRelease(until: deadline) }
            exitProbe = next
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60, execute: next)
        }
    }

    private func refreshWindowTargets() {
        guard targetSpaces != model.spaces else { return }
        targetSpaces = model.spaces
        windowTargets = []
        targetRequest &+= 1
        let request = targetRequest
        targetQueue.async { [weak self] in
            let frames = MissionControl.selectableWindowFrames()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.targetRequest == request else { return }
                self.windowTargets = frames
            }
        }
    }

    private func syncMissionUI() {
        if missionVisible {
            if clickTimer == nil {
                leftDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
                let pulse = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pollButton() }
                }
                RunLoop.main.add(pulse, forMode: .common)
                clickTimer = pulse
                clickMonitor = NSEvent.addGlobalMonitorForEvents(matching:
                    [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .beginGesture]) { [weak self] event in
                        self?.pointerEvent(event)
                }
            }
            hideStrip(); tag.orderOut(nil)
        } else if clickTimer != nil {
            clickTimer?.invalidate(); clickTimer = nil
            if let monitor = clickMonitor { NSEvent.removeMonitor(monitor); clickMonitor = nil }
            selectionClick = MissionSelectionClick()
            desktopTargets = []; windowTargets = []; targetSpaces = nil; targetRequest &+= 1
            exitProbe?.cancel(); exitProbe = nil
        }
        updateHoverTimer()
        updateNotch()
    }

    func suspend(_ value: Bool) {
        quiet = value
        if value {
            session.reset(); hideLabels(); syncMissionUI()
            hideStrip(); tag.orderOut(nil); notch.orderOut(nil)
        } else { update(); schedule(0) }
    }
    func update() {
        guard !quiet else { return }
        notchToken = ""
        if lastPresentation != model.prefs.presentation || !model.prefs.switchTag { tag.orderOut(nil) }
        lastPresentation = model.prefs.presentation
        lastInactivePoint = nil
        if strip.isVisible {
            if let id = stripDisplay?.displayID, let screen = NSScreen.screens.first(where: { $0.displayID == id }),
               model.prefs.hover || manualStripStart != nil {
                stripDisplay = screen
                let frame = stripFrame(on: screen)
                if strip.frame != frame { strip.setFrame(frame, display: true) }
            } else { hideStrip() }
        }
        updateHoverTimer()
        let currentIDs = Set(model.spaces.map(\.id))
        for key in Array(labels.keys) where !currentIDs.contains(key) {
            labels.removeValue(forKey: key)?.orderOut(nil)
            labelContents.removeValue(forKey: key)
        }
        if !model.prefs.missionLabels || model.prefs.presentation { hideLabels() }
        if missionVisible { schedule(0) } else { updateNotch() }
    }
    private func hideLabels() {
        labelExpiry?.cancel(); labelExpiry = nil
        for panel in labels.values where panel.isVisible { panel.orderOut(nil) }
    }
    private func scan() {
        guard !quiet else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextHostCheck {
            missionEvents.bind(trusted: model.access)
            nextHostCheck = now + 1
        }
        guard model.access else {
            session.reset(); hideLabels(); syncMissionUI(); schedule(0.32)
            return
        }
        guard !reading else { return }  // the completion schedules the next read
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .init(rawValue: UInt32.max)!)
        guard session.tracking || idle < 2.5 else { schedule(0.32); return }
        reading = true
        let generation = session.generation
        let tracking = session.tracking
        layoutQueue.async { [weak self] in
            let snapshot = MissionControl.labelSnapshot(tracking: tracking)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reading = false
                guard !self.quiet else { return }
                let wasVisible = self.missionVisible
                if let stable = self.session.sample(snapshot.rows, surface: snapshot.surface, generation: generation,
                                                    started: now, time: ProcessInfo.processInfo.systemUptime) {
                    if self.missionVisible != wasVisible { self.syncMissionUI() }
                    self.drawLabels(stable)
                    self.schedule(self.session.needsFrequentReads ? 1.0 / 30.0 : 0.32)
                } else {
                    self.schedule(0)
                }
            }
        }
    }

    private func drawLabels(_ rows: MissionLabelSession.Rows) {
        let prefs = model.prefs
        guard !rows.isEmpty, model.access, prefs.missionLabels, !prefs.presentation,
              let primary = NSScreen.screens.first else {
            hideLabels()
            return
        }
        desktopTargets = rows.values.flatMap { $0.compactMap { $0 } }
        refreshWindowTargets()
        var keep: Set<UInt64> = []
        var toRegister: [(panel: PassivePanel, spaces: [UInt64])] = []
        let layoutChanged = model.spaces != lastLabelSpaces
        lastLabelSpaces = model.spaces
        let groups = Dictionary(grouping: model.spaces, by: \.display).mapValues { $0.map(\.id) }
        for space in model.spaces where space.number != nil {
            let custom = model.library.profiles[space.key]?.hasCustomName == true
            guard custom || prefs.labelUnnamed, let screen = NSScreen.forSpace(space),
                  let screenID = screen.displayID, let tiles = rows[screenID],
                  let displaySpaces = groups[space.display], tiles.count == displaySpaces.count, tiles.indices.contains(space.slot),
                  let ax = tiles[space.slot] else { continue }
            let rect = MissionControl.cocoaFrame(ax, primaryHeight: primary.frame.height)
            let style = model.style(space)
            let title = custom && prefs.labelNumbers ? "\(space.number!) · \(style.name)" : style.name
            let size = CGFloat(prefs.labelSize), height = ceil(size + 9)
            let ideal = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width + size * 1.35 + 24
            let width = min(max(44, rect.width), max(72, ceil(ideal)))
            let y = rect.height < height * 1.6 ? rect.midY - height / 2 : (prefs.labelInside ? rect.minY + 3 : rect.minY - height)
            let frame = CGRect(x: rect.midX - width/2, y: y + CGFloat(prefs.labelOffset), width: width, height: height).integral
            // AppKit can clamp a partially off-screen panel during the exit slide.
            guard !rect.isEmpty, screen.frame.contains(frame), screen.frame.contains(rect) else { continue }
            keep.insert(space.id)
            let panel = labels[space.id] ?? PassivePanel()
            labels[space.id] = panel
            let badge = LabelBadge(text: title, style: style, number: space.number, size: size)
            if labelContents[space.id] != badge {
                panel.prepare(badge, at: frame)
                labelContents[space.id] = badge
            } else if panel.frame != frame {
                panel.setFrame(frame, display: true, animate: false)
            }
            if !panel.isVisible || layoutChanged {
                toRegister.append((panel, displaySpaces))
            }
        }
        for (key, panel) in labels where !keep.contains(key) && panel.isVisible {
            panel.orderOut(nil)
        }
        for (panel, spaces) in toRegister {
            if !panel.isVisible { panel.orderFrontRegardless() }
            model.system.joinSpaces(spaces, for: panel)
        }
        labelExpiry?.cancel()
        if !keep.isEmpty {
            let expiry = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let wasOpen = self.session.open
                let held = self.session.whileWaiting(surface: MissionControl.surfaceVisible(),
                                                     time: ProcessInfo.processInfo.systemUptime)
                if wasOpen != self.session.open { self.syncMissionUI() }
                self.drawLabels(held)
            }
            labelExpiry = expiry
            let delay = session.nextSurfaceCheck(at: ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: expiry)
        }
    }
    func setListShown(_ shown: Bool) {
        listShown = shown
        lastInactivePoint = nil
        if shown { hideStrip() }
        updateHoverTimer()
    }

    private func updateHoverTimer() {
        guard !quiet, !missionVisible, !listShown, model.prefs.hover || strip.isVisible else {
            hoverTimer?.invalidate(); hoverTimer = nil
            stripHover = StripHover()
            lastInactivePoint = nil
            return
        }
        guard hoverTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackStrip() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func trackStrip() {
        let point = NSEvent.mouseLocation
        let buttons = NSEvent.pressedMouseButtons
        if !strip.isVisible, lastInactivePoint == point, buttons == 0 { return }
        if let origin = manualStripOrigin {
            if point == origin && buttons == 0 { return }
            manualStripOrigin = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let start = manualStripStart, now - start < 0.45 { return }
        let overHome = statusButtonFrame?()?.contains(point) == true
        let screen = model.prefs.hover && !overHome && buttons == 0
            ? NSScreen.screens.first { StripHover.isAtTrigger(point, screen: $0.frame) } : nil
        let shown = strip.isVisible ? stripDisplay : nil
        lastInactivePoint = shown == nil && screen == nil && buttons == 0 ? point : nil
        let inside = !overHome && shown.map { StripHover.keepsStripOpen(point, strip: strip.frame, screen: $0.frame) } == true
        let action = stripHover.step(trigger: screen?.displayID, shownOn: shown?.displayID, inside: inside,
                                    now: now, delay: Double(model.prefs.hoverDelay) / 1000)
        switch action {
        case .show: if let screen { showStrip(on: screen) }
        case .hide: hideStrip()
        case .none: break
        }
    }

    private func hideStrip() {
        if strip.isVisible { strip.orderOut(nil) }
        stripDisplay = nil
        manualStripOrigin = nil
        manualStripStart = nil
        lastInactivePoint = nil
        stripHover = StripHover()
        updateHoverTimer()
    }

    private func stripFrame(on screen: NSScreen) -> CGRect {
        let width = min(screen.visibleFrame.width - 20, max(235, CGFloat(model.spaces.count) * 116 + 40))
        return CGRect(x: screen.frame.midX - width/2, y: screen.visibleFrame.maxY - 78, width: width, height: 76)
    }

    func showStrip(on chosen: NSScreen? = nil) {
        guard !quiet, !missionVisible, !listShown,
              let screen = chosen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        stripDisplay = screen
        manualStripOrigin = chosen == nil ? NSEvent.mouseLocation : nil
        manualStripStart = chosen == nil ? ProcessInfo.processInfo.systemUptime : nil
        stripHover = StripHover()
        if !(strip.contentView is NSHostingView<DesktopStrip>) {
            let view = DesktopStrip(model: model) { [weak self] space, app in
                self?.hideStrip()
                self?.go?(space, app)
            }
            strip.prepare(view, at: stripFrame(on: screen))
        } else {
            strip.setFrame(stripFrame(on: screen), display: true)
        }
        strip.orderFrontRegardless()
        updateHoverTimer()
    }
    func notify(_ text: String, space: Space?, error: Bool = false) {
        guard !quiet, let space = space ?? model.active, let screen = NSScreen.forSpace(space) ?? NSScreen.main else { return }
        let name = error ? text : model.style(space).name
        let width = min(screen.visibleFrame.width - 20, max(140, CGFloat(name.count) * 16 + 65))
        let h: CGFloat = error ? 62 : 48, bounds = screen.visibleFrame
        let y: CGFloat
        switch model.prefs.tagPosition { case "顶部": y = bounds.maxY - h - 24
        case "底部": y = bounds.minY + 24; default: y = bounds.midY - h/2 }
        let view = HStack { if !error { SpaceMark(style: model.style(space), number: space.number) }
            Text(name).font(.headline).lineLimit(3) }.padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        tag.display(view, at: CGRect(x: bounds.midX-width/2, y: y, width: width, height: h))
        tagTimeout?.cancel()
        let close = DispatchWorkItem { [weak self] in self?.tag.orderOut(nil) }
        tagTimeout = close
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 3 : Double(model.prefs.tagMillis)/1000), execute: close)
    }
    func updateNotch() {
        let pref = model.prefs
        let fallback = pref.notchFallback && statusObscured?() == true
        guard !missionVisible, pref.notch != "关闭" || fallback, let space = model.active, space.number != nil,
              let screen = NSScreen.forSpace(space), screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            notch.orderOut(nil); notchToken = ""
            if notchShown { notchShown = false; notchVisibility?(false) }; return
        }
        let style = model.style(space)
        let name = pref.notchContent == "仅图标" ? "" : style.name
        let size: CGFloat = 12, width = min(190, CGFloat(name.count) * 12 + (pref.notchContent == "仅名称" ? 14 : 38))
        let frame = CGRect(x: pref.notch == "左侧" ? left.maxX - width : right.minX,
                           y: left.minY, width: width, height: left.height)
        let token = "\(space.key)|\(name)|\(frame)|\(pref.hideMenuWithNotch)|\(fallback)"
        if token != notchToken {
            let label = LabelBadge(text: name, style: style, number: space.number, size: size, icon: pref.notchContent != "仅名称")
                .onTapGesture { if let v = self.notch.contentView { self.openList?(v) } }
                .contextMenu {
                    Button("桌面列表") { if let v = self.notch.contentView { self.openList?(v) } }
                    Button("退出 doornamer") { NSApp.terminate(nil) }
                }
            notch.ignoresMouseEvents = !pref.hideMenuWithNotch && !fallback
            notch.display(label, at: frame); notchToken = token
        }
        notchShown = true; notchVisibility?(pref.notch != "关闭" && pref.hideMenuWithNotch)
    }
}
