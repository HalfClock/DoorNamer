import AppKit

/// A status-item popover can be visible while another application owns keyboard focus.
@MainActor final class DeskListDismissal {
    private weak var popover: NSPopover?
    private weak var anchor: NSView?
    private var local: Any?, global: Any?
    private var timer: Timer?
    private var previousButtons = 0
    private var menuObservers: [NSObjectProtocol] = []
    private var menuTracking = 0

    func start(_ popover: NSPopover, anchor: NSView) {
        stop()
        self.popover = popover
        self.anchor = anchor
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.menuTracking = max(0, self.menuTracking + (name == NSMenu.didBeginTrackingNotification ? 1 : -1))
                }
            }
            menuObservers.append(observer)
        }
        let downs: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        global = NSEvent.addGlobalMonitorForEvents(matching: downs) { [weak self] event in
            self?.check(event)
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [downs, .keyDown]) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53, self?.menuTracking == 0, event.window?.level != .popUpMenu {
                    self?.popover?.performClose(nil)
                    return nil
                }
            } else { self?.check(event) }
            return event
        }

        // Finder and system UI can handle a click before AppKit delivers a global event.
        previousButtons = NSEvent.pressedMouseButtons
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollButtons() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local = nil
        global = nil
        for observer in menuObservers { NotificationCenter.default.removeObserver(observer) }
        menuObservers.removeAll()
        menuTracking = 0
        timer?.invalidate()
        timer = nil
        popover = nil
        anchor = nil
    }

    private func check(_ event: NSEvent) {
        previousButtons = NSEvent.pressedMouseButtons
        guard event.window?.level != .popUpMenu else { return }
        let point: CGPoint
        if let window = event.window {
            var parent: NSWindow? = window
            while let current = parent {
                if current === popover?.contentViewController?.view.window { return }
                parent = current.parent
            }
            point = window.convertPoint(toScreen: event.locationInWindow)
        } else if let cg = event.cgEvent, let primary = NSScreen.screens.first {
            point = CGPoint(x: cg.location.x, y: primary.frame.maxY - cg.location.y)
        } else {
            point = NSEvent.mouseLocation
        }
        closeIfOutside(at: point)
    }

    private func pollButtons() {
        let buttons = NSEvent.pressedMouseButtons
        defer { previousButtons = buttons }
        guard buttons & ~previousButtons != 0, RunLoop.current.currentMode != .eventTracking else { return }
        closeIfOutside(at: NSEvent.mouseLocation)
    }

    private func closeIfOutside(at point: CGPoint) {
        guard menuTracking == 0, let popover, popover.isShown, let frame = popover.contentViewController?.view.window?.frame else { return }
        let anchorFrame = anchor.flatMap { view in view.window?.convertToScreen(view.convert(view.bounds, to: nil)) }
        if Self.isOutside(point, panel: frame, anchor: anchorFrame) { popover.performClose(nil) }
    }

    static func isOutside(_ point: CGPoint, panel: CGRect, anchor: CGRect?) -> Bool {
        !panel.contains(point) && anchor?.contains(point) != true
    }
}
