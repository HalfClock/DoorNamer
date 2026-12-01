import AppKit

/// AX can keep returning the old thumbnails while the Dock removes its animated surfaces.
struct MissionLabelSession {
    typealias Rows = [CGDirectDisplayID: [CGRect?]]
    private enum Phase { case outside, open, exiting }
    private var phase = Phase.outside
    static let maximumFrameAge: TimeInterval = 0.22
    // A late AX read must not move a panel. A known-good position can live longer while
    // WindowServer independently confirms that Mission Control is still on screen.
    static let maximumHold: TimeInterval = 0.75
    private struct RowAnchor {
        var frames: [CGRect?]
        var lastFresh: TimeInterval
        var presented = false
    }
    private var lastSurface: Bool?
    private var expectingRowsUntil: TimeInterval = 0
    private var exitGuardUntil: TimeInterval = 0
    private var selectionDeadline: TimeInterval?
    private var sawSurface = false
    private var anchors: [CGDirectDisplayID: RowAnchor] = [:]
    private(set) var generation: UInt64 = 0
    var hasVisibleSurface: Bool { lastSurface == true }
    var open: Bool { phase == .open }
    var needsFrequentReads: Bool { open || selectionDeadline != nil }
    var tracking: Bool { phase != .outside }

    mutating func enter(at time: TimeInterval) {
        guard !open else { return }
        reset()
        phase = .open
        expectingRowsUntil = time + 0.5
    }
    mutating func exit(at time: TimeInterval) {
        selectionDeadline = nil
        exitGuardUntil = time + 0.4
        generation &+= 1
        anchors.removeAll()
        phase = .exiting
    }
    mutating func selectionClicked(at time: TimeInterval) {
        exit(at: time)
        // A window group can expand instead of closing the overview. Recover only
        // from a fresh layout, and only if a real exit has not superseded the click.
        selectionDeadline = time + Self.maximumHold
    }
    mutating func reset() {
        selectionDeadline = nil
        generation &+= 1
        phase = .outside
        anchors.removeAll()
        lastSurface = nil
        expectingRowsUntil = 0
        exitGuardUntil = 0
    }

    // Gestures and desktop changes invalidate an outstanding read, not the displayed layout.
    mutating func layoutChanged() {
        guard open else { return }
        generation &+= 1
    }

    /// nil means a superseded read; an empty result means remove visible panels now.
    mutating func sample(_ rows: Rows, surface: Bool?, generation requested: UInt64,
                         started: TimeInterval, time: TimeInterval) -> Rows? {
        guard generation == requested else { return nil }
        if surface == true { sawSurface = true }
        if rows.isEmpty {
            if phase == .exiting {
                if surface == false {
                    lastSurface = false
                    selectionDeadline = nil
                }
                if surface != true && time >= exitGuardUntil { reset() }
                return [:]
            }
            if open, surface == true {
                lastSurface = true
                return visibleRows(at: time)
            }
            if open, lastSurface == true, surface == false {
                lastSurface = false
                exit(at: time)
            } else if !open || time >= expectingRowsUntil {
                reset()
            }
            return [:]
        }
        if phase == .outside, sawSurface, surface == false { return [:] }
        let previousSurface = lastSurface
        if let surface { lastSurface = surface }
        if phase == .exiting {
            // A quick reopen can skip the empty AX tree between consecutive visits.
            let reopened = previousSurface == false && surface == true
            let stillOpen = selectionDeadline.map { time >= $0 } == true && surface == true &&
                time - started <= Self.maximumFrameAge
            if surface == false { selectionDeadline = nil }
            guard reopened || stillOpen else { return [:] }
            selectionDeadline = nil
        }
        if previousSurface == true && surface == false { exit(at: time); return [:] }
        phase = .open
        if time - started > Self.maximumFrameAge {
            return whileWaiting(surface: surface, time: time)
        }

        expectingRowsUntil = 0
        anchors = anchors.filter { display, anchor in
            time < anchor.lastFresh + Self.maximumHold && (rows[display] != nil || surface == true)
        }
        for (display, frames) in rows {
            guard frames.contains(where: { $0 != nil }) else { continue }
            if var anchor = anchors[display], anchor.frames.count == frames.count {
                if anchor.presented, surface == true, zip(anchor.frames, frames).contains(where: { $0 != nil && $1 == nil }) {
                    // One unavailable tile is not a new desktop arrangement. Do not refresh its expiry.
                    continue
                }
                let matched = Self.sameRow(anchor.frames, frames)
                if !matched { anchor.frames = frames }
                anchor.lastFresh = time
                anchor.presented = anchor.presented || surface == true || matched
                anchors[display] = anchor
            } else {
                // A fresh frame backed by the native overview surface is ready to draw.
                // Without that signal, require matching geometry on the following read.
                anchors[display] = RowAnchor(frames: frames, lastFresh: time, presented: surface == true)
            }
        }
        return visibleRows(at: time)
    }

    mutating func whileWaiting(surface: Bool?, time: TimeInterval) -> Rows {
        guard open else { return [:] }
        if lastSurface == true && surface == false {
            lastSurface = false
            exit(at: time)
            return [:]
        }
        guard surface == true else { anchors.removeAll(); return [:] }
        return visibleRows(at: time)
    }

    private func visibleRows(at time: TimeInterval) -> Rows {
        guard open else { return [:] }
        return anchors.compactMapValues { anchor in
            anchor.presented && time < anchor.lastFresh + Self.maximumHold ? anchor.frames : nil
        }
    }

    func nextSurfaceCheck(at time: TimeInterval) -> TimeInterval {
        let expiries = anchors.values.filter { $0.presented && $0.lastFresh + Self.maximumHold > time }
        let firstExpiry = expiries.map { $0.lastFresh + Self.maximumHold - time }.min() ?? Self.maximumFrameAge
        return min(Self.maximumFrameAge, firstExpiry)
    }

    private static func sameRow(_ a: [CGRect?], _ b: [CGRect?]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { first, second in
            guard let first, let second else { return first == second }
            return abs(first.minX - second.minX) <= 0.5 && abs(first.maxX - second.maxX) <= 0.5 &&
                abs(first.minY - second.minY) <= 0.5 && abs(first.maxY - second.maxY) <= 0.5
        }
    }
}

/// Only an unmodified click released on its original selection commits a dismissal.
struct MissionSelectionClick {
    private var target: CGRect?
    private var start = CGPoint.zero

    mutating func begin(at point: CGPoint, desktops: [CGRect], windows: [CGRect], modified: Bool) {
        target = nil
        guard !modified else { return }
        start = point
        if let tile = desktops.first(where: { $0.contains(point) }) {
            // The close / leave-full-screen control overlaps a top corner of the tile.
            let nearTop = point.y < tile.minY + 18
            let nearEdge = point.x < tile.minX + 18 || point.x > tile.maxX - 18
            if !(nearTop && nearEdge) { target = tile }
        } else {
            target = windows.first { $0.contains(point) }
        }
    }

    mutating func moved(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) > 4 { target = nil }
    }

    mutating func end(at point: CGPoint, modified: Bool) -> Bool {
        defer { target = nil }
        moved(to: point)
        return !modified && target?.contains(point) == true
    }
}

extension MissionControl {
    static func labelSnapshot(tracking: Bool) -> (rows: MissionLabelSession.Rows, surface: Bool?) {
        let rows = rows()
        var result: MissionLabelSession.Rows = [:]
        for row in rows { result[row.screenID] = row.tiles.map(Accessibility.frame) }
        let surface = tracking || !rows.isEmpty ? surfaceVisible() : nil
        return (result, surface)
    }

    // Fetch window buttons independently of the geometry needed for the first label paint.
    static func selectableWindowFrames() -> [CGRect] {
        func buttons(in node: AXUIElement, depth: Int) -> [CGRect] {
            if Accessibility.value(node, "AXRole") as? String == "AXButton" {
                return Accessibility.frame(node).map { [$0] } ?? []
            }
            guard depth < 4 else { return [] }
            return Accessibility.children(node).flatMap { buttons(in: $0, depth: depth + 1) }
        }
        return rows().flatMap { row -> [CGRect] in
            guard let windows = Accessibility.child(row.display, id: "mc.windows") else { return [] }
            return buttons(in: windows, depth: 0)
        }
    }

    static func surfaceVisible() -> Bool? {
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: hostBundleID).first?.processIdentifier
        let level = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? 19 : 18
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
        return windows?.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == level
        }
    }
}

@MainActor final class MissionControlEvents {
    private let changed: (Bool) -> Void
    private var observer: AXObserver?
    private var pid: pid_t?
    init(changed: @escaping (Bool) -> Void) { self.changed = changed }

    func bind(trusted: Bool) {
        let next = trusted ? NSRunningApplication.runningApplications(withBundleIdentifier: MissionControl.hostBundleID).first?.processIdentifier : nil
        guard next != pid else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil; pid = nil
        guard let next else { return }
        let callback: AXObserverCallback = { observer, _, note, context in
            guard let context else { return }
            let me = Unmanaged<MissionControlEvents>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard me.observer === observer else { return }
                me.changed(note as String == "AXExposeShowAllWindows")
            }
        }
        var created: AXObserver?
        guard AXObserverCreate(next, callback, &created) == .success, let created else { return }
        let root = AXUIElementCreateApplication(next)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        for name in ["AXExposeExit", "AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeShowDesktop"] {
            AXObserverAddNotification(created, root, name as CFString, ref)
        }
        pid = next; observer = created
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }
    deinit {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    }
}
