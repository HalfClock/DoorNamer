import Foundation

struct Preferences: Codable {
    var presentation = false
    var missionLabels = true
    var labelUnnamed = true
    var labelNumbers = false
    var labelInside = false
    var labelOffset = 0
    var labelSize = 12
    var switchTag = true
    var tagPosition = "中央"
    var hover = true
    var hoverDelay = 150
    var tagMillis = 1000
    var dockBadges = true
    var notch = "关闭"
    var notchFallback = true
    var notchContent = "图标和名称"
    var hideMenuWithNotch = false
    var tracking = true
    var idleMinutes = 5
    var numericShortcuts = false
    var followMove = true
}

struct KeyBinding: Codable, Equatable {
    var code: UInt32
    var modifiers: UInt32
    var label: String
    static let defaults: [String: KeyBinding] = [
        "search": .init(code: 49, modifiers: 6144, label: "⌃⌥空格"),
        "presentation": .init(code: 35, modifiers: 6144, label: "⌃⌥P")
    ]
}

struct Library: Codable {
    var formatVersion = 1
    var profiles: [String: Profile] = [:]
    var preferences = Preferences()
    var shortcuts = KeyBinding.defaults
    // Local-calendar date → persistent space key → seconds.
    var usage: [String: [String: Double]] = [:]

    static func day(_ date: Date, _ calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    mutating func credit(_ key: String, from start: Date, to end: Date, calendar: Calendar = .current) {
        var cursor = start
        while cursor < end, let midnight = calendar.dateInterval(of: .day, for: cursor)?.end {
            let stop = min(midnight, end)
            usage[Self.day(cursor, calendar), default: [:]][key, default: 0] += stop.timeIntervalSince(cursor)
            cursor = stop
        }
    }

    func csv(names: [String: String]) -> String {
        func escape(_ value: String) -> String {
            // Spreadsheet programs may evaluate formula cells even inside CSV quotes.
            let prefix = ["=", "+", "@", "-", "\t", "\r", "\n"].contains(String(value.prefix(1))) ? "'" : ""
            return "\"" + prefix + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines = ["日期,桌面标识,桌面名称,秒数"]
        for day in usage.keys.sorted() {
            for (id, seconds) in (usage[day] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let name = names[id] ?? profiles[id]?.name ?? id
                lines.append([day, escape(id), escape(name), String(Int(seconds))].joined(separator: ","))
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

struct LibraryFile {
    let url: URL
    func load() throws -> Library {
        guard FileManager.default.fileExists(atPath: url.path) else { return Library() }
        let bytes = try Data(contentsOf: url)
        guard var saved = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              (saved["formatVersion"] as? Int ?? 1) == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // New preferences acquire their defaults without discarding existing names or usage.
        guard let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Library())) as? [String: Any] else {
            throw CocoaError(.coderInvalidValue)
        }
        if let prefs = saved["preferences"] as? [String: Any], let base = defaults["preferences"] as? [String: Any] {
            saved["preferences"] = base.merging(prefs) { _, user in user }
        }
        let merged = defaults.merging(saved) { _, user in user }
        return try JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: merged))
    }
    func save(_ library: Library) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(library)
        try bytes.write(to: url, options: .atomic)
    }
}
