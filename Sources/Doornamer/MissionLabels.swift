import AppKit

/// AX can keep returning the old thumbnails while the Dock removes its animated surfaces.
struct MissionLabelSession {
    typealias Rows = [CGDirectDisplayID: [CGRect?]]
    private enum Phase { case outside, open, exiting }
    private var phase = Phase.outside
    static let maximumFrameAge: TimeInterval = 0.22
    private var lastSurface: Bool?
    private var hiddenUntil: TimeInterval = 0
    private var anchors: [CGDirectDisplayID: (frames: [CGRect?], since: TimeInterval)] = [:]
    private(set) var generation: UInt64 = 0
    var open: Bool { phase == .open }
    var tracking: Bool { phase != .outside }

    mutating func enter() {
        guard !open else { return }
        reset()
        phase = .open
    }
    mutating func exit(at time: TimeInterval) {
        hiddenUntil = time + 0.4
        generation &+= 1
        anchors.removeAll()
        phase = .exiting
    }
    mutating func reset() {
        generation &+= 1
        phase = .outside
        anchors.removeAll()
        lastSurface = nil
        hiddenUntil = 0
    }
    mutating func interaction(at time: TimeInterval) {
        guard open else { return }
        generation &+= 1
        hiddenUntil = time + 0.4
        anchors.removeAll()
    }

    /// nil means a superseded read; an empty result means remove visible panels now.
    mutating func sample(_ rows: Rows, surface: Bool?, generation requested: UInt64,
                         started: TimeInterval, time: TimeInterval) -> Rows? {
        guard generation == requested else { return nil }
        if rows.isEmpty {
            // During teardown an AX query may return empty once, then return the old row again.
            if phase != .exiting || time >= hiddenUntil { reset() }
            return [:]
        }
        let previousSurface = lastSurface
        if let surface { lastSurface = surface }
        if phase == .exiting {
            // A quick reopen can skip the empty AX tree between consecutive visits.
            guard previousSurface == false && surface == true else { return [:] }
            hiddenUntil = 0
        }
        if previousSurface == true && surface == false { exit(at: time); return [:] }
        phase = .open
        guard time - started <= Self.maximumFrameAge else { anchors.removeAll(); return [:] }
        anchors = anchors.filter { rows[$0.key] != nil }
        var stable: Rows = [:]
        for (display, frames) in rows {
            if let anchor = anchors[display], Self.sameRow(anchor.frames, frames) {
                if time >= hiddenUntil && time - anchor.since >= 0.065 { stable[display] = anchor.frames }
            } else {
                anchors[display] = (frames, time)
            }
        }
        return stable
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

extension MissionControl {
    static func labelSnapshot() -> (rows: MissionLabelSession.Rows, surface: Bool?) {
        let rows = rows()
        guard !rows.isEmpty else { return ([:], false) }
        var result: MissionLabelSession.Rows = [:]
        for row in rows { result[row.screenID] = row.tiles.map(Accessibility.frame) }
        // Only use disappearance as a veto after positively observing the compositor surface in this visit.
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: hostBundleID).first?.processIdentifier
        let level = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? 19 : 18
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
        let visible = windows?.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == level
        }
        return (result, visible)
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
