import AppKit
import ApplicationServices

/// Resolve optional SkyLight functions at runtime. Only our own panels can acquire extra spaces.
final class MacSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyMembership = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias AddWindowsToSpaces = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias CopyDisplay = @convention(c) (Int32) -> Unmanaged<CFString>?
    private let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private func symbol<T>(_ name: String, _: T.Type) -> T? {
        guard let handle, let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: T.self)
    }
    private lazy var connection = symbol("SLSMainConnectionID", Connection.self)?() ?? 0
    private lazy var displays = symbol("SLSCopyManagedDisplaySpaces", CopyDisplays.self)
    private lazy var membership = symbol("SLSCopySpacesForWindows", CopyMembership.self)
    private lazy var addWindowsToSpaces = symbol("SLSAddWindowsToSpaces", AddWindowsToSpaces.self)
    private lazy var activeDisplay = symbol("SLSCopyActiveMenuBarDisplayIdentifier", CopyDisplay.self)

    func snapshot() -> [Space] {
        let rows = displays?(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
        return Topology.read(rows)
    }
    func active(in spaces: [Space]) -> Space? {
        let display = activeDisplay?(connection)?.takeRetainedValue() as String?
        return spaces.first { $0.current && $0.display == display } ?? spaces.first { $0.current }
    }
    func spaces(of window: UInt32) -> [UInt64] {
        let ids = [NSNumber(value: window)] as CFArray
        return membership?(connection, 7, ids)?.takeRetainedValue() as? [UInt64] ?? []
    }

    // A panel first ordered inside Mission Control can be registered only on the
    // opening desktop even when AppKit reports .canJoinAllSpaces and isVisible.
    @MainActor func joinSpaces(_ spaces: [UInt64], for panel: NSPanel) {
        guard let window = UInt32(exactly: panel.windowNumber), window != 0,
              let addWindowsToSpaces, membership != nil else { return }
        let joined = Set(self.spaces(of: window))
        let missing = spaces.filter { !joined.contains($0) }
        guard !missing.isEmpty else { return }
        addWindowsToSpaces(connection, [NSNumber(value: window)] as CFArray,
                           missing.map { NSNumber(value: $0) } as CFArray)
    }

    func applications(badges: Bool) -> [UInt64: [AppEntry]] {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid()
        }
        let byPID = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let counts = badges ? Accessibility.badges() : [:]
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var entries: [UInt64: [pid_t: AppEntry]] = [:]
        for item in list {
            guard item[kCGWindowLayer as String] as? Int == 0,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t, let app = byPID[pid],
                  let id = item[kCGWindowNumber as String] as? UInt32,
                  let bounds = item[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 40, (bounds["Height"] ?? 0) > 24 else { continue }
            let entry = AppEntry(id: pid, name: app.localizedName ?? "应用",
                                 windows: [], badge: counts[app.bundleURL?.standardizedFileURL.path ?? ""] ?? 0)
            for space in spaces(of: id) {
                entries[space, default: [:]][pid, default: entry].windows.append(id)
            }
        }
        return entries.mapValues { $0.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }
}

extension NSScreen {
    var displayID: UInt32? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
    var spaceDisplayID: String? {
        guard let id = displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
    static func forSpace(_ space: Space) -> NSScreen? {
        screens.first { $0.spaceDisplayID?.caseInsensitiveCompare(space.display) == .orderedSame }
            ?? (space.display == "Main" ? screens.first : nil)
    }
}

enum Accessibility {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
    static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, "AXChildren") as? [AXUIElement] ?? []
    }
    static func child(_ element: AXUIElement, id: String) -> AXUIElement? {
        children(element).first { value($0, "AXIdentifier") as? String == id }
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        var values: CFArray?
        let attributes = ["AXPosition", "AXSize"] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, .init(rawValue: 0), &values) == .success,
              let pair = values as? [CFTypeRef], pair.count == 2 else { return nil }
        let pos = pair[0], size = pair[1]
        guard CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s), s.width > 0, s.height > 0 else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func root(_ bundle: String) -> AXUIElement? {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.15)
        return element
    }
    static func badges() -> [String: Int] {
        guard let dock = root("com.apple.dock"),
              let list = children(dock).first(where: { value($0, "AXRole") as? String == "AXList" }) else { return [:] }
        var result: [String: Int] = [:]
        for tile in children(list) {
            guard let status = value(tile, "AXStatusLabel") as? String,
                  let n = Int(status.filter(\.isNumber)), let url = value(tile, "AXURL") as? URL else { continue }
            result[url.standardizedFileURL.path] = n
        }
        return result
    }

    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let windowNumber: WindowNumber? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(p, to: WindowNumber.self)
    }()
    static func id(_ window: AXUIElement) -> UInt32? {
        var id: UInt32 = 0
        return windowNumber?(window, &id) == .success ? id : nil
    }
    static func focus(_ app: AppEntry, on space: Space, using system: MacSpaces) -> Bool {
        guard let process = NSRunningApplication(processIdentifier: app.id) else { return false }
        let root = AXUIElementCreateApplication(app.id)
        let windows = value(root, "AXWindows") as? [AXUIElement] ?? []
        guard let match = windows.first(where: { w in
            guard let n = id(w) else { return false }
            return app.windows.contains(n) && system.spaces(of: n).contains(space.id)
        }) else { return false }
        _ = AXUIElementSetAttributeValue(match, "AXMain" as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(match, kAXRaiseAction as CFString)
        return process.activate(options: [])
    }

    struct FrontWindow {
        var id: UInt32
        var title: String
        var app: NSRunningApplication
    }
    static func frontWindow(of app: NSRunningApplication?) -> FrontWindow? {
        guard AXIsProcessTrusted(), let app, app.processIdentifier != getpid(),
              let window = element(value(AXUIElementCreateApplication(app.processIdentifier), "AXFocusedWindow")),
              let id = id(window), let title = value(window, "AXTitle") as? String, !title.isEmpty,
              value(window, "AXFullScreen") as? Bool != true else { return nil }
        return .init(id: id, title: title, app: app)
    }
}
