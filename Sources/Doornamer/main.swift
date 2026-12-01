import AppKit

// This entry point exits before creating NSApplication, registering hotkeys, or touching preferences.
if CommandLine.arguments.dropFirst().first == "--diagnose" {
    let system = MacSpaces(), spaces = system.snapshot()
    let identifiers = Set(spaces.map(\.id))
    let valid = !spaces.isEmpty && identifiers.count == spaces.count && system.active(in: spaces) != nil
    let apps = system.applications(badges: false)
    let mappedDisplays = Set(spaces.compactMap { NSScreen.forSpace($0)?.displayID })
    let counts: [String: Any] = [
        "mappedScreens": mappedDisplays.count,
        "spacesWithApplications": identifiers.intersection(apps.keys).count,
        "displays": Set(spaces.map(\.display)).count,
        "desktops": spaces.filter { $0.number != nil }.count,
        "fullscreenSpaces": spaces.filter { $0.number == nil }.count,
        "activeDisplays": spaces.filter(\.current).count,
        "topologyReadable": valid
    ]
    let data = try JSONSerialization.data(withJSONObject: counts, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(valid ? 0 : 1)
}
let application = NSApplication.shared
let controller = MainActor.assumeIsolated { AppController() }
application.setActivationPolicy(.accessory)
application.delegate = controller
application.run()
