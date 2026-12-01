import AppKit
import SwiftUI

@MainActor final class DeskModel: ObservableObject {
    let system = MacSpaces()
    lazy var navigator = Navigator(system)
    private let file: LibraryFile
    private let appQueue = DispatchQueue(label: "local.doornamer.app-list", qos: .utility)
    private let appReader = MacSpaces()
    private var readingApps = false
    private var refreshAppsAgain = false
    @Published private(set) var library: Library
    @Published private(set) var spaces: [Space] = []
    @Published private(set) var active: Space?
    @Published private(set) var apps: [UInt64: [AppEntry]] = [:]
    @Published private(set) var access = false
    @Published var message = ""
    private var readFailure = false
    private var checkpoint = Date()
    private var trackingKey: String?
    private var suspended = false
    private(set) var isIdle = false
    private var previous: String?
    var changed: (() -> Void)?
    var didLand: ((Space) -> Void)?
    var shortcutsChanged: (() -> Void)?

    init(file: LibraryFile) {
        self.file = file
        do { library = try file.load() }
        catch {
            library = Library()
            readFailure = true
            message = "配置文件读取失败，已暂停写入，以便恢复原文件。"
        }
    }
    var prefs: Preferences { library.preferences }
    func style(_ space: Space) -> Style {
        let owner = space.ownerPID.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
        return Style(space, library.profiles[space.key], presentation: prefs.presentation, owner: owner)
    }
    func candidates(_ query: String) -> [Match] {
        SpaceSearch.results(query, spaces: spaces, style: style, apps: { self.apps[$0.id] ?? [] })
    }
    func save() {
        guard !readFailure else { return }
        do { try file.save(library) } catch { message = "无法保存配置：\(error.localizedDescription)" }
    }
    func edit(_ space: Space, profile: Profile) {
        guard space.number != nil else { return }
        library.profiles[space.key] = profile
        save(); changed?()
    }
    func set<V>(_ key: WritableKeyPath<Preferences, V>, _ value: V) {
        flush()
        library.preferences[keyPath: key] = value
        trackingKey = prefs.tracking && !suspended && !isIdle ? active?.key : nil
        if key == \Preferences.dockBadges { refreshApps() }
        if key == \Preferences.numericShortcuts { shortcutsChanged?() }
        save(); changed?()
    }
    func pref<V>(_ key: WritableKeyPath<Preferences, V>) -> Binding<V> {
        Binding(get: { self.prefs[keyPath: key] }, set: { self.set(key, $0) })
    }
    func bind(_ action: String, to binding: KeyBinding?) {
        if let binding, library.shortcuts.contains(where: { key, other in
            key != action && other.code == binding.code && other.modifiers == binding.modifiers
        }) { message = "这个组合键已用于其他 doornamer 操作。"; return }
        library.shortcuts[action] = binding
        save(); shortcutsChanged?()
    }
    func refresh() {
        let next = system.snapshot()
        apply(spaces: next, active: system.active(in: next), trusted: AXIsProcessTrusted())
    }
    func apply(spaces next: [Space], active selected: Space?, trusted: Bool) {
        if access != trusted { access = trusted }
        guard next != spaces || active != selected else { return }
        let old = active
        flush()
        spaces = next; active = selected
        if let old, let selected, old.key != selected.key {
            previous = old.key
        }
        trackingKey = !suspended && !isIdle && prefs.tracking ? selected?.key : nil
        save(); changed?()
        if let old, let selected, old.key != selected.key && !suspended { didLand?(selected) }
    }
    func refreshApps() {
        guard !suspended else { return }
        if readingApps { refreshAppsAgain = true; return }
        readingApps = true
        let badges = prefs.dockBadges
        appQueue.async { [appReader, weak self] in
            let result = appReader.applications(badges: badges)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.readingApps = false
                if !self.suspended, badges == self.prefs.dockBadges { self.apply(apps: result) }
                if self.refreshAppsAgain || badges != self.prefs.dockBadges {
                    self.refreshAppsAgain = false
                    self.refreshApps()
                }
            }
        }
    }
    func apply(apps result: [UInt64: [AppEntry]]) {
        if result != apps { apps = result; changed?() }
    }
    func flush(now: Date = Date()) {
        if let key = trackingKey, now > checkpoint {
            library.credit(key, from: checkpoint, to: now)
        }
        checkpoint = now
    }
    func checkIdle(gap: TimeInterval = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .init(rawValue: UInt32.max)!)) {
        let limit = Double(prefs.idleMinutes) * 60
        let away = gap >= limit
        guard away != isIdle else { return }
        let now = Date()
        if away {
            flush(now: max(checkpoint, now.addingTimeInterval(limit - gap)))
            trackingKey = nil
        } else {
            trackingKey = prefs.tracking && !suspended ? active?.key : nil
        }
        checkpoint = now; isIdle = away; save()
    }
    func suspend(_ value: Bool) {
        if suspended == value { return }
        flush(); suspended = value
        trackingKey = !value && !isIdle && prefs.tracking ? active?.key : nil
        save()
    }
    func destination(_ command: Command) -> Space? {
        switch command {
        case .go(let value):
            if let n = Int(value), let s = spaces.first(where: { $0.number == n }) { return s }
            let named = spaces.filter { space in
                let label = library.profiles[space.key]?.name
                return label?.localizedCaseInsensitiveCompare(value) == .orderedSame ||
                    style(space).name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }
            return named.count == 1 ? named[0] : nil
        case .back: return spaces.first { $0.key == previous }
        case .next, .previous:
            guard let active else { return nil }
            return Topology.relative(to: active, in: spaces, by: command == .next ? 1 : -1)
        default: return nil
        }
    }
    func jump(_ space: Space, app: AppEntry? = nil) {
        let origin = active?.key
        navigator.perform({
            try await self.navigator.go(space, app: app)
            self.refresh()
            if let origin, origin != self.active?.key { self.previous = origin }
        }, error: { self.report($0) })
    }
    func move(_ window: Accessibility.FrontWindow?, to space: Space) {
        navigator.perform({ try await self.navigator.move(window, to: space, follow: self.prefs.followMove) },
                          error: { self.report($0) })
    }
    var onError: ((String) -> Void)?
    func report(_ text: String) { message = text; onError?(text) }
    func seconds(_ space: Space, day: String = Library.day(Date())) -> Double {
        var seconds = library.usage[day]?[space.key] ?? 0
        let now = Date()
        if space.key == trackingKey && day == Library.day(now) {
            seconds += max(0, now.timeIntervalSince(max(checkpoint, Calendar.current.startOfDay(for: now))))
        }
        return seconds
    }
    var remoteBadges: Int {
        guard prefs.dockBadges else { return 0 }
        let local = Set(spaces.filter(\.current).flatMap { apps[$0.id] ?? [] }.map(\.id))
        var remote: [pid_t: Int] = [:]
        for (space, apps) in apps where space != active?.id {
            for app in apps where !local.contains(app.id) { remote[app.id] = app.badge }
        }
        return remote.values.reduce(0, +)
    }
    func exportCSV() {
        flush(); save()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "doornamer-usage.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let names = Dictionary(spaces.map { ($0.key, style($0).name) }, uniquingKeysWith: { a, _ in a })
        do { try ("\u{FEFF}" + library.csv(names: names)).write(to: url, atomically: true, encoding: .utf8) }
        catch { report(error.localizedDescription) }
    }
}

func duration(_ seconds: Double) -> String {
    let minutes = Int(seconds) / 60
    if minutes == 0 { return "\(Int(seconds)) 秒" }
    if minutes < 60 { return "\(minutes) 分钟" }
    return "\(minutes / 60) 小时 \(minutes % 60) 分"
}
