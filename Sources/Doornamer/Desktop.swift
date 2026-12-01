import Foundation

struct Space: Identifiable, Equatable {
    let id: UInt64
    let key: String
    let display: String
    let slot: Int          // Position in the display's AX row, including full-screen tiles.
    let number: Int?       // System desktop number, excluding full-screen spaces.
    let current: Bool
    let ownerPID: Int32?
    var systemName: String { number.map { "桌面 \($0)" } ?? "全屏空间" }
}

enum Topology {
    static func read(_ rows: [[String: Any]]) -> [Space] {
        var nextNumber = 1
        var spaces: [Space] = []
        let unnamed = rows.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }
            .filter { ($0["uuid"] as? String ?? "").isEmpty }
        for row in rows {
            guard let display = row["Display Identifier"] as? String,
                  let members = row["Spaces"] as? [[String: Any]] else { continue }
            let active = (row["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber
            for (slot, item) in members.enumerated() {
                guard let id = item["ManagedSpaceID"] as? NSNumber,
                      let type = item["type"] as? Int else { continue }
                let uuid = item["uuid"] as? String
                // macOS uses an empty UUID for its original desktop.
                let fallback = unnamed.count == 1 ? "system-original-desktop" : "original-\(display)-\(id.uint64Value)"
                let key = uuid.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
                let number = type == 0 ? nextNumber : nil
                if number != nil { nextNumber += 1 }
                spaces.append(Space(id: id.uint64Value, key: key, display: display, slot: slot,
                                    number: number, current: id == active, ownerPID: item["pid"] as? Int32))
            }
        }
        return spaces
    }

    static func relative(to active: Space, in spaces: [Space], by delta: Int) -> Space? {
        let row = spaces.filter { $0.display == active.display }
        guard let i = row.firstIndex(of: active), !row.isEmpty else { return nil }
        return row[(i + delta % row.count + row.count) % row.count]
    }
}

enum TileColor: String, Codable, CaseIterable {
    case jade, indigo, rust, ocean, plum, olive, rose, amber, slate, cyan, clear
}

struct Profile: Codable, Equatable {
    var name = ""
    var symbol = ""
    var emoji = ""
    var image: Data?
    var color: TileColor?
    var hasCustomName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct Style: Equatable {
    var menuBarTitle: String { " " + String(name.prefix(22)) }
    let name: String
    let icon: Profile
    let color: TileColor

    init(_ space: Space, _ profile: Profile?, presentation: Bool, owner: String? = nil) {
        let p = presentation ? Profile() : profile ?? Profile()
        icon = p
        name = p.hasCustomName ? p.name : (space.number == nil && !presentation ? owner : nil) ?? space.systemName
        let palette = TileColor.allCases.filter { $0 != .clear }
        color = presentation ? .slate : p.color ?? palette[((space.number ?? 1) - 1) % palette.count]
    }
}

struct AppEntry: Identifiable, Equatable {
    var id: Int32
    var name: String
    var windows: [UInt32]
    var badge = 0
}

struct Match: Identifiable {
    var space: Space
    var app: AppEntry?
    var id: UInt64 { space.id }
}

enum SpaceSearch {
    static func results(_ text: String, spaces: [Space], style: (Space) -> Style,
                        apps: (Space) -> [AppEntry]) -> [Match] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return spaces.compactMap { space in
            if q.isEmpty || space.number.map(String.init) == q || style(space).name.localizedStandardContains(q) {
                return Match(space: space)
            }
            guard let app = apps(space).first(where: { $0.name.localizedStandardContains(q) }) else { return nil }
            return Match(space: space, app: app)
        }
    }
}

enum Command: Equatable {
    case go(String), next, previous, back, search, menu, strip, presentation, rename, settings(String?)
    init?(url: URL) {
        guard url.scheme?.lowercased() == "doornamer", let host = url.host?.lowercased() else { return nil }
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        let value = String(path.drop(while: { $0 == "/" })).removingPercentEncoding ?? ""
        switch host {
        case "named", "number", "switch": guard !value.isEmpty else { return nil }; self = .go(value)
        case "space" where !value.isEmpty: self = .go(value)
        case "go" where !value.isEmpty: self = .go(value)
        case "settings": self = .settings(value.isEmpty ? nil : value)
        case "next": self = .next
        case "prev", "previous": self = .previous
        case "back": self = .back
        case "switcher", "search": self = .search
        case "popover", "menu": self = .menu
        case "hover", "strip": self = .strip
        case "presentation": self = .presentation
        case "rename": self = .rename
        default: return nil
        }
    }
}
